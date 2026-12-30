# AI Disclosure

**All code, shaders, tooling and documentation in this repository were written by AI
(z.ai GLM, via the Z CLI agent). None of the assets were.**

Every mesh, texture, HDRI, sound effect, music track, font, UI image and track dataset
under `assets/` and `game/data/tracks/` was created by a human and is credited. The
authoritative list is `tools/assets/manifest.json`; it is rendered into `CREDITS.md`
(grouped by author, with licence and source link) and into the in-game credits screen.
Each asset carries the full licence text in `licenses/`.

Track geometry is derived from OpenStreetMap (© OpenStreetMap contributors, ODbL 1.0)
and public elevation data; the derivation code (`tools/trackgen/`) is AI-written, the
underlying geographic data is human-contributed.

The AI was used as a tool: it downloaded, hashed and validated the assets and wrote the
game around them. No asset in this repository was generated procedurally, drawn in code,
synthesised, or produced by an image, audio or 3D generative model.
