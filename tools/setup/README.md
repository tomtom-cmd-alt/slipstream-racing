# Toolchain

| Tool | Version used | Install |
|---|---|---|
| Godot | 4.7.2-stable (official builds) | `tools/setup/setup_godot.sh` (downloads the Linux editor and the export templates into `~/.local/share/godot/export_templates/4.7.2-stable`), or from https://godotengine.org/download — install the matching export templates from the editor's Project → Export menu |
| Blender | 4.5 LTS | https://www.blender.org/download/ (only needed for `fetch_assets.py --rebuild` of converted models and `blender_validate.py`) |
| ffmpeg | 7.x | system package (audio conversion for `fetch_assets.py --rebuild`) |
| Python | 3.12 | `pip install requests pillow numpy` (+ `gdtoolkit==4.*` for lint/format) |
| gh CLI | any recent | https://cli.github.com/ (releases/pages automation) |

The CI workflows install Godot with `Chickensoft-Games/setup-godot@v2`.

Rendering verification screenshots are captured with the Forward+ renderer on a software Vulkan driver
(Mesa lavapipe) because the build machine has no GPU; see `docs/VERIFICATION.md` for what that means for the
frame-time numbers.
