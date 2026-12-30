# Controls

## Single player (campaign, quick race, free practice)

| Action | Keyboard | Gamepad (default binding, remappable in Settings → Controls) |
|---|---|---|
| Throttle | W / ↑ | Right trigger (RT / R2 / ZR) — analog, user curve |
| Brake / reverse | S / ↓ | Left trigger (LT / L2 / ZL) — analog |
| Steer | A D / ← → | Left stick X — deadzone calibrated per device |
| Handbrake | Space | West button (X / □ / Y) |
| Change camera | C | North button (Y / △ / X) — chase far → chase near → hood → bumper → cockpit |
| Look back (hold) | B | East button (B / ○ / A) |
| Pause / restart | Esc (pause) | START / OPTIONS / + (pause), BACK / SHARE / − (restart from pause menu) |
| Menus | Arrows / Enter / Esc | D-pad or left stick, south button (A / ✕ / B) confirms, east button (B / ○ / A) goes back |

Keyboard input is accepted **only** for a single local player. In splitscreen the keyboard is never
read for any player.

## Splitscreen (2–4 players, controllers only)

1. Connect 2–4 controllers (any mix of Xbox, PlayStation, Nintendo Pro; hot-plug supported).
2. Main menu → **SPLITSCREEN**.
3. Each pad presses its **confirm** button (A / ✕ / B) to join, **left/right** to pick a car, **START** when ready.
4. Any pad changes the shared settings: left/right = track, brake trigger = number of AI cars.
5. Start the race with the on-screen button once 2+ pads have joined.

Layouts: 2 players = side by side (or stacked: Settings → Gameplay), 3 players = 1 top + 2 bottom,
4 players = 2×2. Every viewport has its own camera, HUD and post pass; the physics world is
simulated once and shared.

## Controller support

* Device family detection (Xbox / PlayStation / Nintendo / generic) from vendor + product ids and the
  device name, with the matching on-screen glyph set.
* Hot-plug: connect or disconnect at any time; menus, the controller test and the splitscreen setup
  update live.
* Rumble on impacts and off-road (Settings → Controller Test → "Rumble test").
* Deadzone per device (Settings → Controls, and the Controller Test slider), analog trigger curve.
* Remappable bindings per device family (Settings → Controls → REBIND).
* Controller Test screen: live axes (steer, throttle, brake, look), live button glyphs, deadzone
  slider, rumble test.

## Camera

Chase far, chase near, hood, bumper and cockpit views. Cockpit uses the modelled interior of the car.
Field of view widens with speed; camera shake can be disabled in Settings → Gameplay.
