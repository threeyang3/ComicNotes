"""Create synthetic CBZs for the manual macOS reader benchmark."""

import argparse
import random
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    target = parser.parse_args().directory
    target.mkdir(parents=True, exist_ok=True)
    colors = [
        (200, 44, 44),
        (44, 200, 44),
        (44, 44, 200),
        (200, 160, 44),
        (44, 170, 200),
        (200, 44, 180),
    ]
    randomizer = random.Random(62124)
    with TemporaryDirectory() as work:
        ppm = Path(work) / "page.ppm"
        jpg = Path(work) / "page.jpg"
        for filename, width, height, pages in [
            ("hd.cbz", 2048, 3072, 12),
            ("long.cbz", 1536, 8192, 4),
        ]:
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
