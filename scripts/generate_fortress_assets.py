"""Procedural 3D Asset (.glb) & Texture (.png) Generator for Target-Lock Fortress Map & Auto-Lock Turret.

Generates real, inspectable, multi-material glTF 2.0 binary (.glb) models under
`godot_hud/assets/models/fortress/` and crisp PNG textures under
`godot_hud/assets/textures/fortress/` using standard library + numpy + Pillow
(reusing `MeshBuilder` and `GlbWriter` from `scripts/generate_assets.py`).
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from generate_assets import GlbWriter, MeshBuilder  # noqa: E402

REPO_ROOT = SCRIPT_DIR.parent
FORTRESS_MODELS_DIR = REPO_ROOT / "godot_hud" / "assets" / "models" / "fortress"
FORTRESS_TEXTURES_DIR = REPO_ROOT / "godot_hud" / "assets" / "textures" / "fortress"


# ---------------------------------------------------------------------------
# Textures (PNG)
# ---------------------------------------------------------------------------


def _save_png(img: Image.Image, name: str) -> Path:
    FORTRESS_TEXTURES_DIR.mkdir(parents=True, exist_ok=True)
    out_path = FORTRESS_TEXTURES_DIR / name
    img.save(out_path, "PNG")
    return out_path


def generate_fortress_textures() -> list[Path]:
    rng = np.random.default_rng(2026)
    outputs: list[Path] = []

    # 1. fortress_concrete.png (weathered poured concrete bunker panels)
    size = 512
    base = np.full((size, size, 3), [148, 152, 156], dtype=np.float32)
    noise = rng.normal(0.0, 7.5, (size, size, 1))
    streak = rng.normal(0.0, 4.0, (1, size, 1))
    arr = np.clip(base + noise + streak, 80, 210).astype(np.uint8)
    img = Image.fromarray(arr, mode="RGB")
    draw = ImageDraw.Draw(img)
    for y in range(0, size, 128):
        draw.line([(0, y), (size, y)], fill=(102, 106, 110), width=3)
    for x in range(0, size, 256):
        draw.line([(x, 0), (x, size)], fill=(108, 112, 116), width=2)
    # Formwork tie-rod holes
    for row in range(64, size, 128):
        for col in range(64, size, 128):
            draw.ellipse([col - 4, row - 4, col + 4, row + 4], fill=(84, 88, 92))
    outputs.append(_save_png(img, "fortress_concrete.png"))

    # 2. fortress_courtyard.png (reinforced tactical courtyard slabs)
    base_c = np.full((size, size, 3), [122, 126, 130], dtype=np.float32)
    noise_c = rng.normal(0.0, 6.5, (size, size, 1))
    arr_c = np.clip(base_c + noise_c, 70, 185).astype(np.uint8)
    img_c = Image.fromarray(arr_c, mode="RGB")
    draw_c = ImageDraw.Draw(img_c)
    for g in range(0, size, 128):
        draw_c.line([(0, g), (size, g)], fill=(86, 90, 94), width=3)
        draw_c.line([(g, 0), (g, size)], fill=(86, 90, 94), width=3)
    # Subtle lane stencil ticks
    draw_c.rectangle([244, 16, 268, 72], fill=(168, 164, 146))
    draw_c.rectangle([244, 272, 268, 328], fill=(168, 164, 146))
    outputs.append(_save_png(img_c, "fortress_courtyard.png"))

    # 3. fortress_metal.png (brushed dark tactical steel armor with rivets)
    base_m = np.full((size, size, 3), [64, 70, 78], dtype=np.float32)
    brush = rng.normal(0.0, 4.5, (size, 1, 1)) + rng.normal(0.0, 3.0, (size, size, 1))
    arr_m = np.clip(base_m + brush, 30, 125).astype(np.uint8)
    img_m = Image.fromarray(arr_m, mode="RGB")
    draw_m = ImageDraw.Draw(img_m)
    for p in range(0, size, 128):
        draw_m.line([(0, p), (size, p)], fill=(36, 40, 46), width=3)
        draw_m.line([(p, 0), (p, size)], fill=(36, 40, 46), width=3)
        draw_m.line([(0, p + 3), (size, p + 3)], fill=(86, 94, 104), width=1)
    for ry in range(16, size, 128):
        for rx in range(16, size, 32):
            draw_m.ellipse([rx - 2, ry - 2, rx + 2, ry + 2], fill=(96, 104, 114))
            draw_m.ellipse([rx - 2, ry + 94, rx + 2, ry + 98], fill=(96, 104, 114))
    outputs.append(_save_png(img_m, "fortress_metal.png"))

    # 4. fortress_hazard.png (crisp industrial yellow/black hazard stripes)
    img_h = Image.new("RGB", (size, size), (222, 174, 24))
    draw_h = ImageDraw.Draw(img_h)
    stripe_w = 48
    for offset in range(-size, size * 2, stripe_w * 2):
        pts = [
            (offset, 0),
            (offset + stripe_w, 0),
            (offset + stripe_w - size, size),
            (offset - size, size),
        ]
        draw_h.polygon(pts, fill=(32, 34, 38))
    arr_h = np.array(img_h, dtype=np.float32) + rng.normal(0.0, 4.0, (size, size, 1))
    img_h = Image.fromarray(np.clip(arr_h, 15, 245).astype(np.uint8), mode="RGB")
    outputs.append(_save_png(img_h, "fortress_hazard.png"))

    # 5. fortress_dirt.png (outer compacted earth & gravel perimeter)
    base_d = np.full((size, size, 3), [108, 100, 86], dtype=np.float32)
    noise_d = rng.normal(0.0, 11.0, (size, size, 1))
    tint_d = rng.normal(0.0, 4.0, (size, size, 3))
    arr_d = np.clip(base_d + noise_d + tint_d, 55, 165).astype(np.uint8)
    img_d = Image.fromarray(arr_d, mode="RGB")
    outputs.append(_save_png(img_d, "fortress_dirt.png"))

    return outputs


# ---------------------------------------------------------------------------
# 3D Models (.glb)
# ---------------------------------------------------------------------------


def build_turret_base_glb() -> Path:
    """Armored octagonal pedestal + bolted flange + yaw ring (height 1.25m)."""
    w = GlbWriter()
    m_armor = w.add_material("TurretArmor", (0.20, 0.23, 0.27, 1.0), roughness=0.45, metallic=0.65)
    m_dark = w.add_material("TurretSteelDark", (0.11, 0.13, 0.16, 1.0), roughness=0.40, metallic=0.78)
    m_hazard = w.add_material("TurretHazard", (0.86, 0.66, 0.10, 1.0), roughness=0.52, metallic=0.15)
    m_cyan = w.add_material(
        "TurretAccentCyan",
        (0.14, 0.85, 0.96, 1.0),
        roughness=0.25,
        metallic=0.2,
        emissive=(0.08, 0.55, 0.68),
    )

    mb = MeshBuilder()
    # Heavy octagonal concrete-steel floor plate
    mb.add_cylinder(1.22, 1.12, 0.22, center=(0.0, 0.11, 0.0), mat_idx=m_dark, segments=8)
    # Hazard safety ring trim
    mb.add_cylinder(1.06, 1.02, 0.07, center=(0.0, 0.255, 0.0), mat_idx=m_hazard, segments=8)
    # Main tapered armored pedestal core
    mb.add_cylinder(0.92, 0.72, 0.72, center=(0.0, 0.65, 0.0), mat_idx=m_armor, segments=8)
    # 4 armored structural ribs / buttresses around pedestal
    for k in range(4):
        ang = k * math.pi * 0.5 + math.pi * 0.25
        rx = math.cos(ang) * 0.82
        rz = math.sin(ang) * 0.82
        mb.add_box(
            (0.22, 0.68, 0.42),
            center=(rx, 0.56, rz),
            mat_idx=m_dark,
            rot_xyz=(0.0, -ang + math.pi * 0.5, 0.0),
        )
    # Rotating bearing flange + toothed yaw turret ring (top at y = 1.25m)
    mb.add_cylinder(0.78, 0.78, 0.12, center=(0.0, 1.07, 0.0), mat_idx=m_dark, segments=24)
    mb.add_cylinder(0.68, 0.65, 0.12, center=(0.0, 1.19, 0.0), mat_idx=m_armor, segments=24)
    # Subtle glowing telemetry status ring around collar
    mb.add_torus(0.74, 0.022, center=(0.0, 1.13, 0.0), mat_idx=m_cyan, major_seg=24, minor_seg=8)

    w.add_node("TurretBase", mb)
    out = FORTRESS_MODELS_DIR / "turret_base.glb"
    w.save(out)
    return out


def build_turret_head_glb() -> Path:
    """Pitch-articulated tactical optical-sensor & cannon turret head facing -Z.

    Origin (0, 0, 0) is the trunnion pitch pivot center.
    Forward is -Z so Godot's standard `-Z` camera/node forward aligns natively.
    """
    w = GlbWriter()
    m_armor = w.add_material("HeadArmor", (0.22, 0.25, 0.29, 1.0), roughness=0.42, metallic=0.68)
    m_gunmetal = w.add_material("HeadGunmetal", (0.12, 0.14, 0.17, 1.0), roughness=0.35, metallic=0.84)
    m_lens = w.add_material(
        "OpticalLens",
        (0.08, 0.28, 0.42, 1.0),
        roughness=0.10,
        metallic=0.35,
        emissive=(0.05, 0.22, 0.36),
    )
    m_hazard = w.add_material("HeadHazard", (0.88, 0.68, 0.12, 1.0), roughness=0.50, metallic=0.15)
    m_led = w.add_material(
        "HeadStatusLED",
        (0.18, 0.92, 1.0, 1.0),
        roughness=0.20,
        metallic=0.1,
        emissive=(0.14, 0.80, 0.95),
    )

    mb = MeshBuilder()
    # Trunnion yoke arms (side cheeks mounting onto pitch axis)
    mb.add_box((0.14, 0.48, 0.56), center=(-0.44, -0.08, 0.08), mat_idx=m_gunmetal)
    mb.add_box((0.14, 0.48, 0.56), center=(0.44, -0.08, 0.08), mat_idx=m_gunmetal)
    mb.add_box((0.80, 0.12, 0.50), center=(0.0, -0.28, 0.08), mat_idx=m_gunmetal)

    # Central armored sensor-cannon receiver housing
    mb.add_box((0.72, 0.44, 1.08), center=(0.0, 0.04, 0.05), mat_idx=m_armor)
    # Sloped upper armored shroud & rear counterweight
    mb.add_box((0.64, 0.14, 0.82), center=(0.0, 0.30, 0.12), mat_idx=m_armor)
    mb.add_box((0.66, 0.34, 0.36), center=(0.0, 0.05, 0.68), mat_idx=m_gunmetal)
    # Hazard stripe side chevrons
    mb.add_box((0.75, 0.07, 0.32), center=(0.0, 0.16, 0.26), mat_idx=m_hazard)

    # Left optical YOLO26 camera pod (with blue-cyan optical glass lens facing -Z)
    mb.add_box((0.24, 0.24, 0.54), center=(-0.48, 0.14, -0.14), mat_idx=m_gunmetal)
    mb.add_cylinder(
        0.095, 0.095, 0.12,
        center=(-0.48, 0.14, -0.44),
        mat_idx=m_gunmetal,
        segments=20,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )
    mb.add_cylinder(
        0.074, 0.074, 0.04,
        center=(-0.48, 0.14, -0.49),
        mat_idx=m_lens,
        segments=20,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )

    # Right laser rangefinder & telemetry pod
    mb.add_box((0.22, 0.22, 0.48), center=(0.48, 0.14, -0.12), mat_idx=m_gunmetal)
    mb.add_cylinder(
        0.055, 0.055, 0.08,
        center=(0.48, 0.14, -0.39),
        mat_idx=m_led,
        segments=16,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )

    # Main heavy cannon barrel extending forward along -Z (with cooling jacket & muzzle brake)
    mb.add_cylinder(
        0.105, 0.090, 0.48,
        center=(0.0, 0.00, -0.68),
        mat_idx=m_armor,
        segments=20,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )
    mb.add_cylinder(
        0.062, 0.054, 1.18,
        center=(0.0, 0.00, -1.42),
        mat_idx=m_gunmetal,
        segments=20,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )
    # Muzzle brake at z = -2.06
    mb.add_box((0.16, 0.14, 0.22), center=(0.0, 0.00, -2.06), mat_idx=m_gunmetal)
    mb.add_cylinder(
        0.046, 0.046, 0.08,
        center=(0.0, 0.00, -2.18),
        mat_idx=m_armor,
        segments=16,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )

    # Top glowing status strip
    mb.add_box((0.36, 0.035, 0.08), center=(0.0, 0.39, -0.18), mat_idx=m_led)

    w.add_node("TurretHead", mb)
    out = FORTRESS_MODELS_DIR / "turret_head.glb"
    w.save(out)
    return out


def build_fortress_wall_glb() -> Path:
    """Crenellated reinforced concrete perimeter wall segment (8m wide x 4.4m tall x 1.4m deep)."""
    w = GlbWriter()
    m_conc = w.add_material("FortressConcrete", (0.40, 0.42, 0.45, 1.0), roughness=0.88, metallic=0.05)
    m_dark_conc = w.add_material("FortressConcreteDark", (0.27, 0.29, 0.32, 1.0), roughness=0.90, metallic=0.08)
    m_steel = w.add_material("FortressSteel", (0.16, 0.19, 0.23, 1.0), roughness=0.48, metallic=0.68)

    mb = MeshBuilder()
    # Heavy reinforced concrete base plinth
    mb.add_box((8.0, 0.65, 1.65), center=(0.0, 0.325, 0.0), mat_idx=m_dark_conc)
    # Main wall body
    mb.add_box((8.0, 3.05, 1.28), center=(0.0, 2.175, 0.0), mat_idx=m_conc, uv_scale=(2.0, 1.0))
    # Rear catwalk / parapet shelf on inner side (+Z)
    mb.add_box((8.0, 0.24, 0.90), center=(0.0, 3.15, 0.85), mat_idx=m_dark_conc)
    # Crenellated battlement merlons along top
    for mx in (-3.1, -1.05, 1.05, 3.1):
        mb.add_box((1.32, 0.72, 1.38), center=(mx, 4.06, -0.02), mat_idx=m_conc)
        mb.add_box((1.38, 0.10, 1.46), center=(mx, 4.44, -0.02), mat_idx=m_dark_conc)
    # Vertical structural concrete buttresses
    for bx in (-3.55, 0.0, 3.55):
        mb.add_box((0.52, 3.55, 1.62), center=(bx, 1.80, 0.0), mat_idx=m_dark_conc)
    # Steel armor reinforcement strip
    mb.add_box((7.98, 0.18, 1.36), center=(0.0, 1.25, 0.0), mat_idx=m_steel)

    w.add_node("FortressWall", mb)
    out = FORTRESS_MODELS_DIR / "fortress_wall.glb"
    w.save(out)
    return out


def build_fortress_tower_glb() -> Path:
    """Corner bastion watchtower (5.4m x 5.4m footprint, ~9.2m tall)."""
    w = GlbWriter()
    m_conc = w.add_material("TowerConcrete", (0.38, 0.40, 0.43, 1.0), roughness=0.88, metallic=0.05)
    m_dark = w.add_material("TowerConcreteDark", (0.25, 0.27, 0.30, 1.0), roughness=0.90, metallic=0.08)
    m_steel = w.add_material("TowerSteel", (0.15, 0.18, 0.22, 1.0), roughness=0.46, metallic=0.72)
    m_glass = w.add_material(
        "TowerSlitGlass",
        (0.10, 0.22, 0.30, 1.0),
        roughness=0.18,
        metallic=0.30,
        emissive=(0.04, 0.14, 0.22),
    )

    mb = MeshBuilder()
    # Armored base foundation
    mb.add_box((5.6, 1.0, 5.6), center=(0.0, 0.5, 0.0), mat_idx=m_dark)
    # Main bunker shaft
    mb.add_box((4.8, 5.2, 4.8), center=(0.0, 3.6, 0.0), mat_idx=m_conc)
    # Corner concrete pilasters
    for sx in (-2.35, 2.35):
        for sz in (-2.35, 2.35):
            mb.add_box((0.68, 6.2, 0.68), center=(sx, 3.1, sz), mat_idx=m_dark)
    # Cantilevered observation deck collar
    mb.add_box((5.8, 0.55, 5.8), center=(0.0, 6.45, 0.0), mat_idx=m_dark)
    # Armored observation room with recessed armored slits
    mb.add_box((4.4, 1.55, 4.4), center=(0.0, 7.50, 0.0), mat_idx=m_conc)
    mb.add_box((4.52, 0.44, 3.2), center=(0.0, 7.62, 0.0), mat_idx=m_glass)
    mb.add_box((3.2, 0.44, 4.52), center=(0.0, 7.62, 0.0), mat_idx=m_glass)
    # Parapet railing & corner merlons around deck
    for side in (-2.72, 2.72):
        mb.add_box((5.8, 0.85, 0.36), center=(0.0, 7.15, side), mat_idx=m_dark)
        mb.add_box((0.36, 0.85, 5.8), center=(side, 7.15, 0.0), mat_idx=m_dark)
    # Roof cap + comms antenna mast
    mb.add_box((4.9, 0.36, 4.9), center=(0.0, 8.45, 0.0), mat_idx=m_steel)
    mb.add_cylinder(0.08, 0.05, 2.4, center=(1.4, 9.8, -1.4), mat_idx=m_steel, segments=10)
    mb.add_box((0.8, 0.08, 0.08), center=(1.4, 10.6, -1.4), mat_idx=m_steel)

    w.add_node("FortressTower", mb)
    out = FORTRESS_MODELS_DIR / "fortress_tower.glb"
    w.save(out)
    return out


def build_fortress_gate_glb() -> Path:
    """Fortified main entrance gateway (12m wide x 6.6m tall) with clear drive-through opening."""
    w = GlbWriter()
    m_conc = w.add_material("GateConcrete", (0.38, 0.40, 0.43, 1.0), roughness=0.88, metallic=0.06)
    m_dark = w.add_material("GateDark", (0.24, 0.26, 0.29, 1.0), roughness=0.90, metallic=0.08)
    m_steel = w.add_material("GateSteel", (0.15, 0.18, 0.22, 1.0), roughness=0.44, metallic=0.74)
    m_hazard = w.add_material("GateHazard", (0.86, 0.66, 0.12, 1.0), roughness=0.52, metallic=0.14)
    m_beacon = w.add_material(
        "GateBeacon",
        (1.0, 0.62, 0.14, 1.0),
        roughness=0.25,
        metallic=0.1,
        emissive=(0.90, 0.48, 0.08),
    )

    mb = MeshBuilder()
    # Twin heavy gate piers (clear 6.2m center passage: x in [-3.1, +3.1])
    for sx in (-4.55, 4.55):
        mb.add_box((2.9, 5.8, 2.4), center=(sx, 2.9, 0.0), mat_idx=m_conc)
        mb.add_box((3.2, 0.7, 2.7), center=(sx, 0.35, 0.0), mat_idx=m_dark)
        mb.add_box((3.1, 0.55, 2.6), center=(sx, 6.05, 0.0), mat_idx=m_dark)
        mb.add_box((0.28, 3.6, 2.52), center=(sx + (-1.35 if sx > 0 else 1.35), 2.1, 0.0), mat_idx=m_hazard)
        # Top warning beacon
        mb.add_cylinder(0.18, 0.18, 0.34, center=(sx, 6.50, 0.0), mat_idx=m_beacon, segments=12)

    # Overhead armored lintel / bridge span (clear height 4.1m underneath)
    mb.add_box((12.0, 1.65, 2.2), center=(0.0, 4.98, 0.0), mat_idx=m_conc)
    mb.add_box((12.2, 0.35, 2.45), center=(0.0, 5.95, 0.0), mat_idx=m_dark)
    # Crenellations on gatehouse roof
    for mx in (-4.6, -2.3, 0.0, 2.3, 4.6):
        mb.add_box((1.35, 0.68, 2.1), center=(mx, 6.45, 0.0), mat_idx=m_conc)
    # Partially raised ribbed steel blast portcullis (bottom edge at y = 3.55m)
    mb.add_box((6.2, 0.65, 0.24), center=(0.0, 3.88, 0.0), mat_idx=m_steel)
    for px in (-2.4, -1.6, -0.8, 0.0, 0.8, 1.6, 2.4):
        mb.add_box((0.12, 0.78, 0.30), center=(px, 3.84, 0.0), mat_idx=m_steel)

    w.add_node("FortressGate", mb)
    out = FORTRESS_MODELS_DIR / "fortress_gate.glb"
    w.save(out)
    return out


def build_sandbag_barricade_glb() -> Path:
    """Tightly interlocked tactical sandbag cover breastwork (3.1m wide x 1.05m tall)."""
    w = GlbWriter()
    m_bag_a = w.add_material("SandbagTan", (0.48, 0.41, 0.30, 1.0), roughness=0.94, metallic=0.0)
    m_bag_b = w.add_material("SandbagOlive", (0.40, 0.36, 0.27, 1.0), roughness=0.94, metallic=0.0)
    m_wood = w.add_material("StakeWood", (0.30, 0.21, 0.13, 1.0), roughness=0.88, metallic=0.0)

    mb = MeshBuilder()
    # Solid dark inner earth core so zero light leaks between stacked sandbags
    mb.add_box((2.55, 0.78, 0.52), center=(0.0, 0.39, 0.0), mat_idx=m_bag_b)
    rows = 4
    for r in range(rows):
        y = 0.14 + r * 0.22
        n_bags = 5 if (r % 2 == 0) else 4
        span = 2.20 if (r % 2 == 0) else 1.72
        for i in range(n_bags):
            t = (i / max(1, n_bags - 1)) - 0.5
            x = t * span
            mat = m_bag_a if ((r + i) % 2 == 0) else m_bag_b
            z_offsets = (-0.20, 0.20) if r < 3 else (0.0,)
            for zo in z_offsets:
                mb.add_sphere(
                    radius=0.25,
                    center=(x, y, zo),
                    mat_idx=mat,
                    rings=8,
                    sectors=12,
                    scale=(1.48, 0.68, 1.05),
                )
    # Reinforcement wooden stakes tucked on rear face
    for sx in (-1.20, -0.40, 0.40, 1.20):
        mb.add_cylinder(0.036, 0.032, 1.02, center=(sx, 0.51, 0.38), mat_idx=m_wood, segments=8)

    w.add_node("SandbagBarricade", mb)
    out = FORTRESS_MODELS_DIR / "sandbag_barricade.glb"
    w.save(out)
    return out


def build_crate_stack_glb() -> Path:
    """Tactical supply crate stack with clean flat top surfaces at y = 0.95m for target placement."""
    w = GlbWriter()
    m_olive = w.add_material("CrateOlive", (0.30, 0.36, 0.26, 1.0), roughness=0.78, metallic=0.08)
    m_tan = w.add_material("CrateTan", (0.58, 0.50, 0.36, 1.0), roughness=0.80, metallic=0.06)
    m_metal = w.add_material("CrateBandMetal", (0.18, 0.20, 0.22, 1.0), roughness=0.45, metallic=0.72)

    mb = MeshBuilder()
    # Main wide flat-top tactical crate (height 0.95m, clean surface for YOLO26 targets!)
    mb.add_box((1.45, 0.92, 0.95), center=(-0.15, 0.46, 0.0), mat_idx=m_olive)
    # Corner metal edge straps
    for sx in (-0.85, 0.55):
        mb.add_box((0.08, 0.94, 0.98), center=(sx, 0.47, 0.0), mat_idx=m_metal)
    mb.add_box((1.48, 0.05, 0.98), center=(-0.15, 0.925, 0.0), mat_idx=m_tan)

    # Secondary smaller side ammo crate (height 0.62m)
    mb.add_box((0.76, 0.62, 0.72), center=(1.02, 0.31, 0.08), mat_idx=m_tan, rot_xyz=(0.0, 0.14, 0.0))
    mb.add_box((0.78, 0.06, 0.74), center=(1.02, 0.61, 0.08), mat_idx=m_metal, rot_xyz=(0.0, 0.14, 0.0))

    w.add_node("CrateStack", mb)
    out = FORTRESS_MODELS_DIR / "crate_stack.glb"
    w.save(out)
    return out


def build_target_stand_glb() -> Path:
    """Solid armored shooting-range pedestal block (flat warm wood tabletop at y = 1.02m).

    Uses a sturdy rectangular concrete-steel plinth instead of a thin cylinder post
    so YOLO26 never mistakes the stand leg for a bottle.
    """
    w = GlbWriter()
    m_plinth = w.add_material("StandPlinth", (0.30, 0.32, 0.35, 1.0), roughness=0.82, metallic=0.18)
    m_steel = w.add_material("StandSteel", (0.16, 0.18, 0.21, 1.0), roughness=0.48, metallic=0.68)
    m_top = w.add_material("StandWoodTop", (0.46, 0.36, 0.26, 1.0), roughness=0.80, metallic=0.02)
    m_accent = w.add_material("StandAccent", (0.82, 0.62, 0.12, 1.0), roughness=0.55, metallic=0.12)

    mb = MeshBuilder()
    # Heavy solid beveled rectangular concrete base & plinth (no bottle-like narrow post!)
    mb.add_box((0.86, 0.14, 0.64), center=(0.0, 0.07, 0.0), mat_idx=m_steel)
    mb.add_box((0.72, 0.80, 0.50), center=(0.0, 0.54, 0.0), mat_idx=m_plinth)
    # Corner steel armor brackets
    for sx in (-0.36, 0.36):
        mb.add_box((0.06, 0.80, 0.52), center=(sx, 0.54, 0.0), mat_idx=m_steel)
    # Warm matte wooden range tabletop (top exactly at y = 1.02m, matches YOLO26 training desks!)
    mb.add_box((0.84, 0.08, 0.62), center=(0.0, 0.98, 0.0), mat_idx=m_top)
    # Thin hazard bumper bar on front edge
    mb.add_box((0.76, 0.04, 0.03), center=(0.0, 0.90, 0.27), mat_idx=m_accent)

    w.add_node("TargetStand", mb)
    out = FORTRESS_MODELS_DIR / "target_stand.glb"
    w.save(out)
    return out


def build_radar_dish_glb() -> Path:
    """Fortress comms/radar array with steel base and angled parabolic dish."""
    w = GlbWriter()
    m_steel = w.add_material("RadarSteel", (0.24, 0.27, 0.31, 1.0), roughness=0.46, metallic=0.70)
    m_dish = w.add_material("RadarDishWhite", (0.80, 0.82, 0.84, 1.0), roughness=0.52, metallic=0.22)
    m_tip = w.add_material(
        "RadarBeaconRed",
        (0.96, 0.20, 0.18, 1.0),
        roughness=0.25,
        metallic=0.1,
        emissive=(0.82, 0.12, 0.10),
    )

    mb = MeshBuilder()
    # Steel pedestal mast
    mb.add_cylinder(0.52, 0.36, 0.55, center=(0.0, 0.275, 0.0), mat_idx=m_steel, segments=12)
    mb.add_cylinder(0.18, 0.16, 1.35, center=(0.0, 1.18, 0.0), mat_idx=m_steel, segments=14)
    # Rotator motor box
    mb.add_box((0.54, 0.42, 0.54), center=(0.0, 1.98, 0.0), mat_idx=m_steel)
    # Dish reflector (layered stepped cones approximating parabolic dish facing -Z, tilted up 25 deg)
    tilt = math.radians(24.0)
    mb.add_cylinder(
        1.15, 0.42, 0.24,
        center=(0.0, 2.38, -0.32),
        mat_idx=m_dish,
        segments=20,
        rot_xyz=(math.pi * 0.5 - tilt, 0.0, 0.0),
    )
    mb.add_torus(
        1.15, 0.045,
        center=(0.0, 2.42, -0.42),
        mat_idx=m_steel,
        major_seg=20,
        minor_seg=8,
        rot_xyz=(math.pi * 0.5 - tilt, 0.0, 0.0),
    )
    # Feed horn boom + red beacon tip
    mb.add_cylinder(
        0.035, 0.025, 0.95,
        center=(0.0, 2.60, -0.78),
        mat_idx=m_steel,
        segments=10,
        rot_xyz=(math.pi * 0.5 - tilt, 0.0, 0.0),
    )
    mb.add_sphere(0.09, center=(0.0, 2.78, -1.20), mat_idx=m_tip, rings=8, sectors=10)

    w.add_node("RadarDish", mb)
    out = FORTRESS_MODELS_DIR / "radar_dish.glb"
    w.save(out)
    return out


def build_armored_vehicle_glb() -> Path:
    """Parked tactical light armored rover/APC (4.6m long x 2.1m wide x 2.0m tall)."""
    w = GlbWriter()
    m_hull = w.add_material("ApcHullOlive", (0.28, 0.33, 0.25, 1.0), roughness=0.62, metallic=0.32)
    m_trim = w.add_material("ApcTrimDark", (0.15, 0.17, 0.19, 1.0), roughness=0.48, metallic=0.65)
    m_glass = w.add_material("ApcGlass", (0.12, 0.20, 0.26, 1.0), roughness=0.16, metallic=0.30)
    m_tire = w.add_material("ApcTire", (0.09, 0.09, 0.10, 1.0), roughness=0.88, metallic=0.05)

    mb = MeshBuilder()
    # Armored chassis hull
    mb.add_box((2.05, 0.78, 4.55), center=(0.0, 0.88, 0.0), mat_idx=m_hull)
    # Sloped upper crew cabin
    mb.add_box((1.84, 0.64, 2.45), center=(0.0, 1.56, 0.22), mat_idx=m_hull)
    # Armored windshield & side viewports
    mb.add_box((1.58, 0.34, 0.08), center=(0.0, 1.58, -1.02), mat_idx=m_glass, rot_xyz=(0.24, 0.0, 0.0))
    mb.add_box((1.88, 0.28, 1.45), center=(0.0, 1.58, 0.28), mat_idx=m_glass)
    # Front bumper bullbar & roof rack
    mb.add_box((2.14, 0.24, 0.22), center=(0.0, 0.68, -2.32), mat_idx=m_trim)
    mb.add_box((1.50, 0.12, 1.80), center=(0.0, 1.94, 0.32), mat_idx=m_trim)
    # 4 heavy off-road wheels
    for sx in (-1.04, 1.04):
        for sz in (-1.45, 1.45):
            mb.add_cylinder(
                0.46, 0.46, 0.34,
                center=(sx, 0.46, sz),
                mat_idx=m_tire,
                segments=18,
                rot_xyz=(0.0, 0.0, math.pi * 0.5),
            )
            mb.add_cylinder(
                0.24, 0.24, 0.36,
                center=(sx, 0.46, sz),
                mat_idx=m_trim,
                segments=12,
                rot_xyz=(0.0, 0.0, math.pi * 0.5),
            )

    w.add_node("ArmoredVehicle", mb)
    out = FORTRESS_MODELS_DIR / "armored_vehicle.glb"
    w.save(out)
    return out


def build_floodlight_tower_glb() -> Path:
    """Courtyard perimeter tactical floodlight mast (7.4m tall)."""
    w = GlbWriter()
    m_pole = w.add_material("FloodPole", (0.22, 0.25, 0.28, 1.0), roughness=0.48, metallic=0.72)
    m_lamp = w.add_material(
        "FloodLampEmissive",
        (1.0, 0.96, 0.88, 1.0),
        roughness=0.20,
        metallic=0.05,
        emissive=(0.95, 0.90, 0.78),
    )

    mb = MeshBuilder()
    mb.add_box((0.76, 0.45, 0.76), center=(0.0, 0.225, 0.0), mat_idx=m_pole)
    mb.add_cylinder(0.14, 0.09, 6.8, center=(0.0, 3.80, 0.0), mat_idx=m_pole, segments=12)
    mb.add_box((1.55, 0.14, 0.16), center=(0.0, 7.18, 0.0), mat_idx=m_pole)
    for lx in (-0.50, 0.0, 0.50):
        mb.add_box((0.36, 0.26, 0.22), center=(lx, 7.36, -0.06), mat_idx=m_pole, rot_xyz=(0.35, 0.0, 0.0))
        mb.add_box((0.30, 0.20, 0.04), center=(lx, 7.33, -0.17), mat_idx=m_lamp, rot_xyz=(0.35, 0.0, 0.0))

    w.add_node("FloodlightTower", mb)
    out = FORTRESS_MODELS_DIR / "floodlight_tower.glb"
    w.save(out)
    return out


def main() -> None:
    FORTRESS_MODELS_DIR.mkdir(parents=True, exist_ok=True)
    FORTRESS_TEXTURES_DIR.mkdir(parents=True, exist_ok=True)

    textures = generate_fortress_textures()
    models = [
        build_turret_base_glb(),
        build_turret_head_glb(),
        build_fortress_wall_glb(),
        build_fortress_tower_glb(),
        build_fortress_gate_glb(),
        build_sandbag_barricade_glb(),
        build_crate_stack_glb(),
        build_target_stand_glb(),
        build_radar_dish_glb(),
        build_armored_vehicle_glb(),
        build_floodlight_tower_glb(),
    ]

    print(f"Generated {len(models)} Fortress GLB models in {FORTRESS_MODELS_DIR}:")
    for p in models:
        print(f"  - {p.name} ({p.stat().st_size:,} bytes)")
    print(f"Generated {len(textures)} Fortress PNG textures in {FORTRESS_TEXTURES_DIR}:")
    for p in textures:
        print(f"  - {p.name} ({p.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
