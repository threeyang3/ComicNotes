"""Offline quality checks with synthetic pages. Requires Pillow and NumPy."""

import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import opds_page_quality as quality


class PageQualityTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="manjian-quality-")
        self.addCleanup(temp.cleanup)
        self.original = Path(temp.name) / "original"
        self.candidate = Path(temp.name) / "candidate"
        self.original.mkdir()
        self.candidate.mkdir()

    def pair(self, original, candidate, name="A_0.bin", **kwargs):
        original.save(self.original / name, format="PNG", **kwargs)
        candidate.save(self.candidate / name, format="PNG")

    def run_cli(self, width):
        return subprocess.run(
            [sys.executable, "-B", TOOLS / "opds_page_quality.py",
             "--original", self.original, "--candidate", self.candidate,
             "--width", str(width)],
            capture_output=True, text=True, timeout=20,
        )

    def score(self, width=1024):
        return quality.compare(self.original, self.candidate, width)

    def test_equal_reference_size_rounded_half_up_and_smaller_passthrough(self):
        original = Image.new("RGB", (64, 81), "white")
        draw = ImageDraw.Draw(original)
        draw.line((0, 0, 63, 80), fill="black", width=3)
        self.pair(original, original.resize((32, 41), Image.Resampling.LANCZOS))
        small = Image.new("L", (30, 17), 125)
        self.pair(small, small, "C_5.bin")
        result = self.run_cli(32)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(str(self.original), result.stdout)
        report = json.loads(result.stdout)
        self.assertEqual(report["pages"][0]["candidate_size"], [32, 41])
        self.assertEqual(report["pages"][1]["candidate_size"], [30, 17])
        summary = report["summary"]
        self.assertEqual(summary["pages"], 2)
        self.assertAlmostEqual(summary["mean_ssim"], 1.0)
        self.assertIsNone(summary["psnr_db"])
        self.assertEqual(summary["edge_mae"], 0.0)
        self.assertEqual(summary["original_bytes"],
                         sum(path.stat().st_size for path in self.original.iterdir()))
        self.assertEqual(summary["candidate_bytes"],
                         sum(path.stat().st_size for path in self.candidate.iterdir()))

    def test_native_score_captures_lost_detail_even_if_reencoding_is_lossless(self):
        stripes = np.tile(np.array([0, 255], dtype=np.uint8), (80, 32))
        original = Image.fromarray(stripes)
        self.pair(original, original.resize((32, 40), Image.Resampling.LANCZOS))
        small = Image.new("L", (20, 20), 100)
        self.pair(small, small, "A_1.bin")
        report = self.score(32)
        self.assertAlmostEqual(report["summary"]["mean_ssim"], 1.0)
        self.assertLess(report["summary"]["min_native_ssim"], 0.1)
        self.assertAlmostEqual(report["pages"][1]["native_ssim"], 1.0)
        self.assertLess(report["summary"]["mean_native_ssim"], 0.55)

    def test_constant_luma_analytical_ssim_and_pooled_psnr(self):
        self.pair(Image.new("L", (18, 16), 0), Image.new("L", (18, 16), 10))
        white = Image.new("L", (18, 32), 255)
        self.pair(white, white, "A_1.bin")
        report = self.score()
        c1 = (0.01 * 255)**2
        self.assertAlmostEqual(report["pages"][0]["ssim"], c1 / (100 + c1))
        self.assertAlmostEqual(report["summary"]["psnr_db"], 10 * math.log10(255**2 * 3 / 100))
        self.assertIsNone(report["summary"]["edge_mae"])

    def test_blurred_strokes_and_small_text_have_visible_edge_error(self):
        lines = Image.new("RGB", (90, 400), "white")
        draw = ImageDraw.Draw(lines)
        for row in range(0, 400, 16):
            draw.text((2, row), "Aa09", fill="black")
            draw.line((45, row, 88, row + 14), fill="black")
        self.pair(lines, lines.filter(ImageFilter.GaussianBlur(1.4)))
        summary = self.score()["summary"]
        self.assertLess(summary["mean_ssim"], 0.85)
        self.assertGreater(summary["edge_mae"], 10)
        self.assertGreater(summary["edge_pixels"], 0)

    def test_jpeg_quality_is_measured_after_reference_downsampling(self):
        noise = np.random.default_rng(8).integers(0, 256, (480, 320, 3), dtype=np.uint8)
        source = Image.fromarray(noise)
        source.save(self.original / "C_0.bin", format="JPEG", quality=95)
        with Image.open(self.original / "C_0.bin") as img:
            screen = img.resize((160, 240), Image.Resampling.LANCZOS)
        results = []
        for level in (15, 85):
            screen.save(self.candidate / "C_0.bin", format="JPEG", quality=level, subsampling=0)
            results.append(self.score(160)["summary"])
        low, high = results
        self.assertLess(low["candidate_bytes"], high["candidate_bytes"])
        self.assertLess(low["psnr_db"], high["psnr_db"])
        self.assertLess(low["mean_ssim"], high["mean_ssim"])
        self.assertGreater(low["edge_mae"], high["edge_mae"])

    def test_ssim_rows_on_each_side_of_strip_boundary_count_once(self):
        x = np.zeros((267, 11), dtype=np.uint8)
        y = x.copy()
        y[132] = 255
        # The changed row contributes to eleven consecutive 11x11 windows.
        local = [quality.ssim(x[i:i+11], y[i:i+11]) for i in range(122, 133)]
        self.assertAlmostEqual(quality.ssim(x, y), (sum(local) + 246) / 257)

    def test_alpha_compared_on_white_and_exif_applied_before_scoring(self):
        transparent = Image.new("RGBA", (24, 16), (0, 0, 0, 0))
        exif = Image.Exif()
        exif[274] = 6
        self.pair(transparent, Image.new("RGB", (16, 24), "white"), exif=exif)
        self.assertIsNone(self.score()["summary"]["psnr_db"])

    def test_rejects_missing_extra_and_distorted_pages(self):
        with self.assertRaises(ValueError):
            self.score()
        original = Image.new("RGB", (48, 64))
        self.pair(original, Image.new("RGB", (24, 33)))
        with self.assertRaises(ValueError):
            self.score(24)
        with self.assertRaises(ValueError):
            self.score(0)
        original.save(self.original / "A_1.bin", format="PNG")
        with self.assertRaisesRegex(ValueError, "page set"):
            self.score()

    def test_no_symlink_reads_and_no_sensitive_output_on_error(self):
        image = Image.new("L", (32, 32))
        image.save(self.original / "A_0.bin", format="PNG")
        external = self.original.parent / "private-name.bin"
        image.save(external, format="PNG")
        alias = self.candidate / "A_0.bin"
        alias.symlink_to(external)
        with self.assertRaises(OSError):
            self.score()
        alias.rename(self.candidate / "private-name.bin")
        result = self.run_cli(800)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertNotIn(str(self.candidate), result.stderr)
        self.assertNotIn("private-name", result.stderr)


if __name__ == "__main__":
    unittest.main()
