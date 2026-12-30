#!/usr/bin/env blender --background --python
"""
blender_validate.py — import a glTF/GLB in Blender, report geometry + material
statistics as JSON, and (optionally) convert it for game use:

  * --hull        write <stem>_hull.glb: convex collision hull of the body
                  (<= HULL_MAX_VERTS when the decimation of the hull allows it)
  * --lod1        write <stem>_lod1.glb: Decimate copy of the mesh with
                  <= LOD1_RATIO * LOD0 triangles (default 0.30)
  * --save PATH   re-export the imported scene as a single .glb (textures embedded)
  * --json PATH   also write the report to this file

Conversion options (all optional, all lossless w.r.t. the source geometry except
for the explicit Decimate steps, which are standard game LOD operations):

  --origin base|center|keep   move the whole scene so the bounding-box bottom
                              centre (base) or centre (center) sits at (0,0,0)
  --rotate-z DEG              rotate the scene around the vertical axis (degrees)
  --scale S                   uniform scale (metres out)
  --keep REGEX                keep only objects whose name matches (others deleted)
  --drop REGEX                delete objects whose name matches
  --join-name NAME            join all remaining meshes into one object NAME
  --wheel-names FL,FR,RL,RR   rename four wheel objects (by position) to these
                              names and join each wheel's children into it
  --max-tris N                decimate LOD0 to at most N triangles (budget)
  --alpha-clip REGEX          switch materials matching REGEX from BLEND to
                              MASK (alpha clip) with cutoff 0.5 — needed for
                              foliage in real-time rendering
  --hull-max-verts N          target vertex count for the hull (default 64)
  --hull-out / --lod1-out P   write the hull / LOD1 to an explicit path (used by
                              tools/assets/fetch_assets.py "blender_convert" entries)
  --member PATH               --glb is a .zip: extract it and import this member; other
                              path arguments may use the {zip_dir} placeholder
  --resolve-flat              a .gltf whose relative buffers/textures were downloaded flat
                              as NN_<basename> (fetch_assets.py layout): link them by basename
  --instance-part NAME=dx,dy,dz  add a linked duplicate of one object (kit assembly)
  --array N:dx,dy,dz          linked duplicates of every mesh (e.g. a stack of tyres)
  --assign-material REGEX=albedo[,normal[,orm[,emissive]]]
                              build a glTF-friendly material from image files for meshes
                              matching REGEX (OBJ sources shipped without an .mtl); the orm
                              field may be "pack:AO|none:ROUGH[:invert]" to pack R=AO, G=rough,
                              B=0 in-tool from downloaded maps
  --lod1-weld D               merge coincident vertices on the LOD1 copy before decimating
                              (UV-seam vertex splits otherwise block collapse decimation)
  --max-tris N                decimate LOD0 to at most N triangles (budget)
  --no-tangents               do not store tangents (Godot generates them on import)

The same argument list is recorded in every "blender_convert" manifest entry
(fetch.args, with {in_dir}/{out} placeholders), so fetch_assets.py --rebuild reproduces
the shipped file byte-for-byte (tools/assets/repro_check.py <id> verifies one entry).

Usage:
  blender --background --python tools/assets/blender_validate.py -- --glb <path> [options]

The report is printed to stdout on one line prefixed with ``BLENDER_VALIDATE_JSON``
so callers can parse it:
  {triangles, vertices, has_uv, has_tangents, has_normal_map, materials:[{name,
   has_normal_map, has_orm, has_ao_map, has_roughness_map, has_metallic_map,
   metallic, roughness, alpha_mode}], bbox_size, bbox_min_y, separate_wheel_nodes,
   objects, source_file, hull_file, hull_verts, lod1_file, triangles_lod1}
"""
import argparse
import bmesh
import bpy
import json
import math
import os
import re
import sys
from mathutils import Matrix, Vector

HULL_MAX_VERTS_DEFAULT = 64
LOD1_RATIO_DEFAULT = 0.30


# --------------------------------------------------------------------------- args
def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser(prog="blender_validate.py")
    p.add_argument("--glb", required=True, help="input .glb / .gltf")
    p.add_argument("--hull", action="store_true")
    p.add_argument("--hull-out", default=None, help="write the hull to this path (default <stem>_hull.glb next to --save)")
    p.add_argument("--lod1", action="store_true")
    p.add_argument("--lod1-out", default=None, help="write LOD1 to this path (default <stem>_lod1.glb next to --save)")
    p.add_argument("--member", default=None,
                   help="when --glb is a .zip: the archive member (model file) to import; the archive is extracted "
                        "next to it and other path arguments may use the placeholder {zip_dir}")
    p.add_argument("--instance-part", default=None, action="append",
                   help="NAME=dx,dy,dz — add one more instance of the named object offset by (dx,dy,dz) "
                        "(kit assembly: a linked duplicate sharing the same mesh data, no new geometry)")
    p.add_argument("--resolve-flat", action="store_true",
                   help="a .gltf whose relative buffers/textures are missing: look for '<prefix>_<basename>' files "
                        "in the same directory (flat download layout) and link them to the expected relative paths")
    p.add_argument("--save", default=None, help="export converted scene to this .glb")
    p.add_argument("--json", default=None, help="write report JSON here")
    p.add_argument("--origin", choices=["base", "center", "keep"], default="keep")
    p.add_argument("--rotate-z", type=float, default=0.0)
    p.add_argument("--rotate-x", type=float, default=0.0)
    p.add_argument("--scale", type=float, default=1.0)
    p.add_argument("--keep", default=None)
    p.add_argument("--drop", default=None)
    p.add_argument("--join-name", default=None)
    p.add_argument("--wheel-names", default=None, help="FL,FR,RL,RR")
    p.add_argument("--max-tris", type=int, default=None)
    p.add_argument("--lod1-ratio", type=float, default=LOD1_RATIO_DEFAULT)
    p.add_argument("--lod1-weld", type=float, default=0.0,
                   help="merge coincident vertices on the LOD1 copy (distance in metres) before decimating")
    p.add_argument("--lod1-min-lod0", type=int, default=2000,
                   help="if LOD0 has fewer triangles than this, LOD1 is written as a copy of LOD0")
    p.add_argument("--alpha-clip", default=None)
    p.add_argument("--array", default=None,
                   help="N:dx,dy,dz — instance every mesh N times, offset by (dx,dy,dz) per copy "
                        "(pure instancing of the imported geometry, e.g. a stack of tyres)")
    p.add_argument("--assign-material", default=None, action="append",
                   help="REGEX=albedo[,normal[,orm[,emissive]]] — give meshes whose name matches REGEX a "
                        "Principled material built from those image files (standard glTF node layout: "
                        "Separate Color of the orm image -> R occlusion, G roughness, B metallic). "
                        "Used for OBJ sources that ship textures without an .mtl file.")
    p.add_argument("--obj-split-groups", action="store_true",
                   help="OBJ import: split by 'g' group so named parts become separate objects")
    p.add_argument("--wire-ao", action="store_true",
                   help="connect the ARM/ORM red channel to glTF occlusion (exports occlusionTexture)")
    p.add_argument("--hull-max-verts", type=int, default=HULL_MAX_VERTS_DEFAULT)
    p.add_argument("--hull-min-volume", type=float, default=0.88,
                   help="stop simplifying the hull when its volume drops below this fraction of the true hull")
    p.add_argument("--hull-drop", default=None, help="regex of objects excluded from the hull")
    p.add_argument("--no-tangents", action="store_true")
    p.add_argument("--preview", default=None, help="write a Cycles preview PNG here (3/4 view)")
    p.add_argument("--preview-top", default=None, help="write a top-down orthographic preview PNG here")
    return p.parse_args(argv)


