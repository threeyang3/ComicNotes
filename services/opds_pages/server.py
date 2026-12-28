"""Private catalog thumbnails and CBZ raster service. Only the authenticated OPDS gateway calls it."""

import hmac
import http.client
import http.server
import io
import os
import re
import ssl
import struct
import sys
import threading
import time
import urllib.parse
import zlib
from array import array
from collections import OrderedDict
from concurrent.futures import Future, ThreadPoolExecutor
from contextlib import ExitStack, closing
from dataclasses import dataclass, replace
from pathlib import Path

from PIL import Image, ImageOps

# -I excludes even the script directory. Only load the companion module
# from the administrator-owned deployment next to this script.
if __package__:
    from . import pdf_thumbnail, showcase
else:
    if __name__ == "__main__" and sys.flags.isolated:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
    import pdf_thumbnail
    import showcase

MIB = 1024 * 1024
MAX_IMAGE = 32 * MIB
MAX_OUTPUT = 16 * MIB
MAX_DIRECTORY = 8 * MIB
MAX_PIXELS = 16_000_000
MAX_JPEG_SCAN = 32_000_000
MAX_PNG_SCAN = 24_000_000
LARGE_PNG_SLOT = threading.BoundedSemaphore(1)
DEADLINE = 18
MAX_COVER_FEEDS = 5  # Includes the requested series.
MAX_COVER_DEPTH = 2
ENDPOINT = "/manjian-opds/page"
SHOWCASE = "/manjian-opds/showcase/"
PRIVATE_QUERY = re.compile(
    r"access.?token|refresh.?token|authorization|cookie|password|secret|credential", re.I)
Image.MAX_IMAGE_PIXELS = MAX_PIXELS


class Failure(Exception):
    def __init__(self, status):
        super().__init__(status)
        self.status = status


def ensure(ok, status=400):
    if not ok:
        raise Failure(status)


def error_status(error):
    if isinstance(error, Failure):
        return error.status
    return 504 if isinstance(error, TimeoutError) else 502


@dataclass(frozen=True)
class Page:
    scope: str
    path: str
    revision: str
    length: int
    entry: int
    size: int
    crc: int
    width: int

    @property
    def volume(self):
        return self.scope, self.path, self.revision, self.length


def envelope(target, headers, key):
    def required(name, error=400):
        values = headers.get_all(name, [])
        ensure(len(values) == 1, error)
        return values[0]

    # Headers from http.client are decoded using latin-1.
    supplied = required("X-Manjian-Opds-Origin", 401).encode("latin-1")
    ensure(key and hmac.compare_digest(supplied, key), 401)
    scope = required("X-Manjian-Scope", 401)
    ensure(re.fullmatch(r"[0-9a-f]{64}", scope), 401)
    route, _, query = target.partition("?")
    ensure(route == ENDPOINT or route in {SHOWCASE + name for name in ("catalog", "browse", "cover")}, 404)
    ensure(len(query) <= 32768 and query.isascii() and "#" not in query)
    ensure(not re.search(r"%(?![0-9a-fA-F]{2})", query))
    try:
        args = urllib.parse.parse_qs(query, keep_blank_values=True, strict_parsing=True,
                                     max_num_fields=6, errors="strict")
    except ValueError:
        raise Failure(400) from None
    ensure(all(len(values) == 1 for values in args.values()))
    return scope, route, args


def parse(target, headers, key):
    scope, route, args = envelope(target, headers, key)
    ensure(route == ENDPOINT, 404)
    values = headers.get_all("If-Match", [])
    ensure(len(values) == 1 and valid_tag(values[0]))
    rev = values[0]
    ensure(args.keys() == {"path", "length", "entry", "size", "crc", "width"})
    path = args["path"][0]
    ensure(showcase.relative(path) and path.lower().endswith((".cbz", ".epub")))

    def number(name, low, high):
        raw = args[name][0]
        ensure(re.fullmatch(r"0|[1-9][0-9]{0,9}", raw) and low <= int(raw) <= high)
        return int(raw)

    width = number("width", 800, 1024)
    ensure(width in (800, 1024))
    return Page(scope, path, rev, number("length", 1, 2**32), number("entry", 0, 65534),
                number("size", 1, MAX_IMAGE), number("crc", 0, 2**32 - 1), width)


