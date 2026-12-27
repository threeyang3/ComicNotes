"""Next-page generation with a synthetic CBZ and loopback HTTP only."""

import http.client
import io
import random
import threading
import zipfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from dataclasses import replace
from email.message import Message
from unittest.mock import patch

import server
from test_server import BOOK, HEADERS, ICON, KEY, PAGE, Check, Memory, serving, target

# The two scans have duplicate file names and are requested in reverse ZIP order.
NEXT = replace(PAGE, entry=1, size=len(ICON), crc=zlib.crc32(ICON))
HEADER = "X-Manjian-Next-Entry"
HINT = f"{NEXT.entry},{NEXT.size},{NEXT.crc}"


class Hint(Check):
    def test_optional_and_pinned_to_current_request(self):
        self.assertIsNone(server.parse_hint(PAGE, Message()))
        for entry, size, crc in [(0, 1, 0), (65534, 2 * server.MIB, 0xffffffff)]:
            headers = Message()
            headers[HEADER.lower()] = f"{entry},{size},{crc}"
            self.assertEqual(server.parse_hint(PAGE, headers),
                             replace(PAGE, entry=entry, size=size, crc=crc))

    def test_invalid_or_ambiguous_hint(self):
        for value in ["", "1,1", "1,1,0,0", "1,1,0 ", "1, 1,0", "01,1,0",
                      "2,1,0", "65535,1,0", "-1,1,0", "1,0,0", "1,2097153,0",
                      "1,1,4294967296", "1,1,-1", "1,1,0x1", "1,1," + "1" * 100]:
            with self.subTest(value=value), self.failure(400):
                headers = Message()
                headers[HEADER] = value
                server.parse_hint(PAGE, headers)


