"""Minimal, dependency-free glTF 2.0 binary (.glb) writer.

Only what the track meshes need: one node per mesh under a single "Track" node, float32
attributes (POSITION, NORMAL, TEXCOORD_0, optional COLOR_0), uint32 indices, PBR
metallic-roughness materials whose textures are referenced by *relative URI* (never
embedded) so the game can stage/replace texture sets without rebuilding the GLB.
"""
from __future__ import annotations

import json
import struct
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

COMPONENT_FLOAT = 5126
COMPONENT_UINT = 5125


@dataclass
class Mesh:
    name: str
    positions: np.ndarray                 # (V, 3) float32
    normals: np.ndarray                   # (V, 3) float32
    uvs: np.ndarray                       # (V, 2) float32
    indices: np.ndarray                   # (T, 3) uint32
    colors: np.ndarray | None = None      # (V, 4) float32 linear RGBA or None


@dataclass
class Material:
    name: str
    texture_set: str                      # assets/textures/<set_id>/
    base_color_factor: list = field(default_factory=lambda: [1.0, 1.0, 1.0, 1.0])
    vertex_colors: bool = False
    double_sided: bool = False
    roughness_factor: float = 1.0
    metallic_factor: float = 1.0
    normal_scale: float = 1.0


def _pad4(b: bytes, fill: bytes) -> bytes:
    return b + fill * ((4 - len(b) % 4) % 4)


def write_glb(path: Path, meshes: list[tuple[Mesh, Material]], texture_rel_prefix: str = "../../../assets/textures",
              texture_ext: str = "jpg", generator: str = "slipstream tools/trackgen/glb.py") -> dict:
    """Write a GLB and return a small summary dict (vertex/triangle counts per mesh)."""
    # texture set -> texture indices (albedo, metallicRoughness/orm, normal)
    textures = {}      # set_id -> {"albedo": idx, "orm": idx, "normal": idx}
    images = []
    samplers = [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}]

    def tex_index(set_id: str, kind: str) -> int:
        if set_id not in textures:
            textures[set_id] = {}
        if kind not in textures[set_id]:
            fname = {"albedo": "albedo", "orm": "orm", "normal": "normal"}[kind]
            images.append({"uri": f"{texture_rel_prefix}/{set_id}/{fname}.{texture_ext}"})
            textures[set_id][kind] = len(images) - 1
        return textures[set_id][kind]

    materials = []
    mat_index = {}
    for _, m in meshes:
        if m.name not in mat_index:
            mat = {
                "name": m.name,
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": tex_index(m.texture_set, "albedo")},
                    "metallicRoughnessTexture": {"index": tex_index(m.texture_set, "orm")},
                    "metallicFactor": m.metallic_factor,
                    "roughnessFactor": m.roughness_factor,
                },
                "normalTexture": {"index": tex_index(m.texture_set, "normal"), "scale": m.normal_scale},
                "occlusionTexture": {"index": tex_index(m.texture_set, "orm")},
                "doubleSided": m.double_sided,
            }
            # baseColorFactor multiplies the albedo texture: always emitted for vertex-coloured
            # materials (kerbs) or when a material tint is set (grass)
            if m.vertex_colors or m.base_color_factor != [1.0, 1.0, 1.0, 1.0]:
                mat["pbrMetallicRoughness"]["baseColorFactor"] = m.base_color_factor
            mat_index[m.name] = len(materials)
            materials.append(mat)

    bin_parts = []
    buffer_views = []
    accessors = []
    offset = 0

    def add_view(arr: np.ndarray, target: int | None) -> int:
        nonlocal offset
        data = np.ascontiguousarray(arr).tobytes()
        bin_parts.append(data)
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(data)}
        if target is not None:
            view["target"] = target
        buffer_views.append(view)
        offset += len(data)
        pad = (4 - offset % 4) % 4
        if pad:
            bin_parts.append(b"\x00" * pad)
            offset += pad
        return len(buffer_views) - 1

    gltf_meshes = []
    summary = {}
    for mesh, mat in meshes:
        V = len(mesh.positions)
        T = len(mesh.indices)
        if V == 0 or T == 0:
            continue
        prim = {"attributes": {}}
        v = add_view(mesh.positions, 34962)
        accessors.append({"bufferView": v, "componentType": COMPONENT_FLOAT, "count": V, "type": "VEC3",
                          "min": mesh.positions.min(axis=0).tolist(), "max": mesh.positions.max(axis=0).tolist()})
        prim["attributes"]["POSITION"] = len(accessors) - 1
        v = add_view(mesh.normals, 34962)
        accessors.append({"bufferView": v, "componentType": COMPONENT_FLOAT, "count": V, "type": "VEC3"})
        prim["attributes"]["NORMAL"] = len(accessors) - 1
        v = add_view(mesh.uvs, 34962)
        accessors.append({"bufferView": v, "componentType": COMPONENT_FLOAT, "count": V, "type": "VEC2"})
        prim["attributes"]["TEXCOORD_0"] = len(accessors) - 1
        if mesh.colors is not None:
            v = add_view(mesh.colors, 34962)
            accessors.append({"bufferView": v, "componentType": COMPONENT_FLOAT, "count": V, "type": "VEC4"})
            prim["attributes"]["COLOR_0"] = len(accessors) - 1
        idx = np.ascontiguousarray(mesh.indices.astype(np.uint32))
        if V < 65536:
            idx = idx.astype(np.uint16)
        v = add_view(idx, 34963)
        accessors.append({"bufferView": v, "componentType": COMPONENT_UINT if idx.dtype == np.uint32 else 5123,
                          "count": int(idx.size), "type": "SCALAR"})
        prim["indices"] = len(accessors) - 1
        prim["material"] = mat_index[mat.name]
        gltf_meshes.append({"name": mesh.name, "primitives": [prim]})
        summary[mesh.name] = {"vertices": int(V), "triangles": int(T), "material": mat.name, "texture_set": mat.texture_set}

    bin_blob = b"".join(bin_parts)
    nodes = [{"name": "Track", "children": list(range(1, len(gltf_meshes) + 1))}]
    for i, gm in enumerate(gltf_meshes):
        nodes.append({"name": gm["name"], "mesh": i})
    gltf = {
        "asset": {"version": "2.0", "generator": generator},
        "scene": 0,
        "scenes": [{"name": "Track", "nodes": [0]}],
        "nodes": nodes,
        "meshes": gltf_meshes,
        "materials": materials,
        "textures": [{"sampler": 0, "source": img} for img in range(len(images))],
        "images": images,
        "samplers": samplers,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(bin_blob)}],
    }
    # one glTF texture per image, created in image order, so texture index == image index
    json_blob = _pad4(json.dumps(gltf, separators=(",", ":")).encode("utf-8"), b" ")
    bin_blob = _pad4(bin_blob, b"\x00")
    glb = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(json_blob) + 8 + len(bin_blob))
    glb += struct.pack("<II", len(json_blob), 0x4E4F534A) + json_blob
    glb += struct.pack("<II", len(bin_blob), 0x004E4942) + bin_blob
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(glb)
    return summary