def valid_tag(value):
    return value and len(value) <= 1024 and re.fullmatch(r'[a-fA-F0-9]{32}|"[!#-~]*"', value)


def parse_hint(page, headers):
    values = headers.get_all("X-Manjian-Next-Entry", [])
    if not values:
        return None
    ensure(len(values) == 1 and len(values[0]) <= 24)
    fields = values[0].split(",")
    ensure(len(fields) == 3 and all(re.fullmatch(r"0|[1-9][0-9]{0,9}", v) for v in fields))
    entry, size, crc = map(int, fields)
    ensure(entry < 65535 and entry != page.entry and 0 < size <= 2 * MIB and crc < 2**32)
    return replace(page, entry=entry, size=size, crc=crc)


def trusted_target(link):
    ensure(0 < len(link) <= 8192 and re.fullmatch(r"[!-~]+", link) and "#" not in link, 502)
    try:
        url = urllib.parse.urlsplit(link)
    except ValueError:
        raise Failure(502) from None
    ensure(url.scheme == "https" and url.path.startswith("/")
           and re.fullmatch(r"[a-z0-9-]{1,32}\.baidupcs\.com(?::443)?", url.netloc), 502)
    # Inspect decoded names without rewriting the signed query string.
    for name, _ in urllib.parse.parse_qsl(url.query, keep_blank_values=True):
        ensure(not PRIVATE_QUERY.search(name), 502)
    return url.hostname, url.path + ("?" + url.query if url.query else "")


def source_error(status):
    # The reader falls back to the original on 502. Never turn a denial,
    # missing book, version conflict or rate limit into that fallback.
    if status in (401, 403):
        return 403  # Storage refusal, not an expired Manjian session.
    if status in (404, 410):
        return 404
    if status in (412, 416):
        return 412
    return 429 if status == 429 else 502


def resolve(path, refresh, timeout):
    # The fixed loopback resolver maps a relative book path into the library.
    # It alone handles OpenList credentials. Never follow an arbitrary hop.
    query = urllib.parse.urlencode({"path": path}, quote_via=urllib.parse.quote)
    if refresh:
        query += "&refresh=1"
    with closing(http.client.HTTPConnection("127.0.0.1", 15947, timeout=timeout)) as conn:
        conn.request("GET", "/manjian-opds/file?" + query)
        with conn.getresponse() as response:
            ensure(response.status == 302, source_error(response.status))
            return trusted_target(response.getheader("Location", ""))


def _remaining(deadline):
    seconds = deadline - time.monotonic()
    ensure(seconds > 0, 504)
    return seconds


def feed(folder, timeout):
    deadline = time.monotonic() + timeout
    target = "/manjian-opds/" + ("catalog" if folder is None else "browse?" + urllib.parse.urlencode({"path": folder}))
    with closing(http.client.HTTPConnection("127.0.0.1", 15947, timeout=timeout)) as conn:
        conn.request("GET", target, headers={"Accept": "application/atom+xml", "Accept-Encoding": "identity"})
        transport = conn.sock
        transport.settimeout(_remaining(deadline))
        with conn.getresponse() as response:
            ensure(response.status == 200, source_error(response.status))
            ensure(response.getheader("Content-Encoding", "identity").lower() == "identity", 502)
            body = bytearray()
            while not response.isclosed():
                transport.settimeout(_remaining(deadline))
                chunk = response.read1(min(65536, showcase.MAX_FEED + 1 - len(body)))
                if not chunk:
                    break
                body.extend(chunk)
                ensure(len(body) <= showcase.MAX_FEED, 413)
            ensure(response.length in (None, 0), 502)
            raw = bytes(body)
    root = showcase.xml(raw)
    ensure(root.tag == showcase.A + "feed", 502)
    return root, raw


def _series_cover(folder, published, deadline):
    # A bounded breadth-first walk of advertised local paths. All feed
    # requests and the single chosen volume share the caller's deadline.
    pending = [(folder, 0)]
    for index in range(MAX_COVER_FEEDS):
        if index == len(pending):
            break
        path, depth = pending[index]
        try:
            root, _ = feed(path, _remaining(deadline))
        except Failure as error:
            if depth and error.status == 404:  # A removed child can be stale.
                continue
            raise
        volume = showcase.series_volume(root, path, published)
        if volume is not None:
            return volume
        room = MAX_COVER_FEEDS - len(pending)
        if room and depth < MAX_COVER_DEPTH:
            pending.extend((child, depth + 1) for child in showcase.series_children(root, path)[:room])
    raise Failure(404)


