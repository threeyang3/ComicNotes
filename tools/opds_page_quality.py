"""Compare OPDS screen images with lossless, same-size Lanczos references.

Run in a temporary venv with Pillow 11+ and NumPy 2+ installed. Both directories
must contain matching anonymous page files such as A_0.bin and C_5.bin.
The JSON scores measure fidelity at the requested size. Native SSIM separately
measures the loss after enlarging the output back to the original dimensions.
Neither metric establishes whether text at that size is readable.
PSNR is null for zero luma error. Edge MAE is null for a page with no edges.
"""

import argparse
from contextlib import contextmanager
import json
import math
import os
import re
import stat
import sys
import warnings

import numpy as np
from PIL import Image, ImageOps


@contextmanager
def pages(path):
    directory = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        files = {}
        for name in os.listdir(directory):
            match = re.fullmatch(r"([A-Z])_(0|[1-9][0-9]{0,4})\.bin", name)
            if not match:
                raise ValueError("unexpected sample name")
            files[match[1], int(match[2])] = name
        if not files:
            raise ValueError("empty sample")
        yield directory, files
    finally:
        os.close(directory)


def decode(directory, name):
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    with os.fdopen(os.open(name, flags, dir_fd=directory), "rb") as stream:
        info = os.fstat(stream.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
                or not 0 < info.st_size <= 32 * 1024**2):
            raise ValueError("invalid sample")
        with Image.open(stream, formats=["JPEG", "PNG", "WEBP", "GIF"]) as source:
            if (max(source.size) > 32768 or source.width * source.height > 40_000_000
                    or getattr(source, "is_animated", False)):
                raise ValueError("unsupported sample")
            oriented = ImageOps.exif_transpose(source)
            return oriented.convert("RGBA" if oriented.has_transparency_data else "RGB"), info.st_size


def luma(image):
    if image.mode == "RGBA":
        # Compare the displayed result on white, ignoring hidden RGB.
        image = Image.alpha_composite(Image.new("RGBA", image.size, "white"), image)
    return np.asarray(image.convert("L"), dtype=np.uint8)


def ssim(reference, candidate):
    """Local luma SSIM, population moments, Gaussian sigma 1.5, valid centers."""
    radius = min(5, (min(reference.shape) - 1) // 2)
    kernel = np.exp(-np.arange(-radius, radius + 1, dtype=float) ** 2 / (2 * 1.5**2))
    kernel /= kernel.sum()

    def smooth(values):
        for axis in (1, 0):
            windows = np.lib.stride_tricks.sliding_window_view(values, len(kernel), axis)
            values = np.einsum("ijk,k->ij", windows, kernel)
        return values

    c1, c2 = (0.01 * 255)**2, (0.03 * 255)**2
    total = count = 0
    # Bound the temporary float arrays even for tall pages. The extra rows
    # supply the window halo. Each center is counted exactly once.
    for start in range(0, len(reference) - 2 * radius, 128):
        rows = slice(start, start + 128 + 2 * radius)
        x, y = reference[rows].astype(float), candidate[rows].astype(float)
        mx, my = smooth(x), smooth(y)
        covariance = smooth(x * y) - mx * my
        variances = smooth(x * x) - mx**2 + smooth(y * y) - my**2
        scores = ((2 * mx * my + c1) * (2 * covariance + c2)
                  / ((mx**2 + my**2 + c1) * (variances + c2)))
        total += float(scores.sum())
        count += scores.size
    return min(1.0, total / count)


def edge_mask(reference):
    # Mark both sides of a >=32/255 horizontal or vertical luma transition.
    mask = np.zeros(reference.shape, dtype=bool)
    for pixels, marked in ((reference, mask), (reference.T, mask.T)):
        jumps = np.abs(np.diff(pixels.astype(np.int16), axis=0)) >= 32
        marked[:-1] |= jumps
        marked[1:] |= jumps
    return mask


def psnr(squared_error, pixels):
    return 10 * math.log10(255**2 * pixels / squared_error) if squared_error else None


def compare(original, candidate, width):
    if not 1 <= width <= 4096:
        raise ValueError("invalid target width")
    results = []
    pixels = squared_error = edges = edge_error = 0
    with pages(original) as (src, names), pages(candidate) as (dst, other):
        if names != other:
            raise ValueError("page set mismatch")
        for key in sorted(names):
            image, size = decode(src, names[key])
            output, received = decode(dst, names[key])
            target = min(width, image.width)
            height = max(1, (image.height * target + image.width // 2) // image.width)
            if output.size != (target, height):
                raise ValueError("unexpected screen dimensions")
            reference = luma(image.resize(output.size, Image.Resampling.LANCZOS))
            rendered = luma(output)
            diff = np.abs(reference.astype(np.int16) - rendered)
            error = int(np.square(diff, dtype=np.int32).sum(dtype=np.int64))
            mask = edge_mask(reference)
            n_edges = int(mask.sum())
            edge_sum = int(diff[mask].sum())
            pixels += diff.size
            squared_error += error
            edges += n_edges
            edge_error += edge_sum
            score = ssim(reference, rendered)
            native_score = score if image.size == output.size else ssim(
                luma(image), luma(output.resize(image.size, Image.Resampling.LANCZOS)),
            )
            results.append({
                "book": key[0], "page": key[1],
                "original_size": image.size, "candidate_size": output.size,
                "original_bytes": size, "candidate_bytes": received,
                "ssim": score, "native_ssim": native_score,
                "psnr_db": psnr(error, diff.size),
                "edge_mae": edge_sum / n_edges if n_edges else None,
                "edge_pixels": n_edges,
            })
    scores = [item["ssim"] for item in results]
    native_scores = [item["native_ssim"] for item in results]
    before = sum(item["original_bytes"] for item in results)
    after = sum(item["candidate_bytes"] for item in results)
    return {
        "width": width,
        "pages": results,
        "summary": {
            "pages": len(results), "original_bytes": before, "candidate_bytes": after,
            "saved_fraction": 1 - after / before,
            "mean_ssim": sum(scores) / len(scores), "min_ssim": min(scores),
            "mean_native_ssim": sum(native_scores) / len(native_scores),
            "min_native_ssim": min(native_scores),
            "psnr_db": psnr(squared_error, pixels),
            "edge_mae": edge_error / edges if edges else None,
            "edge_pixels": edges,
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--original", required=True)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--width", type=int, required=True)
    args = parser.parse_args()
    try:
        # Never echo private filenames, embedded metadata or decoder warnings.
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            report = compare(args.original, args.candidate, args.width)
        print(json.dumps(report, allow_nan=False))
    except Exception:
        print("Cannot score samples. Check file pairs, image data and dimensions.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
