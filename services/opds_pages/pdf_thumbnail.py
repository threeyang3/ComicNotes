"""Isolate PDFium from the threaded reader. Only request bounded, versioned ranges.

The child has one private socket, no URL or authorisation headers. It renders
the first page without scripting or form actions. No PDF is saved on disk.
"""
import io
import os
import socket
import struct
import subprocess
import sys
from contextlib import closing
from pathlib import Path

FRAME = struct.Struct("!II")
END = 0xffffffff
BLOCK = 256 * 1024
MAX_BLOCKS = 48
MAX_RESULT = 2 * 1024 * 1024


def receive(peer, length):
    buf = bytearray()
    while len(buf) < length:
        part = peer.recv(length - len(buf))
        if not part:
            raise ValueError("Incomplete thumbnail")
        buf.extend(part)
    return bytes(buf)


def first_page(source):
    length = source.page.length
    parent, child = socket.socketpair()
    with parent, child:
        process = subprocess.Popen(
            [sys.executable, "-I", "-B", str(Path(__file__).resolve()), str(child.fileno()), str(length)],
            pass_fds=(child.fileno(),), stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={},
        )
        child.close()
        try:
            for _ in range(MAX_BLOCKS + 1):
                parent.settimeout(source.remaining())
                offset, count = FRAME.unpack(receive(parent, FRAME.size))
                if offset == END and 0 < count <= MAX_RESULT:
                    data = receive(parent, count)
                    if data.startswith(b"\xff\xd8\xff") and data.endswith(b"\xff\xd9"):
                        return "image/jpeg", data
                    break
                if (_ == MAX_BLOCKS or offset % BLOCK or offset >= length or
                        count != min(BLOCK, length - offset)):
                    break
                parent.sendall(source.read(offset, count))
            raise ValueError("Invalid PDF thumbnail")
        finally:
            if process.poll() is None:
                process.kill()
            process.wait()


class Ranges(io.RawIOBase):
    def __init__(self, peer, length):
        self.peer, self.length = peer, length
        self.blocks = {}
        self.position = 0

    def seek(self, offset, whence=os.SEEK_SET):
        self.position = (0, self.position, self.length)[whence] + offset
        return self.position

    def tell(self):
        return self.position

    def readinto(self, target):
        view = memoryview(target).cast("B")
        if self.position < 0 or self.position + len(view) > self.length:
            return 0
        copied = 0
        while copied < len(view):
            within = self.position % BLOCK
            start = self.position - within
            if start not in self.blocks:
                if len(self.blocks) >= MAX_BLOCKS:
                    return 0
                size = min(BLOCK, self.length - start)
                self.peer.sendall(FRAME.pack(start, size))
                self.blocks[start] = receive(self.peer, size)
            chunk = self.blocks[start][within:within + len(view) - copied]
            view[copied:copied + len(chunk)] = chunk
            self.position += len(chunk)
            copied += len(chunk)
        return copied


if __name__ == "__main__":
    import resource
    resource.setrlimit(resource.RLIMIT_CPU, (6, 7))
    if sys.platform == "linux":
        resource.setrlimit(resource.RLIMIT_AS, (448 * 1024**2,) * 2)
    import pypdfium2 as pdfium
    with socket.socket(fileno=int(sys.argv[1])) as peer:
        with closing(pdfium.PdfDocument(Ranges(peer, int(sys.argv[2])))) as book, closing(book[0]) as page:
            width, height = page.get_size()
            if not (0 < width < 1e6 and 0 < height < 1e6):
                raise ValueError("Invalid dimensions")
            scale = min(479.99 / width, 799.99 / height)
            with closing(page.render(scale=scale, draw_annots=False)) as bitmap:
                image = bitmap.to_pil()
                data = io.BytesIO()
                image.convert("RGB").save(data, format="JPEG", quality=88, subsampling=0)
                peer.sendall(FRAME.pack(END, data.tell()) + data.getvalue())
