"""YOLO26 model loading test — skips cleanly with explicit reason when unavailable."""

from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path


class TestModelLoading(unittest.TestCase):
    def test_yolo26n_weights_load(self) -> None:
        if importlib.util.find_spec("ultralytics") is None:
            raise unittest.SkipTest(
                "NOT VERIFIED: 'ultralytics' is not installed in this Python environment."
            )

        weights_candidates = [
            Path("yolo26n.pt"),
            Path("training/runs/yolo26n_custom/weights/best.pt"),
        ]
        found = next((p for p in weights_candidates if p.is_file()), None)
        if found is None:
            raise unittest.SkipTest(
                "NOT VERIFIED: No local YOLO26 weights file found (yolo26n.pt or best.pt); "
                "skipping to avoid unintended network downloads during unit tests."
            )

        from ultralytics import YOLO  # type: ignore[import-untyped]

        model = YOLO(str(found))
        self.assertIsNotNone(model.names)
        self.assertGreater(len(model.names), 0)


if __name__ == "__main__":
    unittest.main()