class _ConnectionPool:
    """Short exclusive leases of validated CDN connections, never signed URLs."""

    def __init__(self, limit=8, per_key=2, idle=10):
        self.limit, self.per_key, self.idle = limit, per_key, idle
        self.lock = threading.Lock()
        self.free = OrderedDict()
        self.timer = None

    def _prune(self):
        now = time.monotonic()
        while self.free and next(iter(self.free.values()))[1] <= now:
            self.free.popitem(last=False)[0].close()

    def _schedule(self):
        if self.free and self.timer is None:
            expires = next(iter(self.free.values()))[1]
            self.timer = threading.Timer(max(0, expires - time.monotonic()), self._expire)
            self.timer.daemon = True
            self.timer.start()

    def _expire(self):
        with self.lock:
            if self.timer is threading.current_thread():
                self.timer = None
                self._prune()
                self._schedule()

    def take(self, key):
        with self.lock:
            self._prune()
            for conn in reversed(self.free):
                if self.free[conn][0] == key:
                    del self.free[conn]
                    return conn
            return None

    def put(self, key, conn):
        with self.lock:
            self._prune()
            same = [c for c, (owner, _) in self.free.items() if owner == key]
            if len(same) >= self.per_key:
                del self.free[same[0]]
                same[0].close()
            elif len(self.free) >= self.limit:
                self.free.popitem(last=False)[0].close()
            self.free[conn] = key, time.monotonic() + self.idle
            self._schedule()

    def close(self):
        with self.lock:
            if self.timer is not None:
                self.timer.cancel()
                self.timer = None
            while self.free:
                self.free.popitem()[0].close()


class Source:
    _pool = _ConnectionPool()

    @classmethod
    def close_pool(cls):
        cls._pool.close()

    def __init__(self, page):
        self.page = page
        self.received = 0
        self.deadline = time.monotonic() + DEADLINE
        self.connection = None
        self.refreshed = False
        self.reused = False
        self._borrowed = False
        self._healthy = False

    def remaining(self):
        return _remaining(self.deadline)

    def close(self):
        conn, self.connection = self.connection, None
        if conn is not None:
            if self._healthy and conn.sock is not None:
                self._pool.put(self._key, conn)
            else:
                conn.close()

    def _request(self, headers):
        if self.connection is None:
            # Resolve each caller's current target before looking in the pool.
            host, self.target = resolve(self.page.path, self.refreshed, self.remaining())
            self._key = self.page.volume, host
            self.connection = self._pool.take(self._key) if not self.refreshed else None
            self._borrowed = self.connection is not None
        while True:
            if self.connection is None:
                self.connection = http.client.HTTPSConnection(self._key[1], timeout=self.remaining())
            conn = self.connection
            try:
                conn.timeout = self.remaining()
                if conn.sock:
                    conn.sock.settimeout(conn.timeout)
                conn.request("GET", self.target, headers=headers)
                # getresponse detaches conn.sock on Connection: close.
                # The response reader still owns the underlying socket.
                transport = conn.sock
                transport.settimeout(self.remaining())
                return conn.getresponse(), transport
            except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError,
                    ssl.SSLEOFError, ssl.SSLZeroReturnError):
                # A peer can silently retire a keep-alive socket. Replay only
                # the first unanswered GET, without another lookup or probe.
                # Status, header validation and body reads are outside retry.
                if not self._borrowed:
                    raise
                self._borrowed = False
                self.close()

    def read(self, offset, count):
        self._healthy = False
        try:
            return self._read(offset, count)
        except BaseException:
            self.close()
            raise

    def _read(self, offset, count):
        last = offset + count - 1
        # Only a newly requested thumbnail can have an unknown revision.
        # Its first and only unconditional read probes a single byte.
        probe = self.page.length == 0 and not self.page.revision
        ensure((offset == 0 and count == 1) if probe else
               (count > 0 and 0 <= offset <= last < self.page.length), 422)
        ensure(self.received + count <= MAX_IMAGE + MAX_DIRECTORY + MIB, 413)
        while True:
            response, transport = self._request({
                "User-Agent": "pan.baidu.com",
                "Range": f"bytes={offset}-{last}",
                **({} if probe else {"If-Match": self.page.revision}),
                "Accept-Encoding": "identity",
            })
            with response:
                if response.status in (401, 403, 404, 410) and not self.refreshed:
                    self.close()
                    self.refreshed = True
                    continue
                ensure(response.status == 206, source_error(response.status))
                if probe:
                    tag = response.getheader("ETag")
                    match = re.fullmatch(r"bytes 0-0/([1-9][0-9]{0,9})",
                                         response.getheader("Content-Range", "").lower())
                    ensure(valid_tag(tag) and match and int(match[1]) <= 2**32, 412)
                    self.page = replace(self.page, revision=tag, length=int(match[1]))
                    self._key = self.page.volume, self._key[1]
                ensure(response.getheader("ETag") == self.page.revision, 412)
                expected = f"bytes {offset}-{last}/{self.page.length}"
                ensure(response.getheader("Content-Range", "").lower() == expected, 412)
                ensure(response.getheader("Content-Encoding", "identity").lower() == "identity", 502)
                ensure(response.getheader("Transfer-Encoding", "").lower() in ("", "chunked"), 502)
                length = response.getheader("Content-Length")
                if response.chunked:
                    ensure(length is None, 502)
                else:
                    ensure(length == str(count), 502)
                data = bytearray()
                while not response.isclosed():
                    transport.settimeout(self.remaining())
                    block = response.read1(min(64 * 1024, count + 1 - len(data)))
                    if not block:
                        break
                    self.received += len(block)
                    data.extend(block)
                    ensure(len(data) <= count, 502)
                    self.remaining()
                ensure(len(data) == count and response.isclosed(), 502)
                result = bytes(data)
            self.reused |= self._borrowed
            self._borrowed = False
            self._healthy = not response.will_close
            return result