# --------------------------------------------------------------------------- helpers
def log(*a):
    print("[blender_validate]", *a)


def resolve_flat_gltf(path, enabled):
    """Make a .gltf importable when its relative buffers/images sit flat next to it under
    '<index>_<basename>' names (the layout the fetch tool downloads into). Only missing
    files are linked; an intact directory tree is left untouched."""
    import glob
    d = json.load(open(path))
    uris = [b.get("uri") for b in d.get("buffers", [])] + [i.get("uri") for i in d.get("images", [])]
    uris = [u for u in uris if u and not u.startswith("data:")]
    missing = [u for u in uris if not os.path.exists(os.path.join(os.path.dirname(path), u))]
    if not missing:
        return 0
    if not enabled:
        log(f"WARNING: {len(missing)} relative files missing for {path}; use --resolve-flat for a flat download layout")
        return 0
    base = os.path.dirname(os.path.abspath(path))
    linked = 0
    for u in missing:
        bn = os.path.basename(u)
        cands = [c for c in glob.glob(os.path.join(base, "*_" + bn)) + glob.glob(os.path.join(base, "**", bn), recursive=True)
                 if os.path.abspath(c) != os.path.abspath(os.path.join(base, u))]
        if not cands:
            sys.exit(f"resolve-flat: no candidate file for {u}")
        dst = os.path.join(base, u)
        os.makedirs(os.path.dirname(dst) or base, exist_ok=True)
        if not os.path.exists(dst):
            try:
                os.symlink(os.path.abspath(cands[0]), dst)
            except OSError:
                import shutil
                shutil.copyfile(cands[0], dst)
        linked += 1
    log(f"resolve-flat: linked {linked} relative files by basename")
    return linked


def build_orm_image(ao_path, rough_path, invert, out_path, quality=90):
    """R = AO (or white), G = roughness (optionally 1-x), B = 0 — the same channel repack as
    tools/assets/pack_orm.py, done with Blender's image API so it works inside this script."""
    import numpy as np

    def load(path, non_color=True):
        img = bpy.data.images.load(path, check_existing=True)
        if non_color:
            img.colorspace_settings.name = "Non-Color"
        w, h = img.size
        buf = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        return buf.reshape(h, w, 4)[:, :, 0], (w, h)

    rough, size = load(rough_path)
    if invert:
        rough = 1.0 - rough
    if ao_path and ao_path.lower() != "none":
        ao, size2 = load(ao_path)
        if size2 != size:
            sys.exit("pack: AO and roughness maps differ in size")
    else:
        ao = np.ones(size[::-1], dtype=np.float32)
    metal = np.zeros_like(rough)
    rgba = np.stack([ao, rough, metal, np.ones_like(rough)], axis=-1).reshape(-1)
    out = bpy.data.images.new("orm_pack", size[0], size[1], alpha=True, float_buffer=False)
    out.pixels.foreach_set(rgba)
    out.filepath_raw = out_path
    out.file_format = "JPEG"
    sc = bpy.context.scene
    old_q = sc.render.image_settings.quality
    sc.render.image_settings.quality = quality
    out.save()
    sc.render.image_settings.quality = old_q
    # drop the generated image and reload the saved JPEG so the glTF exporter embeds the file
    # bytes (a generated image would be re-encoded, which is not reproducible)
    name = out.name
    bpy.data.images.remove(out)
    reloaded = bpy.data.images.load(out_path, check_existing=False)
    reloaded.colorspace_settings.name = "Non-Color"
    reloaded.name = name
    log(f"packed ORM {out_path} from AO={ao_path} rough={rough_path} invert={invert}")
    return out_path


def mesh_objects(objs=None):
    objs = objs if objs is not None else list(bpy.data.objects)
    return [o for o in objs if o.type == "MESH" and not o.hide_get()]


