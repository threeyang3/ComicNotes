"""Create synthetic CBZs for the manual macOS reader benchmark."""

import argparse
import random
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile


def write_pdf(output, colors):
    page_ids = [4 + i * 2 for i in range(12)]
    kids = " ".join(f"{page} 0 R" for page in page_ids)
    padding = b" " * (1024 * 1024)
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Count {len(page_ids)} /Kids [{kids}] >>".encode(),
        f"<< /Length {len(padding)} >>\nstream\n".encode() + padding + b"\nendstream",
    ]
    for index, page in enumerate(page_ids):
        rgb = " ".join(f"{value / 255:.6f}" for value in colors[index % len(colors)])
        paint = f"{rgb} rg 0 0 600 900 re f\n".encode()
        objects.extend([
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 900] "
            f"/Resources << >> /Contents {page + 1} 0 R >>".encode(),
            f"<< /Length {len(paint)} >>\nstream\n".encode() + paint + b"endstream",
        ])
    with output.open("xb") as file:
        file.write(b"%PDF-1.4\n")
        offsets = []
        for number, body in enumerate(objects, start=1):
            offsets.append(file.tell())
            file.write(f"{number} 0 obj\n".encode() + body + b"\nendobj\n")
        xref = file.tell()
        file.write(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode())
        for offset in offsets:
            file.write(f"{offset:010} 00000 n \n".encode())
        file.write(
            f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
            f"startxref\n{xref}\n%%EOF\n".encode()
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--pdf", action="store_true")
    parser.add_argument("--cbz-matrix", action="store_true")
    args = parser.parse_args()
    target = args.directory
    target.mkdir(parents=True, exist_ok=True)
    colors = [
        (200, 44, 44),
        (44, 200, 44),
        (44, 44, 200),
        (200, 160, 44),
        (44, 170, 200),
        (200, 44, 180),
    ]
    if args.pdf:
        write_pdf(target / "pages.pdf", colors)
    randomizer = random.Random(62124)
    with TemporaryDirectory() as work:
        ppm = Path(work) / "page.ppm"
        jpg = Path(work) / "page.jpg"
        cbz_fixtures = [
            ("hd.cbz", 2048, 3072, 12),
            ("long.cbz", 1536, 8192, 4),
        ]
        if args.cbz_matrix:
            cbz_fixtures.extend([
                ("small.cbz", 512, 768, 12),
                ("large.cbz", 3072, 4608, 12),
            ])
        for filename, width, height, pages in cbz_fixtures:
            output = target / filename
            with ZipFile(output, "x") as archive:
                for page in range(pages):
                    with ppm.open("wb") as image:
                        image.write(f"P6\n{width} {height}\n255\n".encode())
                        for y in range(height):
                            lower_band = filename == "long.cbz" and y >= height // 2
                            color = bytes(colors[(page + lower_band) % len(colors)])
                            if y % (height // 2) < height // 3:
                                noise = randomizer.randbytes(width * 3 // 4)
                                image.write(noise + color * (width * 3 // 4))
                            else:
                                image.write(color * width)
                    subprocess.run(
                        [
                            "/usr/bin/sips", "-s", "format", "jpeg",
                            "-s", "formatOptions", "90", str(ppm), "--out", str(jpg),
                        ],
                        check=True,
                        stdout=subprocess.DEVNULL,
                    )
                    archive.write(jpg, f"{page:03d}.jpg")
            if filename in ("small.cbz", "large.cbz"):
                # Put the directory in a short final cache block so the fixed
                # EOCD search window would also touch an unused preceding block.
                name = "matrix-padding.bin"
                block = 256 * 1024
                record_overhead = 30 + 46 + 2 * len(name)
                padding = (16 * 1024 - (output.stat().st_size + record_overhead)) % block
                with ZipFile(output, "a") as archive:
                    archive.writestr(name, bytes(padding))
            print(filename, output.stat().st_size)

    with ZipFile(target / "hd.cbz") as source:
        pages = source.namelist()
        for filename, offset in [("volume2.cbz", 1), ("volume3.cbz", 2)]:
            output = target / filename
            with ZipFile(output, "x") as archive:
                for page, name in enumerate(pages[offset:] + pages[:offset]):
                    archive.writestr(f"{page:03d}.jpg", source.read(name))
            print(filename, output.stat().st_size)
    output = target / "broken.cbz"
    with ZipFile(output, "x") as archive:
        archive.writestr("000.jpg", b"invalid image fixture")
    print(output.name, output.stat().st_size)


if __name__ == "__main__":
    main()
