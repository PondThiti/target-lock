"""Verify the captured `dataset/raw_aerial/` dataset and generate visual preview sheets.

Produces:
- `results/aerial_dataset_preview.png`: 4x4 contact sheet (16 representative frames with
  filename + category headers across both Fortress and NYC sessions).
- `results/aerial_closeups.png`: 2x2 high-clarity studio closeup sheet of `drone.glb` and
  `missile.glb` from front-3/4 and side profiles.
"""

from __future__ import annotations

import json
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from training.split import compute_dhash, extract_session_id, hamming_distance  # noqa: E402

RAW_AERIAL_DIR = REPO_ROOT / "dataset" / "raw_aerial"
RESULTS_DIR = REPO_ROOT / "results"
MANIFEST_PATH = RESULTS_DIR / "aerial_capture_manifest.json"
CLOSEUP_RAW_DIR = RESULTS_DIR / "aerial_closeup_raw"
PREVIEW_SHEET_PATH = RESULTS_DIR / "aerial_dataset_preview.png"
CLOSEUPS_SHEET_PATH = RESULTS_DIR / "aerial_closeups.png"


def _load_font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = [
        r"C:\Windows\Fonts\consolab.ttf",
        r"C:\Windows\Fonts\segoeui.ttf",
        r"C:\Windows\Fonts\arial.ttf",
    ]
    for fp in candidates:
        if Path(fp).exists():
            try:
                return ImageFont.truetype(fp, size)
            except OSError:
                continue
    return ImageFont.load_default()


def verify_dataset() -> dict[str, Any]:
    if not RAW_AERIAL_DIR.is_dir():
        raise FileNotFoundError(f"Missing aerial dataset directory: {RAW_AERIAL_DIR}")

    jpgs = sorted(p for p in RAW_AERIAL_DIR.iterdir() if p.is_file() and p.suffix.lower() == ".jpg")
    txts = sorted(p for p in RAW_AERIAL_DIR.iterdir() if p.is_file() and p.suffix.lower() == ".txt")
    if txts:
        raise AssertionError(f"Found {len(txts)} unexpected .txt files in {RAW_AERIAL_DIR}; must have 0 fake labels.")
    if len(jpgs) != 200:
        raise AssertionError(f"Expected exactly 200 .jpg files in {RAW_AERIAL_DIR}, found {len(jpgs)}.")

    session_counts: Counter[str] = Counter()
    session_hashes: dict[str, list[tuple[str, int]]] = defaultdict(list)
    stds: list[float] = []
    bad_files: list[str] = []

    for p in jpgs:
        sess = extract_session_id(p.name)
        session_counts[sess] += 1
        with Image.open(p) as img:
            if img.size != (640, 360) or img.mode != "RGB":
                bad_files.append(f"{p.name}: size={img.size} mode={img.mode}")
            arr = np.asarray(img, dtype=np.float32)
            std_val = float(arr.std())
            stds.append(std_val)
            if std_val <= 5.0:
                bad_files.append(f"{p.name}: low std={std_val:.2f}")
        session_hashes[sess].append((p.name, compute_dhash(p)))

    if bad_files:
        raise AssertionError(f"Invalid images found ({len(bad_files)}): {bad_files[:5]}")

    # Check cross-session near-duplicate rate at dHash <= 6 (same threshold as training/split.py)
    sess_names = sorted(session_hashes.keys())
    near_dups = 0
    min_cross_dist = 64
    for i, sa in enumerate(sess_names):
        for sb in sess_names[i + 1 :]:
            for _fa, ha in session_hashes[sa]:
                for _fb, hb in session_hashes[sb]:
                    d = hamming_distance(ha, hb)
                    if d < min_cross_dist:
                        min_cross_dist = d
                    if d <= 6:
                        near_dups += 1

    report = {
        "total_jpg": len(jpgs),
        "total_txt": len(txts),
        "resolution": "640x360",
        "sessions": dict(sorted(session_counts.items())),
        "session_count": len(session_counts),
        "std_min": round(min(stds), 2),
        "std_mean": round(float(np.mean(stds)), 2),
        "std_max": round(max(stds), 2),
        "cross_session_min_dhash": int(min_cross_dist),
        "cross_session_near_dups_le6": int(near_dups),
    }
    return report


