"""Offline page tests. All images are generated here, all sockets loopback-only."""

import gc
import http.client
import http.server
import io
import struct
import threading
import unittest
import urllib.parse
import warnings
import weakref
import zipfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing, contextmanager
from dataclasses import replace
from email.message import Message
from unittest.mock import patch

from PIL import Image

import server

KEY = "local-test-key-for-opds-pages"
SCOPE = "a" * 64
TAG = "FeDcBa98" * 4
PATH = "私有目录/第一卷 + 第2卷.CBZ"
HEADERS = {"X-Manjian-Opds-Origin": KEY, "X-Manjian-Scope": SCOPE, "If-Match": TAG}


def picture(size=(1200, 1751), fmt="JPEG", mode="RGB", color="red", **kwargs):
    buffer = io.BytesIO()
    with Image.new(mode, size, color) as image:
        image.save(buffer, fmt, **kwargs)
    return buffer.getvalue()


SCAN = picture()
ICON = picture((157, 211), color="blue")


def archive(method=zipfile.ZIP_DEFLATED, raw=SCAN, name="scan.jpg"):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w", compression=method) as book:
        book.writestr("padding.dat", b"\x00" * 96_000, zipfile.ZIP_STORED)
        book.writestr("scan.jpg", ICON)
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            entry = zipfile.ZipInfo(name)
            entry.compress_type = method
            entry.extra = struct.pack("<HHI", 1234, 4, 42)
            book.writestr(entry, raw)
    return stream.getvalue()


BOOK = archive()
PAGE = server.Page(SCOPE, PATH, TAG, len(BOOK), 2, len(SCAN), zlib.crc32(SCAN), 800)
ARGS = dict(path=PATH, length=len(BOOK), entry=2, size=len(SCAN), crc=PAGE.crc, width=800)


def target(**changes):
    return server.ENDPOINT + "?" + urllib.parse.urlencode(ARGS | changes)


def parse(path=None, **headers):
    message = Message()
    for name, value in (HEADERS | headers).items():
        message[name] = value
    return server.parse(path or target(), message, KEY.encode())


class Check(unittest.TestCase):
    @contextmanager
    def failure(self, status):
        with self.assertRaises(server.Failure) as raised:
            yield
        self.assertEqual(raised.exception.status, status)


class Contract(Check):
    def test_bare_and_strong_opaque_tags(self):
        self.assertEqual(parse(), PAGE)
        self.assertEqual(parse(target(path="series/1.epub")), replace(PAGE, path="series/1.epub"))
        self.assertEqual(parse(**{"If-Match": '"opaque"'}).revision, '"opaque"')

    def test_untrusted_headers_and_tags(self):
        for name, value in [("X-Manjian-Scope", "user"), ("X-Manjian-Opds-Origin", "bad")]:
            with self.subTest(name=name), self.failure(401):
                parse(**{name: value})
        for tag in ["*", "e" * 31, 'W/"x"', '"x","y"', '"' + "z" * 1023 + '"']:
            with self.subTest(tag=tag), self.failure(400):
                parse(**{"If-Match": tag})

    def test_duplicate_and_ambiguous_paths(self):
        for path in ["/a.cbz", "a//b.cbz", "a/./c.cbz", "../a.cbz", "a\\b.cbz",
                     "x.pdf", "https://files/x.cbz", "a\x00.cbz", "x" * 2048 + ".cbz"]:
            with self.subTest(path=path), self.failure(400):
                parse(target(path=path))
        for bad in [target() + "&entry=3", target() + "&unknown=0", target().replace("path=", "path=%GG"),
                    target().replace("path=", "path=%FF")]:
            with self.subTest(bad=bad), self.failure(400):
                parse(bad)

    def test_limits(self):
        for fields in [dict(crc=-1), dict(size=0), dict(size=server.MAX_IMAGE + 1),
                       dict(length=2**32 + 1), dict(width=801), dict(entry=65535),
                       dict(width="0800"), dict(entry="1.0"), dict(crc=2**32)]:
            with self.subTest(fields=fields), self.failure(400):
                parse(target(**fields))

    def test_restricted_cdn(self):
        self.assertEqual(server.trusted_target("https://a.baidupcs.com:443/a?x=1"),
                         ("a.baidupcs.com", "/a?x=1"))
        for url in ["http://a.baidupcs.com/a", "https://a.baidupcs.com:444/a",
                    "https://a.baidupcs.com.example.com/a", "https://a.baidupcs.com@host/a",
                    "https://user@a.baidupcs.com/a", "https://a.baidupcs.com/a#b",
                    "https://a.baidupcs.com/a?foo=1&Access%5FToken=example",
                    "https://a.baidupcs.com/a?Cookie", "https://a.baidupcs.com/a?secret=example",
                    "https://127.0.0.1/a", "https://a.baidupcs.com/a\nb"]:
            with self.subTest(url=url), self.failure(502):
                server.trusted_target(url)

    def test_resolver_denials_and_revision_changes_are_not_temporary_failures(self):
        with patch.object(http.client, "HTTPConnection") as connection:
            reply = connection.return_value.getresponse.return_value.__enter__.return_value
            for code, status in [(401, 403), (403, 403), (404, 404), (410, 404), (412, 412),
                                 (416, 412), (429, 429), (500, 502)]:
                reply.status = code
                with self.subTest(code=code), self.failure(status):
                    server.resolve(PATH, False, 1)


