#!/usr/bin/env python3
"""Compile/run the exact shared Swift CBZ writer, without Flutter or Apple OCR.

Uses only the Python standard library as developer tooling (not an app runtime).
Run with --large for a 1 GiB sparse-source / real streamed-output fixture.
"""
from __future__ import annotations
import argparse
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import struct
import subprocess
import tempfile
import time
import unittest
import warnings
import xml.etree.ElementTree as ET
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / 'packages/comicnotes_editorial_native/darwin/Classes'
SUPPORT = ROOT / 'tools/native_editorial_test_support'
PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==')
LARGE = False
MEASUREMENTS: dict[str, object] = {}


def digest(path: Path) -> str:
    checksum = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            checksum.update(chunk)
    return checksum.hexdigest()


class WriterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workspace = tempfile.TemporaryDirectory(prefix='manjian-writer-tests-')
        cls.binary = Path(cls.workspace.name) / 'writer'
        args = ['swiftc', '-swift-version', '5', '-O']
        if platform.system() == 'Linux':
            args += ['-I', str(SUPPORT)]
        args += [str(NATIVE / 'EditorialFileError.swift'), str(NATIVE / 'CBZCopyWriter.swift'),
                 str(SUPPORT / 'CBZWriterMain.swift'), '-o', str(cls.binary)]
        subprocess.run(args, check=True, capture_output=True, text=True)

    @classmethod
    def tearDownClass(cls):
        cls.workspace.cleanup()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=self.workspace.name)
        self.root = Path(self.temp.name)
        self.source = self.root / 'original.cbz'
        self.destination = self.root / 'new.cbz'
        self.spec = self.root / 'edit.json'

    def tearDown(self):
        self.temp.cleanup()

    def archive(self, metadata: bytes | None = b'<ComicInfo/>', *, compression=zipfile.ZIP_DEFLATED,
                comment=b'', extra=(), descriptor=False):
        class Streaming(io.BytesIO):
            def seekable(self): return False
            def seek(self, *args): raise io.UnsupportedOperation()
        buffer = Streaming() if descriptor else io.BytesIO()
        with warnings.catch_warnings():
            warnings.simplefilter('ignore', UserWarning)
            with zipfile.ZipFile(buffer, 'w', compression=compression) as archive:
                # Physical order deliberately differs from natural reading order.
                archive.writestr('002.png', PNG + b'page-two')
                archive.writestr('001.png', PNG + b'page-one')
                if metadata is not None:
                    archive.writestr('ComicInfo.xml', metadata)
                for name, value in extra:
                    archive.writestr(name, value)
                archive.comment = comment
        self.source.write_bytes(buffer.getvalue())

    def run_writer(self, *, fields=None, chapters=None, cancel=None, success=True, include_chapters=True):
        data = {'pageCount': 2, 'fields': fields or {}}
        if include_chapters:
            data['chapters'] = chapters or []
        if cancel is not None:
            data['cancelAfter'] = cancel
        self.spec.write_text(json.dumps(data), encoding='utf-8')
        before = digest(self.source)
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                capture_output=True, text=True, timeout=60)
        self.assertEqual(digest(self.source), before, 'original bytes changed')
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
            with zipfile.ZipFile(self.source) as source, zipfile.ZipFile(self.destination) as new:
                self.assertIsNone(new.testzip())
                self.assertEqual(source.comment, new.comment)
                for name in ['002.png', '001.png']:
                    self.assertEqual(source.read(name), new.read(name))
                self.assertEqual([n for n in source.namelist() if n.endswith('.png')],
                                 [n for n in new.namelist() if n.endswith('.png')])
                self.assertEqual(new.namelist().count('ComicInfo.xml'), 1)
                return ET.fromstring(new.read('ComicInfo.xml'))
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(self.destination.exists(), 'failed operation left a candidate')
            return result.stderr

    def test_deflated_xml_and_escaped_fields(self):
        self.archive()
        xml = self.run_writer(fields={'Title': '风 & <谷>', 'Series': '中文漫画'})
        self.assertEqual(xml.findtext('Title'), '风 & <谷>')

    def test_stored_resources(self):
        self.archive(compression=zipfile.ZIP_STORED)
        self.run_writer(chapters=[{'title': '第一话', 'page': 0}])

    def test_distinct_issue_volume_and_credits(self):
        self.archive()
        patch = {'Number': '3.5', 'Volume': '2025', 'Translator': '译者',
                 'Imprint': '品牌', 'Genre': '冒险', 'Tags': '漫画,奇幻'}
        stored = self.run_writer(fields=patch)
        self.assertEqual({name: stored.findtext(name) for name in patch}, patch)

    def test_epub_metadata_and_nested_navigation(self):
        original = self.root / 'source.epub'
        opf = ('<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
               '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>原书</dc:title></metadata>'
               '<manifest><item id="page" href="page.xhtml" media-type="application/xhtml+xml"/>'
               '<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>'
               '<item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>'
               '<spine toc="toc"><itemref idref="page"/></spine></package>')
        resources = {
            'mimetype': b'application/epub+zip',
            'META-INF/container.xml': b'<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
            'book.opf': opf.encode(),
            'page.xhtml': b'<html><body><img src="cover.png" id="part"/></body></html>',
            'nav.xhtml': b'<html><body><nav/></body></html>',
            'toc.ncx': b'<ncx><navMap/></ncx>',
            'cover.png': PNG,
        }
        with zipfile.ZipFile(original, 'w') as book:
            for name, data in resources.items():
                book.writestr(name, data, compress_type=zipfile.ZIP_STORED if name == 'mimetype' else zipfile.ZIP_DEFLATED)
        before = digest(original)
        updates = {'book.opf': opf.replace('原书', '新标题')}
        for nested in (False, True):
            if nested:
                updates.update({
                    'nav.xhtml': '<html><body><nav><ol><li><a href="page.xhtml">卷</a><ol><li>'
                                 '<a href="page.xhtml#part">话</a></li></ol></li></ol></nav></body></html>',
                    'toc.ncx': '<ncx><navMap><navPoint><content src="page.xhtml"/><navPoint>'
                               '<content src="page.xhtml#part"/></navPoint></navPoint></navMap></ncx>',
                })
            target = self.root / ('nested.epub' if nested else 'metadata.epub')
            self.spec.write_text(json.dumps({'epub': updates, 'fields': {}, 'pageCount': 1}), encoding='utf-8')
            subprocess.run([str(self.binary), str(original), str(target), str(self.spec)],
                           capture_output=True, text=True, check=True, timeout=30)
            self.assertEqual(digest(original), before)
            with zipfile.ZipFile(target) as book:
                self.assertIsNone(book.testzip())
                self.assertEqual(book.namelist(), list(resources))
                self.assertEqual(book.getinfo('mimetype').header_offset, 0)
                self.assertEqual(book.getinfo('mimetype').compress_type, zipfile.ZIP_STORED)
                for name, data in resources.items():
                    self.assertEqual(book.read(name), updates[name].encode() if name in updates else data)

    def test_new_comicinfo(self):
        self.archive(metadata=None)
        self.assertEqual(self.run_writer(fields={'Title': '新标题'}).findtext('Title'), '新标题')

    def test_preserve_unknown_nodes_and_page_flags(self):
        self.archive(b'<ComicInfo foo="bar"><Custom><Nested>keep</Nested></Custom><Pages>'
                     b'<Page Image="0" Type="FrontCover" DoublePage="True" Bookmark="old"/>'
                     b'<Page Image="1" ImageWidth="2048"/></Pages></ComicInfo>')
        xml = self.run_writer(chapters=[{'title': 'new', 'page': 1}])
        self.assertEqual(xml.attrib['foo'], 'bar')
        self.assertEqual(xml.findtext('Custom/Nested'), 'keep')
        page = xml.find("Pages/Page[@Image='0']")
        self.assertEqual(page.attrib, {'Image': '0', 'Type': 'FrontCover', 'DoublePage': 'True'})
        self.assertEqual(xml.find("Pages/Page[@Image='1']").attrib['ImageWidth'], '2048')
        self.assertEqual(xml.find("Pages/Page[@Image='1']").attrib['Bookmark'], 'new')

    def test_explicit_clear_does_not_resurrect_bookmarks(self):
        self.archive(b'<ComicInfo><Title>old</Title><Pages><Page Image="1" Bookmark="old" DoublePage="True"/></Pages></ComicInfo>')
        xml = self.run_writer(fields={'Title': None}, chapters=[])
        self.assertIsNone(xml.find('Title'))
        self.assertIsNone(xml.find("Pages/Page[@Image='1']").get('Bookmark'))
        self.assertEqual(xml.find("Pages/Page[@Image='1']").get('DoublePage'), 'True')

    def test_metadata_only_keeps_existing_chapters(self):
        self.archive(b'<ComicInfo><Pages><Page Image="1" Bookmark="existing"/></Pages></ComicInfo>')
        xml = self.run_writer(fields={'Title': 'changed'}, include_chapters=False)
        self.assertEqual(xml.find("Pages/Page[@Image='1']").get('Bookmark'), 'existing')

    def test_zip_comment_and_data_descriptor(self):
        self.archive(comment=b'archive comment', descriptor=True)
        self.run_writer(fields={'Title': 'descriptor'})

    def test_false_end_signature_inside_comment(self):
        comment = b'PK\x05\x06 fake ending in comment'
        self.archive(comment=comment)
        self.spec.write_text('{"pageCount":2,"fields":{"Title":"preserve comment"}}')
        before = digest(self.source)
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(digest(self.source), before)
        data = self.destination.read_bytes()
        self.assertTrue(data.endswith(comment))
        # Python zipfile incorrectly selects the last signature in a comment.
        # Remove only the retained comment in an independent in-memory test copy.
        end = len(data) - len(comment) - 22
        normalized = bytearray(data[:end + 22])
        struct.pack_into('<H', normalized, end + 20, 0)
        with zipfile.ZipFile(io.BytesIO(normalized)) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(archive.read('001.png'), PNG + b'page-one')

    def test_extra_unknown_assets_unchanged(self):
        self.archive(extra=[('notes.bin', b'untouched'), ('folder/', b'')])
        self.run_writer()
        with zipfile.ZipFile(self.destination) as new:
            self.assertEqual(new.read('notes.bin'), b'untouched')
            self.assertIn('folder/', new.namelist())

    def test_existing_destination_is_never_overwritten(self):
        self.archive()
        self.destination.write_bytes(b'keep existing')
        self.spec.write_text('{"pageCount":2,"fields":{}}')
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)], capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.destination.read_bytes(), b'keep existing')

    def test_cancel_before_copy(self):
        self.archive()
        self.run_writer(cancel=0, success=False)

    def test_cancel_after_output_creation(self):
        self.archive(compression=zipfile.ZIP_STORED, extra=[('padding.bin', b'0' * (4 * 1024 * 1024))])
        self.run_writer(cancel=7, success=False)

    def test_duplicate_metadata_rejected(self):
        self.archive(extra=[('comicinfo.xml', b'<ComicInfo/>')])
        self.run_writer(success=False)

    def test_duplicate_field_rejected(self):
        self.archive(b'<ComicInfo><Title>a</Title><Title>b</Title></ComicInfo>')
        self.run_writer(fields={'Title': 'new'}, success=False)

    def test_entities_rejected(self):
        self.archive(b'<!DOCTYPE ComicInfo [<!ENTITY x SYSTEM "file:///etc/passwd">]><ComicInfo><Title>&x;</Title></ComicInfo>')
        self.run_writer(success=False)

    def test_invalid_xml_rejected(self):
        self.archive(b'<ComicInfo><broken></ComicInfo>')
        self.run_writer(success=False)

    def test_oversize_metadata_rejected(self):
        self.archive(b'<ComicInfo><Summary>' + b'x' * (1024 * 1024) + b'</Summary></ComicInfo>')
        self.run_writer(success=False)

    def test_bad_page_and_duplicate_page_rejected(self):
        for chapters in [[{'title': 'bad', 'page': 2}], [{'title': 'a', 'page': 0}, {'title': 'b', 'page': 0}]]:
            with self.subTest(chapters=chapters):
                self.archive()
                self.run_writer(chapters=chapters, success=False)

    def test_unknown_field_rejected(self):
        self.archive()
        self.run_writer(fields={'Unsupported': 'no silent drop'}, success=False)

    def test_truncated_archive_rejected(self):
        self.archive()
        self.source.write_bytes(self.source.read_bytes()[:-5])
        self.run_writer(success=False)

    def test_symlink_entry_rejected(self):
        self.archive()
        with zipfile.ZipFile(self.source, 'a') as archive:
            info = zipfile.ZipInfo('link.png')
            info.create_system = 3
            info.external_attr = (0o120777 << 16)
            archive.writestr(info, '/tmp/elsewhere')
        self.run_writer(success=False)

    def test_unsupported_compression_rejected(self):
        self.archive(compression=zipfile.ZIP_BZIP2)
        self.run_writer(success=False)

    def test_mismatched_local_header_rejected(self):
        self.archive()
        data = bytearray(self.source.read_bytes())
        data[8] ^= 8
        self.source.write_bytes(data)
        self.run_writer(success=False)

    def test_metadata_crc_checked(self):
        self.archive(compression=zipfile.ZIP_STORED)
        with zipfile.ZipFile(self.source) as archive:
            info = archive.getinfo('ComicInfo.xml')
            offset = info.header_offset + 30 + len(info.filename.encode())
        data = bytearray(self.source.read_bytes())
        data[offset] ^= 1
        self.source.write_bytes(data)
        self.run_writer(success=False)

    def test_duplicate_resource_path_is_rejected(self):
        self.archive(extra=[('001.png', PNG + b'another-scan')])
        self.run_writer(success=False)

    def test_invalid_xml_control_characters_are_rejected(self):
        for fields, chapters in [({'Title': 'bad\x01text'}, []),
                                 ({}, [{'title': 'bad\x00chapter', 'page': 0}])]:
            with self.subTest(fields=fields):
                self.archive()
                self.run_writer(fields=fields, chapters=chapters, success=False)

    def test_unknown_root_namespace_is_rejected(self):
        self.archive(b'<ComicInfo xmlns="urn:custom"><Title>keep</Title></ComicInfo>')
        self.run_writer(fields={'Title': 'new'}, success=False)

    def test_data_descriptor_crc_mismatch_is_rejected(self):
        self.archive(descriptor=True)
        data = bytearray(self.source.read_bytes())
        descriptor = data.index(b'PK\x07\x08')
        data[descriptor + 4] ^= 1
        self.source.write_bytes(data)
        self.run_writer(success=False)

    def test_zip64_extra_without_sentinel_is_rejected(self):
        with zipfile.ZipFile(self.source, 'w') as archive:
            for name in ['002.png', '001.png']:
                info = zipfile.ZipInfo(name)
                info.extra = b'\x01\x00\x00\x00'
                archive.writestr(info, PNG)
        self.run_writer(success=False)

    def test_source_symbolic_link_is_rejected(self):
        self.archive()
        original = self.source
        self.source = self.root / 'linked.cbz'
        self.source.symlink_to(original)
        self.run_writer(success=False)

    def test_subsecond_source_revision_change_is_rejected(self):
        self.archive()
        self.spec.write_text(json.dumps({'pageCount': 2, 'fields': {}, 'touchAtCheck': 4}))
        before = digest(self.source)
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(digest(self.source), before)
        self.assertFalse(self.destination.exists())

    def test_competing_outputs_do_not_overwrite_or_delete_winner(self):
        self.archive()
        self.spec.write_text('{"pageCount":2,"fields":{"Title":"safe"}}')
        command = [str(self.binary), str(self.source), str(self.destination), str(self.spec)]
        processes = [subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE) for _ in range(2)]
        for process in processes:
            process.communicate(timeout=60)
        self.assertEqual(sorted(p.returncode for p in processes), [0, 1])
        with zipfile.ZipFile(self.destination) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(ET.fromstring(archive.read('ComicInfo.xml')).findtext('Title'), 'safe')

    def test_cancel_at_final_validation_discards_copy(self):
        self.archive()
        self.run_writer(cancel=5, success=False)

    def test_publish_validated_bytes_and_keep_source(self):
        self.archive()
        self.spec.write_text('{"pageCount":2,"fields":{},"publish":true}')
        before = digest(self.source)
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(digest(self.destination), before)
        self.assertEqual(digest(self.source), before)
        self.assertEqual(list(self.root.glob('.manjian-*.tmp')), [])

    def test_cancel_publish_does_not_expose_partial_destination(self):
        self.archive(compression=zipfile.ZIP_STORED, extra=[('padding.bin', bytes(4 * 1024 * 1024))])
        self.spec.write_text('{"pageCount":2,"fields":{},"publish":true,"cancelAfter":2}')
        before = digest(self.source)
        result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(digest(self.source), before)
        self.assertFalse(self.destination.exists())
        self.assertEqual(list(self.root.glob('.manjian-*.tmp')), [])

    def test_publish_existing_file_and_symlink_are_not_overwritten(self):
        self.archive()
        for symlink in [False, True]:
            with self.subTest(symlink=symlink):
                if symlink:
                    self.destination.symlink_to(self.source)
                else:
                    self.destination.write_bytes(b'keep')
                self.spec.write_text('{"pageCount":2,"fields":{},"publish":true}')
                before = digest(self.destination)
                result = subprocess.run([str(self.binary), str(self.source), str(self.destination), str(self.spec)],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(digest(self.destination), before)
                self.assertEqual(list(self.root.glob('.manjian-*.tmp')), [])
                self.destination.unlink()

    def test_paired_publish_checks_collisions_and_rolls_back_a_lost_race(self):
        self.archive()
        before = digest(self.source)
        companion = Path(f'{self.destination}.mangatag.json')
        sidecar = json.dumps({'version': 1, 'format': 'cbz', 'sha256': before})
        command = [str(self.binary), str(self.source), str(self.destination), str(self.spec)]

        def publish(**params):
            self.spec.write_text(json.dumps({'pageCount': 2, 'fields': {}, 'sidecar': sidecar, **params}))
            result = subprocess.run(command, capture_output=True, text=True, timeout=60)
            self.assertEqual(digest(self.source), before)
            self.assertEqual(list(self.root.glob('.manjian-pair-*')), [])
            return result

        companion.write_bytes(b'existing sidecar')
        self.assertNotEqual(publish().returncode, 0)
        self.assertFalse(self.destination.exists())
        self.assertEqual(companion.read_bytes(), b'existing sidecar')
        companion.unlink()

        self.assertNotEqual(publish(competeAtCheck=3).returncode, 0)
        self.assertEqual(self.destination.read_bytes(), b'competing file')
        self.assertFalse(companion.exists())
        self.destination.unlink()

        result = publish()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(digest(self.destination), before)
        self.assertEqual(companion.read_text(), sidecar)

    def test_large_streaming_copy(self):
        if not LARGE:
            self.skipTest('use --large for 1 GiB fixture')
        page_bytes, pages = 2 * 1024 * 1024, 512
        padded = PNG + bytes(page_bytes - len(PNG))
        crc = zlib.crc32(padded)
        central = bytearray()
        with self.source.open('wb') as stream:
            for index in range(pages):
                name = f'{index:04}.png'.encode()
                offset = stream.tell()
                stream.write(struct.pack('<IHHHHHIIIHH', 0x04034b50, 20, 0, 0, 0, 0x21,
                                         crc, page_bytes, page_bytes, len(name), 0))
                stream.write(name)
                stream.write(PNG)
                stream.seek(page_bytes - len(PNG), os.SEEK_CUR)
                central.extend(struct.pack('<IHHHHHHIIIHHHHHII', 0x02014b50, 20, 20, 0, 0, 0, 0x21,
                                           crc, page_bytes, page_bytes, len(name), 0, 0, 0, 0, 0, offset))
                central.extend(name)
            central_start = stream.tell()
            stream.write(central)
            stream.write(struct.pack('<IHHHHIIH', 0x06054b50, 0, 0, pages, pages, len(central), central_start, 0))
        self.spec.write_text(json.dumps({'pageCount': pages, 'fields': {'Title': 'Large archive'},
                                        'chapters': [{'title': 'last', 'page': pages - 1}]}))
        args = [str(self.binary), str(self.source), str(self.destination), str(self.spec)]
        before = digest(self.source)
        start = time.monotonic()
        stdout = self.root / 'writer.stdout'
        stderr = self.root / 'writer.stderr'
        with stdout.open('wb') as output, stderr.open('wb') as error:
            process = subprocess.Popen(args, stdout=output, stderr=error)
            while True:
                pid, status, usage = os.wait4(process.pid, os.WNOHANG)
                if pid:
                    process.returncode = os.waitstatus_to_exitcode(status)
                    break
                if time.monotonic() - start > 120:
                    process.kill()
                    process.wait()
                    self.fail('large writer exceeded 120 seconds')
                time.sleep(0.02)
        result = subprocess.CompletedProcess(args, process.returncode,
                                             stdout.read_text(), stderr.read_text())
        elapsed = time.monotonic() - start
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(digest(self.source), before)
        with zipfile.ZipFile(self.destination) as archive:
            self.assertEqual(len(archive.infolist()), pages + 1)
            # Independent full-file CRC validation, one stored page at a time.
            self.assertIsNone(archive.testzip())
            for index in [0, pages // 2, pages - 1]:
                self.assertEqual(archive.read(f'{index:04}.png'), padded)
        # wait4 returns this specific writer's usage, not the earlier compiler's
        # peak or the Python fixture process. Darwin reports bytes, Linux KiB.
        maximum_rss_kib = int(usage.ru_maxrss / 1024 if platform.system() == 'Darwin' else usage.ru_maxrss)
        self.assertLess(maximum_rss_kib, 256 * 1024, 'writer unexpectedly retained large buffers')
        MEASUREMENTS.update(platform=platform.platform(), sourceBytes=self.source.stat().st_size,
            outputBytes=self.destination.stat().st_size, elapsedSeconds=round(elapsed, 3),
            maximumWriterRSSKiB=maximum_rss_kib, scope='portable Swift ZIP writer, not Flutter/Apple OCR')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--large', action='store_true')
    parser.add_argument('--report', type=Path)
    args, rest = parser.parse_known_args()
    LARGE = args.large
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(WriterTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    report = {'run': result.testsRun, 'skipped': len(result.skipped), 'failures': len(result.failures),
              'errors': len(result.errors), 'measurements': MEASUREMENTS}
    print(json.dumps(report, ensure_ascii=False, indent=2))
    if args.report:
        args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    raise SystemExit(0 if result.wasSuccessful() else 1)
