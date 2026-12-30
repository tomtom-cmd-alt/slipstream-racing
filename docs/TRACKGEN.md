# Track generation (TRACKGEN)

`tools/trackgen/` turns real circuits into game data. Every track in
`game/data/tracks/<id>/` is derived from OpenStreetMap `highway=raceway` geometry and real
DEM elevation; nothing is hand-drawn, invented or fetched from memory. This document records
how each value is produced so the result can be audited.

## 1. Circuits

| id | Circuit | OSM | Official | Width |
|---|---|---|---|---|
| monza | Autodromo Nazionale Monza | relation 284565 | 5.793 km, 11 turns | 12 m |
| silverstone | Silverstone Circuit | relation 51160 | 5.891 km, 18 turns | 13 m |
| spa | Circuit de Spa-Francorchamps | relation 284560 | 7.004 km, 19 turns | 12 m |
| suzuka | Suzuka International Racing Course | relation 284570 | 5.807 km, 18 turns | 12 m |
| nurburgring | Nürburgring Grand Prix Strecke | relation 38567 | 5.148 km, 15 turns | 12 m |
| interlagos | Autódromo José Carlos Pace | 25 raceway ways (longest cycle in bbox) | 4.309 km, 15 turns | 12 m |
| laguna_seca | WeatherTech Raceway Laguna Seca | 8 raceway ways (longest cycle in bbox) | 3.602 km, 11 turns | 11 m |
| bathurst | Mount Panorama Circuit | relation 6942508 | 6.213 km, 23 turns | 9 m |
| cota | Circuit of the Americas | relation 6537729 | 5.513 km, 20 turns | 13 m |
| road_america | Road America | relation 6432758 | 6.515 km, 14 turns | 12 m |
| brands_hatch | Brands Hatch Grand Prix Circuit | relation 7218462 | 3.916 km, 9 turns | 10 m |
| zandvoort | Circuit Zandvoort | relation 13545573 | 4.259 km, 14 turns | 12 m |
| indianapolis | Indianapolis Motor Speedway Road Course | relation 20573734 | 3.925 km, 14 turns | 12 m |
| imola | Autodromo Enzo e Dino Ferrari | relation 9291096 | 4.909 km, 19 turns | 12 m |

Official lengths and turn counts are quoted from the Wikipedia page recorded per track in
`tools/trackgen/tracks.json` (`official_source.url` / `.quote`).

## 2. Pipeline

1. **`fetch_osm.py`** – Overpass (mirror `maps.mail.ru`, main instance is unreachable from the
   build sandbox; OSM API `/relation/<id>/full` is the coded fallback) returns the relation,
   its member ways and nodes. The response is cached as `data/tracks/raw/<id>/overpass.json`.
   Ways with a `pit_lane` role (or a name containing "pit") are set aside; the remaining ways
   are chained into **one closed loop** by a depth-first search that follows shared end
   nodes (jumps ≤ 5 m are tolerated and recorded as `gaps`; none occurred), never reverses
   `oneway=yes` ways, and reports unused alternate ways (Imola's relation lists three
   variants of the Variante Bassa; two are unused). De-duplicated relation members
   (Silverstone lists every way twice) are handled. The result is
   `data/tracks/raw/<id>/centerline.geojson`: the ordered `[lon, lat]` loop plus the ordered
   way ids, the start node and the fetch timestamp. Circuits without a relation are the
   **longest closed cycle** of `highway=raceway` ways in the bbox (karting tracks and
   pit-lane-named ways excluded).
2. **Start/finish** – the relation member with role `start`/`finish` if it lies on the loop;
   else the loop node nearest the pit-lane *entry* (the pit-lane end from which the loop
   continues along the pit straight in the travel direction); else a node in the middle of
   the longest straight. The method is recorded in `track.json → osm.start_method`.
