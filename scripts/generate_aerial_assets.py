"""Procedural 3D Asset (.glb) & Texture (.png) Generator for Aerial Target Classes (`drone`, `missile`).

Generates real, inspectable, multi-material glTF 2.0 binary (.glb) models under
`godot_hud/assets/models/aerial/` and crisp PNG textures under
`godot_hud/assets/textures/aerial/` using standard library + numpy + Pillow
(reusing `MeshBuilder` and `GlbWriter` from `scripts/generate_assets.py`).

Assets generated:
- Textures (`godot_hud/assets/textures/aerial/`):
  - `drone_carbon_body.png`
  - `drone_rotor_guard.png`
  - `missile_fuselage.png`
  - `missile_warhead_cone.png`
- Models (`godot_hud/assets/models/aerial/`):
  - `drone.glb`   (~0.66 m wingspan X-frame quadcopter with 4 separate `RotorFL/FR/RL/RR` nodes)
  - `missile.glb` (~2.05 m tactical cruise/rocket missile pointing along -Z with red ogive nose,
                   warning stripes, 4 delta wings, 4 tail stabilizer fins, and thruster nozzle)
"""

from __future__ import annotations

import json
import math
import struct
import sys
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageDraw

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from generate_assets import GlbWriter, MeshBuilder  # noqa: E402

REPO_ROOT = SCRIPT_DIR.parent
AERIAL_MODELS_DIR = REPO_ROOT / "godot_hud" / "assets" / "models" / "aerial"
AERIAL_TEXTURES_DIR = REPO_ROOT / "godot_hud" / "assets" / "textures" / "aerial"


# ---------------------------------------------------------------------------
# Extended glTF 2.0 Writer (supports embedded PNG textures + solid custom fins)
# ---------------------------------------------------------------------------


