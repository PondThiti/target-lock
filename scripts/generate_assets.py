"""Procedural 3D Asset (.glb) & Texture (.png) Generator for Target-Lock NYC Map.

Generates real, inspectable, multi-part glTF 2.0 binary (.glb) models under
`godot_hud/assets/models/` and crisp PNG textures under
`godot_hud/assets/textures/` using only standard library + numpy + Pillow.

Target props (`bottle.glb`, `cup.glb`, `cell_phone.glb`) closely match the
proportions, silhouettes, and surface cues of the YOLO26 training distribution.
"""

from __future__ import annotations

import json
import math
import struct
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = Path(__file__).resolve().parent.parent
MODELS_DIR = REPO_ROOT / "godot_hud" / "assets" / "models"
TEXTURES_DIR = REPO_ROOT / "godot_hud" / "assets" / "textures"


# ---------------------------------------------------------------------------
# Pure-Python glTF 2.0 Binary (.glb) Builder (Right-handed Y-up, CCW winding)
# ---------------------------------------------------------------------------


class MeshBuilder:
    """Accumulates triangles grouped by material index."""

    def __init__(self) -> None:
        # mat_idx -> list of (pos[N,3], norm[N,3], uv[N,2], idx[M])
        self._buckets: dict[int, list[tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]]] = {}

    def add_mesh(
        self,
        positions: np.ndarray,
        normals: np.ndarray,
        uvs: np.ndarray,
        indices: np.ndarray,
        mat_idx: int,
    ) -> None:
        pos = np.asarray(positions, dtype=np.float32).reshape(-1, 3)
        nrm = np.asarray(normals, dtype=np.float32).reshape(-1, 3)
        uv = np.asarray(uvs, dtype=np.float32).reshape(-1, 2)
        idx = np.asarray(indices, dtype=np.uint32).reshape(-1)
        self._buckets.setdefault(mat_idx, []).append((pos, nrm, uv, idx))

    def _transform(
        self,
        pos: np.ndarray,
        nrm: np.ndarray,
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        rot_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
    ) -> tuple[np.ndarray, np.ndarray]:
        rx, ry, rz = rot_xyz
        if rx != 0.0 or ry != 0.0 or rz != 0.0:
            cx, sx = math.cos(rx), math.sin(rx)
            cy, sy = math.cos(ry), math.sin(ry)
            cz, sz = math.cos(rz), math.sin(rz)
            mx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]], dtype=np.float32)
            my = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]], dtype=np.float32)
            mz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]], dtype=np.float32)
            rmat = my @ mx @ mz
            pos = pos @ rmat.T
            nrm = nrm @ rmat.T
        if center != (0.0, 0.0, 0.0):
            pos = pos + np.array(center, dtype=np.float32)
        return pos, nrm

    def add_box(
        self,
        size: tuple[float, float, float],
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        mat_idx: int = 0,
        rot_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
        uv_scale: tuple[float, float] = (1.0, 1.0),
    ) -> None:
        hx, hy, hz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
        us, vs = uv_scale
        # 6 faces, each 4 vertices in CCW order viewed from outside
        faces = [
            # +Z front
            (
                [(-hx, -hy, hz), (hx, -hy, hz), (hx, hy, hz), (-hx, hy, hz)],
                (0.0, 0.0, 1.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
            # -Z back
            (
                [(hx, -hy, -hz), (-hx, -hy, -hz), (-hx, hy, -hz), (hx, hy, -hz)],
                (0.0, 0.0, -1.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
            # +X right
            (
                [(hx, -hy, hz), (hx, -hy, -hz), (hx, hy, -hz), (hx, hy, hz)],
                (1.0, 0.0, 0.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
            # -X left
            (
                [(-hx, -hy, -hz), (-hx, -hy, hz), (-hx, hy, hz), (-hx, hy, -hz)],
                (-1.0, 0.0, 0.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
            # +Y top
            (
                [(-hx, hy, hz), (hx, hy, hz), (hx, hy, -hz), (-hx, hy, -hz)],
                (0.0, 1.0, 0.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
            # -Y bottom
            (
                [(-hx, -hy, -hz), (hx, -hy, -hz), (hx, -hy, hz), (-hx, -hy, hz)],
                (0.0, -1.0, 0.0),
                [(0, vs), (us, vs), (us, 0), (0, 0)],
            ),
        ]
        pos_list: list[tuple[float, float, float]] = []
        nrm_list: list[tuple[float, float, float]] = []
        uv_list: list[tuple[float, float]] = []
        idx_list: list[int] = []
        for fi, (verts, normal, uvs) in enumerate(faces):
            base = fi * 4
            pos_list.extend(verts)
            nrm_list.extend([normal] * 4)
            uv_list.extend(uvs)
            idx_list.extend([base, base + 1, base + 2, base, base + 2, base + 3])

        pos = np.array(pos_list, dtype=np.float32)
        nrm = np.array(nrm_list, dtype=np.float32)
        uv = np.array(uv_list, dtype=np.float32)
        idx = np.array(idx_list, dtype=np.uint32)
        pos, nrm = self._transform(pos, nrm, center=center, rot_xyz=rot_xyz)
        self.add_mesh(pos, nrm, uv, idx, mat_idx)

    def add_cylinder(
        self,
        radius_bottom: float,
        radius_top: float,
        height: float,
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        mat_idx: int = 0,
        segments: int = 24,
        rot_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
        cap_bottom: bool = True,
        cap_top: bool = True,
    ) -> None:
        half_h = height * 0.5
        pos_list: list[list[float]] = []
        nrm_list: list[list[float]] = []
        uv_list: list[list[float]] = []
        idx_list: list[int] = []

        # Side wall
        slope_y = (radius_bottom - radius_top) / max(height, 1e-6)
        side_base = 0
        for i in range(segments + 1):
            t = i / segments
            ang = t * 2.0 * math.pi
            ca, sa = math.cos(ang), math.sin(ang)
            nx, ny, nz = ca, slope_y, sa
            nlen = math.sqrt(nx * nx + ny * ny + nz * nz)
            nx, ny, nz = nx / nlen, ny / nlen, nz / nlen
            # Bottom ring vertex
            pos_list.append([radius_bottom * ca, -half_h, radius_bottom * sa])
            nrm_list.append([nx, ny, nz])
            uv_list.append([t, 1.0])
            # Top ring vertex
            pos_list.append([radius_top * ca, half_h, radius_top * sa])
            nrm_list.append([nx, ny, nz])
            uv_list.append([t, 0.0])

        for i in range(segments):
            b0 = side_base + i * 2
            t0 = b0 + 1
            b1 = b0 + 2
            t1 = b0 + 3
            # CCW from outside (right-handed Y-up: +Z toward viewer when ang=+pi/2)
            idx_list.extend([b0, t0, b1, t0, t1, b1])

        # Top cap (+Y)
        if cap_top and radius_top > 1e-6:
            c_idx = len(pos_list)
            pos_list.append([0.0, half_h, 0.0])
            nrm_list.append([0.0, 1.0, 0.0])
            uv_list.append([0.5, 0.5])
            ring_start = len(pos_list)
            for i in range(segments + 1):
                ang = (i / segments) * 2.0 * math.pi
                ca, sa = math.cos(ang), math.sin(ang)
                pos_list.append([radius_top * ca, half_h, radius_top * sa])
                nrm_list.append([0.0, 1.0, 0.0])
                uv_list.append([0.5 + 0.5 * ca, 0.5 + 0.5 * sa])
            for i in range(segments):
                idx_list.extend([c_idx, ring_start + i + 1, ring_start + i])

        # Bottom cap (-Y)
        if cap_bottom and radius_bottom > 1e-6:
            c_idx = len(pos_list)
            pos_list.append([0.0, -half_h, 0.0])
            nrm_list.append([0.0, -1.0, 0.0])
            uv_list.append([0.5, 0.5])
            ring_start = len(pos_list)
            for i in range(segments + 1):
                ang = (i / segments) * 2.0 * math.pi
                ca, sa = math.cos(ang), math.sin(ang)
                pos_list.append([radius_bottom * ca, -half_h, radius_bottom * sa])
                nrm_list.append([0.0, -1.0, 0.0])
                uv_list.append([0.5 + 0.5 * ca, 0.5 + 0.5 * sa])
            for i in range(segments):
                idx_list.extend([c_idx, ring_start + i, ring_start + i + 1])

        pos = np.array(pos_list, dtype=np.float32)
        nrm = np.array(nrm_list, dtype=np.float32)
        uv = np.array(uv_list, dtype=np.float32)
        idx = np.array(idx_list, dtype=np.uint32)
        pos, nrm = self._transform(pos, nrm, center=center, rot_xyz=rot_xyz)
        self.add_mesh(pos, nrm, uv, idx, mat_idx)

    def add_sphere(
        self,
        radius: float,
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        mat_idx: int = 0,
        rings: int = 10,
        sectors: int = 16,
        scale: tuple[float, float, float] = (1.0, 1.0, 1.0),
    ) -> None:
        pos_list: list[list[float]] = []
        nrm_list: list[list[float]] = []
        uv_list: list[list[float]] = []
        idx_list: list[int] = []

        sx, sy, sz = scale
        for r in range(rings + 1):
            v = r / rings
            phi = v * math.pi  # 0 (north pole +Y) to pi (south pole -Y)
            sp, cp = math.sin(phi), math.cos(phi)
            for s in range(sectors + 1):
                u = s / sectors
                theta = u * 2.0 * math.pi
                st, ct = math.sin(theta), math.cos(theta)
                nx, ny, nz = sp * ct, cp, sp * st
                px, py, pz = radius * nx * sx, radius * ny * sy, radius * nz * sz
                # Adjust normal for non-uniform scale
                nnx, nny, nnz = nx / max(sx, 1e-4), ny / max(sy, 1e-4), nz / max(sz, 1e-4)
                nlen = math.sqrt(nnx * nnx + nny * nny + nnz * nnz)
                pos_list.append([px + center[0], py + center[1], pz + center[2]])
                nrm_list.append([nnx / nlen, nny / nlen, nnz / nlen])
                uv_list.append([u, v])

        stride = sectors + 1
        for r in range(rings):
            for s in range(sectors):
                i0 = r * stride + s
                i1 = i0 + 1
                i2 = i0 + stride
                i3 = i2 + 1
                idx_list.extend([i0, i1, i2, i1, i3, i2])

        self.add_mesh(
            np.array(pos_list, dtype=np.float32),
            np.array(nrm_list, dtype=np.float32),
            np.array(uv_list, dtype=np.float32),
            np.array(idx_list, dtype=np.uint32),
            mat_idx,
        )

    def add_torus(
        self,
        major_radius: float,
        minor_radius: float,
        center: tuple[float, float, float] = (0.0, 0.0, 0.0),
        mat_idx: int = 0,
        major_seg: int = 20,
        minor_seg: int = 12,
        rot_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
        arc_start: float = 0.0,
        arc_end: float = 2.0 * math.pi,
    ) -> None:
        pos_list: list[list[float]] = []
        nrm_list: list[list[float]] = []
        uv_list: list[list[float]] = []
        idx_list: list[int] = []

        for i in range(major_seg + 1):
            u = i / major_seg
            theta = arc_start + u * (arc_end - arc_start)
            ct, st = math.cos(theta), math.sin(theta)
            for j in range(minor_seg + 1):
                v = j / minor_seg
                phi = v * 2.0 * math.pi
                cp, sp = math.cos(phi), math.sin(phi)
                rr = major_radius + minor_radius * cp
                px = rr * ct
                py = minor_radius * sp
                pz = rr * st
                nx = cp * ct
                ny = sp
                nz = cp * st
                pos_list.append([px, py, pz])
                nrm_list.append([nx, ny, nz])
                uv_list.append([u, v])

        stride = minor_seg + 1
        for i in range(major_seg):
            for j in range(minor_seg):
                a = i * stride + j
                b = (i + 1) * stride + j
                c = a + 1
                d = b + 1
                idx_list.extend([a, c, b, c, d, b])

        pos = np.array(pos_list, dtype=np.float32)
        nrm = np.array(nrm_list, dtype=np.float32)
        uv = np.array(uv_list, dtype=np.float32)
        idx = np.array(idx_list, dtype=np.uint32)
        pos, nrm = self._transform(pos, nrm, center=center, rot_xyz=rot_xyz)
        self.add_mesh(pos, nrm, uv, idx, mat_idx)

    def build_primitives(self) -> list[tuple[int, np.ndarray, np.ndarray, np.ndarray, np.ndarray]]:
        """Merge buckets per material into indexed primitives."""
        out: list[tuple[int, np.ndarray, np.ndarray, np.ndarray, np.ndarray]] = []
        for mat_idx in sorted(self._buckets.keys()):
            chunks = self._buckets[mat_idx]
            pos_all: list[np.ndarray] = []
            nrm_all: list[np.ndarray] = []
            uv_all: list[np.ndarray] = []
            idx_all: list[np.ndarray] = []
            offset = 0
            for pos, nrm, uv, idx in chunks:
                pos_all.append(pos)
                nrm_all.append(nrm)
                uv_all.append(uv)
                idx_all.append(idx + np.uint32(offset))
                offset += pos.shape[0]
            out.append(
                (
                    mat_idx,
                    np.concatenate(pos_all, axis=0),
                    np.concatenate(nrm_all, axis=0),
                    np.concatenate(uv_all, axis=0),
                    np.concatenate(idx_all, axis=0),
                )
            )
        return out


class GlbWriter:
    """Writes multi-node, multi-material glTF 2.0 binary (.glb) scenes."""

    def __init__(self) -> None:
        self.materials: list[dict[str, Any]] = []
        self.nodes: list[dict[str, Any]] = []
        self.meshes: list[dict[str, Any]] = []
        self.accessors: list[dict[str, Any]] = []
        self.buffer_views: list[dict[str, Any]] = []
        self.bin_data = bytearray()
        self.root_nodes: list[int] = []

    def add_material(
        self,
        name: str,
        color: tuple[float, float, float, float] | tuple[float, float, float],
        roughness: float = 0.6,
        metallic: float = 0.0,
        emissive: tuple[float, float, float] | None = None,
        alpha_blend: bool = False,
        double_sided: bool = False,
    ) -> int:
        rgba = list(color) if len(color) == 4 else [color[0], color[1], color[2], 1.0]
        mat: dict[str, Any] = {
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorFactor": [float(c) for c in rgba],
                "metallicFactor": float(metallic),
                "roughnessFactor": float(roughness),
            },
        }
        if emissive is not None:
            mat["emissiveFactor"] = [float(e) for e in emissive]
        if alpha_blend or rgba[3] < 0.999:
            mat["alphaMode"] = "BLEND"
        if double_sided:
            mat["doubleSided"] = True
        idx = len(self.materials)
        self.materials.append(mat)
        return idx

    def _append_buffer(self, raw: bytes, target: int) -> int:
        while len(self.bin_data) % 4 != 0:
            self.bin_data.append(0)
        offset = len(self.bin_data)
        self.bin_data.extend(raw)
        bv_idx = len(self.buffer_views)
        self.buffer_views.append(
            {
                "buffer": 0,
                "byteOffset": offset,
                "byteLength": len(raw),
                "target": target,
            }
        )
        return bv_idx

    def _add_mesh(self, name: str, builder: MeshBuilder) -> int:
        primitives_json: list[dict[str, Any]] = []
        for mat_idx, pos, nrm, uv, idx in builder.build_primitives():
            pos_bv = self._append_buffer(pos.astype("<f4").tobytes(), 34962)
            nrm_bv = self._append_buffer(nrm.astype("<f4").tobytes(), 34962)
            uv_bv = self._append_buffer(uv.astype("<f4").tobytes(), 34962)
            idx_bv = self._append_buffer(idx.astype("<u4").tobytes(), 34963)

            pos_acc = len(self.accessors)
            self.accessors.append(
                {
                    "bufferView": pos_bv,
                    "componentType": 5126,
                    "count": int(pos.shape[0]),
                    "type": "VEC3",
                    "min": [float(x) for x in pos.min(axis=0)],
                    "max": [float(x) for x in pos.max(axis=0)],
                }
            )
            nrm_acc = len(self.accessors)
            self.accessors.append(
                {
                    "bufferView": nrm_bv,
                    "componentType": 5126,
                    "count": int(nrm.shape[0]),
                    "type": "VEC3",
                }
            )
            uv_acc = len(self.accessors)
            self.accessors.append(
                {
                    "bufferView": uv_bv,
                    "componentType": 5126,
                    "count": int(uv.shape[0]),
                    "type": "VEC2",
                }
            )
            idx_acc = len(self.accessors)
            self.accessors.append(
                {
                    "bufferView": idx_bv,
                    "componentType": 5125,
                    "count": int(idx.shape[0]),
                    "type": "SCALAR",
                }
            )

            primitives_json.append(
                {
                    "attributes": {
                        "POSITION": pos_acc,
                        "NORMAL": nrm_acc,
                        "TEXCOORD_0": uv_acc,
                    },
                    "indices": idx_acc,
                    "material": mat_idx,
                }
            )

        mesh_idx = len(self.meshes)
        self.meshes.append({"name": name, "primitives": primitives_json})
        return mesh_idx

    def add_node(
        self,
        name: str,
        builder: MeshBuilder | None = None,
        translation: tuple[float, float, float] | None = None,
        parent_idx: int | None = None,
    ) -> int:
        node: dict[str, Any] = {"name": name}
        if translation is not None and translation != (0.0, 0.0, 0.0):
            node["translation"] = [float(t) for t in translation]
        if builder is not None:
            node["mesh"] = self._add_mesh(name + "_Mesh", builder)

        node_idx = len(self.nodes)
        self.nodes.append(node)
        if parent_idx is None:
            self.root_nodes.append(node_idx)
        else:
            self.nodes[parent_idx].setdefault("children", []).append(node_idx)
        return node_idx

    def save(self, path: Path) -> int:
        path.parent.mkdir(parents=True, exist_ok=True)
        while len(self.bin_data) % 4 != 0:
            self.bin_data.append(0)

        gltf: dict[str, Any] = {
            "asset": {"version": "2.0", "generator": "Target-Lock Asset Generator"},
            "scene": 0,
            "scenes": [{"name": "Scene", "nodes": self.root_nodes}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "accessors": self.accessors,
            "bufferViews": self.buffer_views,
            "buffers": [{"byteLength": len(self.bin_data)}],
        }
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


# ---------------------------------------------------------------------------
# Target Prop .glb Builders (Closely matched to YOLO26 best.pt training data)
# ---------------------------------------------------------------------------


def build_bottle_glb(out_path: Path) -> int:
    w = GlbWriter()
    # Matches variant 0 (translucent plastic water bottle) in world_scene.gd
    m_body = w.add_material("BottleBody", (0.76, 0.90, 0.98, 0.62), roughness=0.14, metallic=0.05, alpha_blend=True)
    m_cap = w.add_material("BottleCap", (0.10, 0.45, 0.90), roughness=0.38, metallic=0.05)
    m_label = w.add_material("BottleLabel", (0.14, 0.56, 0.88), roughness=0.42, metallic=0.0)
    m_stripe = w.add_material("BottleLabelAccent", (0.94, 0.96, 0.99), roughness=0.45, metallic=0.0)

    mb = MeshBuilder()
    body_r = 0.038
    body_h = 0.165
    shoulder_h = 0.040
    neck_r = 0.0155
    neck_h = 0.026
    cap_h = 0.019

    # Base + main body
    mb.add_cylinder(body_r * 0.96, body_r, body_h, center=(0.0, body_h * 0.5, 0.0), mat_idx=m_body, segments=24)
    # Tapered shoulder
    mb.add_cylinder(body_r, neck_r, shoulder_h, center=(0.0, body_h + shoulder_h * 0.5, 0.0), mat_idx=m_body, segments=24)
    # Neck
    mb.add_cylinder(neck_r, neck_r, neck_h, center=(0.0, body_h + shoulder_h + neck_h * 0.5, 0.0), mat_idx=m_body, segments=20)
    # Cap with collar ring
    cap_y = body_h + shoulder_h + neck_h
    mb.add_cylinder(neck_r * 1.18, neck_r * 1.15, cap_h, center=(0.0, cap_y + cap_h * 0.5, 0.0), mat_idx=m_cap, segments=20)
    # Wrap-around label band + crisp horizontal white stripe
    mb.add_cylinder(body_r * 1.025, body_r * 1.025, body_h * 0.36, center=(0.0, body_h * 0.52, 0.0), mat_idx=m_label, segments=24, cap_bottom=False, cap_top=False)
    mb.add_cylinder(body_r * 1.032, body_r * 1.032, body_h * 0.08, center=(0.0, body_h * 0.52, 0.0), mat_idx=m_stripe, segments=24, cap_bottom=False, cap_top=False)

    w.add_node("Bottle", mb)
    return w.save(out_path)


def build_cup_glb(out_path: Path) -> int:
    w = GlbWriter()
    # Matches ceramic mug (variant 0 in world_scene.gd — 0.977 AP50!)
    m_ceramic = w.add_material("CupCeramic", (0.86, 0.30, 0.22), roughness=0.24, metallic=0.04)
    m_rim = w.add_material("CupRim", (0.94, 0.92, 0.88), roughness=0.22, metallic=0.02)
    m_coffee = w.add_material("CupCoffee", (0.12, 0.08, 0.05), roughness=0.20, metallic=0.0)

    mb = MeshBuilder()
    cup_h = 0.112
    top_r = 0.046
    bot_r = 0.042

    # Main mug body
    mb.add_cylinder(bot_r, top_r, cup_h, center=(0.0, cup_h * 0.5, 0.0), mat_idx=m_ceramic, segments=24)
    # Subtle rim lip
    mb.add_torus(top_r * 0.97, 0.004, center=(0.0, cup_h - 0.002, 0.0), mat_idx=m_rim, major_seg=24, minor_seg=8)
    # Dark coffee interior disk
    mb.add_cylinder(top_r * 0.84, top_r * 0.84, 0.005, center=(0.0, cup_h - 0.001, 0.0), mat_idx=m_coffee, segments=20)
    # Prominent C-handle on +X side
    mb.add_torus(
        major_radius=cup_h * 0.25,
        minor_radius=cup_h * 0.068,
        center=(top_r * 0.98, cup_h * 0.52, 0.0),
        mat_idx=m_ceramic,
        major_seg=20,
        minor_seg=10,
        rot_xyz=(math.pi * 0.5, 0.0, 0.0),
    )

    w.add_node("Cup", mb)
    return w.save(out_path)


def build_cell_phone_glb(out_path: Path) -> int:
    w = GlbWriter()
    # Matches world_scene.gd smartphone with glowing front screen + UI bar + rear camera island
    m_chassis = w.add_material("PhoneChassis", (0.14, 0.16, 0.20), roughness=0.28, metallic=0.55)
    m_bezel = w.add_material("PhoneBezel", (0.05, 0.06, 0.08), roughness=0.14, metallic=0.20)
    m_screen = w.add_material("PhoneScreen", (0.24, 0.62, 0.92), roughness=0.10, metallic=0.05, emissive=(0.18, 0.48, 0.78))
    m_uibar = w.add_material("PhoneUIBar", (0.95, 0.97, 1.0), roughness=0.15, metallic=0.0, emissive=(0.75, 0.82, 0.92))
    m_tile = w.add_material("PhoneUITile", (0.96, 0.56, 0.20), roughness=0.18, metallic=0.0, emissive=(0.55, 0.30, 0.10))
    m_island = w.add_material("CameraIsland", (0.06, 0.07, 0.09), roughness=0.20, metallic=0.35)
    m_lens = w.add_material("CameraLens", (0.02, 0.03, 0.05), roughness=0.08, metallic=0.88)

    mb = MeshBuilder()
    pw = 0.080
    ph = 0.165
    pt = 0.011
    # Origin at bottom center so sitting on a table sits cleanly at y=0
    cy = ph * 0.5 + 0.002

    # Beveled body + front bezel
    mb.add_box((pw, ph, pt), center=(0.0, cy, 0.0), mat_idx=m_chassis)
    mb.add_box((pw * 0.96, ph * 0.97, 0.002), center=(0.0, cy, pt * 0.5 + 0.0005), mat_idx=m_bezel)
    # Glowing screen (+Z)
    mb.add_box((pw * 0.88, ph * 0.90, 0.002), center=(0.0, cy, pt * 0.5 + 0.0016), mat_idx=m_screen)
    # Crisp UI header bar + app tiles (matches world_scene.gd training signal)
    mb.add_box((pw * 0.68, ph * 0.13, 0.0014), center=(0.0, cy + ph * 0.24, pt * 0.5 + 0.0028), mat_idx=m_uibar)
    mb.add_box((pw * 0.68, ph * 0.09, 0.0014), center=(0.0, cy + ph * 0.04, pt * 0.5 + 0.0028), mat_idx=m_uibar)
    mb.add_box((pw * 0.28, ph * 0.16, 0.0014), center=(-pw * 0.18, cy - ph * 0.18, pt * 0.5 + 0.0028), mat_idx=m_tile)
    mb.add_box((pw * 0.28, ph * 0.16, 0.0014), center=(pw * 0.18, cy - ph * 0.18, pt * 0.5 + 0.0028), mat_idx=m_uibar)

    # Rear camera module (-Z)
    mb.add_box((pw * 0.38, pw * 0.42, 0.004), center=(-pw * 0.21, cy + ph * 0.29, -(pt * 0.5 + 0.002)), mat_idx=m_island)
    for idx_l in range(2):
        mb.add_cylinder(
            pw * 0.088,
            pw * 0.088,
            0.004,
            center=(-pw * 0.21, cy + ph * 0.34 - idx_l * pw * 0.19, -(pt * 0.5 + 0.0042)),
            mat_idx=m_lens,
            segments=16,
            rot_xyz=(math.pi * 0.5, 0.0, 0.0),
        )

    w.add_node("CellPhone", mb)
    return w.save(out_path)


# ---------------------------------------------------------------------------
# NYC Buildings & Architecture .glb Builders
# ---------------------------------------------------------------------------


def build_brownstone_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_stone = w.add_material("Brownstone", (0.48, 0.31, 0.23), roughness=0.84)
    m_trim = w.add_material("StoneTrim", (0.58, 0.42, 0.33), roughness=0.78)
    m_dark = w.add_material("WindowFrame", (0.14, 0.12, 0.11), roughness=0.55)
    m_glass = w.add_material("WindowGlass", (0.20, 0.30, 0.40), roughness=0.14, metallic=0.25)
    m_lit = w.add_material("WindowLit", (0.95, 0.84, 0.58), roughness=0.20, emissive=(0.45, 0.36, 0.18))
    m_door = w.add_material("WoodDoor", (0.24, 0.13, 0.08), roughness=0.52)
    m_iron = w.add_material("WroughtIron", (0.10, 0.11, 0.13), roughness=0.45, metallic=0.65)
    m_roof = w.add_material("RoofTar", (0.22, 0.23, 0.25), roughness=0.92)

    mb = MeshBuilder()
    bw, bh, bd = 9.6, 13.0, 10.6
    # Main brownstone mass
    mb.add_box((bw, bh, bd), center=(0.0, bh * 0.5, 0.0), mat_idx=m_stone)
    # Rusticated basement plinth
    mb.add_box((bw + 0.24, 2.1, bd + 0.24), center=(0.0, 1.05, 0.0), mat_idx=m_trim)
    # Heavy overhanging roof cornice + parapet
    mb.add_box((bw + 0.65, 0.65, bd + 0.65), center=(0.0, bh + 0.15, 0.0), mat_idx=m_trim)
    mb.add_box((bw - 0.4, 0.25, bd - 0.4), center=(0.0, bh + 0.38, 0.0), mat_idx=m_roof)
    # Story belt courses
    for fy in (4.8, 8.6):
        mb.add_box((bw + 0.18, 0.22, bd + 0.18), center=(0.0, fy, 0.0), mat_idx=m_trim)

    # Front Stoop steps (+Z face)
    stoop_x = -2.2
    for s in range(6):
        step_h = 0.26 * (s + 1)
        step_z = bd * 0.5 + 2.0 - s * 0.34
        mb.add_box((2.4, 0.26, 0.38), center=(stoop_x, step_h - 0.13, step_z), mat_idx=m_trim)
    # Stoop landing + side railings
    mb.add_box((2.6, 1.56, 1.1), center=(stoop_x, 0.78, bd * 0.5 + 0.52), mat_idx=m_trim)
    for side in (-1.2, 1.2):
        mb.add_box((0.10, 0.95, 2.3), center=(stoop_x + side, 1.45, bd * 0.5 + 1.15), mat_idx=m_iron)
    # Recessed front doorway
    mb.add_box((1.75, 2.55, 0.24), center=(stoop_x, 2.85, bd * 0.5 + 0.04), mat_idx=m_trim)
    mb.add_box((1.35, 2.30, 0.16), center=(stoop_x, 2.74, bd * 0.5 + 0.09), mat_idx=m_door)

    # Windows on front (+Z) and back (-Z) across 3 stories
    win_xs = (-3.0, -0.4, 2.2, 3.6)
    for z_sign in (1.0, -1.0):
        fz = z_sign * (bd * 0.5 + 0.04)
        for floor_i, fy in enumerate((3.2, 6.7, 10.4)):
            xs = (0.4, 2.8) if (z_sign > 0 and floor_i == 0) else (-3.1, -1.0, 1.1, 3.2)
            for wi, wx in enumerate(xs):
                lit = (floor_i + wi) % 3 == 0
                # Frame + sill + lintel
                mb.add_box((1.28, 2.05, 0.12), center=(wx, fy, fz), mat_idx=m_dark)
                mb.add_box((1.06, 1.82, 0.08), center=(wx, fy, fz + z_sign * 0.04), mat_idx=m_lit if lit else m_glass)
                mb.add_box((1.46, 0.18, 0.24), center=(wx, fy + 1.08, fz + z_sign * 0.06), mat_idx=m_trim)
                mb.add_box((1.42, 0.14, 0.22), center=(wx, fy - 1.06, fz + z_sign * 0.06), mat_idx=m_trim)

    w.add_node("Brownstone", mb)
    return w.save(out_path)


def build_brick_walkup_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_brick = w.add_material("NYCBrick", (0.58, 0.24, 0.17), roughness=0.86)
    m_store = w.add_material("Storefront", (0.16, 0.20, 0.24), roughness=0.52)
    m_awning = w.add_material("StoreAwning", (0.12, 0.44, 0.28), roughness=0.74)
    m_glass = w.add_material("WalkupGlass", (0.22, 0.34, 0.45), roughness=0.14, metallic=0.25)
    m_lit = w.add_material("WalkupLit", (0.96, 0.85, 0.55), roughness=0.20, emissive=(0.48, 0.38, 0.18))
    m_sill = w.add_material("LimestoneSill", (0.76, 0.72, 0.65), roughness=0.80)
    m_iron = w.add_material("FireEscapeIron", (0.09, 0.10, 0.12), roughness=0.45, metallic=0.72)
    m_wood = w.add_material("WaterTowerWood", (0.48, 0.33, 0.21), roughness=0.82)
    m_roof = w.add_material("TarRoof", (0.20, 0.21, 0.23), roughness=0.92)

    mb = MeshBuilder()
    bw, bh, bd = 11.4, 18.5, 11.4
    # Main brick tower
    mb.add_box((bw, bh, bd), center=(0.0, bh * 0.5, 0.0), mat_idx=m_brick, uv_scale=(3.0, 4.0))
    # Ground floor storefront
    mb.add_box((bw + 0.16, 3.4, bd + 0.16), center=(0.0, 1.7, 0.0), mat_idx=m_store)
    # Front awning & storefront display glass
    mb.add_box((bw - 1.2, 2.2, 0.12), center=(0.0, 1.45, bd * 0.5 + 0.08), mat_idx=m_lit)
    mb.add_box((bw - 0.8, 0.55, 1.45), center=(0.0, 3.25, bd * 0.5 + 0.72), mat_idx=m_awning, rot_xyz=(0.24, 0.0, 0.0))
    # Roof parapet
    mb.add_box((bw + 0.4, 0.7, bd + 0.4), center=(0.0, bh + 0.25, 0.0), mat_idx=m_sill)
    mb.add_box((bw - 0.5, 0.25, bd - 0.5), center=(0.0, bh + 0.48, 0.0), mat_idx=m_roof)

    # Windows on all 4 upper floors (front +Z and back -Z)
    for z_sign in (1.0, -1.0):
        fz = z_sign * (bd * 0.5 + 0.05)
        for fi, fy in enumerate((5.4, 8.8, 12.2, 15.6)):
            for wi, wx in enumerate((-3.8, -1.3, 1.3, 3.8)):
                lit = (fi + wi * 2) % 3 == 1
                mb.add_box((1.35, 1.95, 0.10), center=(wx, fy, fz), mat_idx=m_lit if lit else m_glass)
                mb.add_box((1.55, 0.18, 0.22), center=(wx, fy - 1.04, fz + z_sign * 0.06), mat_idx=m_sill)
                mb.add_box((1.55, 0.20, 0.20), center=(wx, fy + 1.06, fz + z_sign * 0.05), mat_idx=m_sill)

    # Iconic NYC black-iron Fire Escape on front (+Z)
    fe_z = bd * 0.5 + 0.65
    for fi, fy in enumerate((4.5, 7.9, 11.3, 14.7)):
        mb.add_box((4.4, 0.10, 1.15), center=(0.0, fy, fe_z), mat_idx=m_iron)
        mb.add_box((4.4, 0.85, 0.07), center=(0.0, fy + 0.45, fe_z + 0.56), mat_idx=m_iron)
        for side in (-2.18, 2.18):
            mb.add_box((0.07, 0.85, 1.15), center=(side, fy + 0.45, fe_z), mat_idx=m_iron)
        if fi < 3:
            # Diagonal zig-zag stair stringer
            dir_x = 1.0 if (fi % 2 == 0) else -1.0
            mb.add_box((0.14, 3.9, 0.32), center=(0.0, fy + 1.75, fe_z + 0.15), mat_idx=m_iron, rot_xyz=(0.0, 0.0, dir_x * 0.58))

    # Iconic Rooftop Wooden Water Tower!
    wt_x, wt_z = 2.4, -1.8
    wt_base = bh + 0.5
    for lx in (-0.85, 0.85):
        for lz in (-0.85, 0.85):
            mb.add_box((0.16, 2.3, 0.16), center=(wt_x + lx, wt_base + 1.15, wt_z + lz), mat_idx=m_iron)
    mb.add_box((2.2, 0.16, 2.2), center=(wt_x, wt_base + 2.3, wt_z), mat_idx=m_iron)
    # Cylindrical wooden tank + iron hoops + conical roof
    mb.add_cylinder(1.18, 1.18, 2.6, center=(wt_x, wt_base + 3.65, wt_z), mat_idx=m_wood, segments=16)
    for hy in (2.8, 3.6, 4.4):
        mb.add_cylinder(1.22, 1.22, 0.08, center=(wt_x, wt_base + hy, wt_z), mat_idx=m_iron, segments=16, cap_bottom=False, cap_top=False)
    mb.add_cylinder(1.34, 0.06, 1.05, center=(wt_x, wt_base + 5.45, wt_z), mat_idx=m_roof, segments=16)

    w.add_node("BrickWalkup", mb)
    return w.save(out_path)


def build_artdeco_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_limestone = w.add_material("ArtDecoLimestone", (0.76, 0.72, 0.64), roughness=0.72)
    m_accent = w.add_material("ArtDecoGold", (0.78, 0.64, 0.30), roughness=0.32, metallic=0.72)
    m_glass = w.add_material("ArtDecoGlass", (0.16, 0.24, 0.34), roughness=0.14, metallic=0.30)
    m_lit = w.add_material("ArtDecoLit", (0.98, 0.88, 0.62), roughness=0.18, emissive=(0.55, 0.44, 0.22))
    m_spire = w.add_material("ArtDecoSpire", (0.84, 0.86, 0.90), roughness=0.22, metallic=0.85)

    mb = MeshBuilder()
    # Tier 1 base (14x14 x 16m)
    mb.add_box((14.0, 16.0, 14.0), center=(0.0, 8.0, 0.0), mat_idx=m_limestone)
    # Tier 2 first setback (11x11 x 10m -> y 16..26)
    mb.add_box((10.8, 10.0, 10.8), center=(0.0, 21.0, 0.0), mat_idx=m_limestone)
    # Tier 3 upper setback (7.4x7.4 x 7m -> y 26..33)
    mb.add_box((7.4, 7.0, 7.4), center=(0.0, 29.5, 0.0), mat_idx=m_limestone)
    # Crown & Art Deco gold trim collars
    for w_col, y_col in ((14.3, 16.0), (11.1, 26.0), (7.7, 33.0)):
        mb.add_box((w_col, 0.45, w_col), center=(0.0, y_col, 0.0), mat_idx=m_accent)
    mb.add_box((4.4, 3.2, 4.4), center=(0.0, 34.6, 0.0), mat_idx=m_accent)
    mb.add_cylinder(1.5, 0.14, 7.5, center=(0.0, 39.8, 0.0), mat_idx=m_spire, segments=12)

    # Vertical recessed window bays on all 4 sides of Tier 1 & Tier 2
    for side in range(4):
        rot_y = side * math.pi * 0.5
        for bx in (-4.4, -2.2, 0.0, 2.2, 4.4):
            # Continuous recessed glass strip + gold spandrels
            mat_w = m_lit if (int(abs(bx)) + side) % 2 == 0 else m_glass
            cx = bx * math.cos(rot_y) - 7.04 * math.sin(rot_y)
            cz = bx * math.sin(rot_y) + 7.04 * math.cos(rot_y)
            mb.add_box((1.15, 12.2, 0.12), center=(cx, 9.2, cz), mat_idx=mat_w, rot_xyz=(0.0, -rot_y, 0.0))
        for bx in (-3.0, 0.0, 3.0):
            cx = bx * math.cos(rot_y) - 5.44 * math.sin(rot_y)
            cz = bx * math.sin(rot_y) + 5.44 * math.cos(rot_y)
            mb.add_box((1.25, 7.6, 0.12), center=(cx, 21.0, cz), mat_idx=m_lit, rot_xyz=(0.0, -rot_y, 0.0))

    # Grand Art Deco ground lobby arch
    mb.add_box((4.6, 4.2, 0.35), center=(0.0, 2.1, 7.08), mat_idx=m_accent)
    mb.add_box((3.6, 3.6, 0.25), center=(0.0, 1.8, 7.16), mat_idx=m_lit)

    w.add_node("ArtDecoTower", mb)
    return w.save(out_path)


def build_skyscraper_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_glass = w.add_material("CurtainGlass", (0.18, 0.34, 0.48), roughness=0.12, metallic=0.62)
    m_lit_glass = w.add_material("CurtainLit", (0.76, 0.88, 0.96), roughness=0.14, metallic=0.25, emissive=(0.30, 0.42, 0.56))
    m_mullion = w.add_material("SteelMullion", (0.14, 0.17, 0.21), roughness=0.38, metallic=0.78)
    m_lobby = w.add_material("LobbyGlow", (0.94, 0.90, 0.78), roughness=0.16, emissive=(0.45, 0.42, 0.32))
    m_beacon = w.add_material("AviationBeacon", (1.0, 0.14, 0.12), roughness=0.20, emissive=(0.95, 0.10, 0.08))

    mb = MeshBuilder()
    bw, bh, bd = 15.0, 44.0, 15.0
    # Glass core
    mb.add_box((bw, bh, bd), center=(0.0, bh * 0.5, 0.0), mat_idx=m_glass, uv_scale=(3.0, 8.0))
    # Recessed illuminated ground lobby
    mb.add_box((bw - 1.2, 4.4, bd - 1.2), center=(0.0, 2.2, 0.0), mat_idx=m_lobby)

    # Horizontal floor spandrel mullion bands + alternating lit office bands
    for fy in range(5, 44, 3):
        mb.add_box((bw + 0.26, 0.42, bd + 0.26), center=(0.0, float(fy), 0.0), mat_idx=m_mullion)
        if fy % 6 == 5:
            mb.add_box((bw + 0.08, 1.35, bd + 0.08), center=(0.0, float(fy) + 1.4, 0.0), mat_idx=m_lit_glass)

    # Vertical corner & façade steel mullions
    for pos_u in (-7.55, -3.75, 0.0, 3.75, 7.55):
        mb.add_box((0.28, bh, 0.28), center=(pos_u, bh * 0.5, 7.55), mat_idx=m_mullion)
        mb.add_box((0.28, bh, 0.28), center=(pos_u, bh * 0.5, -7.55), mat_idx=m_mullion)
        mb.add_box((0.28, bh, 0.28), center=(7.55, bh * 0.5, pos_u), mat_idx=m_mullion)
        mb.add_box((0.28, bh, 0.28), center=(-7.55, bh * 0.5, pos_u), mat_idx=m_mullion)

    # Mechanical penthouse + antenna + red aviation beacons
    mb.add_box((9.2, 4.2, 9.2), center=(0.0, bh + 2.1, 0.0), mat_idx=m_mullion)
    mb.add_cylinder(0.16, 0.06, 7.0, center=(0.0, bh + 7.6, 0.0), mat_idx=m_mullion, segments=10)
    mb.add_sphere(0.28, center=(0.0, bh + 11.2, 0.0), mat_idx=m_beacon, rings=8, sectors=12)

    w.add_node("Skyscraper", mb)
    return w.save(out_path)


# ---------------------------------------------------------------------------
# NYC Street Props, Vehicles & Room Furniture .glb Builders
# ---------------------------------------------------------------------------


def build_nyc_taxi_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_yellow = w.add_material("TaxiYellow", (0.98, 0.76, 0.06), roughness=0.26, metallic=0.22)
    m_glass = w.add_material("TaxiGlass", (0.10, 0.14, 0.18), roughness=0.10, metallic=0.35)
    m_tire = w.add_material("TireBlack", (0.08, 0.08, 0.09), roughness=0.82)
    m_rim = w.add_material("WheelRim", (0.76, 0.78, 0.82), roughness=0.25, metallic=0.80)
    m_bumper = w.add_material("BumperDark", (0.14, 0.15, 0.17), roughness=0.58)
    m_head = w.add_material("Headlight", (1.0, 0.96, 0.82), roughness=0.12, emissive=(0.95, 0.90, 0.70))
    m_tail = w.add_material("Taillight", (0.95, 0.12, 0.10), roughness=0.16, emissive=(0.85, 0.08, 0.06))
    m_sign = w.add_material("TaxiSign", (1.0, 0.92, 0.55), roughness=0.20, emissive=(0.85, 0.76, 0.35))

    mb = MeshBuilder()
    # Oriented facing +Z
    # Lower chassis
    mb.add_box((1.84, 0.62, 4.46), center=(0.0, 0.66, 0.0), mat_idx=m_yellow)
    # Cabin upper greenhouse
    mb.add_box((1.62, 0.56, 2.15), center=(0.0, 1.24, -0.15), mat_idx=m_yellow)
    # Windows (front windshield, rear, sides)
    mb.add_box((1.48, 0.44, 0.08), center=(0.0, 1.22, 0.93), mat_idx=m_glass, rot_xyz=(-0.22, 0.0, 0.0))
    mb.add_box((1.48, 0.44, 0.08), center=(0.0, 1.22, -1.23), mat_idx=m_glass, rot_xyz=(0.20, 0.0, 0.0))
    mb.add_box((1.66, 0.40, 1.85), center=(0.0, 1.23, -0.15), mat_idx=m_glass)
    # Front/rear bumpers & grille
    mb.add_box((1.88, 0.22, 0.18), center=(0.0, 0.44, 2.24), mat_idx=m_bumper)
    mb.add_box((1.88, 0.22, 0.18), center=(0.0, 0.44, -2.24), mat_idx=m_bumper)
    # Checkered side stripe (dark accents)
    for cz in (-1.2, -0.6, 0.0, 0.6, 1.2):
        mb.add_box((1.87, 0.10, 0.26), center=(0.0, 0.68, cz), mat_idx=m_bumper)
    # Headlights (+Z) & Taillights (-Z)
    for sx in (-0.64, 0.64):
        mb.add_box((0.36, 0.16, 0.08), center=(sx, 0.72, 2.23), mat_idx=m_head)
        mb.add_box((0.38, 0.16, 0.08), center=(sx, 0.72, -2.23), mat_idx=m_tail)
    # Illuminated TAXI roof topper
    mb.add_box((0.72, 0.22, 0.28), center=(0.0, 1.62, 0.05), mat_idx=m_sign)
    mb.add_box((0.76, 0.06, 0.32), center=(0.0, 1.52, 0.05), mat_idx=m_bumper)

    # 4 Wheels
    for wx in (-0.90, 0.90):
        for wz in (-1.38, 1.38):
            mb.add_cylinder(0.34, 0.34, 0.24, center=(wx, 0.34, wz), mat_idx=m_tire, segments=16, rot_xyz=(0.0, 0.0, math.pi * 0.5))
            mb.add_cylinder(0.19, 0.19, 0.26, center=(wx, 0.34, wz), mat_idx=m_rim, segments=12, rot_xyz=(0.0, 0.0, math.pi * 0.5))

    w.add_node("NYCTaxi", mb)
    return w.save(out_path)


def build_street_lamp_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_iron = w.add_material("LampIron", (0.14, 0.16, 0.18), roughness=0.45, metallic=0.72)
    m_bulb = w.add_material("LampBulb", (1.0, 0.93, 0.74), roughness=0.15, emissive=(0.98, 0.88, 0.62))

    mb = MeshBuilder()
    mb.add_cylinder(0.22, 0.14, 0.65, center=(0.0, 0.325, 0.0), mat_idx=m_iron, segments=12)
    mb.add_cylinder(0.10, 0.07, 4.8, center=(0.0, 3.05, 0.0), mat_idx=m_iron, segments=12)
    # Gooseneck arm extending +Z
    mb.add_box((0.09, 0.09, 1.45), center=(0.0, 5.42, 0.68), mat_idx=m_iron, rot_xyz=(-0.10, 0.0, 0.0))
    mb.add_box((0.32, 0.12, 0.55), center=(0.0, 5.48, 1.36), mat_idx=m_iron)
    mb.add_box((0.24, 0.08, 0.42), center=(0.0, 5.39, 1.36), mat_idx=m_bulb)

    w.add_node("StreetLamp", mb)
    return w.save(out_path)


def build_traffic_light_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_pole = w.add_material("TrafficPole", (0.20, 0.22, 0.24), roughness=0.45, metallic=0.70)
    m_yellow = w.add_material("SignalYellow", (0.94, 0.72, 0.08), roughness=0.35, metallic=0.20)
    m_dark = w.add_material("SignalVisor", (0.08, 0.09, 0.10), roughness=0.55)
    m_red = w.add_material("LightRed", (0.95, 0.12, 0.10), roughness=0.15, emissive=(0.88, 0.08, 0.06))
    m_amb = w.add_material("LightAmber", (0.96, 0.68, 0.08), roughness=0.15, emissive=(0.45, 0.30, 0.04))
    m_grn = w.add_material("LightGreen", (0.12, 0.92, 0.38), roughness=0.15, emissive=(0.10, 0.85, 0.32))

    mb = MeshBuilder()
    mb.add_cylinder(0.18, 0.12, 0.5, center=(0.0, 0.25, 0.0), mat_idx=m_pole, segments=12)
    mb.add_cylinder(0.10, 0.08, 4.9, center=(0.0, 2.9, 0.0), mat_idx=m_pole, segments=12)
    mb.add_box((0.12, 0.12, 2.2), center=(0.0, 5.15, 1.05), mat_idx=m_pole)

    # Signal head housing
    mb.add_box((0.36, 1.06, 0.32), center=(0.0, 4.75, 1.85), mat_idx=m_yellow)
    for ly, lm in ((5.06, m_red), (4.75, m_amb), (4.44, m_grn)):
        mb.add_cylinder(0.11, 0.11, 0.08, center=(0.18, ly, 1.85), mat_idx=lm, segments=12, rot_xyz=(0.0, 0.0, math.pi * 0.5))
        mb.add_cylinder(0.11, 0.11, 0.08, center=(-0.18, ly, 1.85), mat_idx=lm, segments=12, rot_xyz=(0.0, 0.0, math.pi * 0.5))
        mb.add_box((0.42, 0.04, 0.24), center=(0.0, ly + 0.12, 1.85), mat_idx=m_dark)

    w.add_node("TrafficLight", mb)
    return w.save(out_path)


def build_fire_hydrant_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_red = w.add_material("HydrantRed", (0.78, 0.12, 0.10), roughness=0.38, metallic=0.32)
    m_silver = w.add_material("HydrantCap", (0.78, 0.80, 0.84), roughness=0.30, metallic=0.75)

    mb = MeshBuilder()
    mb.add_cylinder(0.20, 0.17, 0.12, center=(0.0, 0.06, 0.0), mat_idx=m_red, segments=12)
    mb.add_cylinder(0.14, 0.13, 0.54, center=(0.0, 0.39, 0.0), mat_idx=m_red, segments=14)
    mb.add_cylinder(0.17, 0.17, 0.07, center=(0.0, 0.66, 0.0), mat_idx=m_silver, segments=14)
    mb.add_sphere(0.135, center=(0.0, 0.70, 0.0), mat_idx=m_silver, rings=6, sectors=12)
    mb.add_cylinder(0.04, 0.04, 0.08, center=(0.0, 0.84, 0.0), mat_idx=m_silver, segments=6)
    # Side nozzles
    mb.add_cylinder(0.055, 0.055, 0.38, center=(0.0, 0.48, 0.0), mat_idx=m_silver, segments=10, rot_xyz=(0.0, 0.0, math.pi * 0.5))
    mb.add_cylinder(0.07, 0.07, 0.14, center=(0.0, 0.42, 0.13), mat_idx=m_red, segments=10, rot_xyz=(math.pi * 0.5, 0.0, 0.0))

    w.add_node("FireHydrant", mb)
    return w.save(out_path)


def build_subway_entrance_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_green = w.add_material("SubwayGreen", (0.08, 0.32, 0.20), roughness=0.42, metallic=0.55)
    m_conc = w.add_material("SubwayConcrete", (0.56, 0.55, 0.52), roughness=0.88)
    m_dark = w.add_material("SubwayDark", (0.04, 0.05, 0.07), roughness=0.95)
    m_sign = w.add_material("SubwaySign", (0.06, 0.08, 0.10), roughness=0.30)
    m_stripe = w.add_material("SubwayWhite", (0.94, 0.96, 0.98), roughness=0.25, emissive=(0.35, 0.38, 0.40))
    m_orb = w.add_material("SubwayGlobe", (0.20, 0.92, 0.46), roughness=0.15, emissive=(0.18, 0.85, 0.42))

    mb = MeshBuilder()
    # Concrete curb walls
    mb.add_box((3.0, 0.22, 4.8), center=(0.0, 0.11, 0.0), mat_idx=m_conc)
    # Dark stairwell pit
    mb.add_box((2.3, 0.16, 4.1), center=(0.0, 0.18, -0.2), mat_idx=m_dark)
    # Descending steps hint
    for s in range(5):
        mb.add_box((2.2, 0.10, 0.45), center=(0.0, 0.22 - s * 0.02, 1.5 - s * 0.55), mat_idx=m_conc)
    # Iconic green iron side & back railings
    for sx in (-1.35, 1.35):
        mb.add_box((0.12, 1.05, 4.6), center=(sx, 0.65, 0.0), mat_idx=m_green)
    mb.add_box((2.82, 1.05, 0.12), center=(0.0, 0.65, -2.26), mat_idx=m_green)
    # Front tall globe posts (+Z) + overhead SUBWAY sign beam
    for sx in (-1.35, 1.35):
        mb.add_cylinder(0.09, 0.07, 3.1, center=(sx, 1.6, 2.22), mat_idx=m_green, segments=10)
        mb.add_sphere(0.22, center=(sx, 3.30, 2.22), mat_idx=m_orb, rings=8, sectors=12)
    mb.add_box((2.96, 0.48, 0.20), center=(0.0, 2.68, 2.22), mat_idx=m_sign)
    mb.add_box((2.60, 0.12, 0.22), center=(0.0, 2.68, 2.22), mat_idx=m_stripe)

    w.add_node("SubwayEntrance", mb)
    return w.save(out_path)


def build_park_bench_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_wood = w.add_material("BenchWood", (0.48, 0.30, 0.16), roughness=0.72)
    m_iron = w.add_material("BenchIron", (0.10, 0.12, 0.13), roughness=0.45, metallic=0.72)

    mb = MeshBuilder()
    # Seat slats
    for sz in (-0.16, 0.0, 0.16):
        mb.add_box((1.82, 0.045, 0.12), center=(0.0, 0.45, sz), mat_idx=m_wood)
    # Backrest slats
    for sy, sz in ((0.64, -0.25), (0.78, -0.29), (0.92, -0.33)):
        mb.add_box((1.82, 0.10, 0.04), center=(0.0, sy, sz), mat_idx=m_wood, rot_xyz=(-0.22, 0.0, 0.0))
    # Iron legs + armrests
    for sx in (-0.82, 0.0, 0.82):
        mb.add_box((0.06, 0.45, 0.50), center=(sx, 0.225, 0.0), mat_idx=m_iron)
        mb.add_box((0.06, 0.55, 0.07), center=(sx, 0.72, -0.28), mat_idx=m_iron, rot_xyz=(-0.20, 0.0, 0.0))
        if sx != 0.0:
            mb.add_box((0.07, 0.05, 0.48), center=(sx, 0.64, -0.02), mat_idx=m_iron)

    w.add_node("ParkBench", mb)
    return w.save(out_path)


def build_cafe_table_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_top = w.add_material("CafeMarble", (0.86, 0.83, 0.78), roughness=0.38)
    m_rim = w.add_material("CafeBrass", (0.68, 0.56, 0.26), roughness=0.32, metallic=0.75)
    m_iron = w.add_material("CafeIron", (0.13, 0.14, 0.16), roughness=0.46, metallic=0.68)
    m_seat = w.add_material("CafeChairWood", (0.44, 0.26, 0.15), roughness=0.68)

    mb = MeshBuilder()
    # Flat tabletop exactly at y = 0.76m!
    mb.add_cylinder(0.46, 0.46, 0.04, center=(0.0, 0.74, 0.0), mat_idx=m_top, segments=24)
    mb.add_cylinder(0.472, 0.472, 0.036, center=(0.0, 0.74, 0.0), mat_idx=m_rim, segments=24, cap_bottom=False, cap_top=False)
    # Pedestal & base
    mb.add_cylinder(0.045, 0.045, 0.68, center=(0.0, 0.38, 0.0), mat_idx=m_iron, segments=12)
    mb.add_cylinder(0.28, 0.22, 0.05, center=(0.0, 0.025, 0.0), mat_idx=m_iron, segments=16)

    # Two bistro chairs flanking -X and +X
    for side in (-1.0, 1.0):
        cx = side * 0.72
        mb.add_cylinder(0.20, 0.20, 0.035, center=(cx, 0.46, 0.0), mat_idx=m_seat, segments=14)
        for lx in (-0.14, 0.14):
            for lz in (-0.14, 0.14):
                mb.add_cylinder(0.018, 0.018, 0.46, center=(cx + lx, 0.23, lz), mat_idx=m_iron, segments=8)
        # Chair backrest
        mb.add_box((0.035, 0.36, 0.36), center=(cx + side * 0.19, 0.70, 0.0), mat_idx=m_iron)

    w.add_node("CafeTable", mb)
    return w.save(out_path)


def build_tree_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_grate = w.add_material("TreeGrate", (0.18, 0.19, 0.21), roughness=0.60, metallic=0.65)
    m_bark = w.add_material("TreeBark", (0.34, 0.22, 0.13), roughness=0.92)
    m_leaf1 = w.add_material("FoliageMid", (0.18, 0.44, 0.18), roughness=0.84)
    m_leaf2 = w.add_material("FoliageBright", (0.26, 0.54, 0.20), roughness=0.82)
    m_leaf3 = w.add_material("FoliageDeep", (0.13, 0.35, 0.15), roughness=0.86)

    mb = MeshBuilder()
    # Tree pit iron grate
    mb.add_box((1.45, 0.04, 1.45), center=(0.0, 0.02, 0.0), mat_idx=m_grate)
    # Tapered trunk + 3 limbs
    mb.add_cylinder(0.24, 0.14, 2.8, center=(0.0, 1.4, 0.0), mat_idx=m_bark, segments=10)
    mb.add_cylinder(0.10, 0.05, 1.2, center=(0.35, 2.9, 0.2), mat_idx=m_bark, segments=8, rot_xyz=(0.25, 0.0, -0.45))
    mb.add_cylinder(0.10, 0.05, 1.2, center=(-0.32, 2.95, -0.22), mat_idx=m_bark, segments=8, rot_xyz=(-0.25, 0.0, 0.45))
    # Layered organic canopy spheres
    mb.add_sphere(1.55, center=(0.0, 4.15, 0.0), mat_idx=m_leaf1, rings=7, sectors=10, scale=(1.15, 0.92, 1.12))
    mb.add_sphere(1.15, center=(0.88, 3.75, 0.52), mat_idx=m_leaf2, rings=6, sectors=10)
    mb.add_sphere(1.10, center=(-0.82, 3.85, -0.48), mat_idx=m_leaf3, rings=6, sectors=10)
    mb.add_sphere(1.05, center=(-0.45, 4.85, 0.45), mat_idx=m_leaf2, rings=6, sectors=10)
    mb.add_sphere(0.95, center=(0.50, 4.75, -0.45), mat_idx=m_leaf3, rings=6, sectors=10)

    w.add_node("StreetTree", mb)
    return w.save(out_path)


def build_billboard_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_steel = w.add_material("BillboardSteel", (0.14, 0.16, 0.19), roughness=0.45, metallic=0.78)
    m_panel = w.add_material("BillboardFace", (0.94, 0.96, 0.99), roughness=0.20, emissive=(0.45, 0.50, 0.58))
    m_accent = w.add_material("BillboardNeon", (0.14, 0.86, 0.98), roughness=0.20, emissive=(0.14, 0.84, 0.98))

    mb = MeshBuilder()
    # Twin support legs
    for sx in (-2.0, 2.0):
        mb.add_cylinder(0.18, 0.16, 4.6, center=(sx, 2.3, 0.0), mat_idx=m_steel, segments=10)
    # Main steel frame backing
    mb.add_box((6.2, 3.3, 0.36), center=(0.0, 5.8, 0.0), mat_idx=m_steel)
    # Illuminated sign face (+Z and -Z)
    mb.add_box((5.85, 2.95, 0.06), center=(0.0, 5.8, 0.20), mat_idx=m_panel)
    mb.add_box((5.85, 2.95, 0.06), center=(0.0, 5.8, -0.20), mat_idx=m_panel)
    # Neon border bars
    mb.add_box((6.24, 0.12, 0.42), center=(0.0, 7.46, 0.0), mat_idx=m_accent)
    mb.add_box((6.24, 0.12, 0.42), center=(0.0, 4.14, 0.0), mat_idx=m_accent)

    w.add_node("Billboard", mb)
    return w.save(out_path)


def build_room_table_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_wood = w.add_material("LoftTableWood", (0.52, 0.37, 0.24), roughness=0.52)
    m_steel = w.add_material("LoftTableSteel", (0.14, 0.15, 0.18), roughness=0.38, metallic=0.72)

    mb = MeshBuilder()
    # Flat tabletop strictly at y = 0.76m!
    mb.add_box((1.65, 0.06, 0.96), center=(0.0, 0.73, 0.0), mat_idx=m_wood)
    for lx in (-0.74, 0.74):
        for lz in (-0.40, 0.40):
            mb.add_box((0.06, 0.70, 0.06), center=(lx, 0.35, lz), mat_idx=m_steel)
    mb.add_box((1.44, 0.05, 0.05), center=(0.0, 0.22, 0.0), mat_idx=m_steel)

    w.add_node("RoomTable", mb)
    return w.save(out_path)


def build_room_desk_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_wood = w.add_material("DeskWood", (0.44, 0.31, 0.21), roughness=0.50)
    m_frame = w.add_material("DeskFrame", (0.15, 0.17, 0.20), roughness=0.40, metallic=0.68)
    m_drawer = w.add_material("DeskDrawer", (0.24, 0.26, 0.30), roughness=0.55)
    m_pull = w.add_material("DrawerHandle", (0.78, 0.80, 0.84), roughness=0.25, metallic=0.80)

    mb = MeshBuilder()
    # Flat desk surface strictly at y = 0.75m!
    mb.add_box((1.55, 0.05, 0.76), center=(0.0, 0.725, 0.0), mat_idx=m_wood)
    # Left metal leg frame
    mb.add_box((0.05, 0.70, 0.68), center=(-0.70, 0.35, 0.0), mat_idx=m_frame)
    # Right drawer pedestal
    mb.add_box((0.42, 0.68, 0.66), center=(0.52, 0.34, 0.0), mat_idx=m_drawer)
    for dy in (0.18, 0.36, 0.54):
        mb.add_box((0.16, 0.025, 0.03), center=(0.52, dy, 0.34), mat_idx=m_pull)

    w.add_node("RoomDesk", mb)
    return w.save(out_path)


def build_room_sofa_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_fabric = w.add_material("SofaFabric", (0.24, 0.30, 0.38), roughness=0.88)
    m_pillow = w.add_material("SofaCushion", (0.68, 0.42, 0.22), roughness=0.85)
    m_wood = w.add_material("SofaLegs", (0.34, 0.22, 0.13), roughness=0.60)

    mb = MeshBuilder()
    # Legs
    for lx in (-0.98, 0.98):
        for lz in (-0.36, 0.36):
            mb.add_cylinder(0.03, 0.022, 0.14, center=(lx, 0.07, lz), mat_idx=m_wood, segments=8)
    # Base & 3 seat cushions
    mb.add_box((2.16, 0.20, 0.88), center=(0.0, 0.24, 0.0), mat_idx=m_fabric)
    for sx in (-0.64, 0.0, 0.64):
        mb.add_box((0.61, 0.16, 0.76), center=(sx, 0.42, 0.04), mat_idx=m_fabric)
    # Backrest + armrests + accent pillow
    mb.add_box((2.16, 0.48, 0.20), center=(0.0, 0.60, -0.34), mat_idx=m_fabric)
    for sx in (-1.00, 1.00):
        mb.add_box((0.18, 0.42, 0.88), center=(sx, 0.48, 0.0), mat_idx=m_fabric)
    mb.add_box((0.36, 0.30, 0.14), center=(-0.66, 0.62, -0.14), mat_idx=m_pillow, rot_xyz=(-0.22, 0.25, 0.0))

    w.add_node("RoomSofa", mb)
    return w.save(out_path)


def build_room_shelf_glb(out_path: Path) -> int:
    w = GlbWriter()
    m_steel = w.add_material("ShelfSteel", (0.14, 0.15, 0.18), roughness=0.42, metallic=0.72)
    m_wood = w.add_material("ShelfWood", (0.48, 0.34, 0.22), roughness=0.62)
    m_book1 = w.add_material("BookRed", (0.62, 0.18, 0.16), roughness=0.76)
    m_book2 = w.add_material("BookBlue", (0.18, 0.34, 0.56), roughness=0.76)
    m_book3 = w.add_material("BookOchre", (0.72, 0.54, 0.22), roughness=0.76)

    mb = MeshBuilder()
    # Upright posts
    for lx in (-0.58, 0.58):
        for lz in (-0.18, 0.18):
            mb.add_box((0.04, 1.98, 0.04), center=(lx, 0.99, lz), mat_idx=m_steel)
    # 5 shelves
    for sy in (0.12, 0.56, 1.00, 1.44, 1.88):
        mb.add_box((1.16, 0.035, 0.38), center=(0.0, sy, 0.0), mat_idx=m_wood)
    # Decorative books on middle shelves (distinct from bottle/cup/phone silhouettes)
    for idx_b, (bx, by, mat_b) in enumerate(
        [
            (-0.34, 0.72, m_book1),
            (-0.24, 0.73, m_book2),
            (-0.14, 0.71, m_book3),
            (0.22, 1.16, m_book2),
            (0.32, 1.15, m_book1),
            (-0.28, 1.59, m_book3),
            (-0.16, 1.60, m_book1),
        ]
    ):
        mb.add_box((0.075, 0.26, 0.22), center=(bx, by, 0.0), mat_idx=mat_b)

    w.add_node("RoomShelf", mb)
    return w.save(out_path)


def build_pedestrian_glb(out_path: Path) -> int:
    """Articulated humanoid (~1.74m tall) with pivot-aligned named child nodes.

    Hierarchy:
      PedestrianRoot
        ├─ Torso (y=0.92, jacket + shirt collar)
        ├─ Head  (y=1.48, head + hair + subtle face direction)
        ├─ ArmL  (pivot at left shoulder  (-0.25, 1.38, 0.0))
        ├─ ArmR  (pivot at right shoulder (+0.25, 1.38, 0.0))
        ├─ LegL  (pivot at left hip       (-0.11, 0.88, 0.0))
        └─ LegR  (pivot at right hip      (+0.11, 0.88, 0.0))
    """
    w = GlbWriter()
    m_jacket = w.add_material("PedJacket", (0.20, 0.32, 0.48), roughness=0.78)
    m_shirt = w.add_material("PedShirt", (0.86, 0.87, 0.89), roughness=0.75)
    m_pants = w.add_material("PedPants", (0.16, 0.18, 0.22), roughness=0.84)
    m_shoe = w.add_material("PedShoes", (0.10, 0.09, 0.08), roughness=0.65)
    m_skin = w.add_material("PedSkin", (0.82, 0.64, 0.50), roughness=0.72)
    m_hair = w.add_material("PedHair", (0.14, 0.10, 0.07), roughness=0.82)

    root_idx = w.add_node("PedestrianRoot")

    # Torso (centered above hip at y=0.90; subtle collar without bright rectangular chest patch)
    mb_torso = MeshBuilder()
    mb_torso.add_box((0.40, 0.56, 0.22), center=(0.0, 0.28, 0.0), mat_idx=m_jacket)
    mb_torso.add_cylinder(0.095, 0.085, 0.05, center=(0.0, 0.57, 0.0), mat_idx=m_shirt, segments=12)
    mb_torso.add_box((0.36, 0.10, 0.21), center=(0.0, -0.02, 0.0), mat_idx=m_pants)
    w.add_node("Torso", mb_torso, translation=(0.0, 0.90, 0.0), parent_idx=root_idx)

    # Head (pivot at neck base y=1.48)
    mb_head = MeshBuilder()
    mb_head.add_cylinder(0.055, 0.055, 0.09, center=(0.0, 0.04, 0.0), mat_idx=m_skin, segments=10)
    mb_head.add_sphere(0.115, center=(0.0, 0.17, 0.0), mat_idx=m_skin, rings=8, sectors=12, scale=(0.92, 1.08, 0.98))
    mb_head.add_sphere(0.118, center=(0.0, 0.21, -0.015), mat_idx=m_hair, rings=6, sectors=12, scale=(0.95, 0.78, 1.02))
    w.add_node("Head", mb_head, translation=(0.0, 1.48, 0.0), parent_idx=root_idx)

    # Left Arm (pivot at shoulder (-0.26, 1.40, 0.0); hangs downward -Y)
    mb_arm_l = MeshBuilder()
    mb_arm_l.add_box((0.12, 0.54, 0.12), center=(0.0, -0.27, 0.0), mat_idx=m_jacket)
    mb_arm_l.add_sphere(0.055, center=(0.0, -0.57, 0.0), mat_idx=m_skin, rings=6, sectors=10)
    w.add_node("ArmL", mb_arm_l, translation=(-0.26, 1.40, 0.0), parent_idx=root_idx)

    # Right Arm (pivot at shoulder (+0.26, 1.40, 0.0); hangs downward -Y)
    mb_arm_r = MeshBuilder()
    mb_arm_r.add_box((0.12, 0.54, 0.12), center=(0.0, -0.27, 0.0), mat_idx=m_jacket)
    mb_arm_r.add_sphere(0.055, center=(0.0, -0.57, 0.0), mat_idx=m_skin, rings=6, sectors=10)
    w.add_node("ArmR", mb_arm_r, translation=(0.26, 1.40, 0.0), parent_idx=root_idx)

    # Left & Right Legs (pivots at hip y=0.88; hang downward to y=0.0)
    for name, hx in (("LegL", -0.11), ("LegR", 0.11)):
        mb_leg = MeshBuilder()
        mb_leg.add_box((0.15, 0.78, 0.16), center=(0.0, -0.39, 0.0), mat_idx=m_pants)
        mb_leg.add_box((0.16, 0.10, 0.26), center=(0.0, -0.83, 0.05), mat_idx=m_shoe)
        w.add_node(name, mb_leg, translation=(hx, 0.88, 0.0), parent_idx=root_idx)

    return w.save(out_path)


# ---------------------------------------------------------------------------
# Crisp Procedural .png Texture Generators
# ---------------------------------------------------------------------------


def _noise_rgb(h: int, w: int, base: tuple[int, int, int], amp: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    noise = rng.integers(-amp, amp + 1, size=(h, w, 1), dtype=np.int16)
    arr = np.empty((h, w, 3), dtype=np.int16)
    arr[..., 0] = base[0]
    arr[..., 1] = base[1]
    arr[..., 2] = base[2]
    return np.clip(arr + noise, 0, 255).astype(np.uint8)


def generate_textures() -> dict[str, int]:
    TEXTURES_DIR.mkdir(parents=True, exist_ok=True)
    sizes: dict[str, int] = {}

    # 1. road_asphalt.png (asphalt + yellow double centerline + white dashed lane lines)
    arr = _noise_rgb(512, 512, (46, 48, 52), 11, seed=101)
    img = Image.fromarray(arr, mode="RGB")
    draw = ImageDraw.Draw(img)
    # Tire wear streaks
    for tx in (128, 384):
        draw.rectangle([tx - 34, 0, tx + 34, 512], fill=(40, 42, 46))
    # Double yellow centerline
    draw.rectangle([246, 0, 253, 512], fill=(228, 178, 34))
    draw.rectangle([259, 0, 266, 512], fill=(228, 178, 34))
    # Outer white edge lines
    draw.rectangle([16, 0, 24, 512], fill=(224, 226, 228))
    draw.rectangle([488, 0, 496, 512], fill=(224, 226, 228))
    # Dashed white inner markers
    for y0 in range(20, 512, 128):
        draw.rectangle([130, y0, 136, min(512, y0 + 56)], fill=(210, 212, 216))
        draw.rectangle([376, y0, 382, min(512, y0 + 56)], fill=(210, 212, 216))
    p = TEXTURES_DIR / "road_asphalt.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # 2. crosswalk.png (NYC zebra crossing)
    arr = _noise_rgb(512, 512, (48, 50, 54), 10, seed=102)
    img = Image.fromarray(arr, mode="RGB")
    draw = ImageDraw.Draw(img)
    for x0 in range(28, 490, 68):
        draw.rectangle([x0, 64, x0 + 38, 448], fill=(232, 232, 226))
    p = TEXTURES_DIR / "crosswalk.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # 3. sidewalk_concrete.png (NYC concrete slabs + expansion joints)
    arr = _noise_rgb(512, 512, (158, 156, 150), 9, seed=103)
    img = Image.fromarray(arr, mode="RGB")
    draw = ImageDraw.Draw(img)
    for k in range(0, 512, 128):
        draw.line([(k, 0), (k, 512)], fill=(108, 106, 102), width=3)
        draw.line([(0, k), (512, k)], fill=(108, 106, 102), width=3)
    p = TEXTURES_DIR / "sidewalk_concrete.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # 4. nyc_brick.png (running-bond Manhattan brick wall)
    rng = np.random.default_rng(104)
    img = Image.new("RGB", (512, 512), (168, 160, 148))  # mortar
    draw = ImageDraw.Draw(img)
    brick_h, brick_w = 32, 64
    for row in range(512 // brick_h):
        offset = (brick_w // 2) if (row % 2 == 1) else 0
        y0 = row * brick_h + 2
        y1 = (row + 1) * brick_h - 2
        for col in range(-1, 512 // brick_w + 2):
            x0 = col * brick_w + offset + 2
            x1 = x0 + brick_w - 4
            r = int(rng.integers(126, 168))
            g = int(rng.integers(56, 78))
            b = int(rng.integers(40, 58))
            draw.rectangle([x0, y0, x1, y1], fill=(r, g, b))
    p = TEXTURES_DIR / "nyc_brick.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # 5 & 6. skyscraper_windows.png + skyscraper_windows_emissive.png
    rng = np.random.default_rng(105)
    img = Image.new("RGB", (512, 512), (30, 36, 44))
    em_img = Image.new("RGB", (512, 512), (0, 0, 0))
    draw = ImageDraw.Draw(img)
    em_draw = ImageDraw.Draw(em_img)
    cols, rows = 8, 8
    cw, rh = 512 // cols, 512 // rows
    for ry in range(rows):
        for cx in range(cols):
            x0, y0 = cx * cw + 5, ry * rh + 6
            x1, y1 = (cx + 1) * cw - 5, (ry + 1) * rh - 6
            lit = rng.random() < 0.36
            if lit:
                col = (int(rng.integers(190, 235)), int(rng.integers(205, 238)), int(rng.integers(175, 225)))
                draw.rectangle([x0, y0, x1, y1], fill=col)
                em_draw.rectangle([x0, y0, x1, y1], fill=(col[0] // 2, col[1] // 2, col[2] // 2))
            else:
                col = (int(rng.integers(42, 68)), int(rng.integers(74, 108)), int(rng.integers(104, 142)))
                draw.rectangle([x0, y0, x1, y1], fill=col)
    p = TEXTURES_DIR / "skyscraper_windows.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size
    pe = TEXTURES_DIR / "skyscraper_windows_emissive.png"
    em_img.save(pe)
    sizes[pe.name] = pe.stat().st_size

    # 7. wood_floor.png (hardwood NYC loft planks)
    rng = np.random.default_rng(107)
    arr = _noise_rgb(512, 512, (132, 92, 58), 6, seed=107)
    img = Image.fromarray(arr, mode="RGB")
    draw = ImageDraw.Draw(img)
    plank_h = 32
    for row in range(512 // plank_h):
        tone = int(rng.integers(-16, 17))
        y0 = row * plank_h
        c = (max(40, min(220, 134 + tone)), max(30, min(180, 94 + tone)), max(20, min(140, 58 + tone)))
        draw.rectangle([0, y0 + 1, 512, y0 + plank_h - 1], fill=c)
        # Subtle grain streaks
        for g_i in range(4):
            gy = y0 + 5 + g_i * 7
            draw.line([(0, gy), (512, gy)], fill=(max(20, c[0] - 10), max(15, c[1] - 8), max(10, c[2] - 6)), width=1)
        # Plank joint
        jx = int(rng.integers(64, 448))
        draw.line([(jx, y0), (jx, y0 + plank_h)], fill=(72, 48, 28), width=2)
        draw.line([(0, y0), (512, y0)], fill=(76, 52, 30), width=2)
    p = TEXTURES_DIR / "wood_floor.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # Helper for crisp billboard fonts across Windows/Linux Pillow versions
    def _load_font(px: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
        for candidate in ("arialbd.ttf", "segoeuib.ttf", "DejaVuSans-Bold.ttf"):
            try:
                return ImageFont.truetype(candidate, px)
            except Exception:
                pass
        try:
            return ImageFont.load_default(size=px)
        except TypeError:
            return ImageFont.load_default()

    font_title = _load_font(24)
    font_sub = _load_font(19)

    # 8. nyc_billboard_1.png
    img = Image.new("RGB", (512, 256), (14, 24, 42))
    draw = ImageDraw.Draw(img)
    draw.rectangle([8, 8, 504, 248], outline=(245, 185, 38), width=6)
    draw.rectangle([22, 22, 490, 96], fill=(228, 158, 24))
    draw.text((38, 46), "MIDTOWN COFFEE // NYC", fill=(16, 20, 28), font=font_title)
    draw.text((38, 126), "FRESH BREWED ON 5TH AVE", fill=(242, 246, 252), font=font_sub)
    draw.text((38, 174), "OPEN 24H  |  MANHATTAN", fill=(58, 218, 242), font=font_sub)
    p = TEXTURES_DIR / "nyc_billboard_1.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    # 9. nyc_billboard_2.png
    img = Image.new("RGB", (512, 256), (12, 18, 32))
    draw = ImageDraw.Draw(img)
    draw.rectangle([8, 8, 504, 248], outline=(38, 224, 248), width=6)
    draw.rectangle([24, 24, 488, 100], fill=(20, 128, 176))
    draw.text((38, 48), "TARGET-LOCK // YOLO26", fill=(246, 250, 255), font=font_title)
    draw.text((38, 126), "MANHATTAN VISION EXPO", fill=(252, 202, 48), font=font_sub)
    draw.text((38, 174), "LIVE AI  |  GODOT 4 + ESP32", fill=(210, 236, 248), font=font_sub)
    p = TEXTURES_DIR / "nyc_billboard_2.png"
    img.save(p)
    sizes[p.name] = p.stat().st_size

    return sizes


def generate_all() -> dict[str, dict[str, int]]:
    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    builders = {
        "bottle.glb": build_bottle_glb,
        "cup.glb": build_cup_glb,
        "cell_phone.glb": build_cell_phone_glb,
        "building_brownstone.glb": build_brownstone_glb,
        "building_brick_walkup.glb": build_brick_walkup_glb,
        "building_artdeco.glb": build_artdeco_glb,
        "building_skyscraper.glb": build_skyscraper_glb,
        "nyc_taxi.glb": build_nyc_taxi_glb,
        "street_lamp.glb": build_street_lamp_glb,
        "traffic_light.glb": build_traffic_light_glb,
        "fire_hydrant.glb": build_fire_hydrant_glb,
        "subway_entrance.glb": build_subway_entrance_glb,
        "park_bench.glb": build_park_bench_glb,
        "cafe_table.glb": build_cafe_table_glb,
        "tree.glb": build_tree_glb,
        "billboard.glb": build_billboard_glb,
        "room_table.glb": build_room_table_glb,
        "room_desk.glb": build_room_desk_glb,
        "room_sofa.glb": build_room_sofa_glb,
        "room_shelf.glb": build_room_shelf_glb,
        "pedestrian.glb": build_pedestrian_glb,
    }
    model_sizes: dict[str, int] = {}
    for filename, fn in builders.items():
        model_sizes[filename] = fn(MODELS_DIR / filename)

    texture_sizes = generate_textures()
    return {"models": model_sizes, "textures": texture_sizes}


def main() -> None:
    result = generate_all()
    print(f"Generated {len(result['models'])} GLB models in {MODELS_DIR}:")
    for k, v in result["models"].items():
        print(f"  - {k}: {v:,} bytes")
    print(f"Generated {len(result['textures'])} PNG textures in {TEXTURES_DIR}:")
    for k, v in result["textures"].items():
        print(f"  - {k}: {v:,} bytes")


if __name__ == "__main__":
    main()