class Directory:
    """A bounded ZIP index addressed by raw archive order, never filename."""

    def __init__(self, source):
        length = source.page.length
        start = max(0, length - 65557)
        tail = source.read(start, length - start)
        pos = tail.rfind(b"PK\x05\x06")
        while pos >= 0:
            if pos + 22 <= len(tail) and pos + 22 + struct.unpack_from("<H", tail, pos + 20)[0] == len(tail):
                break
            pos = tail.rfind(b"PK\x05\x06", 0, pos)
        ensure(pos >= 0, 422)
        disk, first, on_disk, count, size, offset = struct.unpack_from("<4H2I", tail, pos + 4)
        # Multipart and ZIP64 archives stay on the regular client reader.
        ensure(disk == first == 0 and 0 < on_disk == count < 65535, 415)
        ensure(0 < size <= MAX_DIRECTORY, 413)
        ensure(offset + size == start + pos, 422)
        data = (tail[offset - start:pos] if offset >= start
                else source.read(offset, start - offset) + tail[:pos])
        self.raw = data
        self.positions = array("I")
        self.limits = array("I", [0]) * count
        locations = []
        p = 0
        for i in range(count):
            ensure(p + 46 <= size and data[p:p + 4] == b"PK\x01\x02", 422)
            names, extras, comments, disk = struct.unpack_from("<4H", data, p + 28)
            local = struct.unpack_from("<I", data, p + 42)[0]
            ensure(disk == 0 and local + 30 <= offset, 422)
            locations.append((local, i))
            self.positions.append(p)
            p += 46 + names + extras + comments
        ensure(p == size, 422)
        end = offset
        for local, i in sorted(locations, reverse=True):
            ensure(local + 30 <= end, 422)
            self.limits[i] = end
            end = local
        self.weight = len(data) + 8 * count

    def entry(self, page, *, metadata=False):
        ensure(page.entry < len(self.positions), 412)
        p = self.positions[page.entry]
        limit = self.limits[page.entry]
        flags, method = struct.unpack_from("<HH", self.raw, p + 8)
        crc, packed, size, names = struct.unpack_from("<IIIH", self.raw, p + 16)
        attr, offset = struct.unpack_from("<II", self.raw, p + 38)
        name = self.raw[p + 46:p + 46 + names]
        ensure(0 < size <= MAX_IMAGE and 0 < packed <= MAX_IMAGE, 413)
        ensure((size, crc) == (page.size, page.crc), 412)
        ensure(not flags & ~0x080E and method in (0, 8), 415)
        ensure(not attr & 0x10 and (attr >> 28) in (0, 8), 415)
        if metadata:
            ensure(name == b"META-INF/container.xml" or name.lower().endswith(b".opf"), 415)
            ensure(max(packed, size) <= showcase.MAX_META, 413)
        else:
            ensure(name.lower().endswith((b".jpg", b".jpeg", b".png", b".webp", b".gif")), 415)
        ensure(method != 0 or packed == size, 422)
        return limit, flags, method, crc, packed, size, name, offset

    def cover(self, source):
        def members():
            for index, offset in enumerate(self.positions):
                length = struct.unpack_from("<H", self.raw, offset + 28)[0]
                yield index, self.raw[offset + 46:offset + 46 + length]

        def read(index, metadata=True):
            crc, _, size = struct.unpack_from("<III", self.raw, self.positions[index] + 16)
            source.page = replace(source.page, entry=index, size=size, crc=crc)
            return self.extract(source, metadata=metadata)

        index = showcase.image_entry(members(), source.page.path.lower().endswith(".epub"), read)
        ensure(index is not None, 404)
        return read(index, metadata=False)

    def extract(self, source, *, metadata=False):
        limit, flags, method, crc, packed, size, name, offset = self.entry(source.page, metadata=metadata)
        names = len(name)
        # Coalesce common local extra fields into the payload range, without
        # ever touching the next ZIP entry. Ignore any descriptor bytes.
        initial = 30 + names + packed
        ensure(offset + initial <= limit, 422)
        count = min(initial + 256, limit - offset)
        data = source.read(offset, count)
        ensure(data[:4] == b"PK\x03\x04", 422)
        ensure(struct.unpack_from("<HH", data, 6) == (flags, method), 422)
        local_names, extra = struct.unpack_from("<HH", data, 26)
        ensure(local_names == names and data[30:30 + names] == name, 422)
        ensure(offset + initial + extra <= limit, 422)
        skip = 30 + names + extra
        if count < initial + extra:
            data += source.read(offset + count, initial + extra - count)
        local_crc, local_packed, local_size = struct.unpack_from("<III", data, 14)
        # A ZIP64 local header can use sentinels for an otherwise small file.
        if 0xffffffff in (local_size, local_packed):
            pos = 30 + names
            while pos + 4 <= skip:
                kind, n = struct.unpack_from("<HH", data, pos)
                pos += 4
                ensure(pos + n <= skip, 422)
                if kind == 1:
                    ensure(n >= 16, 422)
                    local_size, local_packed = struct.unpack_from("<QQ", data, pos)
                    break
                pos += n
            else:
                raise Failure(422)
        # Bit 3 permits zero placeholders with a trailing data descriptor.
        for observed, expected in ((local_crc, crc), (local_packed, packed), (local_size, size)):
            ensure(observed == expected or (flags & 8 and observed == 0), 422)
        payload = memoryview(data)[skip:skip + packed]
        if method == 8:
            decoder = zlib.decompressobj(-15)
            try:
                image = decoder.decompress(payload, size + 1)
            except zlib.error:
                raise Failure(422) from None
            ensure(decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail, 422)
        else:
            image = bytes(payload)
        ensure(len(image) == size and zlib.crc32(image) == crc, 422)
        return image


