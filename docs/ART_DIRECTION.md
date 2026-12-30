# Art Direction Bible — Slipstream

This document is the single source of truth for the look of *Slipstream*. Every asset
that enters `assets/` is checked against it; anything that fails is rejected and logged
in `docs/BLOCKERS.md`. It was written **before** any asset was downloaded.

## 1. One sentence

Photorealistic club-motorsport: real circuits from OpenStreetMap, real PBR materials
under physically plausible daylight, graded toward a neutral, slightly warm
"golden-hour broadcast" look. No stylisation, no toon shading, no flat colours.

## 2. Renderer and colour pipeline

| Setting | Desktop (Forward+) | Web (Compatibility) |
|---|---|---|
| Rendering method | `forward_plus` (Vulkan) | `gl_compatibility` (WebGL 2.0) |
| Tonemapper | **AgX** | AgX (same `Environment` resource; web clamps exposure) |
| Exposure | Auto, range EV100 11–15, bias −0.3 | Auto, same range |
| White balance | 6500 K | 6500 K |
| Colour grading | Godot `adjustment_*` (saturation 1.05, contrast 1.04) and per-preset tonemap white balance; no generated LUT | Same |
| Glow / bloom | Intensity 0.35, bloom threshold 1.1, HDR blend | Reduced intensity 0.25 |
| SSAO / SSIL | SSAO radius 1.0 m, SSIL enabled | Not available in Compatibility — documented fallback in `RENDERING.md` |
| Anti-aliasing | TAA (or MSAA 4× + FXAA when TAA is off) | FXAA 2× (MSAA 4× if `msaa_3d` supported) |
| Shadow quality | Directional shadow atlas 8192, 4 cascades, 60 m blend, bias 0.03, normal bias 1.2 | Directional shadow atlas 4096, 2 cascades |

All colour textures (albedo, emissive, sky) are imported as **sRGB**; every data texture
(normal, roughness, metallic, AO, height, masks) is imported **linear**. Godot import
settings for every texture are committed under `game/assets/` (`.import` files) and
verified by `tools/assets/check_import_settings.py`.

## 3. Lighting

* **Sun**: single `DirectionalLight3D`, colour 5600 K daylight (golden hour 4000 K), energy
  1.6 at noon, 0.9 at golden hour. Shadows enabled on desktop, soft quality, PCF.
* **Sky**: `Sky` with a custom cloud shader (`game/shaders/sky_clouds.gdshader`) that
  blends a real HDRI panorama (Poly Haven, CC0) with a ray-marched cloud layer. The HDRI
  provides the physically-captured horizon and sun glow; the clouds provide motion and
  day-night response.
* **Ambient / GI**: SDFGI on desktop (`Environment.sdfgi_enabled`, 2 cascades, bounce
  feedback 0.6). Baked `LightmapGI` is used for static grandstands and garages. Web
  fallback: HDRI-based ambient sky contribution only.
* **Night**: sun energy → 0, HDRI → night variant, trackside floodlights (SpotLight3D,
  5600 K), headlight volumetric shafts.
* **Light units**: lux-based physical light units are NOT used; all lights are in the
  default Godot unitless scale so the same `Environment` works on web.

## 4. Material rules (PBR metal/roughness)

* Every opaque surface uses a `BaseMaterial3D` with **albedo + normal + roughness +
  metallic + AO**. ORM textures are packed `R=AO, G=Roughness, B=Metallic` (glTF
  convention) and bound through the ORM material property.
* No `CanvasTexture`, `GradientTexture`, `NoiseTexture`, `NoiseTexture2D`,
  `GradientTexture2D`, `PlaceholderTexture`, `PlaceholderMesh`, `QuadMesh`-as-prop,
  `CSG*`, `MeshInstance3D` with `BoxMesh`/`CylinderMesh`/`SphereMesh` visible geometry.
  Primitives are allowed **only** as invisible `CollisionShape3D` debug shapes.
* **Texel density** (desktop, 1K texture set):
  | Surface | Tile size | Texel density |
  |---|---|---|
  | Asphalt road | 6 m × 6 m | ~170 texel/m |
  | Kerbs | 1 m × 1 m | 1000 texel/m |
  | Grass / runoff | 8 m × 8 m | 128 texel/m |
  | Concrete walls | 4 m × 4 m | 256 texel/m |
  | Car body | 2K set, ~1 texture across car | ~15 texel/cm |
  | Trees / foliage | 1K atlas | 200 texel/m |
  Resolutions are halved for the web build (1K → 1K kept, 2K → 1K) via import presets.
* **Wetness**: every outdoor material exposes a `wetness` uniform (0–1) driven by the
  weather system: albedo darkens by ×(1 − 0.45·wetness), roughness lerps toward 0.08, a
  real puddle-mask texture (Poly Haven `puddle`/`wet asphalt` set) modulates the effect
  so puddles are not uniform.
* **Car paint**: metallic base colour, roughness 0.35, clearcoat 1.0, clearcoat
  roughness 0.03, edge-masked dirt via a real grunge texture. Interiors are the GLB's
  own PBR materials.

## 5. Geometry rules

* Units: metres. Up axis: +Y. Forward: −Z (glTF → Godot convention).
* Cars: 1 unit = 1 m, pivot at ground centre, forward −Z. Triangle budget 30k–150k.
* Track road mesh: width 8–14 m, 2–3 m per cross-section step, elevation from real
  DEM data; banking derived from the centerline.
* Props are GLB meshes with LOD0/LOD1; LOD1 ≤ 30 % of LOD0 triangles.
* All props use **MultiMeshInstance3D**; a prop type never appears as a plain
  `MeshInstance3D` more than once in a race.

## 6. Cohesion checklist (reject if any fails)

1. PBR metal/roughness with normal map — **mandatory** for every surface ≥ 0.25 m.
2. Photorealistic capture or scan-style look; reject low-poly flat-shaded models for
   hero objects (cars, grandstands, barriers). Low-poly CC0 models are allowed only
   where no photoreal alternative exists, and the substitution must be logged in
   `docs/BLOCKERS.md` and listed in `README.md`.
3. Neutral daylight colour temperature; no saturated "game-y" palettes.
4. Texture resolution consistent with §4; no 4K textures next to 256 px textures.
5. Consistent lighting response: all assets authored for linear PBR, no baked
   specular in albedo.

## 7. Audio direction

* Diegetic, recorded sound design. Engine loops per class (GT, open-wheel, touring,
  rally) cross-faded by RPM. Tyre squeal, kerb rumble, gravel, rain, wind, impacts.
* Music: CC0 / CC-BY instrumental electronic and orchestral tension cues for menus and
  race sessions. Loudness target −14 LUFS integrated for music, −18 LUFS for engine
  loops (measured with `ffmpeg`/`pyloudnorm` during `validate-assets`).
* All audio shipped as Ogg Vorbis 44.1 kHz; loops flagged in the import file.

## 8. UI direction

* Fonts: one display face for headings and one text face for body, both OFL/Apache
  licensed from Google Fonts.
* Controller glyphs: real icon sets per device family (Xbox, PlayStation, Nintendo).
* HUD: minimal broadcast-style overlays; no drawn-in-code shapes for anything larger
  than a 1 px separator. Speed, gear, lap, position and timing panels are textured
  panels from the UI kit.

## 9. Rejections log

Any asset rejected for cohesion is listed here with the reason so the decision is
auditable. (Populated by the asset pipeline as rejections happen.)
