"""YOLO26 dataset splitting, training, evaluation, and error analysis utilities."""

CLASS_NAMES = ["bottle", "cup", "cell phone"]
COCO_TO_DATASET = {39: 0, 41: 1, 67: 2}
DATASET_TO_COCO = {0: 39, 1: 41, 2: 67}

__all__ = ["CLASS_NAMES", "COCO_TO_DATASET", "DATASET_TO_COCO"]
