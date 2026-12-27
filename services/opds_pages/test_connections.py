"""Verify transport reuse with a loopback HTTP/1.1 peer, no external network."""

import http.client
import http.server
import threading
import time
import unittest
from contextlib import closing
from dataclasses import replace
from unittest.mock import patch

import server


PAGE = server.Page("a" * 64, "book.cbz", "c" * 32, 4096, 0, 512, 42, 800)


class Node(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def setup(self):
        super().setup()
        self.server.accepts += 1
        self.number = self.server.accepts

    def log_message(self, *args):
        pass

    def handle_one_request(self):
        # Refusing a changed ETag before draining the body can reset the
        # fixture's socket while it waits for the next keep-alive request.
        try:
            super().handle_one_request()
        except ConnectionResetError:
            if not getattr(self, "sent_changed_tag", False):
                raise
            self.close_connection = True

    def do_GET(self):
        span, revision = self.headers["Range"], self.headers["If-Match"]
        self.server.requests.append((self.number, self.path, span, revision))
        first, last = map(int, span.removeprefix("bytes=").split("-"))
        data = b"x" * (last - first + 1)
        mode = self.server.mode
        self.sent_changed_tag = mode == "changed"
        if mode in ("stale", "disconnect"):
            self.close_connection = True
            if mode == "stale":
                self.server.mode = "ok"
            return
        if isinstance(mode, int):
            self.server.mode = "ok"
            self.send_response(mode)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(206)
        self.send_header("Content-Range", f"bytes {first}-{last}/{self.server.length}")
        self.send_header("ETag", revision if mode != "changed" else "f" * 32)
        if mode == "chunked":
            self.send_header("Transfer-Encoding", "chunked")
            data = f"{len(data):x}\r\n".encode() + data + b"\r\n0\r\n\r\n"
        else:
            self.send_header("Content-Length", str(len(data)))
        if mode == "close":
            self.send_header("Connection", "close")
        self.end_headers()
        if mode == "short":
            self.close_connection = True
            data = data[:-1]
        self.wfile.write(data)


class Connections(unittest.TestCase):
    def setUp(self):
        self.peer = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Node)
        self.peer.accepts = 0
        self.peer.requests = []
        self.peer.length = PAGE.length
        self.peer.mode = "ok"
        thread = threading.Thread(target=self.peer.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(self.peer.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(self.peer.shutdown)
        self.enterContext(patch.object(server.Source, "_pool", server._ConnectionPool()))
        self.addCleanup(server.Source.close_pool)
        self.host = "a.baidupcs.com"
        self.resolver = self.enterContext(patch.object(
            server, "resolve",
            side_effect=lambda path, refresh, timeout: (self.host, f"/link/{self.resolver.call_count}"),
        ))
        self.enterContext(patch.object(
            http.client, "HTTPSConnection",
            side_effect=lambda host, timeout: http.client.HTTPConnection(
                *self.peer.server_address, timeout=timeout),
        ))

    def read(self, page=PAGE, offset=1, count=20):
        self.peer.length = page.length
        with closing(server.Source(page)) as source:
            self.assertFalse(source.reused)
            self.assertEqual(source.read(offset, count), b"x" * count)
            self.assertEqual(source.received, count)
            return source.reused

    def test_resolve_each_page_without_extra_probe_or_same_request_reuse_count(self):
        with closing(server.Source(PAGE)) as source:
            source.read(0, 1)
            source.read(17, 4)
            self.assertFalse(source.reused)
        self.assertTrue(self.read(replace(PAGE, entry=1, width=1024)))
        self.assertEqual(self.resolver.call_count, 2)
        self.assertEqual(self.peer.requests, [
            (1, "/link/1", "bytes=0-0", PAGE.revision),
            (1, "/link/1", "bytes=17-20", PAGE.revision),
            (1, "/link/2", "bytes=1-20", PAGE.revision),
        ])

    def test_exclusive_checkout_and_idempotent_close(self):
        self.read()
        with closing(server.Source(PAGE)) as source:
            source.read(0, 1)
            self.assertTrue(source.reused)
            self.assertFalse(self.read())
        source.close()
        self.assertTrue(self.read())
        self.assertEqual(self.peer.accepts, 2)

    def test_scope_path_version_length_and_host_never_cross(self):
        self.read()
        for change in (dict(scope="b" * 64), dict(path="other.cbz"),
                       dict(revision="d" * 32), dict(length=5000)):
            with self.subTest(change=change):
                self.assertFalse(self.read(replace(PAGE, **change)))
        self.host = "another.baidupcs.com"
        self.assertFalse(self.read())
        self.host = "a.baidupcs.com"
        self.assertTrue(self.read())
        self.assertEqual(self.peer.accepts, 6)

    def test_stale_socket_retries_same_pinned_get_once_with_no_new_resolution(self):
        self.read()
        self.peer.mode = "stale"
        self.assertFalse(self.read())
        self.assertEqual(self.peer.requests[1:], [
            (1, "/link/2", "bytes=1-20", PAGE.revision),
            (2, "/link/2", "bytes=1-20", PAGE.revision),
        ])
        self.assertEqual(self.resolver.call_count, 2)
        self.assertTrue(self.read())

    def test_second_disconnect_surfaces_and_never_requeues(self):
        self.read()
        self.peer.mode = "disconnect"
        with self.assertRaises(http.client.RemoteDisconnected):
            self.read()
        self.assertEqual(len(self.peer.requests), 3)
        self.peer.mode = "ok"
        self.assertFalse(self.read())
        self.assertEqual(self.peer.accepts, 3)

    def test_unsafe_results_discard_connection_without_retry(self):
        for mode, status in ((412, 412), (429, 429), (200, 502), ("changed", 412), ("short", 502)):
            with self.subTest(mode=mode):
                self.read()
                before = len(self.peer.requests)
                self.peer.mode = mode
                with self.assertRaises(server.Failure) as failure:
                    self.read()
                self.assertEqual(failure.exception.status, status)
                self.assertEqual(len(self.peer.requests), before + 1)
                self.peer.mode = "ok"
                self.assertFalse(self.read())

    def test_expiry_refresh_is_separate_from_stale_socket_recovery(self):
        self.read()
        self.peer.mode = 403
        self.assertFalse(self.read())
        self.assertTrue(self.resolver.call_args.args[1])
        self.assertEqual(self.peer.requests[-1], (2, "/link/3", "bytes=1-20", PAGE.revision))

    def test_peer_close_and_fully_drained_chunked_response(self):
        self.peer.mode = "close"
        self.assertFalse(self.read())
        self.peer.mode = "chunked"
        self.assertFalse(self.read())
        self.assertTrue(self.read())
        server.Source.close_pool()
        self.assertFalse(self.read())

    def test_connection_close_response_body_uses_remaining_budget(self):
        self.peer.mode = "close"
        getresponse = http.client.HTTPConnection.getresponse
        sockets = []
        with closing(server.Source(PAGE)) as source:
            def headers(conn):
                sockets.append(conn.sock)
                response = getresponse(conn)
                # Simulate a slow response head without sleeping. http.client
                # has detached the socket because the peer won't keep it.
                self.assertIsNone(conn.sock)
                source.deadline = time.monotonic() + 2
                return response

            with patch.object(http.client.HTTPConnection, "getresponse", headers):
                self.assertEqual(source.read(1, 20), b"x" * 20)
        self.assertEqual(len(sockets), 1)
        self.assertLessEqual(sockets[0].gettimeout(), 2)


class Limits(unittest.TestCase):
    def test_oldest_idle_sockets_evicted_per_key_and_globally(self):
        pool = server._ConnectionPool(limit=3, per_key=2)
        self.addCleanup(pool.close)
        first, second, third, fourth, fifth = (Idle() for _ in range(5))
        for conn in (first, second, third):
            pool.put("a", conn)
        self.assertTrue(first.closed.is_set())
        self.assertFalse(second.closed.is_set())
        pool.put("b", fourth)
        pool.put("c", fifth)
        self.assertTrue(second.closed.is_set())
        self.assertIs(pool.take("a"), third)
        pool.close()
        self.assertTrue(fourth.closed.is_set())
        self.assertTrue(fifth.closed.is_set())
        self.assertFalse(third.closed.is_set())

    def test_idle_sockets_close_even_without_another_request(self):
        pool = server._ConnectionPool(idle=0.05)
        self.addCleanup(pool.close)
        conn = Idle()
        pool.put("key", conn)
        self.assertTrue(conn.closed.wait(3))
        self.assertIsNone(pool.take("key"))


class Idle:
    def __init__(self):
        self.closed = threading.Event()

    def close(self):
        self.closed.set()


if __name__ == "__main__":
    unittest.main()
