"""Session-level split and perceptual-hash leakage detection tests."""

from __future__ import annotations

import shutil
import tempfile
import unittest
from pathlib import Path

import numpy as np
import yaml
from PIL import Image

from training.split import (
    check_split_leakage,
    compute_dhash,
    extract_session_id,
    hamming_distance,
    run_split,
)


def _make_distinct_image(path: Path, seed: int) -> None:
    """Create a synthetic image with a distinct spatial pattern per seed."""
    rng = np.random.default_rng(seed)
    # Use coarse random blocks + gradient so each image has a unique dHash
    grid = rng.integers(0, 256, size=(8, 8, 3), dtype=np.uint8)
    img = Image.fromarray(grid, mode="RGB").resize((128, 96), Image.NEAREST)
    img.save(path, format="JPEG", quality=92)


class TestSplitAndLeakage(unittest.TestCase):
    def test_extract_session_id_handles_label_studio_prefix(self) -> None:
        self.assertEqual(extract_session_id("roomA_001.jpg"), "roomA")
        self.assertEqual(extract_session_id("a1b2c3d4-roomA_001.jpg"), "roomA")
        self.assertEqual(extract_session_id("ABCDEF12-desk2_frame05.png"), "desk2")

    def test_session_split_determinism_remap_and_phash_leakage(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            img_dir = raw_dir / "images"
            lbl_dir = raw_dir / "labels"
            img_dir.mkdir(parents=True)
            lbl_dir.mkdir(parents=True)

            # Shuffled classes.txt to verify canonical remap: bottle=0, cup=1, cell phone=2
            (raw_dir / "classes.txt").write_text("cell phone\nbottle\ncup\n", encoding="utf-8")

            # 10 distinct capture sessions, 3 images each (30 images total, ~10% empty backgrounds)
            img_seed = 100
            for s_idx in range(10):
                sess = f"sess{s_idx:02d}"
                for f_idx in range(3):
                    img_seed += 1
                    prefix = f"{img_seed:08x}-" if f_idx == 0 else ""
                    stem = f"{prefix}{sess}_{f_idx:03d}"
                    _make_distinct_image(img_dir / f"{stem}.jpg", seed=img_seed)
                    if f_idx == 2 and s_idx < 3:
                        # Empty background (no label file)
                        continue
                    src_cls = (s_idx + f_idx) % 3
                    (lbl_dir / f"{stem}.txt").write_text(
                        f"{src_cls} 0.500000 0.500000 0.300000 0.400000\n",
                        encoding="utf-8",
                    )

            out_a = root / "splits_a"
            yaml_a = root / "data_a.yaml"
            manifest_a = run_split(raw_dir, out_a, yaml_a, seed=42)

            out_b = root / "splits_b"
            yaml_b = root / "data_b.yaml"
            manifest_b = run_split(raw_dir, out_b, yaml_b, seed=42)

            # Deterministic split with fixed seed
            self.assertEqual(manifest_a["sessions"], manifest_b["sessions"])
            self.assertEqual(
                sum(manifest_a["counts"][s]["images"] for s in ("train", "val", "test")),
                30,
            )
            self.assertGreater(manifest_a["counts"]["train"]["images"], 0)
            self.assertGreater(manifest_a["counts"]["val"]["images"], 0)
            self.assertGreater(manifest_a["counts"]["test"]["images"], 0)

            # Canonical data.yaml names
            data_cfg = yaml.safe_load(yaml_a.read_text(encoding="utf-8"))
            self.assertEqual(data_cfg["names"], {0: "bottle", 1: "cup", 2: "cell phone"})

            # Clean split passes session + perceptual-hash leakage check
            clean_report = check_split_leakage(out_a, phash_threshold=6)
            self.assertTrue(clean_report["passed"], msg=str(clean_report))
            self.assertEqual(clean_report["session_overlaps"], [])
            self.assertEqual(clean_report["near_duplicates"], [])

            # Inject a near-duplicate image under a DIFFERENT session name into val -> pHash catches it!
            train_img = sorted((out_a / "train" / "images").glob("*.jpg"))[0]
            leaked_val_img = out_a / "val" / "images" / "differentSess_999.jpg"
            shutil.copy2(train_img, leaked_val_img)
            self.assertEqual(hamming_distance(compute_dhash(train_img), compute_dhash(leaked_val_img)), 0)

            leaked_report = check_split_leakage(out_a, phash_threshold=6)
            self.assertFalse(leaked_report["passed"])
            self.assertGreaterEqual(len(leaked_report["near_duplicates"]), 1)

            # Also verify session overlap detection
            leaked_val_img.unlink()
            overlap_img = out_a / "val" / "images" / train_img.name
            _make_distinct_image(overlap_img, seed=99999)
            overlap_report = check_split_leakage(out_a, phash_threshold=6)
            self.assertFalse(overlap_report["passed"])
            self.assertGreaterEqual(len(overlap_report["session_overlaps"]), 1)


if __name__ == "__main__":
    unittest.main()
