"""Bounded Atom enrichment and cover selection for the private catalog.

Never enumerate subdirectories or open books when listing a feed. Only an
explicit, authenticated thumbnail request may select one underlying volume.
"""

import json
import posixpath
import re
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlencode, urlsplit
from xml.etree import ElementTree as ET

ATOM = "http://www.w3.org/2005/Atom"
A = "{" + ATOM + "}"
THUMBNAIL = "http://opds-spec.org/image/thumbnail"
IMAGE_LINKS = {THUMBNAIL, "http://opds-spec.org/image", "http://opds-spec.org/cover",
               "http://opds-spec.org/cover/thumbnail"}
ACQUIRE = "http://opds-spec.org/acquisition"
MAX_FEED = 2 * 1024 * 1024
MAX_META = 512 * 1024
IMAGES = (".jpg", ".jpeg", ".png", ".webp", ".gif")
ET.register_namespace("", ATOM)
ET.register_namespace("dc", "http://purl.org/dc/terms/")
BOOKS = (".epub", ".cbz", ".pdf")


def relative(path):
    return (isinstance(path, str) and 0 < len(path) <= 2048
            and not re.search(r"[\\\x00-\x1f\x7f-\x9f\ufffd]", path)
            and all(p not in ("", ".", "..") for p in path.split("/")))


