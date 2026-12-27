"""Detection sources: deterministic MockDetector and lazy-loaded YoloDetector."""

from __future__ import annotations

import logging
from typing import Any, Callable, Iterator, Mapping, Sequence

from .godot_source import (
    DEFAULT_GODOT_FRAME_HOST,
    DEFAULT_GODOT_FRAME_PORT,
    GodotFrameReceiver,
)
from .protocol import VALID_CLASSES

logger = logging.getLogger(__name__)

WAIT_FOR_FRAME: Any = object()

COCO_CLASS_MAP: dict[int, str] = {
    39: "bottle",
    41: "cup",
    67: "cell phone",
}

PROJECT_CLASS_MAP: dict[int, str] = {
    0: "bottle",
    1: "cup",
    2: "cell phone",
}

_VALID_CLASS_SET = frozenset(VALID_CLASSES)


def parse_source(source: int | str) -> int | str:
    """Convert numeric camera strings like '0' into integer device indices."""
    if isinstance(source, int):
        return source
    if isinstance(source, str):
        stripped = source.strip()
        if stripped.isdigit():
            return int(stripped)
        return stripped
    raise TypeError(f"Unsupported video source type: {type(source).__name__}")


def _clamp01(value: float) -> float:
    if value <= 0.0:
        return 0.0
    if value >= 1.0:
        return 1.0
    return float(value)


def normalize_xyxy_box(
    x1: float,
    y1: float,
    x2: float,
    y2: float,
    img_w: int,
    img_h: int,
) -> tuple[float, float, float, float]:
    """Convert pixel xyxy box to normalized center (x, y, w, h) in [0.0, 1.0]."""
    if img_w <= 0 or img_h <= 0:
        raise ValueError(f"Image dimensions must be positive, got ({img_w}, {img_h})")

    cx1 = max(0.0, min(float(img_w), float(x1)))
    cy1 = max(0.0, min(float(img_h), float(y1)))
    cx2 = max(cx1, min(float(img_w), float(x2)))
    cy2 = max(cy1, min(float(img_h), float(y2)))

    w = _clamp01((cx2 - cx1) / float(img_w))
    h = _clamp01((cy2 - cy1) / float(img_h))
    x = _clamp01(((cx1 + cx2) * 0.5) / float(img_w))
    y = _clamp01(((cy1 + cy2) * 0.5) / float(img_h))
    return (x, y, w, h)


def map_class_name(
    cls_id: int,
    model_names: Mapping[int, str] | Sequence[str] | None = None,
) -> str | None:
    """Map YOLO class IDs to project class names, filtering out non-target classes."""
    if model_names is None:
        return COCO_CLASS_MAP.get(cls_id)

    if len(model_names) == 80:
        return COCO_CLASS_MAP.get(cls_id)

    raw_name: str | None = None
    if isinstance(model_names, Mapping):
        raw_name = model_names.get(cls_id)
    elif 0 <= cls_id < len(model_names):
        raw_name = model_names[cls_id]

    if not isinstance(raw_name, str):
        return None

    normalized = raw_name.strip().lower()
    if normalized in _VALID_CLASS_SET:
        return normalized
    return None