def build_dataset_preview_sheet() -> Path:
    if not MANIFEST_PATH.exists():
        raise FileNotFoundError(f"Missing capture manifest: {MANIFEST_PATH}")
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    images: list[dict[str, Any]] = manifest["images"]

    # Pick 16 representative frames (4x4 grid):
    # Row 0: Fortress solo drone (s01, s04), Fortress solo missile (s02, s03)
    # Row 1: Fortress both (s01, s02), Fortress empty BG (s03, s04)
    # Row 2: NYC solo drone (s01, s02), NYC solo missile (s03, s04)
    # Row 3: NYC both (s02, s04), NYC empty BG (s01, s03)
    selection_plan = [
        ("fortress_s01", "drone", 0),
        ("fortress_s04", "drone", 1),
        ("fortress_s02", "missile", 0),
        ("fortress_s03", "missile", 1),
        ("fortress_s01", "both", 0),
        ("fortress_s02", "both", 1),
        ("fortress_s03", "empty", 0),
        ("fortress_s04", "empty", 0),
        ("nyc_s01", "drone", 0),
        ("nyc_s02", "drone", 1),
        ("nyc_s03", "missile", 0),
        ("nyc_s04", "missile", 1),
        ("nyc_s02", "both", 0),
        ("nyc_s04", "both", 1),
        ("nyc_s01", "empty", 0),
        ("nyc_s03", "empty", 0),
    ]

    grouped: dict[tuple[str, str], list[dict[str, Any]]] = defaultdict(list)
    for item in images:
        grouped[(item["session"], item["composition"])].append(item)

    chosen: list[dict[str, Any]] = []
    for sess, comp, pick_idx in selection_plan:
        bucket = grouped[(sess, comp)]
        if not bucket:
            raise RuntimeError(f"No frames found for ({sess}, {comp})")
        chosen.append(bucket[min(pick_idx, len(bucket) - 1)])

    tile_w, tile_h = 448, 252
    header_h = 30
    pad = 12
    title_h = 54
    cols, rows = 4, 4

    canvas_w = pad + cols * (tile_w + pad)
    canvas_h = title_h + pad + rows * (tile_h + header_h + pad)
    sheet = Image.new("RGB", (canvas_w, canvas_h), (14, 18, 26))
    draw = ImageDraw.Draw(sheet)

    title_font = _load_font(22)
    sub_font = _load_font(14)
    cell_font = _load_font(13)

    counts = manifest["counts"]
    title = (
        f"AERIAL DATASET PREVIEW (4x4 SAMPLE OF {manifest['total_images']} CLEAN 640x360 FRAMES)  |  "
        f"DRONE: {counts['drone']}  MISSILE: {counts['missile']}  BOTH: {counts['both']}  EMPTY BG: {counts['empty']}"
    )
    draw.rectangle([0, 0, canvas_w, title_h], fill=(20, 28, 42))
    draw.line([(0, title_h - 1), (canvas_w, title_h - 1)], fill=(42, 196, 232), width=2)
    draw.text((pad + 4, 15), title, fill=(226, 244, 255), font=title_font)

    tag_colors = {
        "drone": (244, 184, 34),
        "missile": (240, 86, 62),
        "both": (52, 224, 148),
        "empty": (140, 168, 192),
    }

    resampling = getattr(Image, "Resampling", Image).LANCZOS
    for idx, item in enumerate(chosen):
        r = idx // cols
        c = idx % cols
        x0 = pad + c * (tile_w + pad)
        y0 = title_h + pad + r * (tile_h + header_h + pad)

        comp = str(item["composition"])
        col = tag_colors.get(comp, (200, 220, 240))

        draw.rectangle([x0, y0, x0 + tile_w, y0 + header_h], fill=(24, 32, 46))
        draw.rectangle([x0, y0, x0 + 6, y0 + header_h], fill=col)

        tag = comp.upper() if comp != "both" else "DRONE + MISSILE"
        label = f"{item['filename']}   [{tag}]"
        draw.text((x0 + 14, y0 + 7), label, fill=(235, 245, 255), font=cell_font)

        img_path = RAW_AERIAL_DIR / item["filename"]
        with Image.open(img_path) as im:
            resized = im.resize((tile_w, tile_h), resampling)
            sheet.paste(resized, (x0, y0 + header_h))

        draw.rectangle(
            [x0, y0, x0 + tile_w, y0 + header_h + tile_h],
            outline=(56, 84, 108),
            width=1,
        )

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    sheet.save(PREVIEW_SHEET_PATH, "PNG")
    return PREVIEW_SHEET_PATH