class Output(io.BytesIO):
    def write(self, data):
        ensure(self.tell() + len(data) <= MAX_OUTPUT, 413)
        return super().write(data)


def render(raw, width, *, thumbnail=False):
    try:
        with ExitStack() as stack:
            image = stack.enter_context(Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP", "GIF")))
            ensure(max(image.size) <= 32768, 413)
            ensure(not getattr(image, "is_animated", False), 415)
            # High-resolution scans can exceed the decode budget even for
            # a 480 px cover. Ask libjpeg for scaled DCT output before load.
            # Verify the result: draft can silently decline to downsample.
            if image.format == "JPEG" and image.width * image.height > MAX_PIXELS:
                ensure(image.width * image.height <= MAX_JPEG_SCAN, 413)
                image.draft(None, (width, 800 if thumbnail else width))
            elif image.format == "PNG" and image.width * image.height > MAX_PIXELS:
                # PNG lacks decoder scaling. Bound the single high-resolution
                # raster, halve it and release it before orientation/resizing.
                ensure(image.width * image.height <= MAX_PNG_SCAN and
                       image.mode in ("L", "RGB", "RGBA") and
                       min(image.size) >= 2 * width and
                       (image.width + 1) // 2 * ((image.height + 1) // 2) <= MAX_PIXELS, 413)
                ensure(LARGE_PNG_SLOT.acquire(blocking=False), 429)
                try:
                    original = image
                    image = stack.enter_context(original.reduce(2))
                    original.close()
                finally:
                    LARGE_PNG_SLOT.release()
            ensure(0 < image.width * image.height <= MAX_PIXELS, 413)
            image.load()
            if thumbnail:
                # Always re-encode. Do not publish embedded GPS/EXIF data.
                ImageOps.exif_transpose(image, in_place=True)
                image.thumbnail((width, 800), Image.Resampling.LANCZOS)
                data = Output()
                with Image.new("RGB", image.size, "white") as cover:
                    if image.has_transparency_data:
                        layer = image.convert("RGBA")
                        cover.paste(layer, mask=layer.getchannel("A"))
                    else:
                        cover.paste(image.convert("RGB"))
                    cover.save(data, format="JPEG", quality=88, subsampling=0)
                ensure(data.tell() <= 2 * MIB, 413)
                return "image/jpeg", data.getvalue()
            if (image.format in ("JPEG", "PNG") and image.width <= width
                    and image.getexif().get(274, 1) == 1 and len(raw) <= MAX_OUTPUT):
                return Image.MIME[image.format], raw
            ImageOps.exif_transpose(image, in_place=True)
            w, h = image.size
            out = min(w, width)
            height = max(1, (h * out + w // 2) // w)
            alpha = image.has_transparency_data
            mode = "RGBA" if alpha else "RGB"
            if image.mode != mode:
                image = image.convert(mode)
            if w != out:
                image = image.resize((out, height), Image.Resampling.LANCZOS)
            data = Output()
            if alpha:
                image.save(data, format="PNG")
            else:
                image.save(data, format="JPEG", quality=85, subsampling=0)
            ensure(data.tell() <= MAX_OUTPUT, 413)
            return "image/png" if alpha else "image/jpeg", data.getvalue()
    except Image.DecompressionBombError:
        raise Failure(413) from None
    except (OSError, ValueError, SyntaxError, struct.error):
        raise Failure(422) from None


class Cache:
    """RAM only. A hit never extends its lifetime."""

    def __init__(self, budget, ttl):
        self.items = OrderedDict()
        self.lock = threading.Lock()
        self.budget, self.ttl, self.used = budget, ttl, 0

    def get(self, key):
        with self.lock:
            item = self.items.get(key)
            if item is None:
                return None
            value, weight, expires = item
            if expires <= time.monotonic():
                self.used -= weight
                del self.items[key]
                return None
            self.items.move_to_end(key)
            return value

    def put(self, key, item, weight):
        # Reserve space for the request, path, revision, and Python objects.
        weight += 12 * 1024
        if weight > self.budget:
            return
        with self.lock:
            if key in self.items:
                self.used -= self.items.pop(key)[1]
            while self.used + weight > self.budget:
                self.used -= self.items.popitem(last=False)[1][1]
            self.items[key] = item, weight, time.monotonic() + self.ttl
            self.used += weight


@dataclass(frozen=True)
class Delivery:
    image: tuple
    state: str
    received: int
    reused: bool
    ahead: str
    volume_bytes: int


@dataclass
class CachedImage:
    image: tuple
    generated_ahead: bool


class Generation:
    def __init__(self, *, ahead=False):
        self.future = Future()
        self.ahead = ahead
        self.extracted = False


class Service:
    def __init__(self, source=Source, published=None):
        self.source = source
        self.published = published or {}
        self.pages = Cache(96 * MIB, 300)
        self.thumbnails = Cache(8 * MIB, 300)
        self.cover_slot = threading.BoundedSemaphore(1)
        self.indexes = Cache(16 * MIB, 300)
        self.slots = threading.BoundedSemaphore(2)
        self.lock = threading.Lock()
        self.jobs = {}
        self.executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="opds-next")
        self.closed = False
        # Per-scope transfer counters include finished background jobs. Keep
        # only a bounded set of anonymous totals for short in-session testing.
        self.totals = Cache(1024 * 1024, 300)

    def close(self):
        with self.lock:
            self.closed = True
        self.executor.shutdown(wait=True)

    def showcase(self, scope, route, args):
        if route != SHOWCASE + "cover":
            catalog = route == SHOWCASE + "catalog"
            ensure(not args if catalog else args.keys() == {"path"})
            folder = None if catalog else args["path"][0]
            ensure(catalog or showcase.relative(folder))
            root, raw = feed(folder, DEADLINE)
            return "application/atom+xml; charset=utf-8", showcase.enrich(root, raw, self.published)

        ensure(args.keys() in ({"path"}, {"series"}))
        path = next(iter(args.values()))[0]
        ensure(showcase.relative(path))
        deadline = time.monotonic() + DEADLINE
        if "series" in args:
            path = _series_cover(path, self.published, deadline)
        ensure(path.lower().endswith(showcase.BOOKS))
        # Leave one of the two generation slots available to readers. The
        # second visible cover may briefly queue behind the first.
        if not self.cover_slot.acquire(timeout=min(4, _remaining(deadline))):
            _remaining(deadline)
            raise Failure(429)
        try:
            _remaining(deadline)
            request = Page(scope, path, "", 0, 0, 0, 0, 480)
            with closing(self.source(request)) as source:
                source.deadline = deadline
                source.read(0, 1)
                _remaining(deadline)
                key = source.page.volume
                cached = self.thumbnails.get(key)
                if cached is not None:
                    return cached
                ensure(self.slots.acquire(blocking=False), 429)
                try:
                    if path.lower().endswith(".pdf"):
                        try:
                            image = pdf_thumbnail.first_page(source)
                        except ValueError:
                            raise Failure(422) from None
                    else:
                        image = render(Directory(source).cover(source), request.width, thumbnail=True)
                    _remaining(deadline)
                    self.thumbnails.put(key, image, len(image[1]))
                    return image
                finally:
                    self.slots.release()
        finally:
            self.cover_slot.release()

    @staticmethod
    def _key(page):
        return page.volume, page.width

    def _charge(self, page, received):
        with self.lock:
            key = self._key(page)
            self.totals.put(key, (self.totals.get(key) or 0) + received, 8)

    def _start_next(self, current, page):
        if page is None:
            return "none"
        # Validate the identity against the pinned directory before accepting
        # any work. Do not fetch a missing index just for a speculation.
        if (page.volume != current.volume or page.width != current.width or
                page.entry == current.entry or not 0 <= page.entry < 65535 or
                not 0 < page.size <= 2 * MIB):
            return "skipped"
        directory = self.indexes.get(page.volume)
        if directory is None:
            return "skipped"
        try:
            _, _, _, _, packed, _, _, _ = directory.entry(page)
        except Failure:
            return "skipped"
        if packed > 2 * MIB:
            return "skipped"
        with self.lock:
            # Never queue behind other work. Leave at least one generation
            # slot for a foreground request, even on rapid turns or exits.
            if (self.closed or self.jobs or self.pages.get(page) is not None
                    or not self.slots.acquire(blocking=False)):
                return "skipped"
            job = self.jobs[page] = Generation(ahead=True)
            try:
                self.executor.submit(self._run, page, job, directory)
            except RuntimeError:
                self.slots.release()
                del self.jobs[page]
                return "skipped"
        return "queued"

    def _run(self, page, job, directory=None):
        ahead = job.ahead
        acquired = ahead
        source = None
        try:
            with closing(self.source(page)) as source:
                cached = None if ahead else self.pages.get(page)
                if cached is not None:
                    # Even a just-generated cache entry must pass a fresh
                    # revision check before the first reader receives it.
                    source.read(0, 1)
                    state = "ahead" if cached.generated_ahead else "hit"
                    cached.generated_ahead = False
                    result = cached.image
                else:
                    if not ahead:
                        acquired = self.slots.acquire(blocking=False)
                        ensure(acquired, 429)
                        directory = self.indexes.get(page.volume)
                        if directory is None:
                            directory = Directory(source)
                            self.indexes.put(page.volume, directory, directory.weight)
                    raw = directory.extract(source)
                    with self.lock:
                        job.extracted = True
                    result = render(raw, page.width)
                    del raw
                    self.pages.put(page, CachedImage(result, ahead), len(result[1]))
                    state = "miss"
        except Exception as error:
            # Storing the exception itself forms a cycle through this frame
            # and keeps potentially large ZIP/image buffers alive until GC.
            # Waiters only need the same status as the original caller.
            job.future.set_result((None, error_status(error)))
            raise
        finally:
            if acquired:
                self.slots.release()
            if source is not None:
                self._charge(page, source.received)
            with self.lock:
                del self.jobs[page]
        job.future.set_result((result, None))
        return result, state, source.received, getattr(source, "reused", False)

    def deliver(self, page, adjacent=None):
        with self.lock:
            ensure(not self.closed, 503)
            job = self.jobs.get(page)
            owner = job is None
            if owner:
                job = self.jobs[page] = Generation()
            recheck = job.extracted
        if owner:
            result, state, received, reused = self._run(page, job)
        else:
            result, failure = job.future.result(timeout=DEADLINE)
            if failure is not None:
                raise Failure(failure)
            state, received, reused = ("joined" if job.ahead else "hit"), 0, False
            if recheck:
                # An image still being encoded may already be out of date
                # when this request starts. Keep the shared render, but
                # apply the same one-byte version check as a cache hit.
                with closing(self.source(page)) as source:
                    try:
                        source.read(0, 1)
                    finally:
                        self._charge(page, source.received)
                    received, reused = source.received, getattr(source, "reused", False)
            if job.ahead:
                cached = self.pages.get(page)
                if cached is not None and cached.image is result:
                    cached.generated_ahead = False
        status = self._start_next(page, adjacent)
        return Delivery(result, state, received, reused, status, self.totals.get(self._key(page)) or 0)

    def load(self, page):
        delivery = self.deliver(page)
        return delivery.image, delivery.state, delivery.received


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        # No URLs, auth headers, or image metadata in logs.
        pass

    def send_error(self, code, *ignored):
        self.respond(code)

    def respond(self, status, body=b"", headers=None):
        self.close_connection = True
        self.send_response_only(status)
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "private, no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Connection", "close")
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith(SHOWCASE):
            try:
                request = envelope(self.path, self.headers, self.server.key)
                mime, data = self.server.service.showcase(*request)
            except Exception as error:
                return self.respond(error_status(error))
            return self.respond(200, data, {"Content-Type": mime})
        try:
            page = parse(self.path, self.headers, self.server.key)
            delivery = self.server.service.deliver(page, parse_hint(page, self.headers))
            mime, data = delivery.image
        except Exception as error:
            return self.respond(error_status(error))
        self.respond(200, data, {
            "Content-Type": mime,
            "ETag": page.revision,
            "X-Manjian-Page-Cache": delivery.state,
            "X-Manjian-Page-Ahead": delivery.ahead,
            "X-Manjian-Source-Reused": "1" if delivery.reused else "0",
            "X-Manjian-Volume-Bytes": str(delivery.volume_bytes),
            "X-Manjian-Source-Bytes": str(delivery.received),
        })


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = False

    def __init__(self, port, key, service=None):
        self.key = key
        self.service = service or Service()
        self.clients = threading.BoundedSemaphore(12)
        super().__init__(("127.0.0.1", port), Handler)

    def server_close(self):
        super().server_close()
        self.service.close()
        Source.close_pool()

    def process_request(self, request, address):
        request.settimeout(DEADLINE)
        if not self.clients.acquire(blocking=False):
            try:
                request.sendall(b"HTTP/1.0 429 Too Many Requests\r\nCache-Control: private, no-store\r\nContent-Length: 0\r\n\r\n")
            finally:
                self.shutdown_request(request)
            return
        try:
            super().process_request(request, address)
        except Exception:
            self.clients.release()
            raise

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.clients.release()

    def handle_error(self, request, address):
        # An aborted client must not expose signed URLs or traceback locals.
        pass


def main():
    secret = os.environ.get("MANJIAN_OPDS_ORIGIN_KEY_FILE")
    key = (Path(secret).read_bytes().strip() if secret
           else os.environ.get("MANJIAN_OPDS_ORIGIN_KEY", "").encode("ascii"))
    if not re.fullmatch(rb"[!-~]{16,1024}", key):
        raise SystemExit("Configure a private OPDS page origin key")
    try:
        published = showcase.metadata(os.environ.get("MANJIAN_OPDS_METADATA"))
    except (ValueError, OSError, RecursionError):
        raise SystemExit("Check the private catalog metadata file") from None
    with Server(int(os.environ.get("MANJIAN_OPDS_PAGE_PORT", "15948")), key,
                Service(published=published)) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
