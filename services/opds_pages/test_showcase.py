"""Synthetic Atom feeds and comics only, all sockets loopback-only."""

import http.client
import http.server
import io
import json
import tempfile
import urllib.parse
import zipfile
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

from PIL import Image

import server
import showcase
import test_server as fixture

BASE = server.SHOWCASE
HEADERS = {"X-Manjian-Opds-Origin": fixture.KEY, "X-Manjian-Scope": fixture.SCOPE}
SERIES = "测试 + 1&2"
FIRST = SERIES + "/第 2 卷.epub"
SECOND = SERIES + "/第 10 卷.cbz"
A = showcase.A


def query(**args):
    return urllib.parse.urlencode(args)


def navigation(path):
    return '<link rel="subsection" type="application/atom+xml" href="/v1/opds/browse?' + query(path=path) + '"/>'


def file(path):
    return '<link rel="' + showcase.ACQUIRE + '" href="/v1/opds/file?' + query(path=path) + '"/>'


def atom(*entries):
    body = "".join(f"<entry><id>urn:{i}</id><title>册 {i}</title>{entry}</entry>" for i, entry in enumerate(entries))
    return f'<feed xmlns="{showcase.ATOM}"><title>测试目录</title>{body}</feed>'.encode()


def archive(*, epub=False, legacy=False, unsafe=False):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_DEFLATED) as book:
        book.writestr("large.bin", bytes(190000), compress_type=zipfile.ZIP_STORED)
        book.writestr("__MACOSX/cover.jpg", fixture.ICON)
        book.writestr("000.jpg", fixture.ICON)
        if epub:
            book.writestr("META-INF/container.xml",
                          '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                          '<rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>')
            lead = '<metadata><meta name="cover" content="first"/></metadata>' if legacy else ""
            props = '' if legacy else ' properties="cover-image"'
            link = 'https://bad.invalid/a.jpg' if unsafe else '../img/C%20one.jpg'
            book.writestr("OPS/book.opf", f'<package xmlns="http://www.idpf.org/2007/opf">{lead}'
                          f'<manifest><item id="first" href="{link}"{props}/></manifest></package>')
            book.writestr("img/C one.jpg", fixture.SCAN)
        else:
            book.writestr("images/Cover.JpG", fixture.SCAN)
    return stream.getvalue()


class Atom(fixture.Check):
    def test_curated_metadata_remains_text_and_existing_information_wins(self):
        with tempfile.TemporaryDirectory() as directory:
            filename = Path(directory) / "published.json"
            contents = {"series": {SERIES: {"authors": ["A & B", "C"], "summary": "前言 <原稿>", "cover": SECOND}},
                        "volumes": {FIRST: {"summary": "书目新摘要", "authors": ["新作者"]}}}
            filename.write_text(json.dumps(contents))
            selected = showcase.metadata(filename)
        original_art = '<link rel="http://opds-spec.org/image" href="/old.jpg"/>'
        raw = atom(navigation(SERIES), file(FIRST) + '<author><name>原作者</name></author>'
                   '<summary>原简介</summary>' + original_art,
                   file(SECOND), file("不同系列/第1卷.cbz"))
        root = showcase.xml(raw)
        updated = showcase.xml(showcase.enrich(root, raw, selected))
        first, second, third, _ = updated.findall(A + "entry")
        self.assertEqual([a.findtext(A + "name") for a in first.findall(A + "author")], ["A & B", "C"])
        self.assertEqual(first.findtext(A + "summary"), "前言 <原稿>")
        self.assertEqual(first.findtext(A + "id"), "urn:0")
        self.assertEqual(first.findall(A + "link")[-1].get("href"), "/v1/opds/cover?" + query(series=SERIES))
        self.assertEqual(second.findtext(A + "summary"), "原简介")
        self.assertEqual(second.findtext(A + "author/" + A + "name"), "原作者")
        self.assertEqual(len(second.findall(A + "link")), 2)
        self.assertEqual(third.findall(A + "link")[-1].get("href"), "/v1/opds/cover?" + query(path=SECOND))
        self.assertEqual(showcase.series_volume(updated, SERIES, selected), SECOND)
        self.assertEqual(showcase.series_volume(updated, SERIES, {}), FIRST)
        self.assertIsNone(showcase.series_volume(updated, "不在目录", selected))

    def test_no_implicit_metadata_or_unrelated_private_fields(self):
        self.assertEqual(showcase.metadata(None), {})
        with tempfile.TemporaryDirectory() as directory:
            filename = Path(directory) / "published.json"
            for info in [{"password": "x"}, {"authors": "author"}, {"summary": "x" * 4001},
                         {"cover": "outside/1.cbz"}, {"cover": "../1.cbz"}]:
                filename.write_text(json.dumps({"series": {SERIES: info}}))
                with self.subTest(info=list(info)), self.assertRaises(ValueError):
                    showcase.metadata(filename)
        with self.assertRaises(ValueError):
            showcase.xml(b'<!DOCTYPE doc [<!ENTITY name "book">]><feed/>')

    def test_external_unknown_and_signed_links_are_not_treated_as_relative_paths(self):
        raw = atom(file("a.rar"), navigation("a/../b"), file("a.cbz").replace('href="/', 'href="https://other/'),
                   file("x.epub").replace('x.epub', 'x.epub&amp;token=private'))
        root = showcase.xml(raw)
        self.assertIsNone(showcase.series_volume(root, "a", {}))
        self.assertNotIn(b"/v1/opds/cover", showcase.enrich(root, raw, {}))

    def test_series_cover_only_considers_immediate_advertised_children(self):
        bad = ["outside", SERIES + "-sibling", SERIES + "/a/b", SERIES + "/../outside",
               SERIES + "/%2e%2e%2foutside", SERIES + "/a%255cb", SERIES + "/a\\b", SERIES]
        root = showcase.xml(atom(
            *(navigation(path) for path in bad),
            navigation(SERIES + "/external").replace('href="/', 'href="https://other/'),
            navigation(SERIES + "/signed").replace('signed"', 'signed&amp;key=private"'),
            file(SERIES + "/sample.cbz").replace(showcase.ACQUIRE, showcase.ACQUIRE + "/sample"),
            file(SERIES + "/skip/book.cbz"), file(SERIES + "/..%2Fbook.cbz"),
            navigation(SERIES + "/10"), navigation(SERIES + "/2"), navigation(SERIES + "/2")))
        self.assertIsNone(showcase.series_volume(root, SERIES, {}))
        self.assertEqual(showcase.series_children(root, SERIES), [SERIES + "/2", SERIES + "/10"])

    def test_cover_search_caps_breadth_and_depth_across_all_requests(self):
        def search(children):
            seen = []

            def local(folder, timeout):
                seen.append(folder)
                return showcase.xml(atom(*(navigation(folder + "/" + str(i)) for i in children))), None

            with patch.object(server, "feed", side_effect=local), self.assertRaises(server.Failure) as caught:
                server._series_cover(SERIES, {}, server.time.monotonic() + 5)
            self.assertEqual(caught.exception.status, 404)
            return seen

        self.assertEqual(search(range(40)), [SERIES] + [SERIES + "/" + str(i)
                                                       for i in range(server.MAX_COVER_FEEDS - 1)])
        self.assertEqual(search([0]), [SERIES + "/0" * i for i in range(server.MAX_COVER_DEPTH + 1)])

    def test_one_deadline_includes_series_selection_before_any_file_is_opened(self):
        clock, timeouts = [0], []

        def slow(folder, timeout):
            timeouts.append(timeout)
            clock[0] += server.DEADLINE / 2
            item = navigation(folder + "/child") if folder == SERIES else file(folder + "/1.cbz")
            return showcase.xml(atom(item)), None

        with closing(server.Service()) as service, patch.object(server, "feed", side_effect=slow), \
                patch.object(server, "time") as timer, patch.object(server, "resolve") as resolve:
            timer.monotonic.side_effect = lambda: clock[0]
            with self.assertRaises(server.Failure) as caught:
                service.showcase(fixture.SCOPE, BASE + "cover", {"series": [SERIES]})
            self.assertEqual(caught.exception.status, 504)
            self.assertEqual(timeouts, [server.DEADLINE, server.DEADLINE / 2])
            resolve.assert_not_called()

    def test_cbz_and_epub_selection_never_extracts_to_disk_or_follows_urls(self):
        for options in [{}, {"epub": True}, {"epub": True, "legacy": True}, {"epub": True, "unsafe": True}]:
            with self.subTest(options=options):
                path = FIRST if options.get("epub") else SECOND
                book = archive(**options)
                source = fixture.Memory(server.Page(fixture.SCOPE, path, fixture.TAG, len(book), 0, 0, 0, 480), book)
                raw = server.Directory(source).cover(source)
                self.assertEqual(raw, fixture.ICON if options.get("unsafe") else fixture.SCAN)
                self.assertLess(source.received, len(book))

    def test_thumbnail_reencoded_and_bounded_even_when_the_input_is_already_small(self):
        exif = Image.Exif()
        exif[270] = "Private EXIF"
        for raw in [fixture.picture((120, 160), exif=exif), fixture.picture((240, 2000), "PNG", "RGBA")]:
            mime, data = server.render(raw, 480, thumbnail=True)
            self.assertEqual(mime, "image/jpeg")
            self.assertNotIn(b"Private EXIF", data)
            with Image.open(io.BytesIO(data)) as image:
                self.assertLessEqual(image.width, 480)
                self.assertLessEqual(image.height, 800)


class BrowseNode(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.server.requests.append((self.path, self.headers))
        body = self.server.catalog if self.path == "/manjian-opds/catalog" else self.server.browse
        status, body = self.server.routes.get(self.path, (self.server.status, body))
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Type", "application/atom+xml")
        self.end_headers()
        self.wfile.write(body)


class Integration(fixture.Check):
    def setUp(self):
        super().setUp()
        self.books = http.server.ThreadingHTTPServer(("127.0.0.1", 0), BrowseNode)
        self.books.requests = []
        self.books.routes = {}
        self.books.status = 200
        self.books.catalog = atom(navigation(SERIES))
        self.books.browse = atom(file(SECOND), file(FIRST))
        self.cdn = http.server.ThreadingHTTPServer(("127.0.0.1", 0), fixture.FileNode)
        self.cdn.requests, self.cdn.mode = [], "ok"
        self.api = server.Server(0, fixture.KEY.encode())
        for node in [self.books, self.cdn, self.api]:
            self.enterContext(fixture.serving(node))
        self.resolve = self.enterContext(patch.object(server, "resolve", return_value=("local", "/signed")))
        self.client = http.client.HTTPConnection
        self.enterContext(patch.object(http.client, "HTTPSConnection",
                         side_effect=lambda host, timeout: self.client(*self.cdn.server_address, timeout=timeout)))

        def local(host, port, timeout):
            self.assertEqual((host, port), ("127.0.0.1", 15947))
            return self.client(*self.books.server_address, timeout=timeout)

        self.enterContext(patch.object(http.client, "HTTPConnection", side_effect=local))

    def get(self, route, status=200, headers=HEADERS):
        with closing(self.client(*self.api.server_address, timeout=4)) as conn:
            conn.request("GET", BASE + route, headers=headers)
            with conn.getresponse() as response:
                self.assertEqual(response.status, status)
                self.assertEqual(response.getheader("Cache-Control"), "private, no-store")
                result = response.read()
                self.assertEqual(len(result), int(response.getheader("Content-Length")))
                if status != 200:
                    self.assertEqual(result, b"")
                else:
                    self.assertEqual(response.getheader("Content-Type"),
                                     "image/jpeg" if route.startswith("cover") else
                                     "application/atom+xml; charset=utf-8")
                return result

    def test_lazy_series_and_volume_images_match_and_revalidate_per_account(self):
        query_series = "cover?" + query(series=SERIES)
        query_file = "cover?" + query(path=FIRST)
        self.assertIn(query_series.encode(), self.get("catalog"))
        self.assertIn(query_file.encode(), self.get("browse?" + query(path=SERIES)))
        self.assertFalse(self.cdn.requests)
        self.resolve.assert_not_called()
        self.assertEqual(len(self.books.requests), 2)
        for target, headers in self.books.requests:
            for name in HEADERS.keys() | {"Authorization", "Cookie"}:
                self.assertNotIn(name, headers)
        first = self.get(query_series)
        self.assertEqual(self.resolve.call_args.args[0], FIRST)
        self.assertEqual(self.cdn.requests[0]["Range"], "bytes=0-0")
        self.assertNotIn("If-Match", self.cdn.requests[0])
        self.assertTrue(all(h["If-Match"] == fixture.TAG for h in self.cdn.requests[1:]))
        with Image.open(io.BytesIO(first)) as image:
            self.assertEqual(image.format, "JPEG")
        self.cdn.requests.clear()
        self.assertEqual(self.get(query_file), first)
        self.assertEqual(len(self.cdn.requests), 1)
        self.assertEqual(self.cdn.requests[0]["Range"], "bytes=0-0")
        self.get(query_file, headers=HEADERS | {"X-Manjian-Scope": "b" * 64})
        self.assertGreater(len(self.cdn.requests), 2)
        self.cdn.requests.clear()
        self.cdn.mode = "changed"
        self.get(query_file)
        self.assertGreater(len(self.cdn.requests), 1)
        self.assertEqual(self.cdn.requests[1]["If-Match"], "b" * 32)
        self.cdn.mode = 403
        self.get(query_file, 403)
        self.cdn.mode = 200
        self.get(query_file, 502)

    def test_version_folder_uses_one_nested_book_only_and_never_forwards_credentials(self):
        folder = "镇魂街/透明度分离修版 · CBZ"
        children = [folder + "/" + label for label in ("第1部", "第2部", "第10部")]
        paths = ["/manjian-opds/browse?" + query(path=p) for p in [folder, *children]]
        target = children[-1] + "/第 2 册.cbz"
        self.books.routes = {
            paths[0]: (200, atom(*(navigation(p) for p in reversed(children)))),
            paths[1]: (404, b"gone"),
            paths[2]: (200, atom(file(FIRST), navigation(children[1] + "/deeper"))),
            paths[3]: (200, atom(file(target.replace("2", "10")), file(target))),
        }
        route = "cover?" + query(series=folder)
        self.get(route, 401, {})
        self.assertFalse(self.books.requests)
        data = self.get(route, headers=HEADERS | {"Authorization": "Bearer test", "Cookie": "private"})
        self.assertEqual([p for p, _ in self.books.requests], paths)
        for _, headers in self.books.requests:
            self.assertFalse(any(name in headers for name in HEADERS.keys() | {"Authorization", "Cookie"}))
        self.resolve.assert_called_once()
        self.assertEqual(self.resolve.call_args.args[0], target)
        with Image.open(io.BytesIO(data)) as image:
            self.assertEqual(image.format, "JPEG")

    def test_no_descent_when_direct_volume_exists_or_child_access_fails(self):
        child = SERIES + "/1"
        self.books.browse = atom(navigation(child), file(FIRST))
        route = "cover?" + query(series=SERIES)
        self.get(route)
        self.assertEqual(len(self.books.requests), 1)
        self.assertEqual(self.resolve.call_args.args[0], FIRST)
        self.resolve.reset_mock()
        self.books.browse = atom(navigation(child), navigation(SERIES + "/2"))
        for status, body, expected in [(403, b"", 403), (429, b"", 429), (200, b"<bad/>", 502)]:
            with self.subTest(status=status):
                self.books.requests.clear()
                self.books.routes["/manjian-opds/browse?" + query(path=child)] = status, body
                self.get(route, expected)
                self.assertEqual(len(self.books.requests), 2)
                self.resolve.assert_not_called()

    def test_pdf_thumbnail_uses_versioned_ranges_and_ignores_other_pages(self):
        pdf = io.BytesIO()
        cover = Image.new("RGB", (720, 1080), "red")
        extra = Image.effect_noise((1600, 2400), 128).convert("RGB")
        cover.save(pdf, format="PDF", save_all=True, append_images=[extra])
        self.books.browse = atom(file("series/1.pdf"))
        with patch.object(fixture, "BOOK", pdf.getvalue()):
            self.assertIn(b"/v1/opds/cover?path=series%2F1.pdf", self.get("browse?path=series"))
            data = self.get("cover?series=series")
            with Image.open(io.BytesIO(data)) as image:
                self.assertEqual(image.size, (480, 720))
                self.assertGreater(image.getpixel((30, 30))[0], 240)
            ranges = [list(map(int, h["Range"][6:].split("-"))) for h in self.cdn.requests]
            self.assertLess(sum(end - start + 1 for start, end in ranges), len(pdf.getvalue()))
            self.assertTrue(all(h["If-Match"] == fixture.TAG for h in self.cdn.requests[1:]))
        self.get("cover?path=bad.pdf", 422)

    def test_no_lookup_before_auth_or_for_invalid_queries(self):
        self.get("catalog", 401, {})
        self.get("browse?path=x", 401, {"X-Manjian-Opds-Origin": fixture.KEY})
        self.get("cover?path=a.cbz", 401, HEADERS | {"X-Manjian-Opds-Origin": "wrong"})
        for target in ["catalog?path=a", "browse", "browse?path=/a", "cover?path=a.exe",
                       "cover?series=../dir", "cover?path=a.cbz&path=b.cbz", "cover?series=a&path=a.epub"]:
            self.get(target, 400)
        self.assertFalse(self.books.requests)
        self.resolve.assert_not_called()

    def test_failed_feed_or_missing_series_never_resolves_an_arbitrary_file(self):
        self.books.status = 403
        self.get("catalog", 403)
        self.books.status = 200
        self.get("cover?series=elsewhere", 404)
        self.books.browse = b'<html/>'
        self.get("browse?path=bad", 502)
        self.resolve.assert_not_called()