def build_closeups_sheet() -> Path:
    specs = [
        ("closeup_drone_front34.png", "DRONE.GLB  —  FRONT 3/4 VIEW (~0.66m X-Frame, Optical Lens, Rotor Guards, LEDs)"),
        ("closeup_drone_side.png", "DRONE.GLB  —  SIDE PROFILE (Battery Strap, GPS Puck, Skids, Rotor Ducts)"),
        ("closeup_missile_front34.png", "MISSILE.GLB  —  FRONT 3/4 VIEW (2.05m Ogive Red Nose, Stripes, 4 Delta Wings)"),
        ("closeup_missile_side.png", "MISSILE.GLB  —  SIDE PROFILE (Seeker Tip, Warning Bands, Fins, Thruster Nozzle)"),
    ]

    tile_w, tile_h = 720, 405
    header_h = 34
    pad = 14
    title_h = 54
    cols, rows = 2, 2

    canvas_w = pad + cols * (tile_w + pad)
    canvas_h = title_h + pad + rows * (tile_h + header_h + pad)
    sheet = Image.new("RGB", (canvas_w, canvas_h), (14, 18, 26))
    draw = ImageDraw.Draw(sheet)

    title_font = _load_font(22)
    cell_font = _load_font(15)

    draw.rectangle([0, 0, canvas_w, title_h], fill=(20, 28, 42))
    draw.line([(0, title_h - 1), (canvas_w, title_h - 1)], fill=(42, 196, 232), width=2)
    draw.text(
        (pad + 4, 15),
        "AERIAL 3D MODEL CLOSEUPS  —  REAL ASSET-BACKED .GLB PREFABS (GODOT 4 PBR RENDER)",
        fill=(226, 244, 255),
        font=title_font,
    )

    resampling = getattr(Image, "Resampling", Image).LANCZOS
    for idx, (fname, caption) in enumerate(specs):
        src = CLOSEUP_RAW_DIR / fname
        if not src.exists():
            raise FileNotFoundError(f"Missing raw studio closeup: {src}")
        r = idx // cols
        c = idx % cols
        x0 = pad + c * (tile_w + pad)
        y0 = title_h + pad + r * (tile_h + header_h + pad)

        accent = (244, 184, 34) if "drone" in fname else (240, 86, 62)
        draw.rectangle([x0, y0, x0 + tile_w, y0 + header_h], fill=(24, 32, 46))
        draw.rectangle([x0, y0, x0 + 7, y0 + header_h], fill=accent)
        draw.text((x0 + 16, y0 + 8), caption, fill=(235, 245, 255), font=cell_font)

        with Image.open(src) as im:
            resized = im.resize((tile_w, tile_h), resampling)
            sheet.paste(resized, (x0, y0 + header_h))

        draw.rectangle(
            [x0, y0, x0 + tile_w, y0 + header_h + tile_h],
            outline=(64, 96, 122),
            width=1,
        )

    sheet.save(CLOSEUPS_SHEET_PATH, "PNG")
    return CLOSEUPS_SHEET_PATH


def main() -> int:
    report = verify_dataset()
    print("DATASET_AUDIT:", json.dumps(report, indent=2))
    preview_path = build_dataset_preview_sheet()
    closeups_path = build_closeups_sheet()
    print(f"PREVIEW_SHEET:  {preview_path}")
    print(f"CLOSEUPS_SHEET: {closeups_path}")
    print(f"LABEL_STUDIO_DIR: {RAW_AERIAL_DIR}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
