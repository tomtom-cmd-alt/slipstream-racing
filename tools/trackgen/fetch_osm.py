"""Fetch real OpenStreetMap circuit geometry and extract an ordered, closed centerline.

Usage:
    python3 tools/trackgen/fetch_osm.py --track monza [--force]
    python3 tools/trackgen/fetch_osm.py --all [--force]

For every circuit in tracks.json this writes (all cached, committed for reproducibility):
    data/tracks/raw/<id>/overpass.json       parsed OSM data (relation members / raceway ways + nodes)
    data/tracks/raw/<id>/overpass_bbox.json  all highway=raceway ways in the venue bbox (verification drawing)
    data/tracks/raw/<id>/centerline.geojson  ordered closed [lon, lat] loop + OSM ids + fetch metadata
    data/tracks/raw/<id>/pitlane.geojson     pit lane polyline (only where OSM has one)

The centerline is only ever OSM `highway=raceway` geometry (relation members, or the longest
closed cycle of raceway ways in the bbox). Nothing is invented: if the loop cannot be closed
the script fails loudly for that track and the circuit must be replaced.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import (OSM_API, OVERPASS_MIRRORS, http_get, get_track, load_tracks, raw_dir,  # noqa: E402
                    utc_now_iso, project, polyline_length_latlon)

GAP_TOL_M = 5.0          # largest tolerated jump between consecutive way end points
PIT_RE = re.compile(r"pit", re.I)


# ----------------------------------------------------------------------------- fetching
def overpass_json(query: str, dest: Path) -> tuple[dict, str, bool]:
    """Run an Overpass QL query, trying each mirror; cache the raw response in `dest`."""
    if dest.exists() and dest.stat().st_size > 0:
        return json.loads(dest.read_text(encoding="utf-8")), json.loads(dest.read_text(encoding="utf-8")).get("_source", "overpass"), True
    last = None
    for mirror in OVERPASS_MIRRORS:
        for attempt in range(3):
            try:
                body, _ = http_get(mirror, data={"data": query}, dest=None, timeout=90, retries=1, sleep=2.0)
                j = json.loads(body)
                if "elements" in j:
                    j["_source"] = mirror
                    j["_query"] = query
                    j["_fetched_at"] = utc_now_iso()
                    dest.write_text(json.dumps(j), encoding="utf-8")
                    return j, mirror, False
                last = f"{mirror}: no elements key"
            except Exception as exc:  # noqa: BLE001
                last = f"{mirror}: {exc}"
            import time
            time.sleep(2)
    raise RuntimeError(f"Overpass failed for all mirrors ({last})")


def osm_api_relation(rel_id: int, dest_xml: Path, dest_json: Path) -> tuple[dict, str]:
    """Fallback: OSM main API /relation/<id>/full (XML) normalised to the Overpass element shape."""
    body, cached = http_get(f"{OSM_API}/relation/{rel_id}/full", dest=dest_xml, timeout=60, retries=3)
    root = ET.fromstring(body)
    nodes, ways = {}, {}
    for n in root.findall("node"):
        nodes[int(n.get("id"))] = {"type": "node", "id": int(n.get("id")), "lat": float(n.get("lat")), "lon": float(n.get("lon")),
                                   "tags": {t.get("k"): t.get("v") for t in n.findall("tag")}}
    for w in root.findall("way"):
        ways[int(w.get("id"))] = {"type": "way", "id": int(w.get("id")), "nodes": [int(nd.get("ref")) for nd in w.findall("nd")],
                                  "tags": {t.get("k"): t.get("v") for t in w.findall("tag")}}
    rel = root.find("relation")
    members = []
    for m in rel.findall("member"):
        members.append({"type": m.get("type"), "ref": int(m.get("ref")), "role": m.get("role") or ""})
    rel_el = {"type": "relation", "id": int(rel.get("id")), "members": members,
              "tags": {t.get("k"): t.get("v") for t in rel.findall("tag")},
              "timestamp": rel.get("timestamp")}
    out = {"elements": list(nodes.values()) + list(ways.values()) + [rel_el], "_source": f"{OSM_API}/relation/{rel_id}/full",
           "_fetched_at": utc_now_iso(), "_osm_api_cached": cached}
    dest_json.write_text(json.dumps(out), encoding="utf-8")
    return out, out["_source"]


def fetch_relation(rel_id: int, rdir: Path) -> tuple[dict, str]:
    dest = rdir / "overpass.json"
    if dest.exists() and dest.stat().st_size > 0:
        j = json.loads(dest.read_text(encoding="utf-8"))
        return j, j.get("_source", "overpass")
    try:
        j, src, _ = overpass_json(f"[out:json][timeout:60];(rel({rel_id});>>;);out body;", dest)
        return j, src
    except Exception as exc:  # noqa: BLE001
        print(f"   Overpass failed ({exc.__class__.__name__}); falling back to the OSM API")
        return osm_api_relation(rel_id, rdir / f"osm_api_relation_{rel_id}.xml", dest)


def fetch_bbox_ways(bbox, dest: Path) -> dict:
    s, w, n, e = bbox
    q = f'[out:json][timeout:60];way["highway"="raceway"]({s},{w},{n},{e});out geom;'
    j, _, _ = overpass_json(q, dest)
    return j


def fetch_discover(bbox, dest: Path) -> dict:
    s, w, n, e = bbox
    q = f'[out:json][timeout:60];(way["highway"="raceway"]({s},{w},{n},{e});>;);out body;'
    j, _, _ = overpass_json(q, dest)
    return j


# ----------------------------------------------------------------------------- loop extraction
def _node_xy(nodes, nid, lat0, lon0):
    return project(nodes[nid]["lat"], nodes[nid]["lon"], lat0, lon0)


def _is_oneway(w) -> bool:
    return w["tags"].get("oneway") in ("yes", "true", "1")


def ways_all_tags(data: dict, wid: int) -> str:
    """name tag of way `wid` inside an Overpass/OSM-API element list ('' when absent)."""
    for e in data["elements"]:
        if e["type"] == "way" and e["id"] == wid:
            return e.get("tags", {}).get("name", "")
    return ""


def _next_candidates(ways, order, used, end, nodes, lat0, lon0):
    """Ways that can follow node `end`: exact end-point matches in relation order, else the
    nearest unvisited end points within GAP_TOL_M (tolerated mapping gaps)."""
    out = []
    for wid in order:
        if wid in used:
            continue
        w = ways[wid]
        if w["nodes"][0] == end:
            out.append((wid, False, None))
        elif w["nodes"][-1] == end and not _is_oneway(w):
            out.append((wid, True, None))
    if out:
        return out
    ex, ez = _node_xy(nodes, end, lat0, lon0)
    near = []
    for wid in order:
        if wid in used:
            continue
        w = ways[wid]
        for rev, nid in ((False, w["nodes"][0]), (True, w["nodes"][-1])):
            if rev and _is_oneway(w):
                continue
            nx, nz = _node_xy(nodes, nid, lat0, lon0)
            d = math.hypot(nx - ex, nz - ez)
            if d <= GAP_TOL_M:
                near.append((d, wid, rev, nid))
    near.sort()
    return [(wid, rev, nid) for d, wid, rev, nid in near]


def chain_ways(ways: dict, order: list, nodes: dict, lat0: float, lon0: float) -> dict | None:
    """Order ways into one closed chain (depth-first search with backtracking).

    Ways tagged oneway=yes are never reversed. A chain may close while leaving some ways
    unused (alternative layouts listed in the relation); the search prefers chains that use
    the most ways and reports `unused_way_ids`. Returns None when no closed chain exists.
    """
    order = list(dict.fromkeys(order))
    best = {"unused": None}

    def dfs(seq, used, chain, gaps, budget):
        end = seq[-1]
        if end == seq[0] and chain:
            if best["unused"] is None or len(order) - len(used) < best["unused"]:
                best["unused"] = len(order) - len(used)
                best["result"] = {"chain": list(chain), "node_ids": list(seq), "gaps": list(gaps),
                                  "unused_way_ids": [w for w in order if w not in used]}
            if best["unused"] == 0:
                return True
            return False
        if budget[0] <= 0:
            return False
        for wid, rev, gap_node in _next_candidates(ways, order, used, end, nodes, lat0, lon0):
            budget[0] -= 1
            part = list(reversed(ways[wid]["nodes"])) if rev else list(ways[wid]["nodes"])
            g = {"after_node": end, "to_node": gap_node, "distance_m": None} if gap_node else None
            if g is not None:
                # the tolerated jump is from `end` to the way's first node
                ex, ez = _node_xy(nodes, end, lat0, lon0)
                nx, nz = _node_xy(nodes, part[0], lat0, lon0)
                g["distance_m"] = round(math.hypot(nx - ex, nz - ez), 2)
                gaps.append(g)
            if part[0] == end:
                part = part[1:]
            seq.extend(part)
            used.add(wid)
            chain.append((wid, rev))
            if dfs(seq, used, chain, gaps, budget):
                return True
            chain.pop()
            used.discard(wid)
            del seq[len(seq) - len(part):]
            if g is not None:
                gaps.pop()
        return False

    for first_rev in (False, True):
        if first_rev and _is_oneway(ways[order[0]]):
            continue
        seq = list(reversed(ways[order[0]]["nodes"])) if first_rev else list(ways[order[0]]["nodes"])
        budget = [50000]
        if dfs(seq, {order[0]}, [(order[0], first_rev)], [], budget):
            break
    return best.get("result")


def discover_cycle(ways: dict, nodes: dict, lat0: float, lon0: float) -> list:
    """Longest closed cycle through a set of raceway ways (graph of way end points)."""
    # adjacency by shared end nodes
    ends = {}
    for wid, w in ways.items():
        for nid in (w["nodes"][0], w["nodes"][-1]):
            ends.setdefault(nid, []).append(wid)
    # merge end nodes closer than GAP_TOL_M (mapping gaps)
    keys = list(ends)
    parent = {k: k for k in keys}

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for i, a in enumerate(keys):
        ax, az = _node_xy(nodes, a, lat0, lon0)
        for b in keys[i + 1:]:
            bx, bz = _node_xy(nodes, b, lat0, lon0)
            if math.hypot(ax - bx, az - bz) <= GAP_TOL_M:
                ra, rb = find(a), find(b)
                if ra != rb:
                    parent[rb] = ra
    # length per way
    def way_len(w):
        return polyline_length_latlon([(nodes[n]["lat"], nodes[n]["lon"]) for n in w["nodes"]])
    lens = {wid: way_len(w) for wid, w in ways.items()}
    # junction = end node with degree != 2 after merging; compress degree-2 chains
    adj = {}
    for nid, wids in ends.items():
        adj[find(nid)] = set(wids)
    junctions = {r for r, wids in adj.items() if len(wids) != 2}
    # walk chains from each junction
    edges = []  # (a, b, [way ids])
    visited_dirs = set()
    for j in list(junctions):
        for wid in adj[j]:
            if (j, wid) in visited_dirs:
                continue
            a = j
            cur = wid
            chain = [cur]
            visited_dirs.add((a, cur))
            # orient from j
            w = ways[cur]
            nxt = w["nodes"][-1] if find(w["nodes"][0]) == a else w["nodes"][0]
            while find(nxt) not in junctions and len(adj[find(nxt)]) == 2:
                r = find(nxt)
                other = next(x for x in adj[r] if x != cur)
                visited_dirs.add((r, other))
                chain.append(other)
                w = ways[other]
                nxt = w["nodes"][-1] if find(w["nodes"][0]) == r else w["nodes"][0]
                cur = other
            b = find(nxt)
            edges.append((a, b, chain))
            if a == b and len(chain) == 1 and ways[chain[0]]["nodes"][0] == ways[chain[0]]["nodes"][-1]:
                pass
    # isolated pure cycles with no junction: a closed way or a ring of degree-2 nodes
    used_in_edges = {wid for _, _, ch in edges for wid in ch}
    for wid in ways:
        if wid in used_in_edges:
            continue
        # ring of degree 2 nodes: follow it
        start_node = find(ways[wid]["nodes"][0])
        ring = [wid]
        cur = wid
        nxt = ways[wid]["nodes"][-1]
        while find(nxt) != start_node:
            r = find(nxt)
            other = next((x for x in adj.get(r, []) if x != cur), None)
            if other is None:
                break
            ring.append(other)
            cur = other
            nxt = ways[other]["nodes"][-1] if find(ways[other]["nodes"][0]) == r else ways[other]["nodes"][0]
        edges.append((start_node, start_node, ring))
    # enumerate simple cycles over junctions (small graph)
    graph = {}
    for a, b, ch in edges:
        graph.setdefault(a, []).append((b, ch))
        if a != b:
            graph.setdefault(b, []).append((a, ch))
    best = []
    best_len = 0.0
    verts = sorted(graph)
    for si, s in enumerate(verts):
        stack = [(s, [s], [], frozenset())]
        while stack:
            v, path, ways_so_far, seen_edges = stack.pop()
            for nb, ch in graph[v]:
                key = (min(v, nb), max(v, nb), ch[0])
                if key in seen_edges:
                    continue
                if nb == s:
                    if len(ways_so_far) + len(ch) > 0:
                        cyc = ways_so_far + ch
                        L = sum(lens[x] for x in set(cyc))
                        if L > best_len:
                            best_len, best = L, cyc
                    continue
                if nb in path or verts.index(nb) < si:
                    continue
                stack.append((nb, path + [nb], ways_so_far + ch, seen_edges | {key}))
    if not best:
        return []
    return best


def signed_direction(coords, lat0, lon0):
    """'clockwise' or 'counterclockwise' from the projected signed area (north up)."""
    a = 0.0
    pts = [project(la, lo, lat0, lon0) for la, lo in coords]
    for (x1, z1), (x2, z2) in zip(pts, pts[1:] + pts[:1]):
        a += x1 * (-z2) - x2 * (-z1)   # y = -z (north)
    return "clockwise" if a < 0 else "counterclockwise"


def longest_straight(nodes, node_ids, lat0, lon0, window_m=60.0):
    """Index of the node at the middle of the longest straight (low heading change per 60 m)."""
    pts = [project(nodes[n]["lat"], nodes[n]["lon"], lat0, lon0) for n in node_ids]
    n = len(pts) - 1
    # cumulative length
    cum = [0.0]
    for (x1, z1), (x2, z2) in zip(pts, pts[1:]):
        cum.append(cum[-1] + math.hypot(x2 - x1, z2 - z1))
    best_i, best_run = 0, 0.0
    i = 0
    run_start = 0
    def heading(i):
        x1, z1 = pts[i % n]
        x2, z2 = pts[(i + 1) % n]
        return math.atan2(x2 - x1, -(z2 - z1))
    while i < n:
        h0 = heading(i)
        j = i
        while j < n and abs(((heading(j) - h0 + math.pi) % (2 * math.pi)) - math.pi) < math.radians(4.0):
            j += 1
        run = cum[j] - cum[i]
        if run > best_run:
            best_run, best_i, run_start = run, (i + j) // 2, i
        i = max(j, i + 1)
    return best_i % n, best_run


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--track", help="track id from tracks.json")
    ap.add_argument("--all", action="store_true", help="process every track")
    ap.add_argument("--force", action="store_true", help="ignore the on-disk cache")
    args = ap.parse_args()
    tracks = load_tracks()
    if args.track:
        tracks = [t for t in tracks if t["id"] == args.track]
        if not tracks:
            sys.exit(f"unknown track {args.track}")
    failed = []
    for t in tracks:
        tid = t["id"]
        print(f"== {tid}: {t['name']}")
        try:
            process(t, force=args.force)
        except Exception as exc:  # noqa: BLE001
            import traceback
            traceback.print_exc()
            failed.append((tid, repr(exc)))
    if failed:
        print("\nFAILED tracks:")
        for tid, err in failed:
            print(f"  {tid}: {err}")
        sys.exit(1)


def process(t: dict, force: bool = False) -> dict:
    tid = t["id"]
    rdir = raw_dir(tid)
    lat0, lon0 = t["center_lat"], t["center_lon"]
    bbox = t["bbox"]

    rel = None
    if "relation_id" in t["osm"]:
        data, source = fetch_relation(t["osm"]["relation_id"], rdir)
        if force and source.endswith("overpass.json"):
            pass
        rel = next(e for e in data["elements"] if e["type"] == "relation")
        member_ways = [(m["ref"], m.get("role", "")) for m in rel["members"] if m["type"] == "way"]
        pit_ids = [ref for ref, role in member_ways if PIT_RE.search(role)]
        loop_ids = [ref for ref, role in member_ways if not PIT_RE.search(role)]
        pit_named_ids = [ref for ref in loop_ids if PIT_RE.search(ways_all_tags(data, ref))]
        start_roles = {m["ref"]: m.get("role", "") for m in rel["members"] if m["type"] == "node"}
    else:
        data = fetch_discover(bbox, rdir / "overpass.json")
        loop_ids = None
        pit_ids = []
        start_roles = {}

    nodes = {e["id"]: e for e in data["elements"] if e["type"] == "node"}
    ways = {e["id"]: e for e in data["elements"] if e["type"] == "way"}
    for w in ways.values():
        w.setdefault("tags", {})

    if loop_ids is None:
        # pit-lane-named ways and karting tracks never belong to the racing loop
        pit_named = [wid for wid, w in ways.items()
                     if PIT_RE.search(w["tags"].get("name", "")) and w["tags"].get("sport") != "karting"]
        kart = {wid for wid, w in ways.items() if w["tags"].get("sport") == "karting"}
        candidates = {wid: w for wid, w in ways.items() if wid not in pit_named and wid not in kart}
        if not candidates:
            raise RuntimeError("no highway=raceway ways found in bbox")
        loop_ids = discover_cycle(candidates, nodes, lat0, lon0)
        if not loop_ids:
            raise RuntimeError("no closed cycle of raceway ways in bbox")
        pit_ids = pit_named
        pit_named_ids = []

    missing = [w for w in loop_ids if w not in ways]
    if missing:
        raise RuntimeError(f"loop ways missing from fetched data: {missing[:5]}")
    for wid in loop_ids:
        hw = ways[wid]["tags"].get("highway")
        if hw and hw != "raceway":
            print(f"   note: way {wid} is highway={hw} (member of the circuit relation)")
    # pass 1: ways named like a pit lane are excluded even when the relation gives them an
    # empty role; pass 2 keeps them if the loop cannot close without them.
    chain = None
    excluded_pit_named = []
    if pit_named_ids:
        chain = chain_ways(ways, [w for w in loop_ids if w not in pit_named_ids], nodes, lat0, lon0)
        excluded_pit_named = pit_named_ids
    if chain is None:
        chain = chain_ways(ways, loop_ids, nodes, lat0, lon0)
        excluded_pit_named = []
    if chain is None:
        raise RuntimeError(f"could not close the loop from ways {loop_ids}")
    pit_ids = list(dict.fromkeys(pit_ids + excluded_pit_named))
    node_ids = chain["node_ids"][:-1] if chain["node_ids"][0] == chain["node_ids"][-1] else chain["node_ids"]
    closed = chain["node_ids"][0] == chain["node_ids"][-1]
    coords = [(nodes[n]["lat"], nodes[n]["lon"]) for n in node_ids]

    # orientation: follow the OSM oneway ordering unless it contradicts the documented
    # racing direction (some OSM circuits are drawn against the real travel direction).
    osm_direction = signed_direction(coords, lat0, lon0)
    direction = osm_direction
    any_oneway = any(_is_oneway(ways[wid]) for wid in loop_ids if wid in ways)
    expected = t.get("expected_direction")
    oneway_reversed = bool(expected and expected != osm_direction)
    if oneway_reversed:
        node_ids = list(reversed(node_ids))
        coords = list(reversed(coords))
        chain["chain"] = [(wid, not rev) for wid, rev in reversed(chain["chain"])]
        direction = expected
        print(f"   note: OSM way ordering runs {osm_direction}; loop reversed to the documented "
              f"{expected} direction (geometry unchanged)")

    # start / finish node
    start_method = None
    start_node = None
    for role in ("start", "finish"):
        for ref, r in start_roles.items():
            if r == role and ref in node_ids:
                start_node, start_method = ref, f"osm_relation_role_{role}"
                break
        if start_node is not None:
            break
    pit_coords = None
    pit_chain = None
    if pit_ids:
        pc = chain_open(ways, pit_ids, nodes, lat0, lon0)
        if pc:
            pit_chain = pc
            pit_coords = [(nodes[n]["lat"], nodes[n]["lon"]) for n in pc["node_ids"]]
    if start_node is None and pit_coords:
        start_node, start_method = nearest_loop_node_to_pit_entry(node_ids, nodes, pit_coords, lat0, lon0)
    inserted = False
    if start_node is None:
        idx, run = longest_straight(nodes, node_ids, lat0, lon0)
        # interpolate the middle of the longest straight: use the node at idx (keep real nodes only)
        start_node = node_ids[idx]
        start_method = "longest_straight_midpoint_node"
    k = node_ids.index(start_node)
    node_ids = node_ids[k:] + node_ids[:k]
    coords = coords[k:] + coords[:k]
    way_order = []
    # rotate the way chain so it starts with the way containing the start node
    for wid, rev in chain["chain"]:
        if start_node in ways[wid]["nodes"]:
            way_order = [wid]
            break
    if way_order:
        rest = [wid for wid, _ in chain["chain"] if wid != way_order[0]]
        way_order += rest
    else:
        way_order = [wid for wid, _ in chain["chain"]]

    raw_len = polyline_length_latlon(coords + coords[:1])
    line = [[round(lon, 7), round(la, 7)] for la, lon in coords]
    line.append(line[0])
    props = {
        "id": tid,
        "name": t["name"],
        "osm": {
            "relation_id": t["osm"].get("relation_id"),
            "way_ids": way_order,
            "pit_lane_way_ids": pit_ids,
            "start_node_id": start_node,
            "start_method": start_method,
            "node_count": len(node_ids),
            "way_count": len(way_order),
        },
        "fetch": {
            "source": data.get("_source"),
            "fetched_at": data.get("_fetched_at"),
            "osm_base_timestamp": data.get("osm3s", {}).get("timestamp_osm_base"),
            "relation_timestamp": rel.get("timestamp") if rel else None,
        },
        "closed": closed,
        "direction": direction,
        "osm_way_order_direction": osm_direction,
        "osm_oneway_reversed": oneway_reversed,
        "direction_matches_reference": (direction == expected) if expected else None,
        "unused_alternate_way_ids": chain.get("unused_way_ids", []),
        "oneway_ways": any_oneway,
        "gaps": chain["gaps"],
        "raw_length_m": round(raw_len, 1),
        "license": "ODbL 1.0 — © OpenStreetMap contributors",
    }
    fc = {"type": "Feature", "geometry": {"type": "LineString", "coordinates": line}, "properties": props}
    (rdir / "centerline.geojson").write_text(json.dumps(fc), encoding="utf-8")
    if pit_coords:
        pf = {"type": "Feature", "geometry": {"type": "LineString", "coordinates": [[round(lo, 7), round(la, 7)] for la, lo in pit_coords]},
              "properties": {"way_ids": [wid for wid, _ in pit_chain["chain"]] if pit_chain else pit_ids, "gaps": pit_chain["gaps"] if pit_chain else []}}
        (rdir / "pitlane.geojson").write_text(json.dumps(pf), encoding="utf-8")
    # bbox reference drawing data (all raceway ways, with geometry) for verify_layout.py
    fetch_bbox_ways(bbox, rdir / "overpass_bbox.json")
    print(f"   {len(way_order)} ways, {len(node_ids)} nodes, raw length {raw_len/1000:.3f} km, {direction}, "
          f"start={start_method}, gaps={len(chain['gaps'])}, pit lane ways={len(pit_ids)}")
    if not closed:
        raise RuntimeError("loop is not closed")
    return fc


def chain_open(ways, ids, nodes, lat0, lon0):
    """Chain pit-lane ways into one open polyline (either orientation, oneway respected)."""
    order = list(ids)
    res = None
    # try starting from each way / orientation until all are chained
    for first in order:
        for rev in (False, True):
            w = ways[first]
            if rev and w["tags"].get("oneway") in ("yes", "true", "1"):
                continue
            seq = list(reversed(w["nodes"])) if rev else list(w["nodes"])
            used = {first}
            chain = [(first, rev)]
            gaps = []
            ok = True
            while len(used) < len(order):
                end = seq[-1]
                found = None
                for wid in order:
                    if wid in used:
                        continue
                    ww = ways[wid]
                    oneway = ww["tags"].get("oneway") in ("yes", "true", "1")
                    if ww["nodes"][0] == end:
                        found = (wid, False)
                        break
                    if ww["nodes"][-1] == end and not oneway:
                        found = (wid, True)
                        break
                if found is None:
                    ex, ez = _node_xy(nodes, end, lat0, lon0)
                    best = None
                    for wid in order:
                        if wid in used:
                            continue
                        ww = ways[wid]
                        oneway = ww["tags"].get("oneway") in ("yes", "true", "1")
                        for r2, nid in ((False, ww["nodes"][0]), (True, ww["nodes"][-1])):
                            if r2 and oneway:
                                continue
                            nx, nz = _node_xy(nodes, nid, lat0, lon0)
                            d = math.hypot(nx - ex, nz - ez)
                            if d <= GAP_TOL_M and (best is None or d < best[0]):
                                best = (d, wid, r2, nid)
                    if best is None:
                        ok = False
                        break
                    gaps.append({"after_node": end, "to_node": best[3], "distance_m": round(best[0], 2)})
                    found = (best[1], best[2])
                wid, r2 = found
                used.add(wid)
                chain.append((wid, r2))
                part = list(reversed(ways[wid]["nodes"])) if r2 else list(ways[wid]["nodes"])
                if part[0] == seq[-1]:
                    part = part[1:]
                seq.extend(part)
            # a pit lane that cannot be fully chained still yields its longest connected part
            if res is None or len(seq) > len(res["node_ids"]):
                res = {"chain": chain, "node_ids": seq, "gaps": gaps,
                       "unused_way_ids": [wid for wid in order if wid not in used]}
    return res


def nearest_loop_node_to_pit_entry(node_ids, nodes, pit_coords, lat0, lon0):
    """The loop node nearest the pit-lane *entry*: of the two pit-lane ends, the one from
    which the loop continues along the pit straight in the travel direction."""
    loop_pts = [project(nodes[n]["lat"], nodes[n]["lon"], lat0, lon0) for n in node_ids]
    n = len(loop_pts)

    def nearest(pt):
        best, bi = 1e9, 0
        for i, (x, z) in enumerate(loop_pts):
            d = math.hypot(x - pt[0], z - pt[1])
            if d < best:
                best, bi = d, i
        return bi, best

    a = nearest(project(*pit_coords[0], lat0, lon0))
    b = nearest(project(*pit_coords[-1], lat0, lon0))
    ia, da = a
    ib, db = b
    fwd = (ib - ia) % n            # loop steps travelled forward from A's node to B's node
    entry_idx = ia if fwd <= n // 2 else ib
    return node_ids[entry_idx], "nearest_loop_node_to_pit_entry"


if __name__ == "__main__":
    main()