def metadata(filename):
    """Optional, explicitly published metadata. Never read the app database."""
    if not filename:
        return {}
    with Path(filename).open("rb") as source:
        raw = source.read(MAX_FEED + 1)
    if len(raw) > MAX_FEED:
        raise ValueError("Oversize metadata")
    data = json.loads(raw)

    def text(value, limit):
        return (isinstance(value, str) and value.strip() and len(value) <= limit and
                not re.search(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]", value))

    if not isinstance(data, dict) or data.keys() - {"series", "volumes"}:
        raise ValueError("Invalid metadata")
    for kind, entries in data.items():
        if not isinstance(entries, dict):
            raise ValueError("Invalid catalog")
        for path, info in entries.items():
            if (not relative(path) or not isinstance(info, dict)
                    or info.keys() - {"authors", "summary", "cover"}
                    or ("summary" in info and not text(info["summary"], 4000))
                    or ("authors" in info and (not isinstance(info["authors"], list)
                        or len(info["authors"]) > 16 or not all(text(a, 180) for a in info["authors"])))
                    or ("cover" in info and (kind != "series" or not relative(info["cover"])
                        or posixpath.dirname(info["cover"]) != path))):
                raise ValueError("Invalid catalog entry")
    return data


def xml(raw):
    # Only UTF-8 inputs. Reject DTD/entity declarations before parsing.
    text = raw.decode("utf-8-sig")
    if "\0" in text or "<!DOCTYPE" in text or "<!ENTITY" in text or text.count("<") > 30000:
        raise ValueError("Unsafe XML")
    root = ET.fromstring(text)
    todo = [(root, 1)]
    count = 0
    while todo:
        item, depth = todo.pop()
        count += 1
        if depth > 48 or count > 30000:
            raise ValueError("Oversize XML")
        todo.extend((child, depth + 1) for child in item)
    return root


def target_of(entry, *, cover=False):
    for link in entry.findall(A + "link"):
        rel = link.get("rel", "")
        if cover and rel not in ("subsection", ACQUIRE, ACQUIRE + "/open-access"):
            continue
        if rel == "subsection":
            kind, route = "series", "/v1/opds/browse"
        elif rel == ACQUIRE or rel.startswith(ACQUIRE + "/"):
            kind, route = "volumes", "/v1/opds/file"
        else:
            continue
        href = link.get("href", "")
        if not href.startswith(route + "?") or "#" in href or re.search(r"%(?![0-9a-fA-F]{2})", href):
            continue
        try:
            fields = parse_qs(href.split("?", 1)[1], strict_parsing=True, max_num_fields=1, errors="strict")
        except ValueError:
            continue
        path = fields.get("path", [""])[0]
        if relative(path) and (kind == "series" or path.lower().endswith(BOOKS)):
            return kind, path
    return None, None


def enrich(root, raw, published):
    """Retain identities, acquisition links, existing artwork and book text."""
    entries = root.findall(A + "entry")
    # Match the client's feed bound. Never amplify an oversized list by
    # repeating metadata or thumbnail links across thousands of records.
    if len(entries) > 500:
        return raw
    for entry in entries:
        kind, path = target_of(entry)
        if not path:
            continue
        info = published.get(kind, {}).get(path, {})
        if entry.find(A + "author") is None:
            for author in info.get("authors", []):
                ET.SubElement(ET.SubElement(entry, A + "author"), A + "name").text = author
        if info.get("summary") and entry.find(A + "summary") is None and entry.find(A + "content") is None:
            ET.SubElement(entry, A + "summary", type="text").text = info["summary"]
        if any(link.get("rel") in IMAGE_LINKS for link in entry.findall(A + "link")):
            continue
        query = urlencode({"series" if kind == "series" else "path": path})
        ET.SubElement(entry, A + "link", rel=THUMBNAIL, type="image/jpeg", href="/v1/opds/cover?" + query)
    data = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    return data if len(data) <= MAX_FEED else raw


def natural(name):
    return [part.zfill(20) if part.isdigit() else part for part in re.split(r"(\d+)", name.casefold())]


def _children(root, folder, kind):
    # Each step requires an advertised direct child. No prefix matches,
    # cross-tree links, skipped levels, or nested escapes in a path segment.
    for entry in root.findall(A + "entry"):
        found, path = target_of(entry, cover=True)
        if (found == kind and posixpath.dirname(path) == folder
                and not re.search(r"%(?:25|2e|2f|5c)", path, re.I)):
            yield path


def series_children(root, folder):
    return sorted(set(_children(root, folder, "series")), key=lambda p: (natural(p), p))


def series_volume(root, folder, published):
    options = list(_children(root, folder, "volumes"))
    preferred = published.get("series", {}).get(folder, {}).get("cover")
    return preferred if preferred in options else min(options, key=natural, default=None)


def epub_cover(names, read):
    """Honor EPUB 3 cover-image, then EPUB 2 cover id. No external references."""
    container = "META-INF/container.xml"
    if container not in names:
        return None
    rootfile = xml(read(names[container])).find(".//{*}rootfile")
    if rootfile is None:
        return None
    opf = rootfile.get("full-path", "")
    if opf not in names or not opf.lower().endswith(".opf"):
        return None
    package = xml(read(names[opf]))
    cover_id = next((meta.get("content") for meta in package.findall("./{*}metadata/{*}meta")
                     if meta.get("name") == "cover"), None)
    items = package.findall("./{*}manifest/{*}item")
    by_id = [item for item in items if cover_id and item.get("id") == cover_id]
    for item in [i for i in items if "cover-image" in i.get("properties", "").split()] + by_id:
        link = urlsplit(item.get("href", ""))
        if link.scheme or link.netloc or link.query or link.path.startswith("/"):
            continue
        name = posixpath.normpath(posixpath.join(posixpath.dirname(opf), unquote(link.path, errors="strict")))
        if name in names and name.lower().endswith(IMAGES):
            return names[name]
    return None


def image_entry(files, epub, read):
    names = {}
    for index, raw in files:
        try:
            name = raw.decode("utf-8")
        except UnicodeError:
            name = raw.decode("cp437")
        if (relative(name) and not any(p.startswith(".") or p == "__MACOSX" for p in name.split("/"))
                and name.lower().endswith(IMAGES + (".opf", "container.xml"))):
            names.setdefault(name, index)
    if epub:
        try:
            index = epub_cover(names, read)
            if index is not None:
                return index
        except (ET.ParseError, ValueError):
            # Older image books sometimes ship malformed package metadata.
            pass

    def rank(name):
        stem = posixpath.splitext(posixpath.basename(name))[0].lower()
        return stem not in ("cover", "folder", "front", "封面"), natural(name)

    candidate = min((n for n in names if n.lower().endswith(IMAGES)), key=rank, default=None)
    return names.get(candidate)