class Memory:
    def __init__(self, page, data=BOOK):
        self.page = page
        self.data = data
        self.received = 0

    def read(self, offset, count):
        if count <= 0 or not 0 <= offset < offset + count <= len(self.data):
            raise AssertionError("Unbounded archive read")
        self.received += count
        return self.data[offset:offset + count]

    def close(self):
        pass


def extract(data=BOOK, **kwargs):
    source = Memory(replace(PAGE, length=len(data), **kwargs), data)
    return server.Directory(source).extract(source)


class Extraction(Check):
    def test_local_extra_costs_at_most_one_tail_read_without_fetching_next_entry(self):
        for length, calls in [(4, 1), (252, 1), (253, 2), (4096, 2)]:
            with self.subTest(extra=length):
                stream = io.BytesIO()
                with zipfile.ZipFile(stream, "w") as book:
                    entry = zipfile.ZipInfo("first.jpg")
                    entry.extra = struct.pack("<HH", 1234, length) + bytes(length)
                    book.writestr(entry, SCAN)
                    book.writestr("second.jpg", ICON)
                    boundary = book.getinfo("second.jpg").header_offset
                data = stream.getvalue()
                source = Memory(replace(PAGE, entry=0, length=len(data)), data)
                directory = server.Directory(source)
                with patch.object(source, "read", wraps=source.read) as read:
                    self.assertEqual(directory.extract(source), SCAN)
                self.assertEqual(read.call_count, calls)
                offset = 0
                for call in read.call_args_list:
                    self.assertEqual(call.args[0], offset)
                    offset += call.args[1]
                self.assertEqual(offset, boundary)

    def test_archive_order_including_nonimages_and_duplicate_names(self):
        for method in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
            book = archive(method)
            self.assertEqual(extract(book), SCAN)
            self.assertEqual(extract(book, entry=1, size=len(ICON), crc=zlib.crc32(ICON)), ICON)

    def test_changed_client_page_identity(self):
        for changes in [dict(entry=1), dict(size=PAGE.size + 1), dict(crc=PAGE.crc + 1), dict(entry=4)]:
            with self.subTest(changes=changes), self.failure(412):
                extract(**changes)

    def test_unseekable_archive_with_descriptor_and_reserved_zip64_header(self):
        class Unseekable(io.BytesIO):
            def seek(self, *args):
                raise io.UnsupportedOperation()

        for stream_type in (io.BytesIO, Unseekable):
            for reserved in (False, True):
                stream = stream_type()
                with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_DEFLATED) as book:
                    with book.open("image.jpg", "w", force_zip64=reserved) as image:
                        image.write(SCAN)
                self.assertEqual(extract(stream.getvalue(), entry=0), SCAN)

    def test_directory_and_payload_caps_reject_before_large_reads(self):
        data = bytearray(BOOK)
        struct.pack_into("<I", data, len(BOOK) - 10, server.MAX_DIRECTORY + 1)
        with self.failure(413):
            extract(data)
        for field in (20, 24):
            data = bytearray(BOOK)
            struct.pack_into("<I", data, data.rfind(b"PK\x01\x02") + field, server.MAX_IMAGE + 1)
            source = Memory(PAGE, data)
            directory = server.Directory(source)
            before = source.received
            with self.failure(413):
                directory.extract(source)
            self.assertEqual(source.received, before)

    def test_overlapping_offsets_and_wrong_local_sizes(self):
        data = bytearray(BOOK)
        last = data.rfind(b"PK\x01\x02")
        struct.pack_into("<I", data, last + 42, 0)
        with self.failure(422):
            extract(data)
        data = bytearray(BOOK)
        struct.pack_into("<I", data, data.rfind(b"PK\x03\x04") + 22, 0xffffffff)
        with self.failure(422):
            extract(data)

    def test_non_page_or_encrypted(self):
        with self.failure(415):
            extract(archive(name="z.txt"))
        for offset, value in [(8, 1), (10, 9), (38, 16)]:
            data = bytearray(BOOK)
            struct.pack_into("<H", data, data.rfind(b"PK\x01\x02") + offset, value)
            with self.failure(415):
                extract(data)

    def test_rejects_bad_crc_header_or_boundary(self):
        for position in (BOOK.rfind(b"PK\x03\x04"), BOOK.rfind(b"PK\x03\x04") + 30,
                         BOOK.find(b"PK\x01\x02") - 1, len(BOOK) - 6):
            data = bytearray(BOOK)
            data[position] ^= 0xff
            with self.subTest(position=position), self.failure(422):
                extract(data)

    def test_lies_about_deflated_size(self):
        data = bytearray(BOOK)
        struct.pack_into("<I", data, data.rfind(b"PK\x01\x02") + 24, 32)
        struct.pack_into("<I", data, data.rfind(b"PK\x03\x04") + 22, 32)
        with self.failure(422):
            extract(data, size=32)

    def test_unchanged_small_images_and_exact_target_geometry(self):
        self.assertEqual(server.render(ICON, 800), ("image/jpeg", ICON))
        for width in (800, 1024):
            mime, raster = server.render(SCAN, width)
            self.assertEqual(mime, "image/jpeg")
            with Image.open(io.BytesIO(raster)) as image:
                self.assertEqual(image.size, (width, (1751 * width + 600) // 1200))
                image.load()

    def test_exif_orientation_and_alpha(self):
        tags = Image.Exif()
        tags[274] = 6
        _, raster = server.render(picture((400, 1000), exif=tags), 800)
        with Image.open(io.BytesIO(raster)) as image:
            self.assertEqual(image.size, (800, 320))
            self.assertNotIn(274, image.getexif())
        mime, data = server.render(picture((900, 450), "PNG", "RGBA", (1, 2, 3, 99)), 800)
        self.assertEqual(mime, "image/png")
        with Image.open(io.BytesIO(data)) as image:
            self.assertEqual(image.getpixel((40, 40))[3], 99)

    def test_large_jpeg_scans_are_reduced_before_decode(self):
        with patch.object(server, "MAX_PIXELS", 1_000_000):
            data = picture((2400, 1728))
            with patch.object(server, "MAX_JPEG_SCAN", 4_000_000), self.failure(413):
                server.render(data, 480, thumbnail=True)
            with self.failure(413):
                server.render(data, 1024)
            with self.failure(413):
                server.render(picture((1600, 700), "PNG"), 480, thumbnail=True)
            with patch.object(server, "MAX_PIXELS", 1_200_000):
                for width, thumb in ((480, True), (800, False)):
                    mime, output = server.render(data, width, thumbnail=thumb)
                    self.assertEqual(mime, "image/jpeg")
                    with Image.open(io.BytesIO(output)) as small:
                        self.assertEqual(small.size, (width, round(width * 0.72)))

    def test_large_png_budget_and_single_decoder(self):
        raw = picture((2400, 1728), "PNG")
        with patch.object(server, "MAX_PIXELS", 1_200_000):
            with patch.object(server, "MAX_PNG_SCAN", 4_000_000), self.failure(413):
                server.render(raw, 480, thumbnail=True)
            with server.LARGE_PNG_SLOT, self.failure(429):
                server.render(raw, 480, thumbnail=True)
            for width, thumb in ((480, True), (800, False)):
                mime, output = server.render(raw, width, thumbnail=thumb)
                self.assertEqual(mime, "image/jpeg")
                with Image.open(io.BytesIO(output)) as small:
                    self.assertEqual(small.size, (width, round(width * 0.72)))

    def test_invalid_or_oversized_image(self):
        with self.failure(422):
            server.render(b"not an image", 800)
        with patch.object(server, "MAX_PIXELS", 1000), self.failure(413):
            server.render(ICON, 800)
        with patch.object(server, "MAX_OUTPUT", 128), self.failure(413):
            server.render(SCAN, 800)


class PrivateCache(Check):
    def test_failed_generation_does_not_hold_buffers_until_cyclic_gc(self):
        held = []

        class FailingSource(Memory):
            def read(self, offset, count):
                held.append(weakref.ref(self))
                raise server.Failure(412)

        service = server.Service(FailingSource)
        self.addCleanup(service.close)
        if gc.isenabled():
            gc.disable()
            self.addCleanup(gc.enable)
        for _ in range(4):
            try:
                service.deliver(PAGE)
            except server.Failure as error:
                self.assertEqual(error.status, 412)
            else:
                self.fail("Rejected page unexpectedly delivered")
        self.assertFalse(service.jobs)
        self.assertEqual(len(held), 4)
        self.assertTrue(all(ref() is None for ref in held))

    def test_account_revision_path_and_width_do_not_alias(self):
        service = server.Service(Memory)
        for page in (PAGE, replace(PAGE, scope="b" * 64), replace(PAGE, revision="a" * 32),
                     replace(PAGE, width=1024), replace(PAGE, path="other.cbz")):
            result, state, received = service.load(page)
            self.assertEqual(state, "miss")
            self.assertGreater(received, 1)
            self.assertEqual(service.load(page), (result, "hit", 1))

    def test_cache_pressure_and_expiry(self):
        cache = server.Cache(2 * 12289, 10)
        with patch.object(server.time, "monotonic", return_value=10):
            for k in "ab":
                cache.put(k, k, 1)
            self.assertEqual(cache.get("a"), "a")
            cache.put("c", "c", 1)
            self.assertIsNone(cache.get("b"))
            cache.put("large", "value", server.MIB)
            self.assertIsNone(cache.get("large"))
        with patch.object(server.time, "monotonic", return_value=20):
            self.assertIsNone(cache.get("a"))
            self.assertIsNone(cache.get("c"))
            self.assertEqual(cache.used, 0)

    def test_distinct_work_saturation_and_recovery(self):
        service = server.Service(Memory)
        with service.slots, service.slots, self.failure(429):
            service.load(PAGE)
        self.assertEqual(service.load(PAGE)[1], "miss")

    def test_simultaneous_callers_share_a_generation(self):
        service = server.Service(Memory)
        entered = threading.Event()
        joined = threading.Event()
        release = threading.Event()
        real_render = server.render

        class ObservableJob(server.Future):
            def result(self, timeout=None):
                joined.set()
                return super().result(timeout)

        def slow(*args):
            entered.set()
            self.assertTrue(release.wait(3))
            return real_render(*args)

        with (patch.object(server, "render", side_effect=slow) as convert,
              patch.object(server, "Future", ObservableJob), ThreadPoolExecutor(2) as jobs):
            first = jobs.submit(service.load, PAGE)
            self.assertTrue(entered.wait(3))
            second = jobs.submit(service.load, PAGE)
            self.assertTrue(joined.wait(3))
            release.set()
            self.assertEqual(first.result()[0], second.result()[0])
            # The second request starts after extraction. It confirms the
            # revision with one byte and reuses the first conversion.
            self.assertEqual(second.result()[1:], ("hit", 1))
            self.assertEqual(convert.call_count, 1)
            self.assertFalse(service.jobs)


class FileNode(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        self.server.requests.append(self.headers)
        first, last = map(int, self.headers["Range"].removeprefix("bytes=").split("-"))
        body = BOOK[first:last + 1]
        mode = self.server.mode
        if mode == "expired":
            self.server.mode = "ok"
        if isinstance(mode, int) or mode == "expired":
            self.send_response(403 if mode == "expired" else mode)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(206)
        rev = TAG if mode != "changed" else "b" * 32
        self.send_header("ETag", rev)
        length = len(BOOK) + (mode == "badRange")
        self.send_header("Content-Range", f"bytes {first}-{last}/{length}")
        if mode == "encoding":
            self.send_header("Content-Encoding", "gzip")
        if mode in ("chunked", "overflow"):
            self.send_header("Transfer-Encoding", "chunked")
        else:
            self.send_header("Content-Length", str(len(body) + (mode == "badLength")))
        self.send_header("Connection", "close")
        self.end_headers()
        if mode in ("chunked", "overflow"):
            if mode == "overflow":
                body += b"!"
            body = f"{len(body):x}\r\n".encode() + body + b"\r\n0\r\n\r\n"
        self.wfile.write(body[:-1] if mode == "short" else body)


@contextmanager
def serving(listener):
    thread = threading.Thread(target=listener.serve_forever, kwargs={"poll_interval": 0.01})
    with listener:
        thread.start()
        try:
            yield
        finally:
            listener.shutdown()
            thread.join()


class Integration(Check):
    def setUp(self):
        super().setUp()
        self.cdn = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FileNode)
        self.cdn.requests, self.cdn.mode = [], "ok"
        self.api = server.Server(0, KEY.encode())
        self.enterContext(serving(self.cdn))
        self.enterContext(serving(self.api))
        self.resolve = self.enterContext(
            patch.object(server, "resolve", return_value=("local", "/signed")))
        self.enterContext(patch.object(http.client, "HTTPSConnection",
                                      side_effect=lambda host, timeout:
                                      http.client.HTTPConnection(*self.cdn.server_address, timeout=timeout)))

    def fetch(self, status=200, headers=HEADERS):
        with closing(http.client.HTTPConnection(*self.api.server_address, timeout=3)) as client:
            client.request("GET", target(), headers=headers)
            with client.getresponse() as response:
                self.assertEqual(response.status, status)
                data = response.read()
                self.assertEqual(response.getheader("Cache-Control"), "private, no-store")
                self.assertEqual(int(response.getheader("Content-Length")), len(data))
                if status == 200:
                    self.assertEqual(response.getheader("Content-Type"), "image/jpeg")
                    self.assertEqual(response.getheader("ETag"), TAG)
                else:
                    self.assertEqual(data, b"")
                return response.headers, data

    def test_miss_hit_conditional_recheck_and_auth(self):
        headers, data = self.fetch()
        self.assertEqual(headers["X-Manjian-Page-Cache"], "miss")
        self.assertTrue(0 < int(headers["X-Manjian-Source-Bytes"]) < len(BOOK))
        self.fetch(401, headers={})
        self.fetch(401, headers=HEADERS | {"X-Manjian-Scope": "bad"})
        self.fetch(400, headers=HEADERS | {"If-Match": "*"})
        headers, cached = self.fetch()
        self.assertEqual(data, cached)
        self.assertEqual(headers["X-Manjian-Page-Cache"], "hit")
        self.assertEqual(headers["X-Manjian-Source-Bytes"], "1")
        self.assertEqual(self.cdn.requests[-1]["Range"], "bytes=0-0")
        self.assertEqual(self.resolve.call_count, 2)
        for request in self.cdn.requests:
            self.assertEqual(request["If-Match"], TAG)
            self.assertEqual(request["User-Agent"], "pan.baidu.com")
            self.assertEqual(request["Accept-Encoding"], "identity")
            for key in ("Authorization", "Cookie", "X-Manjian-Scope", "X-Manjian-Opds-Origin"):
                self.assertNotIn(key, request)
        self.cdn.mode = "changed"
        self.fetch(412)

    def test_expired_link_still_denied_after_one_refresh_cannot_trigger_original_fallback(self):
        self.fetch()
        for mode, status in [(401, 403), (403, 403), (404, 404), (410, 404)]:
            self.cdn.mode = mode
            before = len(self.cdn.requests)
            with self.subTest(mode=mode):
                self.fetch(status)
                self.assertEqual(len(self.cdn.requests), before + 2)
                self.assertTrue(self.resolve.call_args.args[1])

    def test_expiry_refresh_preserves_conditions(self):
        self.cdn.mode = "expired"
        self.fetch()
        self.assertEqual(self.resolve.call_count, 2)
        self.assertEqual(self.resolve.call_args_list[0].args[:2], (PATH, False))
        self.assertEqual(self.resolve.call_args_list[1].args[:2], (PATH, True))
        self.assertEqual(self.cdn.requests[0]["Range"], self.cdn.requests[1]["Range"])
        self.assertEqual(self.cdn.requests[1]["If-Match"], TAG)

    def test_no_whole_file_fallback_and_no_cache_after_failures(self):
        for mode, status in [(200, 502), (302, 502), (412, 412), (416, 412), (429, 429),
                             ("badRange", 412), ("short", 502), ("badLength", 502),
                             ("overflow", 502), ("encoding", 502), ("changed", 412)]:
            self.cdn.mode = mode
            with self.subTest(mode=mode):
                self.fetch(status)
                self.assertFalse(self.api.service.pages.items)
        self.cdn.mode = "chunked"
        self.assertEqual(self.fetch()[0]["X-Manjian-Page-Cache"], "miss")


if __name__ == "__main__":
    unittest.main()