def world_bbox(objs):
    """Exact world-space bounds computed from the mesh vertices (an object's local bounding-box
    corners overestimate the bounds when the object is rotated, e.g. steered wheels)."""
    import numpy as np
    lo = np.array((1e9, 1e9, 1e9))
    hi = np.array((-1e9, -1e9, -1e9))
    for o in mesh_objects(objs):
        n = len(o.data.vertices)
        if n == 0:
            continue
        co = np.empty(n * 3, dtype=np.float64)
        o.data.vertices.foreach_get("co", co)
        co = co.reshape(n, 3)
        mw = np.array(o.matrix_world, dtype=np.float64)
        w = co @ mw[:3, :3].T + mw[:3, 3]
        lo = np.minimum(lo, w.min(axis=0))
        hi = np.maximum(hi, w.max(axis=0))
    return Vector(lo), Vector(hi)


def tri_count(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


def total_tris(objs):
    return sum(tri_count(o) for o in mesh_objects(objs))


def total_verts(objs):
    return sum(len(o.data.vertices) for o in mesh_objects(objs))


def select_only(objs):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    if objs:
        bpy.context.view_layer.objects.active = objs[0]


def apply_transforms(objs):
    """Bake object rotation/scale into mesh data (keeps geometry identical in world space)."""
    select_only(objs)
    # multi-user mesh data (e.g. four wheels sharing one mesh) cannot be modified in place
    bpy.ops.object.make_single_user(object=True, obdata=True)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def move_scene_root(objs, matrix):
    """Apply `matrix` to the world transform of every root object in `objs`."""
    roots = [o for o in objs if o.parent is None or o.parent not in objs]
    for r in roots:
        r.matrix_world = matrix @ r.matrix_world
    bpy.context.view_layer.update()


def set_origin(objs, mode):
    lo, hi = world_bbox(objs)
    if mode == "base":
        target = Vector(((lo.x + hi.x) / 2.0, (lo.y + hi.y) / 2.0, lo.z))
    else:
        target = (lo + hi) / 2.0
    move_scene_root(objs, Matrix.Translation(-target))
    bpy.context.view_layer.update()
    log(f"origin {mode}: shifted by {tuple(round(-v, 4) for v in target)}")


def delete_matching(objs, regex):
    rx = re.compile(regex, re.I)
    doomed = [o for o in objs if rx.search(o.name)]
    # delete top-most first so children go with them
    top = [o for o in doomed if o.parent not in doomed]
    select_only(top)
    bpy.ops.object.delete()
    return len(doomed)


def join_all(objs, name):
    meshes = mesh_objects(objs)
    select_only(meshes)
    bpy.context.view_layer.objects.active = meshes[0]
    # clear parents keeping world transforms so that the join is in world space
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    bpy.context.view_layer.update()
    # bake every object's world matrix into its mesh (operator: correct for parented
    # objects) so the join is exact and the result has an identity transform;
    # linked duplicates (array / instance-part) share mesh data, which must be made single-user first
    select_only(meshes)
    bpy.ops.object.make_single_user(object=True, obdata=True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.context.view_layer.update()
    select_only(meshes)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    obj.matrix_world = Matrix.Identity(4)
    obj.name = name
    obj.data.name = name
    # remove leftover empties
    empties = [o for o in bpy.data.objects if o.type == "EMPTY"]
    if empties:
        select_only(empties)
        bpy.ops.object.delete()
    return obj


def weld(objs, dist):
    """Merge coincident vertices (glTF splits vertices at UV seams, which leaves open boundary
    edges that block collapse decimation). UVs of the merged vertex come from one of its sources."""
    for o in mesh_objects(objs):
        bm = bmesh.new()
        bm.from_mesh(o.data)
        before = len(bm.verts)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=dist)
        bm.to_mesh(o.data)
        o.data.update()
        bm.free()
        log(f"weld {o.name}: {before} -> {len(o.data.vertices)} verts (dist {dist})")


def clean_loose(objs):
    """Delete vertices/edges that belong to no face (left behind by collapse decimation)."""
    removed = 0
    for o in mesh_objects(objs):
        bm = bmesh.new()
        bm.from_mesh(o.data)
        loose = [g for g in bm.verts if not g.link_faces] + [g for g in bm.edges if not g.link_faces]
        if loose:
            removed += len(loose)
            bmesh.ops.delete(bm, geom=loose, context="VERTS")
            bm.to_mesh(o.data)
            o.data.update()
        bm.free()
    if removed:
        log(f"removed {removed} loose vertices/edges")
    return removed


def decimate_to(objs, target_tris, label=""):
    """Add a Decimate (collapse) modifier to the heaviest meshes until the total is <= target."""
    cur = total_tris(objs)
    if target_tris <= 0 or cur <= target_tris:
        return cur
    ratio = target_tris / float(cur)
    # a small safety margin: decimate estimates are approximate
    ratio *= 0.97
    for o in mesh_objects(objs):
        m = o.modifiers.new("Decimate", "DECIMATE")
        m.decimate_type = "COLLAPSE"
        m.ratio = ratio
        m.use_collapse_triangulate = True
    for o in mesh_objects(objs):
        decimate_mesh(o, ratio)
    clean_loose(objs)
    after = total_tris(objs)
    log(f"decimate{label}: {cur} -> {after} tris (ratio {ratio:.4f})")
    return after


def decimate_mesh(obj, ratio):
    """Collapse-decimate `obj` to `ratio` of its triangles (applied via depsgraph, no operator)."""
    before = tri_count(obj)
    for m in list(obj.modifiers):
        obj.modifiers.remove(m)
    mod = obj.modifiers.new("Decimate", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = max(0.01, min(1.0, ratio))
    mod.use_collapse_triangulate = True
    deps = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(deps)
    new_me = bpy.data.meshes.new_from_object(ev, preserve_all_data_layers=True, depsgraph=deps)
    old = obj.data
    obj.data = new_me
    obj.modifiers.clear()
    new_me.name = old.name
    if old.users == 0:  # linked duplicates (array copies) may still share the old datablock
        bpy.data.meshes.remove(old)
    obj.data.update()
    return before, tri_count(obj)


# --------------------------------------------------------------------------- materials
def image_nodes(mat):
    if not mat or not mat.use_nodes or not mat.node_tree:
        return []
    return [n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and n.image]


def _links_into(mat, node, socket_name):
    return [l for l in mat.node_tree.links if l.to_node == node and l.to_socket.name == socket_name]


def material_report(mat):
    rec = {"name": mat.name, "has_normal_map": False, "has_orm": False, "has_ao_map": False,
           "has_roughness_map": False, "has_metallic_map": False, "metallic": None,
           "roughness": None, "alpha_mode": "OPAQUE", "images": [n.image.name for n in image_nodes(mat)]}
    if not mat.use_nodes or not mat.node_tree:
        return rec
    nt = mat.node_tree
    bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if not bsdf:
        return rec
    inp = bsdf.inputs

    def upstream_image(sock):
        if not sock.is_linked:
            return None
        node = sock.links[0].from_node
        seen = 0
        while node is not None and node.type != "TEX_IMAGE" and seen < 6:
            nxt = None
            for s in node.inputs:
                if s.is_linked:
                    nxt = s.links[0].from_node
                    break
            node = nxt
            seen += 1
        return node if (node is not None and node.type == "TEX_IMAGE" and node.image) else None

    n = upstream_image(inp["Normal"])
    rec["has_normal_map"] = n is not None
    r = upstream_image(inp["Roughness"])
    m = upstream_image(inp["Metallic"])
    rec["has_roughness_map"] = r is not None
    rec["has_metallic_map"] = m is not None
    rec["has_orm"] = (r is not None and m is not None and r.image == m.image)
    # AO: glTF importer wires occlusion through a multiply/colour-ramp node group;
    # detect any image feeding the AO export socket or a node group named *Occlusion*
    ao_img = None
    for node in nt.nodes:
        # glTF importer routes occlusion through the "glTF Material Output" node group
        if node.type == "GROUP":
            for gi in node.inputs:
                if gi.name.lower().startswith("occlusion") and gi.is_linked:
                    src = gi.links[0].from_node
                    # Occlusion <- Mix <- Separate Color.Red <- Image   (standard ORM pattern)
                    hops = 0
                    while src is not None and src.type != "TEX_IMAGE" and hops < 4:
                        nxt = None
                        for s in src.inputs:
                            if s.is_linked:
                                nxt = s.links[0].from_node
                                break
                        src = nxt
                        hops += 1
                    if src is not None and src.type == "TEX_IMAGE" and src.image:
                        ao_img = src.image
    rec["has_ao_map"] = ao_img is not None
    rec["orm_channels"] = {"ao": rec["has_ao_map"], "roughness": rec["has_roughness_map"],
                           "metallic": rec["has_metallic_map"]}
    if not inp["Roughness"].is_linked:
        rec["roughness"] = round(float(inp["Roughness"].default_value), 4)
    if not inp["Metallic"].is_linked:
        rec["metallic"] = round(float(inp["Metallic"].default_value), 4)
    # Alpha mode is derived from the node tree exactly like the glTF exporter does
    # (Alpha socket linked => BLEND, linked through a Math(ROUND/GREATER_THAN) => MASK).
    a = bsdf.inputs["Alpha"]
    if a.is_linked:
        from_node = a.links[0].from_node
        if from_node.type == "MATH" and from_node.operation in ("ROUND", "GREATER_THAN", "LESS_THAN"):
            rec["alpha_mode"] = "MASK"
        else:
            rec["alpha_mode"] = "BLEND"
    elif float(a.default_value) < 0.999:
        rec["alpha_mode"] = "BLEND"
    rec["alpha_textured"] = bool(a.is_linked)
    rec["double_sided"] = bool(mat.use_backface_culling) is False
    # custom props written by the glTF importer for variants
    for k in mat.keys():
        if k.startswith("gltf"):
            rec.setdefault("gltf_extras", {})[k] = str(mat[k])[:200]
    return rec


def wire_ao(mat):
    """For materials whose roughness/metallic come from Separate Color of one image (an
    ARM/ORM texture), connect the Red channel to the glTF occlusion input so the exported
    glTF carries a proper occlusionTexture (same image, R = AO). Returns True if wired."""
    if not mat.use_nodes or not mat.node_tree:
        return False
    nt = mat.node_tree
    bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if not bsdf:
        return False
    r, m = bsdf.inputs["Roughness"], bsdf.inputs["Metallic"]
    if not (r.is_linked and m.is_linked):
        return False
    nr, nm = r.links[0].from_node, m.links[0].from_node
    r_sock = r.links[0].from_socket.name
    m_sock = m.links[0].from_socket.name
    # metallic may go through a Multiply factor node
    if nm.type == "MATH" and nm.inputs[0].is_linked:
        m_sock = nm.inputs[0].links[0].from_socket.name
        nm = nm.inputs[0].links[0].from_node
    if not (nr.type == "SEPARATE_COLOR" and nm.type == "SEPARATE_COLOR" and nr == nm):
        return False
    sep = nr
    if not sep.inputs["Color"].is_linked or sep.inputs["Color"].links[0].from_node.type != "TEX_IMAGE":
        return False
    if r_sock != "Green" or m_sock != "Blue":
        return False
    # existing occlusion group?
    grp = next((n for n in nt.nodes if n.type == "GROUP" and any(s.name.lower().startswith("occlusion") for s in n.inputs)), None)
    if grp is None:
        grp = nt.nodes.new("ShaderNodeGroup")
        grp.node_tree = bpy.data.node_groups.get("glTF Material Output")
        if grp.node_tree is None:
            # the importer normally creates this group; build it if missing
            ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
            ng.interface.new_socket("Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
            grp.node_tree = ng
    occl = next(s for s in grp.inputs if s.name.lower().startswith("occlusion"))
    for l in list(occl.links):
        nt.links.remove(l)
    nt.links.new(sep.outputs["Red"], occl)
    return True


def assign_material(objs, spec):
    """spec: 'REGEX=albedo[,normal[,orm[,emissive]]]' -> build a glTF-friendly Principled material."""
    regex, _, files = spec.partition("=")
    paths = [f.strip() for f in files.split(",") if f.strip()]
    rx = re.compile(regex, re.I)
    albedo, normal, orm, emissive = (paths + [None, None, None, None])[:4]
    if orm and orm.lower().startswith("pack:"):
        parts = orm.split(":")
        ao_p = parts[1] if len(parts) > 1 and parts[1] else "none"
        rough_p = parts[2]
        inv = len(parts) > 3 and parts[3].lower() == "invert"
        tmp = os.path.join(os.path.dirname(os.path.abspath(albedo or rough_p)), "_packed_orm.jpg")
        orm = build_orm_image(ao_p, rough_p, inv, tmp)
    mat = bpy.data.materials.new(os.path.splitext(os.path.basename(albedo or normal or orm))[0])
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.5

    def img(path, non_color=False):
        im = bpy.data.images.load(path, check_existing=True)
        if non_color:
            im.colorspace_settings.name = "Non-Color"
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = im
        return node

    if albedo:
        nt.links.new(img(albedo).outputs["Color"], bsdf.inputs["Base Color"])
    if normal:
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(img(normal, True).outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    if orm:
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        tex = img(orm, True)
        nt.links.new(tex.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
        grp = nt.nodes.new("ShaderNodeGroup")
        grp.node_tree = bpy.data.node_groups.get("glTF Material Output")
        if grp.node_tree is None:
            ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
            ng.interface.new_socket("Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
            grp.node_tree = ng
        nt.links.new(sep.outputs["Red"], grp.inputs["Occlusion"])
    if emissive:
        nt.links.new(img(emissive).outputs["Color"], bsdf.inputs["Emission Color"])
        bsdf.inputs["Emission Strength"].default_value = 1.0
    n = 0
    for o in mesh_objects(objs):
        if rx.search(o.name):
            o.data.materials.clear()
            o.data.materials.append(mat)
            n += 1
    log(f"assigned material '{mat.name}' to {n} meshes")
    return mat


def force_alpha_clip(mat, cutoff=0.5):
    """Insert Math(ROUND) between the alpha source and the Principled Alpha input => glTF MASK."""
    if not mat.use_nodes or not mat.node_tree:
        return False
    nt = mat.node_tree
    bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if not bsdf:
        return False
    a = bsdf.inputs["Alpha"]
    if not a.is_linked:
        return False
    src = a.links[0].from_socket
    for l in list(a.links):
        nt.links.remove(l)
    node = nt.nodes.new("ShaderNodeMath")
    node.operation = "ROUND"
    node.name = "AlphaClip"
    nt.links.new(src, node.inputs[0])
    nt.links.new(node.outputs[0], a)
    mat.blend_method = "CLIP"
    # keep the viewport honest in 4.2+ (EEVEE Next)
    if hasattr(mat, "surface_render_method"):
        mat.surface_render_method = "DITHERED"
    return True


# --------------------------------------------------------------------------- hull / lod
def hull_of_bmesh(bm):
    """Return a *new* bmesh holding the convex hull of bm's vertex positions
    (clean, closed, triangulated). Frees nothing; caller must free the old bm."""
    tmp = bm.copy()
    bmesh.ops.remove_doubles(tmp, verts=tmp.verts, dist=1e-6)
    pts = [v.co.copy() for v in tmp.verts]
    tmp.free()
    nb = bmesh.new()
    nv = [nb.verts.new(p) for p in pts]
    res = bmesh.ops.convex_hull(nb, input=nv)
    seen = set()
    interior = []
    for g in res.get("geom_interior", []) + res.get("geom_unused", []):
        if g not in seen:
            seen.add(g)
            interior.append(g)
    if interior:
        bmesh.ops.delete(nb, geom=interior, context="VERTS")
    bmesh.ops.triangulate(nb, faces=nb.faces)
    return nb


def bm_volume(bm):
    """Volume of a (possibly n-gon) closed mesh, computed on a triangulated copy."""
    if not bm.faces:
        return 0.0
    tmp = bm.copy()
    bmesh.ops.triangulate(tmp, faces=tmp.faces)
    v = abs(tmp.calc_volume(signed=True))
    tmp.free()
    return v


def build_hull(objs, drop_regex, max_verts, out_path, min_vol=0.88):
    body = [o for o in mesh_objects(objs)]
    if drop_regex:
        rx = re.compile(drop_regex, re.I)
        body = [o for o in body if not rx.search(o.name)]
    if not body:
        raise RuntimeError("no meshes for hull")
    bm = bmesh.new()
    for o in body:
        mw = o.matrix_world
        me = o.data
        me.calc_loop_triangles()
        verts = [bm.verts.new(mw @ v.co) for v in me.vertices]
        bm.verts.ensure_lookup_table()
        for t in me.loop_triangles:
            try:
                bm.faces.new((verts[t.vertices[0]], verts[t.vertices[1]], verts[t.vertices[2]]))
            except ValueError:
                pass
    full = hull_of_bmesh(bm)
    bm.free()
    bm = full
    if not bm.faces:
        bm.free()
        raise RuntimeError("convex hull produced no faces")
    full_vol = bm_volume(bm)
    full_verts = len(bm.verts)
    # 1) merge near-coplanar faces (keeps the silhouette up to the angle)
    angle = 2.0
    while len(bm.verts) > max_verts and angle <= 30.0:
        bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(angle), verts=bm.verts, edges=bm.edges)
        angle += 2.0
        if bm_volume(bm) / full_vol < min_vol:
            break
    # 2) merge nearby hull corners with a growing radius, re-hulling from the points
    #    each time; stop at the vertex budget or when the volume drops below 90 %
    dist = 0.002
    while len(bm.verts) > max_verts and dist < 2.0:
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=dist)
        nb = hull_of_bmesh(bm)
        if full_vol > 0 and bm_volume(nb) / full_vol < min_vol:
            nb.free()
            break
        bm.free()
        bm = nb
        dist *= 1.25
    bm.verts.ensure_lookup_table()
    nv = len(bm.verts)
    vol_ratio = (bm_volume(bm) / full_vol) if full_vol > 0 else None
    me = bpy.data.meshes.new("hull")
    bm.to_mesh(me)
    bm.free()
    hull = bpy.data.objects.new("Hull", me)
    bpy.context.scene.collection.objects.link(hull)
    select_only([hull])
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    export_glb(out_path, [hull], tangents=False)
    log(f"hull: {full_verts} -> {nv} verts, volume ratio {vol_ratio:.3f}" if vol_ratio else f"hull: {nv} verts")
    return nv, tri_count(hull), vol_ratio


def export_glb(path, objs, tangents=True):
    select_only(objs)
    kwargs = dict(filepath=path, export_format="GLB", export_image_format="AUTO",
                  export_texcoords=True, export_normals=True, export_tangents=tangents,
                  export_materials="EXPORT", export_yup=True, use_selection=True,
                  export_apply=True, export_cameras=False, export_lights=False,
                  export_animations=False, export_extras=True, export_skins=False,
                  export_morph=False, export_yup_2=False) if False else dict(
        filepath=path, export_format="GLB", export_image_format="AUTO",
        export_texcoords=True, export_normals=True, export_tangents=tangents,
        export_materials="EXPORT", use_selection=True, export_apply=True,
        export_cameras=False, export_lights=False, export_animations=False,
        export_extras=True, export_skins=False, export_morph=False)
    bpy.ops.export_scene.gltf(**kwargs)
    log(f"exported {path} ({os.path.getsize(path)} bytes)")


# --------------------------------------------------------------------------- report
def report(objs, args, extra):
    meshes = mesh_objects(objs)
    tris = total_tris(objs)
    verts = total_verts(objs)
    has_uv = any(len(o.data.uv_layers) > 0 for o in meshes)
    mats = sorted({s.material for o in meshes for s in o.material_slots if s.material}, key=lambda m: m.name)
    mat_recs = [material_report(m) for m in mats]
    lo, hi = world_bbox(objs)
    size = hi - lo
    wheel_rx = re.compile(r"wheel|tyre|tire|rim_", re.I)
    wheels = [o.name for o in meshes if wheel_rx.search(o.name)]
    # Also report wheel groups: empties/objects that are parents of wheel meshes
    out = {
        "triangles": tris,
        "vertices": verts,
        "has_uv": bool(has_uv),
        "has_tangents": any(m["has_normal_map"] for m in mat_recs) and not args.no_tangents,
        "has_normal_map": any(m["has_normal_map"] for m in mat_recs),
        "materials": mat_recs,
        "bbox_size": [round(size.x, 4), round(size.y, 4), round(size.z, 4)],
        "bbox_min_y": round(lo.z, 4),
        "separate_wheel_nodes": wheels,
        "objects": len(meshes),
        "source_file": os.path.abspath(args.glb),
    }
    # Blender is Z-up; the game/glTF is Y-up: report glTF convention (x, y=up, z)
    out["bbox_size_gltf"] = [round(size.x, 4), round(size.z, 4), round(size.y, 4)]
    out["bbox_min_y"] = round(lo.z, 4)  # in Blender the up axis is Z
    out.update(extra)
    return out


def render_preview(path, objs, top=False):
    lo, hi = world_bbox(objs)
    c = (lo + hi) / 2.0
    size = max((hi - lo).length, 1.0)
    sc = bpy.context.scene
    cam_data = bpy.data.cameras.new("PrevCam")
    cam = bpy.data.objects.new("PrevCam", cam_data)
    sc.collection.objects.link(cam)
    if top:
        # orthographic top view: image "up" is Blender +Y (= glTF -Z, the game's forward axis)
        cam_data.type = "ORTHO"
        cam_data.ortho_scale = size * 1.1
        cam.location = c + Vector((0, 0, size * 2))
        cam.rotation_euler = (0, 0, 0)
    else:
        cam.location = c + Vector((size * 0.9, -size * 1.2, size * 0.6))
        d = (c - cam.location).normalized()
        cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
        cam_data.lens = 40
    sc.camera = cam
    # Cycles on CPU: works headless without a GPU/EGL (Workbench needs a GL context)
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 16
    sc.cycles.use_denoising = False
    sc.render.resolution_x = 640
    sc.render.resolution_y = 480
    sc.render.resolution_percentage = 100
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    world = bpy.data.worlds.new("PrevWorld")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.6, 0.65, 0.7, 1.0)
    world.node_tree.nodes["Background"].inputs[1].default_value = 1.5
    sc.world = world
    sun = bpy.data.objects.new("PrevSun", bpy.data.lights.new("PrevSun", "SUN"))
    sun.data.energy = 3.0
    sun.rotation_euler = (math.radians(50), 0.0, math.radians(30))
    sc.collection.objects.link(sun)
    bpy.ops.render.render(write_still=True)
    select_only([cam, sun])
    bpy.ops.object.delete()


# --------------------------------------------------------------------------- main
def main():
    args = parse_args()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # {zip_dir} placeholder in path arguments is resolved once the archive is extracted
    if args.glb.lower().endswith(".zip"):
        zdir = os.path.join(os.path.dirname(os.path.abspath(args.glb)), "_extracted_" + os.path.basename(args.glb)[:-4])
        if not os.path.isdir(zdir):
            os.makedirs(zdir, exist_ok=True)
            import zipfile
            with zipfile.ZipFile(args.glb) as zf:
                zf.extractall(zdir)
            log(f"extracted {args.glb} -> {zdir}")
        for name in ("assign_material", "alpha_clip", "keep", "drop", "join_name", "hull_drop"):
            val = getattr(args, name)
            if isinstance(val, str):
                setattr(args, name, val.replace("{zip_dir}", zdir))
            elif isinstance(val, list):
                setattr(args, name, [v.replace("{zip_dir}", zdir) for v in val])
        if not args.member:
            sys.exit("--glb points to a zip: --member <path inside archive> is required")
        args.glb = os.path.join(zdir, args.member)
    ext = os.path.splitext(args.glb)[1].lower()
    if ext == ".gltf":
        resolve_flat_gltf(args.glb, args.resolve_flat)
    if ext == ".obj":
        bpy.ops.wm.obj_import(filepath=args.glb, forward_axis="NEGATIVE_Z", up_axis="Y",
                              use_split_groups=args.obj_split_groups)
    elif ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=args.glb)
    else:
        bpy.ops.import_scene.gltf(filepath=args.glb)
    imported = list(bpy.data.objects)
    log(f"imported {len(imported)} objects from {args.glb}")

    if args.keep:
        rx = re.compile(args.keep, re.I)
        drop = [o for o in imported if not rx.search(o.name)]
        top = [o for o in drop if o.parent not in drop]
        select_only(top)
        bpy.ops.object.delete()
        imported = list(bpy.data.objects)
        log(f"--keep {args.keep}: {len(imported)} objects remain")
    if args.drop:
        n = delete_matching(imported, args.drop)
        imported = list(bpy.data.objects)
        log(f"--drop {args.drop}: removed {n} objects")
    if args.keep or args.drop:
        # free the mesh/image datablocks of everything that was just deleted (large multi-variant
        # sources such as Poly Haven trees import every variant before --keep selects one)
        import gc
        gc.collect()
        for _ in range(3):
            bpy.data.orphans_purge(do_local_ids=True, do_linked_ids=True, do_recursive=True)
        gc.collect()
        log(f"purged orphan datablocks: {len(bpy.data.meshes)} meshes, {len(bpy.data.images)} images remain")

    apply_transforms(mesh_objects(imported))

    if args.scale != 1.0:
        move_scene_root(imported, Matrix.Scale(args.scale, 4))
        bpy.context.view_layer.update()
        log(f"scaled by {args.scale}")
    if args.rotate_z:
        move_scene_root(imported, Matrix.Rotation(math.radians(args.rotate_z), 4, "Z"))
        bpy.context.view_layer.update()
        log(f"rotated {args.rotate_z} deg around Z")
    if args.rotate_x:
        move_scene_root(imported, Matrix.Rotation(math.radians(args.rotate_x), 4, "X"))
        bpy.context.view_layer.update()
        log(f"rotated {args.rotate_x} deg around X")
    if args.array:
        n, offs = args.array.split(":")
        n = int(n)
        dx, dy, dz = [float(v) for v in offs.split(",")]
        base = mesh_objects(imported)
        for k in range(1, n):
            for o in base:
                c = o.copy()
                c.data = o.data  # linked duplicate: shares the same mesh datablock
                c.name = f"{o.name}_{k}"
                c.matrix_world = Matrix.Translation(Vector((dx * k, dy * k, dz * k))) @ o.matrix_world
                bpy.context.scene.collection.objects.link(c)
        imported = list(bpy.data.objects)
        log(f"array: {n} copies offset by {(dx, dy, dz)}")
    for spec in args.instance_part or []:
        name, _, offs = spec.partition("=")
        dx, dy, dz = [float(v) for v in offs.split(",")]
        src = next((o for o in bpy.data.objects if o.name == name), None)
        if src is None:
            sys.exit(f"--instance-part: object {name!r} not found")
        c = src.copy()
        c.data = src.data  # linked duplicate: identical mesh datablock
        c.name = f"{name}_copy"
        c.matrix_world = Matrix.Translation(Vector((dx, dy, dz))) @ src.matrix_world
        bpy.context.scene.collection.objects.link(c)
        imported = list(bpy.data.objects)
        log(f"instance-part: {name} + ({dx}, {dy}, {dz})")
    if args.origin != "keep":
        set_origin(imported, args.origin)

    if args.alpha_clip:
        rx = re.compile(args.alpha_clip, re.I)
        n = 0
        for m in bpy.data.materials:
            if rx.search(m.name) and force_alpha_clip(m):
                n += 1
        log(f"alpha-clip applied to {n} materials")
    if args.assign_material:
        for spec in args.assign_material:
            assign_material(imported, spec)
    if args.wire_ao:
        n = 0
        for m in bpy.data.materials:
            if m.users and wire_ao(m):
                n += 1
        log(f"AO channel wired to glTF occlusion on {n} materials")

    lod1_objs = None
    lod1_src_tris = 0
    if args.lod1:
        # duplicate the pristine meshes now (before any LOD0 budget decimation) so the
        # LOD1 is produced by a single decimation pass
        select_only(mesh_objects(imported))
        bpy.ops.object.duplicate()
        lod1_objs = [o for o in bpy.context.selected_objects if o.type == "MESH"]
        lod1_src_tris = total_tris(lod1_objs)
        for o in lod1_objs:
            o.hide_set(True)
        log(f"LOD1: duplicated {len(lod1_objs)} meshes ({lod1_src_tris} tris)")
    if args.max_tris:
        decimate_to(imported, args.max_tris, " LOD0")

    if args.wheel_names:
        names = [n.strip() for n in args.wheel_names.split(",")]
        meshes = mesh_objects(imported)
        wheel_rx = re.compile(r"wheel|tyre|tire|rim_", re.I)
        # group wheel meshes by their top-most ancestor whose name matches the wheel regex
        groups = {}
        for o in meshes:
            if "steering" in o.name.lower():
                continue
            # a wheel part is named like a wheel (Wheel_FL, Tyre, Rim) or is the child of a
            # node that is (CarConcept: tyre meshes "Mesh_89" live under the "WheelFrontL" empty)
            chain = [o]
            anc = o.parent
            while anc is not None:
                chain.append(anc)
                anc = anc.parent
            if not any(wheel_rx.search(c.name) for c in chain):
                continue
            top = o
            while top.parent is not None and wheel_rx.search(top.parent.name) and "steering" not in top.parent.name.lower():
                top = top.parent
            groups.setdefault(top, []).append(o)
        if len(groups) != 4:
            log(f"WARNING: found {len(groups)} wheel groups, expected 4: {[g.name for g in groups]}")
        # After Blender's glTF import (Y-up -> Z-up) the game's forward axis (glTF -Z)
        # points along Blender +Y and glTF +X (the car's RIGHT side) stays +X:
        # front = +Y, left = -X.
        def center(g):
            lo, hi = world_bbox(groups[g])
            return (lo + hi) / 2.0
        fl = fr = rl = rr = None
        for g in groups:
            c = center(g)
            cx, cy = c.x, c.y
            front = cy > 0
            left = cx < 0
            if front and left:
                fl = g
            elif front and not left:
                fr = g
            elif not front and left:
                rl = g
            else:
                rr = g
        renamed = {}
        for g, nm in zip([fl, fr, rl, rr], names):
            if g is None:
                continue
            parts = groups[g]
            select_only(parts)
            bpy.context.view_layer.objects.active = parts[0]
            bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
            select_only(parts)
            bpy.context.view_layer.objects.active = parts[0]
            bpy.ops.object.join()
            w = bpy.context.view_layer.objects.active
            w.name = nm
            w.data.name = nm
            # move origin to the wheel's geometric centre (axle) keeping the mesh in place:
            # bake the world matrix into the mesh first (local == world), then shift
            select_only([w])
            bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
            bpy.context.view_layer.update()
            lo, hi = world_bbox([w])
            c = (lo + hi) / 2.0
            w.data.transform(Matrix.Translation(-c))
            w.matrix_world = Matrix.Translation(c)
            bpy.context.view_layer.update()
            renamed[nm] = [round(v, 4) for v in c]
        imported = list(bpy.data.objects)
        log(f"wheels renamed: {renamed}")

    if args.join_name:
        # join everything that is not a renamed wheel
        wheel_names = [n.strip() for n in args.wheel_names.split(",")] if args.wheel_names else []
        body = [o for o in imported if not (o.name in wheel_names)]
        join_all(body, args.join_name)
        imported = list(bpy.data.objects)
        log(f"joined body into '{args.join_name}'")

    # remove empties that no longer carry meshes (non-mesh nodes)
    empties = [o for o in bpy.data.objects if o.type == "EMPTY" and not any(c.type == "MESH" for c in o.children_recursive)]
    if empties:
        select_only(empties)
        bpy.ops.object.delete()
    imported = list(bpy.data.objects)

    if args.preview:
        render_preview(args.preview, imported)
    if args.preview_top:
        render_preview(args.preview_top, imported, top=True)

    extra = {}
    tris_lod0 = total_tris(imported)
    stem, _ = os.path.splitext(os.path.abspath(args.save or args.glb))
    if args.hull:
        hull_path = args.hull_out or (stem + "_hull.glb")
        hv, ht, vr = build_hull(imported, args.hull_drop, args.hull_max_verts, hull_path, args.hull_min_volume)
        extra["hull_file"] = hull_path
        extra["hull_verts"] = hv
        extra["hull_triangles"] = ht
        extra["hull_volume_ratio"] = round(vr, 4) if vr else None
        # delete hull object before further exports
        select_only([bpy.data.objects["Hull"]])
        bpy.ops.object.delete()
    if args.lod1:
        lod1_path = args.lod1_out or (stem + "_lod1.glb")
        dups = lod1_objs
        for o in dups:
            o.hide_set(False)
        if tris_lod0 < args.lod1_min_lod0:
            # small meshes: reusing LOD0 as LOD1 is allowed by the asset rules
            extra["lod1_note"] = f"LOD0 has {tris_lod0} < {args.lod1_min_lod0} triangles; LOD1 is a copy of LOD0"
            got = total_tris(dups)
        else:
            if args.lod1_weld > 0:
                weld(dups, args.lod1_weld)
            ratio = min(1.0, args.lod1_ratio * 0.95 * tris_lod0 / max(1, lod1_src_tris))
            for o in dups:
                decimate_mesh(o, ratio)
            clean_loose(dups)
            got = total_tris(dups)
            # guarantee the <= ratio budget even if the estimate was optimistic
            if got > args.lod1_ratio * tris_lod0 and got > 0:
                r2 = (args.lod1_ratio * 0.95 * tris_lod0) / got
                for o in dups:
                    decimate_mesh(o, r2)
                clean_loose(dups)
                got = total_tris(dups)
        export_glb(lod1_path, dups, tangents=not args.no_tangents)
        extra["lod1_file"] = lod1_path
        extra["triangles_lod1"] = got
        select_only(dups)
        bpy.ops.object.delete()
        imported = list(bpy.data.objects)
    if args.save:
        export_glb(args.save, imported, tangents=not args.no_tangents)
        extra["saved_file"] = os.path.abspath(args.save)

    rep = report(imported, args, extra)
    print("BLENDER_VALIDATE_JSON " + json.dumps(rep))
    if args.json:
        os.makedirs(os.path.dirname(os.path.abspath(args.json)), exist_ok=True)
        with open(args.json, "w") as f:
            json.dump(rep, f, indent=1)
        log(f"wrote {args.json}")


if __name__ == "__main__":
    main()
