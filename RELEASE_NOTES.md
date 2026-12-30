## Slipstream — arcade-sim racing on real circuits

* **Windows x64**: download `Slipstream-<tag>-windows-x64.zip`, unzip anywhere, run `Slipstream.exe`.
* **Web**: played from the GitHub Pages URL (Chromium / Firefox, WebGL 2.0).
* **Source**: this repository. All code, shaders, tooling and documentation were written by AI; every asset was created by humans and is credited in `CREDITS.md`.
* Circuit geometry is derived from OpenStreetMap data (© OpenStreetMap contributors, ODbL 1.0).

Checksums for the archives are in `SHA256SUMS.txt`.

### What is in the box

* 14 real circuits generated from OpenStreetMap geometry and public elevation data (Monza, Silverstone, Spa, Suzuka, Nürburgring GP, Interlagos, Laguna Seca, Bathurst, COTA, Road America, Brands Hatch, Zandvoort, Indianapolis road course, Imola).
* 3 championships / 24 events with star objectives, unlocks and standings; quick race; 2–4 player splitscreen (controllers).
* 12 cars, dynamic weather with a day–night cycle, Forward+ rendering on Windows (SDFGI, volumetric fog, ray-marched clouds, SSR, particles, post stack).

### Known limitations (honest list)

* Only 2 of the 12 cars are photoreal models; the other 10 are licensed low-poly models (flagged in `tools/assets/manifest.json` and `docs/BLOCKERS.md`).
* The Windows build and the web build were exported and the web page was loaded in a headless browser, but neither was played on real hardware: the build machine has no GPU and no controllers.
* Frame-rate budgets are design targets; see `docs/VERIFICATION.md`.
* PlayStation face-button glyphs are not included (no licensed source); a generic set is shown for PlayStation controllers.
