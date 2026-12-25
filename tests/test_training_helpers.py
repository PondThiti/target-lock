"""Unit tests for training evaluation COCO mapping and top-30 error contact sheet."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from PIL import Image
import yaml

from training.errors import build_error_contact_sheet, score_image_errors
from training.eval import (
    CLASS_NAMES,
    COCO_TO_DATASET,
    DATASET_TO_COCO,
    _prepare_coco_temp_dataset,
    map_coco_id,
    remap_label_line_to_coco,
)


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


if __name__ == "__main__":
    unittest.main()
