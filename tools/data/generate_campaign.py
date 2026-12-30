#!/usr/bin/env python3
"""Generate game/data/campaign.json from the available cars and tracks.

3 championships × 8 events = 24 events, covering every race format (circuit, sprint,
time trial, elimination, endurance, reverse grid) and every weather preset. Cars are
assigned per championship class; rivals are a fixed roster per championship with skill
bands so progression gets harder. Deterministic: no randomness.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "game" / "data"

RIVAL_NAMES = [
    ["Lena Voss", "Marco Reinholt", "Aiko Tanabe", "Diego Salas", "Priya Nair", "Tomas Lindqvist", "Hugo Marchetti"],
    ["Sofia Brandt", "Elias Okafor", "Ren Nakamura", "Camille Roux", "Ivan Petrov", "Nadia Haddad", "Felix Bauer"],
    ["Mira Sørensen", "Jonas Weber", "Yuki Hamada", "Lucia Moreno", "Omar Haddad", "Anya Kowalski", "Rafael Duarte"],
]
FORMAT_CYCLE = [
    ("circuit", "clear"), ("sprint", "overcast"), ("circuit", "rain"), ("time_trial", "clear"),
    ("elimination", "goldenhour"), ("circuit", "reverse_grid"), ("endurance", "storm"), ("circuit", "night"),
]
WEATHER_BY_FORMAT = {"time_trial": ["clear", "overcast", "goldenhour"]}
SPECIAL_LAPS = {"sprint": 0.45, "time_trial": 0, "endurance": 0}


def build_events(ch_id: str, ch_index: int, car: dict, tracks: list[dict], grid_size: int) -> list[dict]:
    events = []
    n = len(tracks)
    for i, (fmt, weather) in enumerate(FORMAT_CYCLE):
        track = tracks[(i + ch_index * 3) % n]
        length_km = track.get("length_m", 5000.0) / 1000.0
        base_laps = max(2, round(28.0 / max(length_km, 1.0)))
        ev = {
            "id": f"{ch_id}_{i + 1:02d}",
            "round": i + 1,
            "name": f"Round {i + 1} — {track.get('name', track.get('id'))}",
            "track": track["id"],
            "format": "circuit" if fmt == "reverse_grid" else fmt,
            "reverse_grid": fmt == "reverse_grid",
            "laps": base_laps,
            "grid_size": grid_size,
            "weather": weather,
            "time_of_day": {"clear": 14.0, "overcast": 12.0, "rain": 13.0, "storm": 15.0, "fog": 8.0,
                            "goldenhour": 18.6, "night": 22.0}.get(weather, 14.0),
            "weather_schedule": [],
            "car_class": car["class"],
            "reward_credits": 1500 + i * 250 + ch_index * 1500,
            "objectives": [],
        }
        if fmt == "sprint":
            ev["laps"] = max(2, round(base_laps * SPECIAL_LAPS["sprint"]))
        if fmt == "time_trial":
            ev["laps"] = 0
            ev["time_limit_s"] = 240
            ev["grid_size"] = 1
        if fmt == "endurance":
            ev["laps"] = 0
            ev["time_limit_s"] = 600
            ev["weather_schedule"] = [{"at_s": 300.0, "preset": "rain", "transition_s": 60.0}]
        if fmt == "elimination":
            ev["elimination_interval_s"] = 40
        if weather == "rain" and fmt == "circuit" and i == 2:
            ev["weather_schedule"] = [{"at_s": 0.0, "preset": "clear"}, {"at_s": 90.0, "preset": "rain", "transition_s": 45.0}]
        # objectives (stars): finish, a performance target, and a clean/driving challenge
        perf = ["podium", "win", "top"][(i + ch_index) % 3]
        ev["objectives"] = [
            {"type": "finish", "text": "Finish the race"},
            {"type": perf, "value": 3 if perf == "podium" else (1 if perf == "win" else 5), "text": {
                "podium": "Finish on the podium", "win": "Win the race", "top": "Finish in the top 5"}[perf]},
        ]
        if fmt == "time_trial":
            ev["objectives"].append({"type": "beat_time", "value": round(95.0 + length_km * 12.0, 1),
                                     "text": "Set a lap under the target time"})
        elif fmt == "endurance":
            ev["objectives"].append({"type": "lead_laps", "value": 3, "text": "Lead 3 laps"})
        elif fmt == "elimination":
            ev["objectives"].append({"type": "stars", "value": 0, "text": ""})  # replaced below
            ev["objectives"].pop()
            ev["objectives"].append({"type": "top", "value": 2, "text": "Survive to the final two"})
        else:
            ev["objectives"].append({"type": "clean", "value": 4 + ch_index, "text": "Fewer than %d collisions" % (5 + ch_index)})
        events.append(ev)
    return events


def main() -> int:
    cars = json.loads((DATA / "cars.json").read_text())
    tracks = [json.loads((DATA / "tracks" / d.name / "track.json").read_text())
              for d in sorted((DATA / "tracks").iterdir()) if (d / "track.json").exists()]
    if not cars:
        print("error: no cars", file=sys.stderr)
        return 1
    if len(tracks) < 8:
        print(f"error: only {len(tracks)} tracks, need 8", file=sys.stderr)
        return 1
    classes = {}
    for c in cars:
        classes.setdefault(c["class"], []).append(c)
    order = [c for c in ["gt", "touring", "open_wheel", "rally"] if c in classes]
    while len(order) < 3:
        order.append(order[len(order) % len(order)])
    names = ["GT Sprint Cup", "Touring Car Masters", "Prototype Endurance Challenge"]
    ch_defs = []
    for i in range(3):
        cls = order[i % len(order)]
        pool = classes[cls]
        ch_defs.append({"id": ["gt_sprint_cup", "touring_masters", "endurance_challenge"][i],
                        "name": names[i], "car_class": cls, "pool": pool, "index": i})
    championships = []
    for ch in ch_defs:
        pool = ch["pool"]
        # player car options: every car in the class (unlocks by stars/credits)
        player_cars = [c["car_id"] for c in pool]
        rivals = []
        skill_base = 0.62 + ch["index"] * 0.1
        for r in range(7):
            car = pool[r % len(pool)]
            rivals.append({"name": RIVAL_NAMES[ch["index"]][r], "car_id": car["car_id"],
                           "skill": round(min(0.97, skill_base + r * 0.045), 2)})
        grid = 8
        events = build_events(ch["id"], ch["index"], pool[0], tracks, grid)
        for e in events:
            e["car_options"] = player_cars
        championships.append({
            "id": ch["id"], "name": ch["name"], "car_class": ch["car_class"], "index": ch["index"],
            "unlock_next_stars": 10 if ch["index"] == 0 else 12,
            "description": {
                "gt_sprint_cup": "Sprint-format grand touring racing on the classic European circuits.",
                "touring_masters": "Bumper-to-bumper touring cars, mixed weather and reverse grids.",
                "endurance_challenge": "Long races with changing weather — consistency beats outright pace.",
            }[ch["id"]],
            "rivals": rivals, "events": events,
        })
    out = {"version": 1, "championships": championships}
    (DATA / "campaign.json").write_text(json.dumps(out, indent=1) + "\n")
    total = sum(len(c["events"]) for c in championships)
    print(f"campaign.json: {len(championships)} championships, {total} events")
    return 0 if total >= 24 else 1


if __name__ == "__main__":
    raise SystemExit(main())