class MockDetector:
    """Deterministic detector cycling through bottle, cup, and cell phone."""

    def __init__(
        self,
        dwell_frames: int = 60,
        conf: float = 0.92,
        box_w: float = 0.3,
        box_h: float = 0.3,
    ) -> None:
        if dwell_frames < 1:
            raise ValueError("dwell_frames must be >= 1")
        self.dwell_frames: int = dwell_frames
        self.conf: float = _clamp01(conf)
        self.box_w: float = _clamp01(box_w)
        self.box_h: float = _clamp01(box_h)
        self._frame_idx: int = 0

    def next_detections(self) -> list[dict[str, Any]]:
        cls_idx = (self._frame_idx // self.dwell_frames) % len(VALID_CLASSES)
        cls_name = VALID_CLASSES[cls_idx]
        self._frame_idx += 1
        return [
            {
                "cls": cls_name,
                "conf": self.conf,
                "x": 0.5,
                "y": 0.5,
                "w": self.box_w,
                "h": self.box_h,
            }
        ]

    def close(self) -> None:
        return None

    def __iter__(self) -> Iterator[list[dict[str, Any]]]:
        return self

    def __next__(self) -> list[dict[str, Any]]:
        return self.next_detections()

    def __enter__(self) -> MockDetector:
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()


class YoloDetector:
    """OpenCV + Ultralytics YOLO detector emitting normalized project detections."""

    def __init__(
        self,
        source: int | str = 0,
        weights: str = "yolo26n.pt",
        conf: float = 0.25,
        imgsz: int = 640,
    ) -> None:
        self.source: int | str = parse_source(source)
        self.weights: str = weights
        self.conf: float = float(conf)
        self.imgsz: int = int(imgsz)
        self._cap: Any | None = None
        self._model: Any | None = None

    def _ensure_open(self) -> None:
        if self._model is None:
            from ultralytics import YOLO  # type: ignore[import-untyped]

            self._model = YOLO(self.weights)

        if self._cap is None:
            import cv2

            cap = cv2.VideoCapture(self.source)
            if not cap.isOpened():
                cap.release()
                raise RuntimeError(f"Failed to open video source: {self.source!r}")
            self._cap = cap

    def _predict_frame(self, frame: Any) -> list[dict[str, Any]]:
        assert self._model is not None
        img_h, img_w = frame.shape[:2]
        results = self._model.predict(
            source=frame,
            conf=self.conf,
            imgsz=self.imgsz,
            verbose=False,
        )
        if not results or results[0].boxes is None:
            return []

        boxes = results[0].boxes
        model_names = getattr(results[0], "names", None) or getattr(
            self._model, "names", None
        )

        xyxy_rows = boxes.xyxy.tolist()
        conf_rows = boxes.conf.tolist()
        cls_rows = boxes.cls.tolist()

        detections: list[dict[str, Any]] = []
        for (x1, y1, x2, y2), score, cls_raw in zip(xyxy_rows, conf_rows, cls_rows):
            cls_name = map_class_name(int(cls_raw), model_names)
            if cls_name is None:
                continue
            x, y, w, h = normalize_xyxy_box(x1, y1, x2, y2, img_w, img_h)
            detections.append(
                {
                    "cls": cls_name,
                    "conf": round(_clamp01(float(score)), 4),
                    "x": round(x, 4),
                    "y": round(y, 4),
                    "w": round(w, 4),
                    "h": round(h, 4),
                }
            )
        return detections

    def next_detections(self) -> list[dict[str, Any]] | None:
        self._ensure_open()
        assert self._cap is not None

        ok, frame = self._cap.read()
        if not ok or frame is None:
            return None

        return self._predict_frame(frame)

    def close(self) -> None:
        if self._cap is not None:
            try:
                self._cap.release()
            finally:
                self._cap = None

    def __iter__(self) -> Iterator[list[dict[str, Any]]]:
        return self

    def __next__(self) -> list[dict[str, Any]]:
        detections = self.next_detections()
        if detections is None:
            raise StopIteration
        return detections

    def __enter__(self) -> YoloDetector:
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()


class GodotYoloDetector:
    """Live detector consuming clean JPEG frames streamed from Godot 4 over TCP."""

    def __init__(
        self,
        host: str = DEFAULT_GODOT_FRAME_HOST,
        port: int = DEFAULT_GODOT_FRAME_PORT,
        weights: str = "yolo26n.pt",
        conf: float = 0.25,
        imgsz: int = 640,
        frame_timeout: float = 0.05,
        predictor: Callable[[Any], list[dict[str, Any]]] | None = None,
    ) -> None:
        self.host: str = host
        self.weights: str = weights
        self.conf: float = float(conf)
        self.imgsz: int = int(imgsz)
        self.frame_timeout: float = float(frame_timeout)
        self._predictor = predictor
        self._receiver = GodotFrameReceiver(host=host, port=port)
        self._yolo_helper: YoloDetector | None = None

    @property
    def port(self) -> int:
        return self._receiver.port

    @property
    def frames_received(self) -> int:
        return self._receiver.frames_received

    def start(self) -> None:
        self._receiver.start()

    def _ensure_open(self) -> None:
        self._receiver.start()
        if self._predictor is None and self._yolo_helper is None:
            from ultralytics import YOLO  # type: ignore[import-untyped]

            helper = YoloDetector(
                source=0,
                weights=self.weights,
                conf=self.conf,
                imgsz=self.imgsz,
            )
            helper._model = YOLO(self.weights)
            self._yolo_helper = helper
            logger.info("YOLO model ready: %s (conf=%.2f)", self.weights, self.conf)

    def next_detections(self) -> Any:
        self._ensure_open()
        frame = self._receiver.read_latest_frame(timeout=self.frame_timeout)
        if frame is None:
            return WAIT_FOR_FRAME
        if self._predictor is not None:
            return self._predictor(frame)
        assert self._yolo_helper is not None
        return self._yolo_helper._predict_frame(frame)

    def close(self) -> None:
        self._receiver.close()

    def __enter__(self) -> GodotYoloDetector:
        self.start()
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()