class TexturedGlbWriter(GlbWriter):
    """Extends `GlbWriter` with glTF 2.0 embedded PNG `baseColorTexture` support."""

    def __init__(self) -> None:
        super().__init__()
        self.images: list[dict[str, Any]] = []
        self.textures: list[dict[str, Any]] = []
        self._tex_cache: dict[Path, int] = {}

    def _append_image_buffer(self, raw: bytes) -> int:
        while len(self.bin_data) % 4 != 0:
            self.bin_data.append(0)
        offset = len(self.bin_data)
        self.bin_data.extend(raw)
        bv_idx = len(self.buffer_views)
        # Image bufferViews omit `target` per glTF 2.0 specification.
        self.buffer_views.append(
            {
                "buffer": 0,
                "byteOffset": offset,
                "byteLength": len(raw),
            }
        )
        return bv_idx

    def add_image_texture(self, png_path: Path) -> int:
        resolved = png_path.resolve()
        if resolved in self._tex_cache:
            return self._tex_cache[resolved]
        raw = resolved.read_bytes()
        bv_idx = self._append_image_buffer(raw)
        img_idx = len(self.images)
        self.images.append(
            {
                "bufferView": bv_idx,
                "mimeType": "image/png",
                "name": resolved.stem,
            }
        )
        tex_idx = len(self.textures)
        self.textures.append({"sampler": 0, "source": img_idx})
        self._tex_cache[resolved] = tex_idx
        return tex_idx

    def add_material(
        self,
        name: str,
        color: tuple[float, float, float, float] | tuple[float, float, float] = (1.0, 1.0, 1.0, 1.0),
        roughness: float = 0.6,
        metallic: float = 0.0,
        emissive: tuple[float, float, float] | None = None,
        alpha_blend: bool = False,
        double_sided: bool = False,
        texture_path: Path | None = None,
    ) -> int:
        idx = super().add_material(
            name=name,
            color=color,
            roughness=roughness,
            metallic=metallic,
            emissive=emissive,
            alpha_blend=alpha_blend,
            double_sided=double_sided,
        )
        if texture_path is not None:
            tex_idx = self.add_image_texture(texture_path)
            self.materials[idx]["pbrMetallicRoughness"]["baseColorTexture"] = {
                "index": tex_idx
            }
        return idx

    def save(self, path: Path) -> int:
        path.parent.mkdir(parents=True, exist_ok=True)
        while len(self.bin_data) % 4 != 0:
            self.bin_data.append(0)

        gltf: dict[str, Any] = {
            "asset": {"version": "2.0", "generator": "Target-Lock Aerial Asset Generator"},
            "scene": 0,
            "scenes": [{"name": "Scene", "nodes": self.root_nodes}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "accessors": self.accessors,
            "bufferViews": self.buffer_views,
            "buffers": [{"byteLength": len(self.bin_data)}],
        }
        if self.images:
            gltf["samplers"] = [
                {
                    "magFilter": 9729,
                    "minFilter": 9987,
                    "wrapS": 10497,
                    "wrapT": 10497,
                }
            ]
            gltf["images"] = self.images
            gltf["textures"] = self.textures

        json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
        while len(json_bytes) % 4 != 0:
            json_bytes += b" "

        total_len = 12 + 8 + len(json_bytes) + 8 + len(self.bin_data)
        with path.open("wb") as f:
            f.write(struct.pack("<III", 0x46546C67, 2, total_len))
            f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
            f.write(json_bytes)
            f.write(struct.pack("<II", len(self.bin_data), 0x004E4942))
            f.write(self.bin_data)
        return total_len


class AerialMeshBuilder(MeshBuilder):
    """Adds hollow duct rings and beveled swept aerodynamic wings/fins with verified outward normals."""

    def add_quad_oriented(
        self,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        p2: tuple[float, float, float],
        p3: tuple[float, float, float],
        expected_out: tuple[float, float, float],
        mat_idx: int,
        uvs: tuple[tuple[float, float], ...] = ((0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)),
    ) -> None:
        v0 = np.array(p0, dtype=np.float32)
        v1 = np.array(p1, dtype=np.float32)
        v2 = np.array(p2, dtype=np.float32)
        v3 = np.array(p3, dtype=np.float32)
        out = np.array(expected_out, dtype=np.float32)
        n = np.cross(v1 - v0, v2 - v0)
        n_len = float(np.linalg.norm(n))
        if n_len < 1e-7:
            return
        n = n / n_len
        if float(np.dot(n, out)) < 0.0:
            # Flip winding so normal points strictly outward.
            verts = np.stack([v0, v3, v2, v1], axis=0)
            uv_arr = np.array([uvs[0], uvs[3], uvs[2], uvs[1]], dtype=np.float32)
            n = -n
        else:
            verts = np.stack([v0, v1, v2, v3], axis=0)
            uv_arr = np.array(uvs, dtype=np.float32)
        nrms = np.tile(n.astype(np.float32), (4, 1))
        idx = np.array([0, 1, 2, 0, 2, 3], dtype=np.uint32)
        self.add_mesh(verts, nrms, uv_arr, idx, mat_idx)

    def add_hollow_ring(
        self,
        inner_r: float,
        outer_r: float,
        height: float,
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        mat_idx: int = 0,
        segments: int = 28,
        rot_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
    ) -> None:
        """Closed cylindrical duct/shroud with outer wall, inner wall, top & bottom rims."""
        hy = height * 0.5
        pos_list: list[list[float]] = []
        nrm_list: list[list[float]] = []
        uv_list: list[list[float]] = []
        idx_list: list[int] = []

        def _append_ring_band(
            r0: float,
            y0: float,
            r1: float,
            y1: float,
            normal_fn,
            flip: bool,
        ) -> None:
            base = len(pos_list)
            for i in range(segments + 1):
                t = i / segments
                ang = t * 2.0 * math.pi
                ca, sa = math.cos(ang), math.sin(ang)
                nx, ny, nz = normal_fn(ca, sa)
                pos_list.append([r0 * ca, y0, r0 * sa])
                nrm_list.append([nx, ny, nz])
                uv_list.append([t, 1.0])
                pos_list.append([r1 * ca, y1, r1 * sa])
                nrm_list.append([nx, ny, nz])
                uv_list.append([t, 0.0])
            for i in range(segments):
                a0 = base + i * 2
                a1 = a0 + 1
                b0 = a0 + 2
                b1 = a0 + 3
                if flip:
                    idx_list.extend([a0, b0, a1, a1, b0, b1])
                else:
                    idx_list.extend([a0, a1, b0, a1, b1, b0])

        # Outer cylinder wall (outward normal +radial)
        _append_ring_band(outer_r, -hy, outer_r, hy, lambda ca, sa: (ca, 0.0, sa), flip=False)
        # Inner cylinder wall (inward normal -radial)
        _append_ring_band(inner_r, -hy, inner_r, hy, lambda ca, sa: (-ca, 0.0, -sa), flip=True)
        # Top flat annulus (+Y normal)
        _append_ring_band(outer_r, hy, inner_r, hy, lambda ca, sa: (0.0, 1.0, 0.0), flip=False)
        # Bottom flat annulus (-Y normal)
        _append_ring_band(outer_r, -hy, inner_r, -hy, lambda ca, sa: (0.0, -1.0, 0.0), flip=True)

        pos = np.array(pos_list, dtype=np.float32)
        nrm = np.array(nrm_list, dtype=np.float32)
        uv = np.array(uv_list, dtype=np.float32)
        idx = np.array(idx_list, dtype=np.uint32)
        pos, nrm = self._transform(pos, nrm, center=center, rot_xyz=rot_xyz)
        self.add_mesh(pos, nrm, uv, idx, mat_idx)

    def add_swept_fin(
        self,
        inner_r: float,
        outer_r: float,
        root_z0: float,
        root_z1: float,
        tip_z0: float,
        tip_z1: float,
        root_thickness: float,
        tip_thickness: float,
        roll_rad: float,
        mat_idx: int,
    ) -> None:
        """Solid swept trapezoidal aerospace fin extending radially along +X rotated by `roll_rad` about Z."""
        cr, sr = math.cos(roll_rad), math.sin(roll_rad)

        def rot_z(pt: tuple[float, float, float]) -> tuple[float, float, float]:
            x, y, z = pt
            return (x * cr - y * sr, x * sr + y * cr, z)

        def rot_n(n: tuple[float, float, float]) -> tuple[float, float, float]:
            x, y, z = n
            return (x * cr - y * sr, x * sr + y * cr, z)

        ht_r = root_thickness * 0.5
        ht_t = tip_thickness * 0.5

        # 8 corners of swept tapered fin
        r_le_p = rot_z((inner_r, ht_r, root_z0))
        r_te_p = rot_z((inner_r, ht_r, root_z1))
        t_te_p = rot_z((outer_r, ht_t, tip_z1))
        t_le_p = rot_z((outer_r, ht_t, tip_z0))

        r_le_m = rot_z((inner_r, -ht_r, root_z0))
        r_te_m = rot_z((inner_r, -ht_r, root_z1))
        t_te_m = rot_z((outer_r, -ht_t, tip_z1))
        t_le_m = rot_z((outer_r, -ht_t, tip_z0))

        # +Y broad face & -Y broad face
        self.add_quad_oriented(r_le_p, r_te_p, t_te_p, t_le_p, rot_n((0.0, 1.0, 0.0)), mat_idx)
        self.add_quad_oriented(r_le_m, t_le_m, t_te_m, r_te_m, rot_n((0.0, -1.0, 0.0)), mat_idx)

        # Leading edge (normal roughly toward -Z and +X)
        dz_le = tip_z0 - root_z0
        dx_le = outer_r - inner_r
        self.add_quad_oriented(r_le_m, r_le_p, t_le_p, t_le_m, rot_n((dz_le, 0.0, -dx_le)), mat_idx)

        # Trailing edge (normal roughly toward +Z and +X)
        dz_te = tip_z1 - root_z1
        dx_te = outer_r - inner_r
        self.add_quad_oriented(r_te_p, r_te_m, t_te_m, t_te_p, rot_n((-dz_te, 0.0, dx_te)), mat_idx)

        # Outer tip cap (+X) & inner root cap (-X)
        self.add_quad_oriented(t_le_p, t_te_p, t_te_m, t_le_m, rot_n((1.0, 0.0, 0.0)), mat_idx)
        self.add_quad_oriented(r_le_m, r_te_m, r_te_p, r_le_p, rot_n((-1.0, 0.0, 0.0)), mat_idx)


# ---------------------------------------------------------------------------
# Textures (PNG -> godot_hud/assets/textures/aerial/)
# ---------------------------------------------------------------------------


def _save_png(img: Image.Image, name: str) -> Path:
    AERIAL_TEXTURES_DIR.mkdir(parents=True, exist_ok=True)
    out_path = AERIAL_TEXTURES_DIR / name
    img.save(out_path, "PNG")
    return out_path


def generate_aerial_textures() -> dict[str, Path]:
    rng = np.random.default_rng(7701)
    size = 512
    outputs: dict[str, Path] = {}

    # 1. drone_carbon_body.png — diagonal woven carbon-fiber composite + tactical panel seams
    yy, xx = np.mgrid[0:size, 0:size]
    cell_x = (xx // 8) % 2
    cell_y = (yy // 8) % 2
    diag = ((xx + yy) // 4) % 2
    weave = np.where((cell_x ^ cell_y) == 0, 44.0 + 10.0 * diag, 34.0 + 8.0 * (1 - diag))
    noise = rng.normal(0.0, 2.2, (size, size))
    r_ch = np.clip(weave * 0.96 + noise, 18, 92)
    g_ch = np.clip(weave * 1.00 + noise, 18, 96)
    b_ch = np.clip(weave * 1.08 + noise, 20, 108)
    arr = np.stack([r_ch, g_ch, b_ch], axis=-1).astype(np.uint8)
    img_cb = Image.fromarray(arr, mode="RGB")
    draw_cb = ImageDraw.Draw(img_cb)
    # Panel border & subtle orange-amber tactical trim stripe
    draw_cb.rectangle([16, 16, size - 16, size - 16], outline=(24, 26, 30), width=4)
    draw_cb.line([(16, 256), (size - 16, 256)], fill=(20, 22, 26), width=3)
    draw_cb.rectangle([36, 228, size - 36, 244], fill=(236, 146, 22))
    # Hex bolt heads at corners
    for bx, by in [(36, 36), (size - 36, 36), (36, size - 36), (size - 36, size - 36)]:
        draw_cb.ellipse([bx - 8, by - 8, bx + 8, by + 8], fill=(122, 130, 140), outline=(22, 24, 28), width=2)
    outputs["drone_carbon_body"] = _save_png(img_cb, "drone_carbon_body.png")

    # 2. drone_rotor_guard.png — dark charcoal shroud with bold safety yellow-orange outer arc stripes
    base_rg = np.full((size, size, 3), [38, 41, 46], dtype=np.float32)
    base_rg += rng.normal(0.0, 3.0, (size, size, 1))
    img_rg = Image.fromarray(np.clip(base_rg, 18, 85).astype(np.uint8), mode="RGB")
    draw_rg = ImageDraw.Draw(img_rg)
    # High-contrast alternating safety orange/yellow chevrons along circumference (U axis)
    for seg in range(0, size, 128):
        draw_rg.rectangle([seg + 14, 96, seg + 78, 416], fill=(244, 178, 20))
        draw_rg.rectangle([seg + 78, 96, seg + 96, 416], fill=(228, 72, 20))
    # Dark rim edges top & bottom (V near 0 and 1)
    draw_rg.rectangle([0, 0, size, 76], fill=(32, 35, 40))
    draw_rg.rectangle([0, size - 76, size, size], fill=(32, 35, 40))
    outputs["drone_rotor_guard"] = _save_png(img_rg, "drone_rotor_guard.png")

    # 3. missile_fuselage.png — matte tactical light-gray aerospace fuselage with crisp bands & seams
    # Cylinder UV: v=0 at top (+Y before rot -> -Z nose end after +pi/2 X rot? Wait: let's check!)
    # When cylinder along Y is rotated by rot_x = +pi/2: y' = -z, z' = +y.
    # So top (+Y, v=0) maps to +Z (TAIL) and bottom (-Y, v=1) maps to -Z (NOSE)!
    # We'll rotate by rot_x = -pi/2 so top (+Y, v=0) maps to -Z (NOSE) and bottom (-Y, v=1) maps to +Z (TAIL)!
    base_mf = np.full((size, size, 3), [214, 218, 222], dtype=np.float32)
    streak_mf = rng.normal(0.0, 2.8, (1, size, 1)) + rng.normal(0.0, 3.2, (size, size, 1))
    arr_mf = np.clip(base_mf + streak_mf, 165, 245).astype(np.uint8)
    img_mf = Image.fromarray(arr_mf, mode="RGB")
    draw_mf = ImageDraw.Draw(img_mf)
    # Crisp dark red warhead band near nose junction (v = 0.04..0.12)
    draw_mf.rectangle([0, 22, size, 64], fill=(214, 42, 32))
    draw_mf.rectangle([0, 64, size, 74], fill=(40, 44, 50))
    # Yellow/black tactical ordnance band (v = 0.17..0.23)
    draw_mf.rectangle([0, 88, size, 120], fill=(238, 184, 24))
    draw_mf.rectangle([0, 84, size, 88], fill=(38, 42, 48))
    draw_mf.rectangle([0, 120, size, 124], fill=(38, 42, 48))
    # Dark tactical mid-fuselage equipment collar (v = 0.44..0.56)
    draw_mf.rectangle([0, 224, size, 286], fill=(56, 62, 70))
    draw_mf.rectangle([0, 246, size, 264], fill=(224, 86, 26))
    # Tail warning band near aft fins (v = 0.80..0.88)
    draw_mf.rectangle([0, 412, size, 452], fill=(214, 42, 32))
    draw_mf.rectangle([0, 452, size, size], fill=(64, 68, 76))
    # Longitudinal & circumferential aerospace panel seams + rivets
    for y_line in [168, 344, 408]:
        draw_mf.line([(0, y_line), (size, y_line)], fill=(116, 122, 130), width=2)
    for x_line in range(0, size, 128):
        draw_mf.line([(x_line, 0), (x_line, size)], fill=(132, 138, 146), width=2)
    for ry in [160, 176, 336, 352]:
        for rx in range(16, size, 32):
            draw_mf.ellipse([rx - 2, ry - 2, rx + 2, ry + 2], fill=(104, 110, 118))
    outputs["missile_fuselage"] = _save_png(img_mf, "missile_fuselage.png")

    # 4. missile_warhead_cone.png — seamless deep tactical vermilion-red nose cone coating
    base_wc = np.full((size, size, 3), [196, 32, 18], dtype=np.float32)
    noise_wc = rng.normal(0.0, 3.0, (size, size, 1))
    arr_wc = np.clip(base_wc + noise_wc, 110, 232).astype(np.uint8)
    img_wc = Image.fromarray(arr_wc, mode="RGB")
    draw_wc = ImageDraw.Draw(img_wc)
    # Subtle longitudinal panel seams only (seeker band is separate solid geometry near tip!)
    for x_line in range(0, size, 128):
        draw_wc.line([(x_line, 0), (x_line, size)], fill=(138, 22, 12), width=2)
    outputs["missile_warhead_cone"] = _save_png(img_wc, "missile_warhead_cone.png")

    return outputs


# ---------------------------------------------------------------------------
# 3D Model Builders (.glb -> godot_hud/assets/models/aerial/)
# ---------------------------------------------------------------------------


def build_drone_glb(textures: dict[str, Path]) -> tuple[Path, int]:
    """Tactical quadcopter / FPV drone (~0.66 m diagonal span) with 4 articulated Rotor child nodes."""
    w = TexturedGlbWriter()

    m_carbon = w.add_material(
        "DroneCarbonBody",
        color=(1.0, 1.0, 1.0, 1.0),
        roughness=0.42,
        metallic=0.22,
        texture_path=textures["drone_carbon_body"],
    )
    m_guard = w.add_material(
        "DroneRotorGuard",
        color=(1.0, 1.0, 1.0, 1.0),
        roughness=0.45,
        metallic=0.15,
        texture_path=textures["drone_rotor_guard"],
    )
    m_arm_dark = w.add_material("DroneArmCarbon", (0.14, 0.15, 0.18), roughness=0.46, metallic=0.25)
    m_battery = w.add_material("DroneBattery", (0.28, 0.31, 0.27), roughness=0.55, metallic=0.08)
    m_accent_orange = w.add_material("DroneAccentOrange", (0.96, 0.56, 0.08), roughness=0.35, metallic=0.05)
    m_tip_yellow = w.add_material("DroneRotorTipYellow", (0.98, 0.80, 0.08), roughness=0.30, metallic=0.05)
    m_metal = w.add_material("DroneMetal", (0.64, 0.68, 0.74), roughness=0.28, metallic=0.82)
    m_copper = w.add_material("DroneMotorCopper", (0.76, 0.44, 0.18), roughness=0.32, metallic=0.85)
    m_lens = w.add_material(
        "DroneCameraLens",
        (0.08, 0.24, 0.38),
        roughness=0.08,
        metallic=0.35,
        emissive=(0.05, 0.22, 0.34),
    )
    m_led_red = w.add_material(
        "DroneLedRed", (1.0, 0.15, 0.12), roughness=0.2, emissive=(1.0, 0.12, 0.08)
    )
    m_led_green = w.add_material(
        "DroneLedGreen", (0.12, 0.96, 0.28), roughness=0.2, emissive=(0.10, 0.92, 0.24)
    )
    m_led_amber = w.add_material(
        "DroneLedAmber", (1.0, 0.78, 0.12), roughness=0.2, emissive=(0.95, 0.68, 0.10)
    )
    m_blade_dark = w.add_material("DroneBladeDark", (0.11, 0.12, 0.14), roughness=0.35, metallic=0.18)

    body = AerialMeshBuilder()

    # Central fuselage chassis (multi-layered bevel frame)
    body.add_box((0.20, 0.044, 0.26), center=(0.0, 0.012, 0.0), mat_idx=m_carbon)
    body.add_box((0.15, 0.022, 0.28), center=(0.0, 0.036, -0.005), mat_idx=m_arm_dark)
    body.add_box((0.15, 0.030, 0.20), center=(0.0, -0.020, 0.005), mat_idx=m_arm_dark)
    # High-contrast side trim plates on central body (helps side silhouette contrast)
    body.add_box((0.214, 0.014, 0.16), center=(0.0, 0.016, 0.0), mat_idx=m_accent_orange)

    # Top LiPo battery pack + strap
    body.add_box((0.105, 0.042, 0.155), center=(0.0, 0.066, 0.015), mat_idx=m_battery)
    body.add_box((0.114, 0.046, 0.032), center=(0.0, 0.066, 0.015), mat_idx=m_accent_orange)
    body.add_box((0.114, 0.046, 0.016), center=(0.0, 0.066, -0.035), mat_idx=m_tip_yellow)

    # Top GPS mast & puck (classic tactical UAV silhouette)
    body.add_cylinder(0.006, 0.006, 0.046, center=(0.0, 0.108, 0.055), mat_idx=m_metal, segments=12)
    body.add_cylinder(0.032, 0.029, 0.014, center=(0.0, 0.132, 0.055), mat_idx=m_metal, segments=18)
    body.add_cylinder(0.024, 0.024, 0.004, center=(0.0, 0.140, 0.055), mat_idx=m_arm_dark, segments=18)

    # Twin rear VTX dipole antennas
    for side in (-1.0, 1.0):
        body.add_cylinder(
            0.0045,
            0.0035,
            0.095,
            center=(side * 0.052, 0.068, 0.138),
            mat_idx=m_arm_dark,
            segments=10,
            rot_xyz=(0.35, 0.0, -side * 0.22),
        )
        body.add_sphere(0.0075, center=(side * 0.062, 0.112, 0.156), mat_idx=m_accent_orange, rings=6, sectors=10)

    # Front optical camera gimbal dome & lens facing -Z
    body.add_box((0.084, 0.052, 0.054), center=(0.0, -0.012, -0.145), mat_idx=m_arm_dark)
    body.add_cylinder(
        0.029,
        0.026,
        0.036,
        center=(0.0, -0.014, -0.172),
        mat_idx=m_metal,
        segments=20,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )
    body.add_sphere(
        0.022,
        center=(0.0, -0.014, -0.184),
        mat_idx=m_lens,
        rings=10,
        sectors=16,
        scale=(1.0, 1.0, 0.55),
    )

    # Twin carbon landing skids underneath (clear quadcopter underside profile)
    for side in (-1.0, 1.0):
        body.add_box((0.016, 0.015, 0.27), center=(side * 0.105, -0.088, 0.0), mat_idx=m_arm_dark)
        body.add_box((0.019, 0.018, 0.032), center=(side * 0.105, -0.088, -0.125), mat_idx=m_accent_orange)
        body.add_box((0.019, 0.018, 0.032), center=(side * 0.105, -0.088, 0.125), mat_idx=m_accent_orange)
        for z_strut in (-0.075, 0.075):
            body.add_box(
                (0.014, 0.084, 0.016),
                center=(side * 0.082, -0.048, z_strut),
                mat_idx=m_arm_dark,
                rot_xyz=(0.0, 0.0, side * 0.34),
            )

    # 4 Diagonal X-Frame Arms, Motors, Status LEDs & Circular Rotor Guards
    # Motor hubs at (+-0.178, 0.016, +-0.178) -> diagonal motor spacing 0.503 m,
    # outer guard-to-guard span along X & Z = (0.178 + 0.126)*2 = 0.608 m (diagonal ~0.75 m).
    arm_specs = [
        ("RotorFL", -0.178, -0.178, math.pi * 0.25, m_led_red),
        ("RotorFR", +0.178, -0.178, -math.pi * 0.25, m_led_green),
        ("RotorRL", -0.178, +0.178, -math.pi * 0.25, m_led_amber),
        ("RotorRR", +0.178, +0.178, math.pi * 0.25, m_led_amber),
    ]
    for _name, mx, mz, arm_yaw, led_mat in arm_specs:
        # Arm boom from center to motor hub
        body.add_box(
            (0.028, 0.020, 0.255),
            center=(mx * 0.52, 0.012, mz * 0.52),
            mat_idx=m_arm_dark,
            rot_xyz=(0.0, arm_yaw, 0.0),
        )
        # Bright safety stripe along top of each arm
        body.add_box(
            (0.014, 0.004, 0.12),
            center=(mx * 0.54, 0.023, mz * 0.54),
            mat_idx=m_accent_orange,
            rot_xyz=(0.0, arm_yaw, 0.0),
        )
        # Motor mount pod + copper stator ring + metallic rotor bell
        body.add_cylinder(0.028, 0.028, 0.018, center=(mx, 0.010, mz), mat_idx=m_arm_dark, segments=18)
        body.add_cylinder(0.024, 0.024, 0.014, center=(mx, 0.024, mz), mat_idx=m_copper, segments=18)
        body.add_cylinder(0.026, 0.024, 0.016, center=(mx, 0.036, mz), mat_idx=m_metal, segments=18)

        # High-visibility status LED pod on underside of motor mount
        body.add_sphere(0.013, center=(mx, -0.005, mz), mat_idx=led_mat, rings=6, sectors=10)

        # Circular ducted rotor guard around each propeller
        body.add_hollow_ring(
            inner_r=0.112,
            outer_r=0.126,
            height=0.030,
            center=(mx, 0.038, mz),
            mat_idx=m_guard,
            segments=28,
        )
        # 3 radial struts bracing guard ring to motor pod
        for k in range(3):
            ang = k * (2.0 * math.pi / 3.0) + math.atan2(mz, mx)
            ca, sa = math.cos(ang), math.sin(ang)
            body.add_box(
                (0.095, 0.008, 0.010),
                center=(mx + ca * 0.068, 0.020, mz + sa * 0.068),
                mat_idx=m_arm_dark,
                rot_xyz=(0.0, -ang, 0.0),
            )

    root_idx = w.add_node("DroneBody", body)

    # 4 Separate Articulated Rotor Nodes (so drone.tscn spins them smoothly in _process!)
    for r_name, mx, mz, _yaw, _led in arm_specs:
        rotor = AerialMeshBuilder()
        # Central spinner nut
        rotor.add_cylinder(0.012, 0.006, 0.014, center=(0.0, 0.006, 0.0), mat_idx=m_metal, segments=12)
        # 3 angled propeller blades with bright yellow-orange outer tips
        for b in range(3):
            ang = b * (2.0 * math.pi / 3.0)
            ca, sa = math.cos(ang), math.sin(ang)
            # Inner carbon blade (r = 0.012..0.076)
            rotor.add_box(
                (0.068, 0.004, 0.020),
                center=(ca * 0.044, 0.002, sa * 0.044),
                mat_idx=m_blade_dark,
                rot_xyz=(0.18, -ang, 0.0),
            )
            # High-contrast yellow outer blade tip (r = 0.076..0.104)
            rotor.add_box(
                (0.030, 0.0045, 0.021),
                center=(ca * 0.090, 0.002, sa * 0.090),
                mat_idx=m_tip_yellow,
                rot_xyz=(0.18, -ang, 0.0),
            )
        w.add_node(r_name, rotor, translation=(mx, 0.046, mz), parent_idx=root_idx)

    out_path = AERIAL_MODELS_DIR / "drone.glb"
    size_bytes = w.save(out_path)
    return out_path, size_bytes


def build_missile_glb(textures: dict[str, Path]) -> tuple[Path, int]:
    """Tactical cruise / rocket missile (2.05 m long, 0.24 m diameter, nose along -Z)."""
    w = TexturedGlbWriter()

    m_fuselage = w.add_material(
        "MissileFuselage",
        color=(1.0, 1.0, 1.0, 1.0),
        roughness=0.42,
        metallic=0.25,
        texture_path=textures["missile_fuselage"],
    )
    m_warhead = w.add_material(
        "MissileWarheadCone",
        color=(1.0, 1.0, 1.0, 1.0),
        roughness=0.46,
        metallic=0.10,
        texture_path=textures["missile_warhead_cone"],
    )
    m_seeker_ring = w.add_material("MissileSeekerRing", (0.10, 0.12, 0.16), roughness=0.22, metallic=0.45)
    m_wing_slate = w.add_material("MissileWingSlate", (0.18, 0.21, 0.26), roughness=0.48, metallic=0.38)
    m_wing_tip = w.add_material("MissileWingTipRed", (0.84, 0.16, 0.09), roughness=0.40, metallic=0.10)
    m_fin_dark = w.add_material("MissileTailFinDark", (0.15, 0.17, 0.21), roughness=0.48, metallic=0.42)
    m_fin_tip = w.add_material("MissileTailTipOrange", (0.94, 0.52, 0.08), roughness=0.38, metallic=0.08)
    m_nozzle = w.add_material("MissileNozzleMetal", (0.20, 0.21, 0.24), roughness=0.32, metallic=0.85)
    m_nozzle_inner = w.add_material("MissileNozzleInner", (0.06, 0.06, 0.07), roughness=0.85, metallic=0.20)
    m_seeker_tip = w.add_material("MissileSeekerTip", (0.78, 0.82, 0.88), roughness=0.18, metallic=0.90)
    m_spine = w.add_material("MissileSpineMetal", (0.34, 0.37, 0.42), roughness=0.42, metallic=0.55)

    mb = AerialMeshBuilder()

    # Note on cylinder rotation around X by -pi/2:
    # Local +Y (top, v=0) maps to -Z (nose); Local -Y (bottom, v=1) maps to +Z (tail).
    rot_neg_x = (-math.pi * 0.5, 0.0, 0.0)

    # 1. Main cylindrical fuselage: z = -0.52 (nose shoulder) to z = +0.84 (aft collar) -> length 1.36 m, center z = +0.16
    mb.add_cylinder(
        radius_bottom=0.120,
        radius_top=0.120,
        height=1.36,
        center=(0.0, 0.0, 0.16),
        mat_idx=m_fuselage,
        segments=28,
        rot_xyz=rot_neg_x,
        cap_bottom=True,
        cap_top=True,
    )

    # 2. Smooth 4-stage aerodynamic ogive tactical red-orange nose cone: z = -0.52 to z = -1.05
    ogive_stages = [
        (-0.52, -0.68, 0.120, 0.101, m_warhead),
        (-0.68, -0.84, 0.101, 0.068, m_warhead),
        (-0.84, -0.91, 0.068, 0.048, m_seeker_ring),  # Single crisp dark optical seeker ring!
        (-0.91, -1.05, 0.048, 0.010, m_warhead),
    ]
    for z_aft, z_fwd, r_aft, r_fwd, mat_seg in ogive_stages:
        seg_h = abs(z_aft - z_fwd)
        seg_cz = 0.5 * (z_aft + z_fwd)
        mb.add_cylinder(
            radius_bottom=r_aft,
            radius_top=r_fwd,
            height=seg_h,
            center=(0.0, 0.0, seg_cz),
            mat_idx=mat_seg,
            segments=28,
            rot_xyz=rot_neg_x,
            cap_bottom=(z_aft == -0.52),
            cap_top=(z_fwd == -1.05),
        )
    # Metallic optical seeker dome tip at z = -1.05
    mb.add_sphere(0.015, center=(0.0, 0.0, -1.045), mat_idx=m_seeker_tip, rings=8, sectors=14)

    # 3. Raised fuselage structural collar rings + dorsal avionics spine + ventral guidance fairing
    for z_ring in (-0.515, -0.14, 0.44, 0.835):
        mb.add_cylinder(
            radius_bottom=0.126,
            radius_top=0.126,
            height=0.024,
            center=(0.0, 0.0, z_ring),
            mat_idx=m_spine,
            segments=28,
            rot_xyz=rot_neg_x,
            cap_bottom=False,
            cap_top=False,
        )
    # Dorsal cable raceway (+Y)
    mb.add_box((0.042, 0.028, 1.18), center=(0.0, 0.124, 0.15), mat_idx=m_spine)
    # Ventral intake / telemetry pod (-Y)
    mb.add_box((0.056, 0.032, 0.44), center=(0.0, -0.126, 0.14), mat_idx=m_wing_slate)

    # 4. 4 Mid-Body Swept Delta Wings (cruciform at 0, 90, 180, 270 deg) — total span 0.88 m
    for k in range(4):
        roll = k * (math.pi * 0.5)
        # Main delta wing panel (inner_r=0.105 -> mid_r=0.38)
        mb.add_swept_fin(
            inner_r=0.105,
            outer_r=0.38,
            root_z0=-0.08,
            root_z1=0.36,
            tip_z0=0.15,
            tip_z1=0.36,
            root_thickness=0.024,
            tip_thickness=0.013,
            roll_rad=roll,
            mat_idx=m_wing_slate,
        )
        # High-contrast red-orange wingtip section (0.38 -> 0.44)
        mb.add_swept_fin(
            inner_r=0.378,
            outer_r=0.44,
            root_z0=0.148,
            root_z1=0.36,
            tip_z0=0.20,
            tip_z1=0.36,
            root_thickness=0.013,
            tip_thickness=0.008,
            roll_rad=roll,
            mat_idx=m_wing_tip,
        )

    # 5. 4 Tail Stabilizer Control Fins (cruciform at 0, 90, 180, 270 deg) — total span 0.68 m
    for k in range(4):
        roll = k * (math.pi * 0.5)
        mb.add_swept_fin(
            inner_r=0.102,
            outer_r=0.295,
            root_z0=0.58,
            root_z1=0.84,
            tip_z0=0.69,
            tip_z1=0.86,
            root_thickness=0.020,
            tip_thickness=0.011,
            roll_rad=roll,
            mat_idx=m_fin_dark,
        )
        mb.add_swept_fin(
            inner_r=0.293,
            outer_r=0.34,
            root_z0=0.688,
            root_z1=0.86,
            tip_z0=0.72,
            tip_z1=0.86,
            root_thickness=0.011,
            tip_thickness=0.007,
            roll_rad=roll,
            mat_idx=m_fin_tip,
        )

    # 6. Rear tapered boat-tail + rocket thruster nozzle (z = +0.84 to +1.00)
    mb.add_cylinder(
        radius_bottom=0.092,
        radius_top=0.120,
        height=0.08,
        center=(0.0, 0.0, 0.88),
        mat_idx=m_nozzle,
        segments=24,
        rot_xyz=rot_neg_x,
    )
    # Diverging thruster nozzle bell (z = +0.92 to +1.00)
    mb.add_cylinder(
        radius_bottom=0.102,
        radius_top=0.080,
        height=0.08,
        center=(0.0, 0.0, 0.96),
        mat_idx=m_nozzle,
        segments=24,
        rot_xyz=rot_neg_x,
        cap_bottom=False,
    )
    # Recessed dark exhaust throat cone
    mb.add_cylinder(
        radius_bottom=0.088,
        radius_top=0.042,
        height=0.06,
        center=(0.0, 0.0, 0.965),
        mat_idx=m_nozzle_inner,
        segments=20,
        rot_xyz=rot_neg_x,
    )

    w.add_node("MissileBody", mb)

    out_path = AERIAL_MODELS_DIR / "missile.glb"
    size_bytes = w.save(out_path)
    return out_path, size_bytes


def main() -> int:
    print("Generating aerial PNG textures ->", AERIAL_TEXTURES_DIR)
    textures = generate_aerial_textures()
    for name, path in textures.items():
        print(f"  [TEX] {name}: {path.name} ({path.stat().st_size:,} bytes)")

    print("Generating aerial 3D GLB models ->", AERIAL_MODELS_DIR)
    for fn in (build_drone_glb, build_missile_glb):
        out_path, size_bytes = fn(textures)
        print(f"  [GLB] {out_path.name} ({size_bytes:,} bytes)")

    print("AERIAL_ASSETS_DONE")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
