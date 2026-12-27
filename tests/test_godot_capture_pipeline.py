"""Tests for Godot capture dataset prep, Label Studio import, and --source godot stream."""

from __future__ import annotations

import io
import json
import socket
import tempfile
import threading
import time
import unittest
import zipfile
from pathlib import Path

import numpy as np
import yaml
from PIL import Image

from bridge.detector import WAIT_FOR_FRAME, GodotYoloDetector
from bridge.godot_source import GodotFrameReceiver, encode_jpeg_frame
from bridge.main import BridgeApp, build_arg_parser
from bridge.protocol import validate_detection_packet
from bridge.serial_link import MockSerialLink
from training.prepare_dataset import (
    extract_ls_image_filename,
    import_label_studio_export,
    import_label_studio_json,
    is_ascii_safe_jpg_name,
    is_valid_session_filename,
    validate_raw_dataset,
)
from training.split import check_split_leakage, extract_session_id, run_split


def _make_distinct_jpg(path: Path, seed: int, size: tuple[int, int] = (640, 360)) -> None:
    rng = np.random.default_rng(seed)
    grid = rng.integers(0, 256, size=(8, 8, 3), dtype=np.uint8)
    img = Image.fromarray(grid, mode="RGB").resize(size, Image.NEAREST)
    img.save(path, format="JPEG", quality=90)


def _make_jpeg_bytes(seed: int, size: tuple[int, int] = (640, 360)) -> bytes:
    rng = np.random.default_rng(seed)
    grid = rng.integers(0, 256, size=(8, 8, 3), dtype=np.uint8)
    img = Image.fromarray(grid, mode="RGB").resize(size, Image.NEAREST)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=85)
    return buf.getvalue()