class Ahead(Check):
    def setUp(self):
        self.book = BOOK
        self.sources = []
        self.block = self.fail = None
        self.entered = threading.Event()
        self.release = threading.Event()
        case = self

        class Trace(Memory):
            def __init__(self, page):
                super().__init__(page, case.book)
                self.spans = []
                self.reused = bool(case.sources)
                case.sources.append(self)

            def read(self, offset, count):
                self.spans.append((offset, count))
                if self.page == case.block:
                    case.entered.set()
                    if not case.release.wait(5):
                        raise TimeoutError()
                data = super().read(offset, count)
                if self.page == case.fail:
                    raise server.Failure(412)
                return data

        self.service = server.Service(Trace)
        self.addCleanup(self.service.close)
        self.addCleanup(self.release.set)

    def drain(self):
        # Run a barrier on the single worker, including after a failed job.
        self.service.executor.submit(lambda: None).result(timeout=3)
        self.assertFalse(self.service.jobs)

    def test_blocked_generation_leaves_foreground_capacity_without_a_backlog(self):
        self.block = NEXT
        first = self.service.deliver(PAGE, NEXT)
        self.assertEqual((first.state, first.ahead), ("miss", "queued"))
        self.assertTrue(self.entered.wait(3))
        self.assertEqual(first.volume_bytes, first.received)
        self.assertIn(NEXT, self.service.jobs)
        # A background read uses one of the same two slots as foreground work.
        self.assertTrue(self.service.slots.acquire(blocking=False))
        try:
            with self.failure(429):
                self.service.deliver(replace(PAGE, width=1024))
            self.assertEqual(self.sources[-1].received, 0)
        finally:
            self.service.slots.release()
        duplicate = self.service.deliver(PAGE, NEXT)
        self.assertEqual((duplicate.state, duplicate.ahead), ("hit", "skipped"))
        other = self.service.deliver(replace(PAGE, width=1024), replace(NEXT, width=1024))
        self.assertEqual((other.state, other.ahead), ("miss", "skipped"))
        self.assertEqual(other.volume_bytes, other.received)
        self.release.set()
        self.drain()
        self.assertEqual([s.page for s in self.sources if s.received],
                         [PAGE, NEXT, PAGE, replace(PAGE, width=1024)])

    def test_foreground_joins_pending_page_without_reading_again(self):
        joined = threading.Event()

        class ObservedJob(server.Future):
            def result(self, timeout=None):
                joined.set()
                return super().result(timeout)

        self.block = NEXT
        with patch.object(server, "Future", ObservedJob), ThreadPoolExecutor(1) as clients:
            self.service.deliver(PAGE, NEXT)
            self.assertTrue(self.entered.wait(3))
            demand = clients.submit(self.service.deliver, NEXT)
            try:
                self.assertTrue(joined.wait(3))
            finally:
                self.release.set()
            result = demand.result(timeout=3)
        self.assertEqual((result.state, result.received, result.ahead), ("joined", 0, "none"))
        self.assertEqual(result.image, ("image/jpeg", ICON))
        self.assertEqual([s.page for s in self.sources], [PAGE, NEXT])
        self.assertEqual(result.volume_bytes, sum(s.received for s in self.sources))
        self.assertEqual(self.service.deliver(NEXT).state, "hit")

    def test_shutdown_waits_for_active_work_and_refuses_more(self):
        self.block = NEXT
        self.service.deliver(PAGE, NEXT)
        self.assertTrue(self.entered.wait(3))
        closing_started = threading.Event()
        shutdown = self.service.executor.shutdown

        def observe_shutdown(*args, **kwargs):
            closing_started.set()
            return shutdown(*args, **kwargs)

        with patch.object(self.service.executor, "shutdown", observe_shutdown), ThreadPoolExecutor(1) as clients:
            closed = clients.submit(self.service.close)
            try:
                self.assertTrue(closing_started.wait(3))
                self.assertFalse(closed.done())
                with self.failure(503):
                    self.service.deliver(PAGE)
            finally:
                self.release.set()
            closed.result(timeout=3)
        self.assertFalse(self.service.jobs)
        self.assertEqual([s.page for s in self.sources], [PAGE, NEXT])

    def test_first_ahead_hit_still_checks_current_version(self):
        self.service.deliver(PAGE, NEXT)
        self.drain()
        self.fail = NEXT
        with self.failure(412):
            self.service.deliver(NEXT)
        self.assertEqual(self.sources[-1].spans, [(0, 1)])

    def test_late_join_during_render_cannot_serve_a_replaced_volume(self):
        converting = threading.Event()
        joined = threading.Event()
        render = server.render

        def pause(raw, width):
            if raw == ICON:
                converting.set()
                self.assertTrue(self.release.wait(5))
            return render(raw, width)

        class ObservedJob(server.Future):
            def result(self, timeout=None):
                joined.set()
                return super().result(timeout)

        with (patch.object(server, "Future", ObservedJob),
              patch.object(server, "render", side_effect=pause) as convert, ThreadPoolExecutor(1) as clients):
            self.service.deliver(PAGE, NEXT)
            self.assertTrue(converting.wait(3))
            self.fail = NEXT
            demand = clients.submit(self.service.deliver, NEXT, PAGE)
            try:
                self.assertTrue(joined.wait(3))
            finally:
                self.release.set()
            with self.failure(412):
                demand.result(timeout=3)
            self.assertEqual(convert.call_count, 2)
        self.drain()
        self.assertEqual(self.sources[-1].spans, [(0, 1)])
        self.fail = None
        result = self.service.deliver(NEXT)
        self.assertEqual(result.volume_bytes, sum(s.received for s in self.sources))

    def test_rejected_current_page_never_starts_a_job(self):
        self.service.deliver(PAGE)
        self.fail = PAGE
        with self.failure(412):
            self.service.deliver(PAGE, NEXT)
        self.drain()
        self.assertEqual([s.page for s in self.sources], [PAGE, PAGE])

    def test_background_failure_is_charged_and_allows_retry(self):
        self.fail = NEXT
        current = self.service.deliver(PAGE, NEXT)
        self.assertEqual((current.state, current.ahead), ("miss", "queued"))
        self.drain()
        self.assertGreater(self.sources[1].received, 0)
        self.fail = None
        retry = self.service.deliver(NEXT)
        self.assertEqual((retry.state, retry.image), ("miss", ("image/jpeg", ICON)))
        self.assertEqual(retry.volume_bytes, sum(s.received for s in self.sources))
        self.assertEqual(self.service.deliver(PAGE).image, current.image)

    def test_waiter_receives_same_failure_code_without_owning_the_generation_error(self):
        joined = threading.Event()

        class ObservedJob(server.Future):
            def result(self, timeout=None):
                joined.set()
                return super().result(timeout)

        self.fail = self.block = NEXT
        with patch.object(server, "Future", ObservedJob), ThreadPoolExecutor(1) as clients:
            self.service.deliver(PAGE, NEXT)
            self.assertTrue(self.entered.wait(3))
            demand = clients.submit(self.service.deliver, NEXT)
            try:
                self.assertTrue(joined.wait(3))
            finally:
                self.release.set()
            with self.failure(412):
                demand.result(timeout=3)
        self.drain()
        self.assertIsNone(self.service.pages.get(NEXT))

    def test_invalid_directory_or_foreign_identity_never_opens_a_source(self):
        for changes in [dict(entry=0, size=96_000, crc=zlib.crc32(bytes(96_000))),
                        dict(entry=PAGE.entry), dict(entry=65534), dict(size=NEXT.size + 1),
                        dict(crc=NEXT.crc ^ 1), dict(scope="b" * 64), dict(path="other.cbz"),
                        dict(revision="f" * 32), dict(length=len(BOOK) + 1), dict(width=1024)]:
            with self.subTest(changes=changes):
                result = self.service.deliver(PAGE, replace(NEXT, **changes))
                self.assertEqual(result.ahead, "skipped")
        self.drain()
        self.assertTrue(all(s.page == PAGE for s in self.sources))

    def test_missing_directory_does_not_trigger_speculative_refetch(self):
        self.service.deliver(PAGE)
        self.service.indexes = server.Cache(0, 0)
        result = self.service.deliver(PAGE, NEXT)
        self.assertEqual((result.state, result.received, result.ahead), ("hit", 1, "skipped"))
        self.drain()
        self.assertEqual(len(self.sources), 2)

    def test_packed_limit_is_enforced_before_fetching_image(self):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w", compression=zipfile.ZIP_DEFLATED) as book:
            book.writestr("first.jpg", ICON)
            book.writestr("second.jpg", random.Random(5).randbytes(2 * server.MIB))
            info = book.getinfo("second.jpg")
        self.assertGreater(info.compress_size, 2 * server.MIB)
        self.book = data.getvalue()
        current = replace(NEXT, length=len(self.book), entry=0)
        adjacent = replace(current, entry=1, size=info.file_size, crc=info.CRC)
        result = self.service.deliver(current, adjacent)
        self.assertEqual(result.ahead, "skipped")
        self.drain()
        self.assertEqual([s.page for s in self.sources], [current])

    def test_private_cache_and_byte_totals_do_not_cross_volume_or_width(self):
        self.service.deliver(PAGE, NEXT)
        self.drain()
        expected = sum(s.received for s in self.sources)
        for changes in [dict(scope="b" * 64), dict(path="other.cbz"),
                        dict(revision="f" * 32), dict(width=1024)]:
            with self.subTest(changes=changes):
                other = self.service.deliver(replace(NEXT, **changes))
                self.assertEqual(other.state, "miss")
                self.assertEqual(other.volume_bytes, other.received)
        result = self.service.deliver(NEXT)
        self.assertEqual((result.state, result.volume_bytes), ("ahead", expected + 1))
        self.assertEqual(self.sources[-1].spans, [(0, 1)])
        self.assertEqual(self.service.deliver(PAGE, NEXT).ahead, "skipped")
        self.drain()

    def test_http_hint_validation_and_transfer_diagnostics(self):
        api = server.Server(0, KEY.encode(), self.service)
        self.enterContext(serving(api))

        def get(*hints, status=200, **args):
            with closing(http.client.HTTPConnection(*api.server_address, timeout=3)) as client:
                client.putrequest("GET", target(**args))
                for name, value in HEADERS.items():
                    client.putheader(name, value)
                for hint in hints:
                    client.putheader(HEADER, hint)
                client.endheaders()
                with client.getresponse() as response:
                    self.assertEqual(response.status, status)
                    self.assertEqual(response.getheader("Cache-Control"), "private, no-store")
                    return response.headers, response.read()

        get(HINT, HINT, status=400)
        get("2,1,0", status=400)
        self.assertFalse(self.sources)
        headers, _ = get(HINT)
        self.assertEqual(headers["X-Manjian-Page-Ahead"], "queued")
        self.assertEqual(headers["X-Manjian-Source-Reused"], "0")
        self.drain()
        self.assertEqual([s.page for s in self.sources], [PAGE, NEXT])
        headers, data = get(entry=NEXT.entry, size=NEXT.size, crc=NEXT.crc)
        self.assertEqual(data, ICON)
        self.assertEqual(headers["X-Manjian-Page-Cache"], "ahead")
        self.assertEqual(headers["X-Manjian-Page-Ahead"], "none")
        self.assertEqual(headers["X-Manjian-Source-Reused"], "1")
        self.assertEqual(headers["X-Manjian-Source-Bytes"], "1")
        self.assertEqual(int(headers["X-Manjian-Volume-Bytes"]), sum(s.received for s in self.sources))
