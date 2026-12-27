"""Unit tests for training evaluation COCO mapping and top-30 error contact sheet."""

from __future__ import annotations

import os
import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image
import yaml

from training.errors import _resolve_split_paths, build_error_contact_sheet, score_image_errors
from training.eval import (
    CLASS_NAMES,
    COCO_TO_DATASET,
    DATASET_TO_COCO,
    _prepare_coco_temp_dataset,
    build_parser as build_eval_parser,
    map_coco_id,
    remap_label_line_to_coco,
    resolve_split_paths,
)
from training.split import run_split
from training.train import build_parser as build_train_parser


class TestTrainingHelpers(unittest.TestCase):
    def test_coco_mapping_matches_contract(self) -> None:
        self.assertEqual(CLASS_NAMES, ["bottle", "cup", "cell phone"])
        self.assertEqual(COCO_TO_DATASET, {39: 0, 41: 1, 67: 2})
        self.assertEqual(DATASET_TO_COCO, {0: 39, 1: 41, 2: 67})
        self.assertEqual(map_coco_id(39), 0)
        self.assertEqual(map_coco_id(41), 1)
        self.assertEqual(map_coco_id(67), 2)
        self.assertIsNone(map_coco_id(0))
        self.assertEqual(
            remap_label_line_to_coco("2 0.5 0.5 0.2 0.3"),
            "67 0.5 0.5 0.2 0.3",
        )

    def test_baseline_coco_temp_yaml_has_train_val_test_keys(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            img_dir = root / "src_images"
            lbl_dir = root / "src_labels"
            tmp_out = root / "coco_tmp"
            img_dir.mkdir()
            lbl_dir.mkdir()

            img_path = img_dir / "s1_001.jpg"
            Image.new("RGB", (64, 64), color=(10, 20, 30)).save(img_path)
            (lbl_dir / "s1_001.txt").write_text("0 0.5 0.5 0.2 0.3\n1 0.3 0.4 0.1 0.2\n", encoding="utf-8")

            coco_yaml = _prepare_coco_temp_dataset(
                images=[img_path],
                labels_dir=lbl_dir,
                model_names={39: "bottle", 41: "cup", 67: "cell phone"},
                tmp_root=tmp_out,
            )
            cfg = yaml.safe_load(coco_yaml.read_text(encoding="utf-8"))
            self.assertIn("train", cfg)
            self.assertIn("val", cfg)
            self.assertIn("test", cfg)
            remapped_lbl = (tmp_out / "test" / "labels" / "s1_001.txt").read_text(encoding="utf-8").splitlines()
            self.assertEqual(remapped_lbl, ["39 0.5 0.5 0.2 0.3", "41 0.3 0.4 0.1 0.2"])

    def test_error_scoring_and_contact_sheet_render(self) -> None:
        perfect = score_image_errors(
            gt_boxes=[{"cls": 1, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
            pred_boxes=[{"cls": "cup", "conf": 0.9, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
        )
        self.assertEqual(perfect["tp"], 1)
        self.assertEqual(perfect["severity"], 0.0)

        fn_case = score_image_errors(
            gt_boxes=[{"cls": 0, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
            pred_boxes=[],
        )
        self.assertEqual(fn_case["fn"], 1)
        self.assertEqual(fn_case["primary_cause"], "false_negative")
        self.assertGreater(fn_case["severity"], 0.0)

        conf_case = score_image_errors(
            gt_boxes=[{"cls": 0, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
            pred_boxes=[{"cls": 1, "conf": 0.85, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
        )
        self.assertEqual(conf_case["class_confusion"], 1)
        self.assertEqual(conf_case["primary_cause"], "class_confusion")

        with tempfile.TemporaryDirectory() as tmp:
            img_path = Path(tmp) / "sample_001.jpg"
            Image.new("RGB", (160, 120), color=(40, 80, 120)).save(img_path)
            sheet_path = Path(tmp) / "contact_sheet.png"
            out = build_error_contact_sheet(
                records=[
                    {
                        "image_path": str(img_path),
                        "filename": "sample_001.jpg",
                        "primary_cause": conf_case["primary_cause"],
                        "severity": conf_case["severity"],
                        "gt_boxes": [{"cls": 0, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
                        "pred_boxes": [{"cls": 1, "conf": 0.85, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}],
                    }
                ],
                output_path=sheet_path,
                cols=2,
            )
            self.assertTrue(out.is_file())
            with Image.open(out) as rendered:
                self.assertGreater(rendered.width, 0)
                self.assertGreater(rendered.height, 0)

    def test_split_data_yaml_compatible_with_eval_and_errors_resolvers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()
            labels_dir = raw_dir / "labels"
            labels_dir.mkdir()

            seed = 10
            for env in ("envA", "envB", "envC"):
                for sess_idx in (1, 2):
                    seed += 1
                    stem = f"{env}_s{sess_idx:02d}_0001"
                    rng = np.random.default_rng(seed)
                    grid = rng.integers(0, 256, size=(8, 8, 3), dtype=np.uint8)
                    Image.fromarray(grid, mode="RGB").resize((64, 64), Image.NEAREST).save(
                        raw_dir / f"{stem}.jpg", format="JPEG"
                    )
                    (labels_dir / f"{stem}.txt").write_text(
                        "0 0.500000 0.500000 0.300000 0.400000\n", encoding="utf-8"
                    )

            splits_dir = root / "dataset" / "splits"
            yaml_path = root / "dataset" / "data.yaml"
            run_split(raw_dir, splits_dir, yaml_path, seed=42)

            for split in ("train", "val", "test"):
                eval_imgs, eval_lbls = resolve_split_paths(yaml_path, split=split)
                err_imgs, err_lbls = _resolve_split_paths(yaml_path, split=split)
                self.assertEqual(eval_imgs, err_imgs)
                self.assertEqual(eval_lbls, err_lbls)
                self.assertTrue(eval_imgs.is_dir())
                self.assertTrue(eval_lbls.is_dir())

    def test_rtx4050_and_windows_safe_training_eval_defaults(self) -> None:
        expected_workers = 0 if os.name == "nt" else 4
        train_args = build_train_parser().parse_args([])
        self.assertEqual(train_args.imgsz, 640)
        self.assertEqual(train_args.batch, 8)
        self.assertEqual(train_args.save_period, 5)
        self.assertEqual(train_args.workers, expected_workers)

        eval_args = build_eval_parser().parse_args(["--baseline"])
        self.assertEqual(eval_args.imgsz, 640)
        self.assertEqual(eval_args.batch, 8)
        self.assertEqual(eval_args.workers, expected_workers)


if __name__ == "__main__":
    unittest.main()