class TestDatasetCaptureAndLabelStudio(unittest.TestCase):
    def test_ascii_and_session_filename_validation(self) -> None:
        self.assertTrue(is_ascii_safe_jpg_name("envA_s01_0001.jpg"))
        self.assertTrue(is_valid_session_filename("envA_s01_0001.jpg"))
        self.assertTrue(is_valid_session_filename("envB_s02_0042.jpg"))
        self.assertTrue(is_valid_session_filename("a1b2c3d4-envC_s04_0010.jpg"))
        self.assertTrue(is_valid_session_filename("deskA_001.jpg"))

        # Reject spaces, Thai characters, non-JPG, or missing session group.
        for bad in [
            "envA s01_0001.jpg",
            "ภาพ_0001.jpg",
            "envA_s01_0001.png",
            "0001.jpg",
            "sub/envA_s01_0001.jpg",
        ]:
            self.assertFalse(is_valid_session_filename(bad), msg=f"Should reject {bad}")

    def test_extract_env_session_ids(self) -> None:
        self.assertEqual(extract_session_id("envA_s01_0001.jpg"), "envA_s01")
        self.assertEqual(extract_session_id("a1b2c3d4-envB_s02_0099.jpg"), "envB_s02")
        self.assertEqual(extract_session_id("roomA_001.jpg"), "roomA")

    def test_validate_raw_dataset_dimensions_and_corrupt_detection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp) / "raw"
            raw.mkdir()
            seed = 500
            for env in ("envA", "envB", "envC"):
                seed += 1
                _make_distinct_jpg(raw / f"{env}_s01_0001.jpg", seed=seed, size=(640, 360))

            report = validate_raw_dataset(raw, expected_size=(640, 360), min_sessions=3)
            self.assertTrue(report["passed"], msg=str(report))
            self.assertEqual(report["total_images"], 3)
            self.assertEqual(report["unique_sessions"], 3)
            self.assertEqual(report["resolutions"], {"640x360": 3})

            # Wrong resolution fails expected_size check.
            _make_distinct_jpg(raw / "envA_s01_0002.jpg", seed=999, size=(320, 240))
            bad_size = validate_raw_dataset(raw, expected_size=(640, 360), min_sessions=3)
            self.assertFalse(bad_size["passed"])
            self.assertEqual(len(bad_size["dimension_errors"]), 1)

            # Corrupt JPEG bytes fail validation.
            (raw / "envA_s01_0002.jpg").write_bytes(b"not-a-valid-jpeg")
            bad_corrupt = validate_raw_dataset(raw, expected_size=(640, 360), min_sessions=3)
            self.assertFalse(bad_corrupt["passed"])
            self.assertIn("envA_s01_0002.jpg", bad_corrupt["corrupt_images"])

    def test_label_studio_local_files_zip_import_and_zero_leakage_split(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()

            # Simulate 12 Godot capture sessions (envA/envB/envC x 4 sessions x 3 frames = 36 images)
            # with 3 empty hard-negative backgrounds (~8.3%).
            seed = 1000
            all_stems: list[str] = []
            for env in ("envA", "envB", "envC"):
                for s_num in range(1, 5):
                    for f_num in range(1, 4):
                        seed += 1
                        stem = f"{env}_s{s_num:02d}_{f_num:04d}"
                        _make_distinct_jpg(raw_dir / f"{stem}.jpg", seed=seed, size=(640, 360))
                        all_stems.append(stem)

            # Build a Label Studio Local Files YOLO export .zip:
            # - empty images/ folder (typical of Local Files exports)
            # - shuffled classes.txt
            # - 8-hex-prefixed label filenames for half the samples, empty/missing for hard negatives
            ls_zip = root / "ls_export.zip"
            with zipfile.ZipFile(ls_zip, "w") as zf:
                zf.writestr("images/", "")
                zf.writestr("classes.txt", "cup\ncell phone\nbottle\n")
                for idx, stem in enumerate(all_stems):
                    if idx % 12 == 0:
                        # Hard negative (empty background -> no boxes)
                        zf.writestr(f"labels/{stem}.txt", "")
                        continue
                    prefix = f"{(0xA0000000 + idx):08x}-" if idx % 2 == 0 else ""
                    src_cls = idx % 3
                    zf.writestr(
                        f"labels/{prefix}{stem}.txt",
                        f"{src_cls} 0.500000 0.500000 0.250000 0.300000\n",
                    )

            imp = import_label_studio_export(ls_zip, raw_dir)
            self.assertTrue(imp["classes_copied"])
            self.assertEqual(imp["images_copied"], 0)
            self.assertEqual(imp["total_images_discovered"], 36)
            self.assertEqual(imp["matched_label_pairs"], 36)

            val_report = validate_raw_dataset(raw_dir, expected_size=(640, 360), min_sessions=12)
            self.assertTrue(val_report["passed"], msg=str(val_report))

            splits_dir = root / "splits"
            yaml_path = root / "data.yaml"
            manifest = run_split(raw_dir, splits_dir, yaml_path, seed=42)

            # All 12 sessions distributed across train/val/test without overlap.
            total_out = sum(manifest["counts"][s]["images"] for s in ("train", "val", "test"))
            self.assertEqual(total_out, 36)
            self.assertGreater(manifest["counts"]["train"]["sessions"], 0)
            self.assertGreater(manifest["counts"]["val"]["sessions"], 0)
            self.assertGreater(manifest["counts"]["test"]["sessions"], 0)

            total_empty = sum(
                manifest["counts"][s]["empty_backgrounds"] for s in ("train", "val", "test")
            )
            self.assertEqual(total_empty, 3)

            # Verify canonical remapping in data.yaml and leakage check pass.
            cfg = yaml.safe_load(yaml_path.read_text(encoding="utf-8"))
            self.assertEqual(cfg["names"], {0: "bottle", 1: "cup", 2: "cell phone"})

            leakage = check_split_leakage(splits_dir, phash_threshold=6)
            self.assertTrue(leakage["passed"], msg=str(leakage))
            self.assertEqual(leakage["session_overlaps"], [])
            self.assertEqual(leakage["near_duplicates"], [])

    def test_import_rejects_unknown_classes_before_writing_raw_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()
            bad_zip = root / "bad_export.zip"
            with zipfile.ZipFile(bad_zip, "w") as zf:
                zf.writestr("classes.txt", "bottle\nspaceship\n")
            with self.assertRaises(ValueError):
                import_label_studio_export(bad_zip, raw_dir)
            self.assertFalse((raw_dir / "classes.txt").exists())

    def test_extract_ls_image_filename_windows_url_encoding(self) -> None:
        self.assertEqual(
            extract_ls_image_filename("/data/local-files/?d=dataset%5Craw%5CenvA_s01_0001.jpg"),
            "envA_s01_0001.jpg",
        )
        self.assertEqual(
            extract_ls_image_filename("/data/local-files/?d=dataset/raw/envB_s02_0010.jpg"),
            "envB_s02_0010.jpg",
        )
        self.assertEqual(
            extract_ls_image_filename("C:\\project\\dataset\\raw\\envC_s03_0005.jpg"),
            "envC_s03_0005.jpg",
        )

    def test_label_studio_json_import_math_empty_bg_and_cancelled(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()
            _make_distinct_jpg(raw_dir / "envA_s01_0001.jpg", seed=1)
            _make_distinct_jpg(raw_dir / "envA_s01_0002.jpg", seed=2)
            _make_distinct_jpg(raw_dir / "envA_s01_0003.jpg", seed=3)

            tasks = [
                {
                    "id": 1,
                    "data": {"image": "/data/local-files/?d=dataset%5Craw%5CenvA_s01_0001.jpg"},
                    "annotations": [
                        {
                            "id": 10,
                            "was_cancelled": True,
                            "result": [
                                {
                                    "type": "rectanglelabels",
                                    "value": {
                                        "x": 1.0,
                                        "y": 1.0,
                                        "width": 5.0,
                                        "height": 5.0,
                                        "rectanglelabels": ["cup"],
                                    },
                                }
                            ],
                        },
                        {
                            "id": 11,
                            "was_cancelled": False,
                            "result": [
                                {
                                    "type": "rectanglelabels",
                                    "value": {
                                        "x": 10.0,
                                        "y": 20.0,
                                        "width": 30.0,
                                        "height": 40.0,
                                        "rectanglelabels": ["bottle"],
                                    },
                                },
                                {
                                    "type": "rectanglelabels",
                                    "value": {
                                        "x": 95.0,
                                        "y": 90.0,
                                        "width": 20.0,
                                        "height": 30.0,
                                        "rectanglelabels": ["cell phone"],
                                    },
                                },
                            ],
                        },
                    ],
                },
                {
                    "id": 2,
                    "data": {"image": "/data/local-files/?d=dataset%5Craw%5CenvA_s01_0002.jpg"},
                    "annotations": [{"id": 12, "was_cancelled": False, "result": []}],
                },
                {
                    "id": 3,
                    "data": {"image": "/data/local-files/?d=dataset%5Craw%5CenvA_s01_0003.jpg"},
                    "annotations": [{"id": 13, "was_cancelled": True, "result": []}],
                },
            ]
            json_file = root / "export.json"
            json_file.write_text(json.dumps(tasks), encoding="utf-8")

            report = import_label_studio_json(json_file, raw_dir)
            self.assertFalse(report["passed"])
            self.assertEqual(report["annotations_imported"], 2)
            self.assertEqual(report["cancelled_annotations_skipped"], 2)
            self.assertEqual(report["empty_background_frames"], 1)
            self.assertEqual(report["missing_annotations"], ["envA_s01_0003.jpg"])
            self.assertEqual(report["missing_raw_images"], ["envA_s01_0003.jpg"])
            self.assertEqual(
                report["class_instance_counts"],
                {"bottle": 1, "cup": 0, "cell phone": 1},
            )

            # Check YOLO coordinate math + safe [0, 1] clamping.
            lbl1 = (raw_dir / "labels" / "envA_s01_0001.txt").read_text(encoding="utf-8").splitlines()
            self.assertEqual(
                lbl1,
                [
                    "0 0.250000 0.400000 0.300000 0.400000",
                    "2 1.000000 1.000000 0.200000 0.300000",
                ],
            )
            # Empty background frame produces an empty .txt file.
            lbl2_path = raw_dir / "labels" / "envA_s01_0002.txt"
            self.assertTrue(lbl2_path.is_file())
            self.assertEqual(lbl2_path.read_text(encoding="utf-8"), "")
            # Cancelled-only task does not get a fabricated label file.
            self.assertFalse((raw_dir / "labels" / "envA_s01_0003.txt").exists())

    def test_label_studio_json_rejects_unknown_label_before_writing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()
            _make_distinct_jpg(raw_dir / "envA_s01_0001.jpg", seed=9)
            bad_json = root / "bad.json"
            bad_json.write_text(
                json.dumps(
                    [
                        {
                            "id": 1,
                            "data": {"image": "/data/local-files/?d=dataset%5Craw%5CenvA_s01_0001.jpg"},
                            "annotations": [
                                {
                                    "was_cancelled": False,
                                    "result": [
                                        {
                                            "type": "rectanglelabels",
                                            "value": {
                                                "x": 10,
                                                "y": 10,
                                                "width": 20,
                                                "height": 20,
                                                "rectanglelabels": ["laptop"],
                                            },
                                        }
                                    ],
                                }
                            ],
                        }
                    ]
                ),
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                import_label_studio_json(bad_json, raw_dir)
            self.assertFalse((raw_dir / "labels" / "envA_s01_0001.txt").exists())


class TestGodotLiveFrameStream(unittest.TestCase):
    def test_cli_arg_parser_supports_godot_source(self) -> None:
        args = build_arg_parser().parse_args(
            ["--source", "godot", "--godot-frame-host", "127.0.0.1", "--godot-frame-port", "5099"]
        )
        self.assertEqual(args.source, "godot")
        self.assertEqual(args.godot_frame_host, "127.0.0.1")
        self.assertEqual(args.godot_frame_port, 5099)

    def test_godot_tcp_frame_receiver_and_reconnect(self) -> None:
        with GodotFrameReceiver(host="127.0.0.1", port=0) as rx:
            # Connection 1 sends a 640x360 JPEG frame.
            with socket.create_connection(("127.0.0.1", rx.port), timeout=2.0) as client:
                client.sendall(encode_jpeg_frame(_make_jpeg_bytes(11, (640, 360))))
                frame1 = rx.read_latest_frame(timeout=1.5)
                self.assertIsNotNone(frame1)
                assert frame1 is not None
                self.assertEqual(frame1.shape, (360, 640, 3))

            # Connection 2 after reconnect also works cleanly.
            with socket.create_connection(("127.0.0.1", rx.port), timeout=2.0) as client2:
                client2.sendall(encode_jpeg_frame(_make_jpeg_bytes(22, (640, 360))))
                frame2 = rx.read_latest_frame(timeout=1.5)
                self.assertIsNotNone(frame2)
                assert frame2 is not None
                self.assertEqual(frame2.shape, (360, 640, 3))
            self.assertGreaterEqual(rx.frames_received, 2)

    def test_end_to_end_godot_frame_to_bridge_udp_and_serial(self) -> None:
        hud_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        hud_sock.bind(("127.0.0.1", 0))
        hud_sock.settimeout(1.0)
        hud_port = hud_sock.getsockname()[1]

        seen_shapes: list[tuple[int, ...]] = []

        def fake_predictor(frame: np.ndarray) -> list[dict]:
            seen_shapes.append(tuple(frame.shape))
            return [{"cls": "cup", "conf": 0.91, "x": 0.5, "y": 0.5, "w": 0.25, "h": 0.35}]

        detector = GodotYoloDetector(
            host="127.0.0.1",
            port=0,
            frame_timeout=0.05,
            predictor=fake_predictor,
        )
        serial_sink = MockSerialLink()
        app = BridgeApp(
            detector=detector,
            serial_link=serial_sink,
            host="127.0.0.1",
            send_port=hud_port,
            recv_port=0,
            fps=60.0,
        )

        try:
            detector.start()
            app.start()

            # Before Godot connects: WAIT_FOR_FRAME keeps bridge alive without sending UDP.
            self.assertIs(detector.next_detections(), WAIT_FOR_FRAME)
            self.assertTrue(app.step())
            self.assertEqual(app.frames_sent, 0)

            # Stream a real JPEG frame from a simulated Godot StreamPeerTCP client.
            def send_one_frame() -> None:
                with socket.create_connection(("127.0.0.1", detector.port), timeout=2.0) as cli:
                    cli.sendall(encode_jpeg_frame(_make_jpeg_bytes(77, (640, 360))))
                    time.sleep(0.15)

            sender = threading.Thread(target=send_one_frame, daemon=True)
            sender.start()

            deadline = time.monotonic() + 2.0
            while app.frames_sent == 0 and time.monotonic() < deadline:
                self.assertTrue(app.step())
            sender.join(timeout=2.0)

            self.assertEqual(app.frames_sent, 1)
            self.assertEqual(seen_shapes, [(360, 640, 3)])

            raw, _ = hud_sock.recvfrom(4096)
            pkt = json.loads(raw.decode("utf-8"))
            validate_detection_packet(pkt)
            self.assertEqual(pkt["detections"][0]["cls"], "cup")

            # Simulated HUD sends lock -> hit -> idle back to bridge -> serial.
            bridge_recv = ("127.0.0.1", app.recv_port)
            for ev in (
                {"v": 1, "event": "lock", "cls": "cup"},
                {"v": 1, "event": "hit", "cls": "cup"},
                {"v": 1, "event": "idle", "cls": ""},
            ):
                hud_sock.sendto(json.dumps(ev).encode("utf-8"), bridge_recv)
            time.sleep(0.05)
            app.poll_events()
            self.assertEqual(serial_sink.sent, ["LOCK\n", "HIT\n", "IDLE\n"])
        finally:
            app.stop()
            hud_sock.close()


if __name__ == "__main__":
    unittest.main()