3. **Travel direction** – taken from the OSM `oneway` ordering. Where OSM draws a circuit
   against the real racing direction (Laguna Seca, Indianapolis road course; verified against
   the Andretti Hairpin's handedness and the Indy oval's direction) or has no `oneway` tags
   (Bathurst's public roads), the loop is oriented to the documented direction
   (`tracks.json → expected_direction`). Geometry is unchanged; the flag
   `osm.osm_oneway_reversed` records it.
4. **`build_track.py`** – projects to the local plane, removes nodes closer than 1 m, and
   runs a **centripetal Catmull-Rom** spline resampled at exactly 2 m (`ds = L / round(L/2)`,
   so the realised spacing is 2 m ± 1 %); the first and last spline rows are identical.
5. **Elevation** – Mapzen Terrarium z14 tiles (cached in `raw/<id>/terrarium/`), sampled
   bilinearly at the spline points, then a circular 40 m moving average. The same OSM nodes
   are also fetched from Open-Meteo (Copernicus DEM) and the differences are recorded in
   `track.json → elevation_check` (see §5).
6. **Derived geometry** (all functions of the spline; see `build_track.py`):
   * curvature from central differences, smoothed over 20 m for features, 30 m for banking;
   * **kerbs** (1.0 m, raised 15–45 mm, red/white `COLOR_0` stripes every 1 m) where the
     radius is < 250 m, extended 15 m before and 30 m after the corner;
   * **gravel/sand trap** (`Sand` mesh) on the outside of corners with radius < 200 m, grass
     (`Grass`) elsewhere; the runoff strip is 8 m wide beyond the road/kerb edge;
   * **walls** (`Walls`, 1.1 m high, 0.3 m thick) on the outside of corners with radius
     < 350 m at 8 m from the edge, and where another part of the track is within
     `width + 2·6 + 2` m the two inner walls split the space between the sections (≥ 1.5 m
     from either edge); the grandstand straight gets a wall on the grandstand side; no walls
     within 16 m of a crossover (Suzuka's figure-eight);
   * **banking** – see §4;
   * **road width** – catalogue width, widened to 13 m on the main straight (50 m ramps);
   * **pit lane** (`PitLane`, 10 m ribbon) only where OSM has pit-lane ways;
   * **terrain** (`Terrain`) – the same DEM as a skirt around the spline (+200 m, cells
     10–40 m), lowered 0.4 m under the road corridor so it never pokes through the track.
7. **Props** – `random.Random(sha256(track id))`, so placement is reproducible. Trees
   (Poisson-like spacing ≥ 12 m, 15–60 m from the spline, ≤ 400), grass (≤ 300, 12–25 m),
   boulders (≤ 40, 20–50 m), concrete barriers every 4 m along every wall (0.2 m in front,
   facing the track), grandstands (3 blocks × 3 rows × 24 seats behind the main-straight
   wall, on the side opposite the pit lane) with chain-link fences, start gantry signs on
   both sides of the S/F line, flood lights every 250 m and utility poles every 120 m along
   the main straight, marshal posts every 350 m alternating sides, tyre stacks (3–5) at the
   outside of corner exits, cones at apexes and the pit-lane ends. Prop heights come from
   the same ground function as the `Terrain` mesh. Nothing is inside the 10 m corridor
   except the barriers/fences that stand at the wall line.
8. **`validate_track.py`** checks every contract rule (closed 7-number spline rows, ≥ 400
   rows, 2 m spacing, unit normals, 20 grid slots, prop format/corridor, GLB header/chunks/
   accessors/mesh names/relative texture URIs) and, with `--blender`, imports each GLB in
   Blender 4.5 (all 14 import with the expected meshes).
9. **`verify_layout.py`** renders `docs/verification/tracks/<id>_reference.png` (raw OSM
   raceway ways with the chosen loop, the generated spline at the same scale, an OSM tile
   mosaic with the spline) and writes `summary.json`.

## 3. Coordinates and conventions

Local equirectangular plane with origin `center_lat/center_lon` (metres):
`x = (lon − lon0)·111320·cos(lat0)` (east), `z = −(lat − lat0)·111320` (south; −z is north),
`y` up (elevation). Headings (`grid[i][3]`, `start_heading_deg`) are bearings
`atan2(dx, −dz)`: 0 = north (−Z), +90° = east (+X); Godot `rotation.y = −heading`.
Spline rows are `[x, y, z, nx, ny, nz, banking_deg]` with `(nx, 0, nz)` the unit lateral
normal pointing **left** of travel and `banking_deg > 0` meaning the **right** side is raised.

## 4. Banking (derived from geometry, not measured)

The specified formula `atan(v²/(g·r))` with `v = sqrt(0.9·g·r)` evaluates to `atan(0.9) ≈ 42°`
at every radius, which is unusable. The implemented model keeps its ingredients
(friction limit μ = 0.9, local radius, ideal-bank form) and adds a top-speed cap so the
result depends on the corner and vanishes on straights:

```
r    = 1 / |curvature|              (30 m smoothed)
v    = min(V_MAX, sqrt(μ g r))      V_MAX = 85 m/s
a    = v² / r
θ    = ± 10° · min(1, a/(μ g)) · (v/V_MAX)² · clamp((6000 − r)/3000, 0, 1)
```

sign = turn direction (right side raised on left-handers). The result is 0° on straights,
≈ 0.5° in a 50 m hairpin, ≈ 5° at 400 m and peaks at 10° for r ≈ 818 m; it is smoothed over
40 m and clamped to ±12°. It is a plausible-looking heuristic, **not** a measurement of the
real circuits.

## 5. Results

| id | Length (m) | vs official | Turns detected / official | Elevation (m) | max |Δ| vs Open-Meteo | Props |
|---|---|---|---|---|---|---|
| monza | 5801 | +0.14 % | 11 / 11 | 179–197 | 9.8 m | 1205 |
| silverstone | 5888 | −0.05 % | 17 / 18 | 145–158 | 4.1 m | 1706 |
| spa | 7004 | −0.00 % | 17 / 19 | 364–471 | 27.4 m | 1642 |
| suzuka | 5815 | +0.14 % | 17 / 18 | 16–61 | 15.9 m | 1753 |
| nurburgring | 5122 | −0.50 % | 15 / 15 | 566–622 | 18.6 m | 1337 |
| interlagos | 4314 | +0.12 % | 14 / 15 | 744–789 | 14.3 m | 1623 |
| laguna_seca | 3606 | +0.11 % | 13 / 11 | 229–284 | 20.0 m | 1373 |
| bathurst | 6204 | −0.14 % | 22 / 23 | 697–875 | 22.7 m | 1575 |
| cota | 5509 | −0.07 % | 18 / 20 | 146–183 | 12.3 m | 1429 |
| road_america | 6446 | −1.05 % | 12 / 14 | 269–325 | 15.7 m | 1712 |
| brands_hatch | 3901 | −0.38 % | 12 / 9 | 114–149 | 22.0 m | 1553 |
| zandvoort | 4259 | +0.01 % | 13 / 14 | 3–9 | 3.2 m | 1597 |
| indianapolis | 3917 | −0.21 % | 15 / 14 | 221–224 | 5.0 m | 1255 |
| imola | 4911 | +0.03 % | 18 / 19 | 38–72 | 19.0 m | 1528 |

* Lengths: all within 1.05 % of the official figures (official lengths are measured on the
  racing line, which is slightly longer than the centerline).
* Turns: 13 of 14 within ±30 % of the official count; Brands Hatch is +33 % (the official
  9-turn count merges several geometric bends).
* Elevation cross-check: mean |terrarium − Copernicus| is 1.2–6.6 m per track, single points
  differ by up to 27 m (forest/steep terrain, two different DEM sources). Terrarium is kept
  as the primary source.

## 6. Known limitations

* **Suzuka's figure-eight crossover**: OSM is 2-D and the DEM is ground level, so the bridge
  is not modelled and both road sections intersect at the crossover. Walls and barriers are
  suppressed there. No height was invented.
* Banking, kerbs, traps, walls and props are plausible geometry derived from the centerline,
  not surveys of the real circuits.
* The `Terrain` skirt is coarse (10–40 m cells) and only covers the spline extent + 200 m;
  the game may replace it with its own terrain.
* GLB textures are relative URIs into `game/assets/textures/<set>/`, which the asset pipeline
  stages; until then the URIs are unresolved (geometry validation is unaffected).
* Gravel traps use the `Sand` mesh/texture set (`gravelly_sand`); retarget `materials.Sand`
  in `tracks.json` to `gravel_ground_01` if gravel is preferred.
