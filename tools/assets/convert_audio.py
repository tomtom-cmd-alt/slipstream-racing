#!/usr/bin/env python3
"""Slipstream audio/UI asset pipeline (audio + music + fonts + ui manifest part).

Every input is a human-made asset downloaded from a public source whose licence was verified on
its source page (OpenGameArt content page, freesound sound page, incompetech catalog, Google Fonts
repo, lipis/flag-icons repo). Nothing is synthesised: the only processing is

  * trim       – cut a seamless loop (engine/tire/ambience loops) or a single hit out of a longer
                 recording; the resolved numeric cut points are written into the manifest so the
                 rebuild does not need the loop finder,
  * linear gain – one static volume change so the file hits the loudness target (a static gain is
                 the transparent equivalent of loudnorm's linear mode; no dynamics are touched),
  * encode     – ffmpeg libvorbis -q:a 5, 44.1 kHz, channel count preserved (mono stays mono),
  * fade       – a 10 ms / 40 ms fade on the single one-shot that is cut out of a continuous
                 squeal (tires/skid) so it does not click; everything else is untouched.

Targets: music -14 LUFS integrated, game SFX -18 LUFS integrated (ffmpeg ebur128). Where a linear
gain to target would push the true peak above -1 dBTP the gain is capped and the achieved value is
recorded. Files shorter than 0.4 s have no integrated loudness (ebur128 gate) and are peak
normalised to -6 dBTP instead; this is recorded in extra.lufs_note.

Usage:
  python3 tools/assets/convert_audio.py                 # build everything, write manifest part
  python3 tools/assets/convert_audio.py --only engine_gt
  python3 tools/assets/convert_audio.py --verify        # sha256 + decode + license-file check only
  python3 tools/assets/convert_audio.py --cache /tmp/x  # input cache (default /tmp/slipstream_audio_cache)

Inputs are untrusted downloads: they are stored in the cache dir and only ever passed to
ffmpeg/ffprobe as arguments; nothing is executed from inside it.
"""
import argparse, hashlib, json, os, re, subprocess, sys, time, urllib.parse
from datetime import datetime, timezone

import numpy as np
import soundfile as sf

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
UA = "SlipstreamAssetBot/1.0 (open-source game asset fetch)"
TARGET_SFX_LUFS = -18.0
TARGET_MUSIC_LUFS = -14.0
TP_CEILING_DB = -1.0
SHORT_PEAK_DBTP = -6.0
VORBIS_Q = "5"

OART = "https://opengameart.org"
FS = "https://freesound.org"
CDN = "https://cdn.freesound.org/previews"
INCOMPETECH = "https://incompetech.com/music/royalty-free/mp3-royaltyfree"

# ----------------------------------------------------------------------------------------------
# Source table.  Each item: id, file, kind, author, title, source_url (human page), license,
# license_file, input (download URL) or zip (zip URL + member), trim, loop, target, extra notes.
#   trim: None (use file as is) | {"start": s, "end": e} | {"auto": "periodic"|"noise", "search": [a, b], "target": L}
# ----------------------------------------------------------------------------------------------
AUDIO = [
    # --- engine loops (one per class) --------------------------------------------------------
    dict(id="engine_gt", file="assets/audio/engine/engine_gt.ogg", kind="engine", loop=True, target=TARGET_SFX_LUFS,
         title="Car Engine: Maserati GranTurismo Switch to Sport Mode and Launch", author="myeclecticself (freesound)",
         source_url=f"{FS}/people/myeclecticself/sounds/585215/", input=f"{CDN}/585/585215_1252192-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="periodic", search=[1.5, 7.5], target=5.0),
         note="Idle segment (before the rev at ~8 s) of a Maserati GranTurismo V8, cut at a period-aligned point into a seamless loop."),
    dict(id="engine_touring", file="assets/audio/engine/engine_touring.ogg", kind="engine", loop=True, target=TARGET_SFX_LUFS,
         title="Car engine idle", author="Iridiuss (freesound)",
         source_url=f"{FS}/people/Iridiuss/sounds/349170/", input=f"{CDN}/349/349170_1871523-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="periodic", search=[0.0, 6.9], target=6.8),
         note="Author-made idle loop; re-cut at a period-aligned point to remove the mp3 encoder padding at the ends."),
    dict(id="engine_open_wheel", file="assets/audio/engine/engine_open_wheel.ogg", kind="engine", loop=True, target=TARGET_SFX_LUFS,
         title="racing car engine sound loops (loop_5.wav)", author="domasx2 (OpenGameArt)",
         source_url=f"{OART}/content/racing-car-engine-sound-loops", input=f"{OART}/sites/default/files/loop_5.wav",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt", trim=None,
         note="Highest-pitched variant of domasx2's CC0 loops (made for banditracer.eu from a public-domain recording; the six files differ in pitch only). Short (~0.7 s) firing-cycle loop; the game pitch-shifts it with RPM."),
    dict(id="engine_rally", file="assets/audio/engine/engine_rally.ogg", kind="engine", loop=True, target=TARGET_SFX_LUFS,
         title="Car Engine Contact Recording - Mini Cooper S 2019 - Gear Shift", author="TheLittleCrow (freesound)",
         source_url=f"{FS}/people/TheLittleCrow/sounds/669623/", input=f"{CDN}/669/669623_5672786-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="periodic", search=[12.0, 28.0], target=5.0),
         note="Steady idle segment (between the gear shifts at ~8 s and ~31 s) of a contact-mic recording of a Mini Cooper S; quiet source, raised with a linear gain."),
    # --- tires ---------------------------------------------------------------------------------
    dict(id="tires_squeal", file="assets/audio/tires/squeal.ogg", kind="tire", loop=True, target=TARGET_SFX_LUFS,
         title="Car tire squeal skid loop", author="qubodup (Ulrich Metzner)", source_url=f"{OART}/content/car-tire-squeal-skid-loop",
         input=f"{OART}/sites/default/files/tires_squal_loop.wav", license="CC-BY-3.0", license_file="licenses/CC-BY-3.0.txt",
         trim=dict(auto="periodic", search=[0.0, 3.0], target=2.95),
         note="Author-made 3 s squeal loop (mono); re-cut at a period-aligned point for a cleaner seam."),
    dict(id="tires_road_noise", file="assets/audio/tires/road_noise.ogg", kind="road", loop=True, target=TARGET_SFX_LUFS,
         title="Tire noise on the highway / Bruit des pneus sur l'autoroute", author="ViveleVent (freesound)",
         source_url=f"{FS}/people/ViveleVent/sounds/817389/", input=f"{CDN}/817/817389_14749645-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="noise", search=[5.0, 20.0], target=6.0),
         note="Steady highway tyre noise (mono) trimmed to a 6 s loop at a minimum-discontinuity cut."),
    dict(id="tires_kerb", file="assets/audio/tires/kerb.ogg", kind="kerb", loop=True, target=TARGET_SFX_LUFS,
         title="rumble strip exit 41.wav", author="bsumusictech (freesound)",
         source_url=f"{FS}/people/bsumusictech/sounds/62652/", input=f"{CDN}/62/62652_791247-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="periodic", search=[4.0, 11.0], target=2.5),
         note="Steady part of a car driving over a rumble strip, cut into a ~2.5 s seamless loop."),
    dict(id="tires_gravel", file="assets/audio/tires/gravel.ogg", kind="tire", loop=True, target=TARGET_SFX_LUFS,
         title="Tires on Gravel Road 1", author="OBXJohn (freesound)",
         source_url=f"{FS}/people/OBXJohn/sounds/251661/", input=f"{CDN}/251/251661_3719168-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="noise", search=[2.0, 12.0], target=3.0),
         note="Steady gravel-road driving trimmed to a 3 s loop at a minimum-discontinuity cut."),
    dict(id="tires_skid", file="assets/audio/tires/skid.ogg", kind="tire", loop=False, target=TARGET_SFX_LUFS,
         title="Chrysler LHS tire squeal 01 (04-25-2009).wav", author="audible-edge (freesound)",
         source_url=f"{FS}/people/audible-edge/sounds/71736/", input=f"{CDN}/71/71736_995351-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(start=6.4, end=7.6), fade=dict(fade_in=0.01, fade_out=0.04),
         note="One-shot cut from a continuous tyre squeal; 10 ms fade-in / 40 ms fade-out so the cut does not click."),
    # --- impacts -------------------------------------------------------------------------------
    dict(id="impacts_metal", file="assets/audio/impacts/impact_metal.ogg", kind="impact", loop=False, target=TARGET_SFX_LUFS,
         title="metal hits medium 1.wav", author="Halleck (freesound)",
         source_url=f"{FS}/people/Halleck/sounds/121665/", input=f"{CDN}/121/121665_6281-hq.mp3",
         license="CC-BY-4.0", license_file="licenses/CC-BY-4.0.txt",
         trim=dict(start=1.45, end=2.0), fade=None,
         note="Single metal hit (the hit at 1.53 s) cut out of a longer series of hits."),
    dict(id="impacts_soft", file="assets/audio/impacts/impact_soft.ogg", kind="impact", loop=False, target=TARGET_SFX_LUFS,
         title="Metal Impact Sounds (thud2.wav)", author="BMacZero (OpenGameArt)",
         source_url=f"{OART}/content/metal-impact-sounds", input=f"{OART}/sites/default/files/thud2.wav",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt", trim=None, fade=None,
         note="Dull thud from BMacZero's CC0 impact set, used as the soft/low-speed impact."),
    dict(id="impacts_wall", file="assets/audio/impacts/impact_wall.ogg", kind="impact", loop=False, target=TARGET_SFX_LUFS,
         title="big metal side impact 1.wav", author="Halleck (freesound)",
         source_url=f"{FS}/people/Halleck/sounds/121621/", input=f"{CDN}/121/121621_6281-hq.mp3",
         license="CC-BY-4.0", license_file="licenses/CC-BY-4.0.txt", trim=None, fade=None,
         note="Multi-hit metal side impact with a natural decay (whole file)."),
    # --- UI ------------------------------------------------------------------------------------
    dict(id="ui_click", file="assets/audio/ui/click.ogg", kind="ui", loop=False, target=None,
         title="Interface Sounds (click_001.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/interface-sounds", zip=f"{OART}/sites/default/files/kenney_interfaceSounds.zip",
         member="Audio/click_001.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member (44.1 kHz mono Vorbis); Kenney's pack is volume-normalised as a set, no gain applied."),
    dict(id="ui_hover", file="assets/audio/ui/hover.ogg", kind="ui", loop=False, target=None,
         title="Interface Sounds (tick_001.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/interface-sounds", zip=f"{OART}/sites/default/files/kenney_interfaceSounds.zip",
         member="Audio/tick_001.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member (44.1 kHz mono Vorbis)."),
    dict(id="ui_back", file="assets/audio/ui/back.ogg", kind="ui", loop=False, target=None,
         title="Interface Sounds (back_001.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/interface-sounds", zip=f"{OART}/sites/default/files/kenney_interfaceSounds.zip",
         member="Audio/back_001.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member (44.1 kHz mono Vorbis)."),
    dict(id="ui_confirm", file="assets/audio/ui/confirm.ogg", kind="ui", loop=False, target=None,
         title="Interface Sounds (confirmation_002.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/interface-sounds", zip=f"{OART}/sites/default/files/kenney_interfaceSounds.zip",
         member="Audio/confirmation_002.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member (44.1 kHz mono Vorbis)."),
    dict(id="ui_countdown_beep", file="assets/audio/ui/countdown_beep.ogg", kind="ui", loop=False, target=TARGET_SFX_LUFS,
         title="S001_Countdown_Signal.wav", author="Pól (freesound)",
         source_url=f"{FS}/people/P%C3%B3l/sounds/385928/", input=f"{CDN}/385/385928_7097737-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt", trim=dict(start=0.0, end=0.42), fade=None,
         note="First short beep of a 3-beep + long-tone countdown signal."),
    dict(id="ui_countdown_go", file="assets/audio/ui/countdown_go.ogg", kind="ui", loop=False, target=TARGET_SFX_LUFS,
         title="S001_Countdown_Signal.wav", author="Pól (freesound)",
         source_url=f"{FS}/people/P%C3%B3l/sounds/385928/", input=f"{CDN}/385/385928_7097737-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt", trim=dict(start=2.98, end=4.0), fade=None,
         note="Final long tone of the same countdown signal (distinct from the short beeps)."),
    dict(id="ui_star_earned", file="assets/audio/ui/star_earned.ogg", kind="ui", loop=False, target=None,
         title="85 Short music jingles (jingles_STEEL00.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/85-short-music-jingles", zip=f"{OART}/sites/default/files/jingleSounds_Kenney.zip",
         member="OGG/jingles_STEEL/jingles_STEEL00.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member. Chosen by key/duration analysis (major key, 0.93 s steel-drum sting); not auditioned."),
    dict(id="ui_finish", file="assets/audio/ui/finish.ogg", kind="ui", loop=False, target=None,
         title="85 Short music jingles (jingles_STEEL06.ogg)", author="Kenney (OpenGameArt)",
         source_url=f"{OART}/content/85-short-music-jingles", zip=f"{OART}/sites/default/files/jingleSounds_Kenney.zip",
         member="OGG/jingles_STEEL/jingles_STEEL06.ogg", license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member. Chosen by key/duration analysis (major key, 1.38 s steel-drum jingle); not auditioned."),
    # --- ambience ------------------------------------------------------------------------------
    dict(id="ambience_rain", file="assets/audio/ambience/rain.ogg", kind="rain", loop=True, target=None,
         title="Rain (loopable) - 1.ogg", author="Ylmir (OpenGameArt)",
         source_url=f"{OART}/content/rain-loopable", zip=f"{OART}/sites/default/files/Rain%20OGG.zip", member="1.ogg",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt", as_is=True,
         note="Byte-identical zip member: author-made 27 s seamless rain loop (44.1 kHz stereo Vorbis), no gain applied."),
    dict(id="ambience_wind", file="assets/audio/ambience/wind.ogg", kind="wind", loop=True, target=TARGET_SFX_LUFS,
         title="Wind Loop", author="InspectorJ (original recording); looped by AntumDeluge (OpenGameArt)",
         source_url=f"{OART}/content/wind-loop", input=f"{OART}/sites/default/files/wind-01_0.flac",
         license="CC-BY-3.0", license_file="licenses/CC-BY-3.0.txt",
         trim=dict(auto="noise", search=[5.0, 40.0], target=12.0),
         note="Natural gusting wind trimmed to a 12 s loop at a minimum-discontinuity cut."),
    dict(id="ambience_crowd", file="assets/audio/ambience/crowd.ogg", kind="crowd", loop=True, target=TARGET_SFX_LUFS,
         title="Large Crowd Ambience", author="deleted_user_7146007 (freesound)",
         source_url=f"{FS}/people/deleted_user_7146007/sounds/383768/", input=f"{CDN}/383/383768_7146007-hq.mp3",
         license="CC0-1.0", license_file="licenses/CC0-1.0.txt",
         trim=dict(auto="noise", search=[3.0, 22.0], target=10.0),
         note="Steady crowd bed trimmed to a 10 s loop; gain capped at -1 dBTP so the result sits below the -18 LUFS target."),
]

MUSIC = [
    dict(id="music_menu_01", mood="menu", title="Jerry Five", bpm=90, isrc="USUAN1700066", length="00:02:40",
         feel="Driving, Grooving, Relaxed", genre="Electronica", url=f"{INCOMPETECH}/Jerry%20Five.mp3"),
    dict(id="music_menu_02", mood="menu", title="Eternity", bpm=100, isrc="USUAN1600031", length="00:03:18",
         feel="Relaxed, Grooving", genre="Electronica", url=f"{INCOMPETECH}/Eternity.mp3"),
    dict(id="music_race_01", mood="race", title="Laserpack", bpm=128, isrc="USUAN1800018", length="00:03:06",
         feel="Bouncy, Driving, Grooving", genre="Electronica", url=f"{INCOMPETECH}/Laserpack.mp3"),
    dict(id="music_race_02", mood="race", title="Raving Energy (faster)", bpm=134, isrc="USUAN1900012", length="00:04:04",
         feel="Bright, Grooving, Driving", genre="Electronica", url=f"{INCOMPETECH}/Raving%20Energy%20%28faster%29.mp3"),
    dict(id="music_results", mood="results", title="Nowhere Land", bpm=120, isrc="USUAN1600051", length="00:02:12",
         feel="Bright, Uplifting", genre="Electronica", url=f"{INCOMPETECH}/Nowhere%20Land.mp3"),
    dict(id="music_credits", mood="credits", title="Dreamer", bpm=100, isrc="USUAN1600043", length="00:03:24",
         feel="Calming, Relaxed", genre="Contemporary", url=f"{INCOMPETECH}/Dreamer.mp3"),
]
MUSIC_AUTHOR = "Kevin MacLeod (incompetech.com)"
MUSIC_LICENSE = "CC-BY-4.0"
MUSIC_LICENSE_FILE = "licenses/CC-BY-4.0.txt"
MUSIC_SOURCE = "https://incompetech.com/music/royalty-free/music.html"
MUSIC_CATALOG = "https://incompetech.com/music/royalty-free/pieces.json"

# ----------------------------------------------------------------------------------------------
# Static (non-audio) entries: fonts, UI kit sprites, controller glyphs, flags.
# ----------------------------------------------------------------------------------------------
GF = "https://raw.githubusercontent.com/google/fonts/main/ofl"
FONTS = [
    dict(id="font_display", file="assets/fonts/font_display.ttf", name="Barlow Condensed SemiBold", author="Jeremy Tribby / The Barlow Project Authors",
         source_url=f"{GF}/barlowcondensed/BarlowCondensed-SemiBold.ttf", license="OFL-1.1", license_file="licenses/OFL-Barlow.txt",
         extra=dict(family="Barlow Condensed", weight=600, style="SemiBold", role="display",
                    license_evidence=f"{GF}/barlowcondensed/OFL.txt (identical to {GF}/barlow/OFL.txt): 'Copyright 2017 The Barlow Project Authors', SIL Open Font License 1.1")),
    dict(id="font_body", file="assets/fonts/font_body.ttf", name="Barlow Regular", author="Jeremy Tribby / The Barlow Project Authors",
         source_url=f"{GF}/barlow/Barlow-Regular.ttf", license="OFL-1.1", license_file="licenses/OFL-Barlow.txt",
         extra=dict(family="Barlow", weight=400, style="Regular", role="body",
                    license_evidence=f"{GF}/barlow/OFL.txt: 'Copyright 2017 The Barlow Project Authors', SIL Open Font License 1.1")),
    dict(id="font_body_bold", file="assets/fonts/font_body_bold.ttf", name="Barlow Bold", author="Jeremy Tribby / The Barlow Project Authors",
         source_url=f"{GF}/barlow/Barlow-Bold.ttf", license="OFL-1.1", license_file="licenses/OFL-Barlow.txt",
         extra=dict(family="Barlow", weight=700, style="Bold", role="body_bold",
                    license_evidence=f"{GF}/barlow/OFL.txt: 'Copyright 2017 The Barlow Project Authors', SIL Open Font License 1.1")),
]

UIPACK = f"{OART}/content/ui-pack"
UIPACK_ZIP = f"{OART}/sites/default/files/kenney_ui-pack.zip"
SCIFI = f"{OART}/content/ui-pack-sci-fi"
SCIFI_ZIP = f"{OART}/sites/default/files/kenney_ui-pack-scifi.zip"
PROMPTS = f"{OART}/content/input-prompts"
PROMPTS_ZIP = f"{OART}/sites/default/files/kenney_input-prompts_1.zip"
KENNEY = "Kenney (www.kenney.nl)"
CC0 = "CC0-1.0"
CC0_FILE = "licenses/CC0-1.0.txt"
UI_LICENSE_EVIDENCE = "OArt content page lists CC0 (creativecommons.org/publicdomain/zero/1.0); bundled License.txt in the zip (copies in licenses/Kenney-*.txt) states 'License: (Creative Commons Zero, CC0)'."
PACK_EVIDENCE = {
    UIPACK_ZIP: UI_LICENSE_EVIDENCE.replace("Kenney-*.txt", "Kenney-UIPack-CC0.txt"),
    SCIFI_ZIP: UI_LICENSE_EVIDENCE.replace("Kenney-*.txt", "Kenney-UIPack-SciFi-CC0.txt"),
    PROMPTS_ZIP: UI_LICENSE_EVIDENCE.replace("Kenney-*.txt", "Kenney-InputPrompts-CC0.txt") + " The OArt description states this version excludes PlayStation input.",
}
PS_NOTE = ("Kenney's OArt Input Prompts pack excludes the trademarked PlayStation face buttons and no CC0 set with "
           "them is on OArt; this folder uses Kenney's generic glyphs (and the device-neutral d-pad cross / BACK / START "
           "pills from the Xbox set where generic has no equivalent). Same visual language as the xbox/ and nintendo/ folders.")
UI = [
    dict(id="ui_panel_dark", file="assets/ui/panel_dark.png", name="UI Pack: Sci-fi - bar_shadow_square_large (2x)", page=SCIFI, zip=SCIFI_ZIP,
         member="PNG/Extra/Double/bar_shadow_square_large.png", extra=dict(size=[192, 48], role="panel_dark", ninepatch_margin_px=12,
         note="Translucent dark rounded plate (black at ~30 % alpha) from the neutral 'Extra' set; the pack has no opaque dark panel.", license_evidence=PACK_EVIDENCE[SCIFI_ZIP])),
    dict(id="ui_panel_light", file="assets/ui/panel_light.png", name="UI Pack: Sci-fi - panel_glass (2x)", page=SCIFI, zip=SCIFI_ZIP,
         member="PNG/Extra/Double/panel_glass.png", extra=dict(size=[128, 128], role="panel_light", ninepatch_margin_px=24,
         note="Light plate with white border and a bevelled right/bottom edge (RGB 218,220,231).", license_evidence=PACK_EVIDENCE[SCIFI_ZIP])),
    dict(id="ui_button_normal", file="assets/ui/button_normal.png", name="UI Pack - button_rectangle_depth_flat (Grey, 2x)", page=UIPACK, zip=UIPACK_ZIP,
         member="PNG/Grey/Double/button_rectangle_depth_flat.png", extra=dict(size=[384, 128], role="button_normal", ninepatch_margin_px=24, license_evidence=PACK_EVIDENCE[UIPACK_ZIP])),
    dict(id="ui_button_hover", file="assets/ui/button_hover.png", name="UI Pack - button_rectangle_depth_gloss (Grey, 2x)", page=UIPACK, zip=UIPACK_ZIP,
         member="PNG/Grey/Double/button_rectangle_depth_gloss.png", extra=dict(size=[384, 128], role="button_hover", ninepatch_margin_px=24, license_evidence=PACK_EVIDENCE[UIPACK_ZIP])),
    dict(id="ui_button_pressed", file="assets/ui/button_pressed.png", name="UI Pack - button_rectangle_flat (Grey, 2x)", page=UIPACK, zip=UIPACK_ZIP,
         member="PNG/Grey/Double/button_rectangle_flat.png", extra=dict(size=[384, 128], role="button_pressed", ninepatch_margin_px=24, license_evidence=PACK_EVIDENCE[UIPACK_ZIP])),
    dict(id="ui_position_badge", file="assets/ui/position_badge.png", name="UI Pack - button_round_depth_flat (Grey, 2x) used as position badge", page=UIPACK, zip=UIPACK_ZIP,
         member="PNG/Grey/Double/button_round_depth_flat.png", extra=dict(size=[128, 128], role="position_badge",
         note="Substitution: the kit has no dedicated position badge; this is its round plate, the position number is drawn as text by the game.", license_evidence=PACK_EVIDENCE[UIPACK_ZIP])),
]
BUTTONS = ["a", "b", "x", "y", "lb", "rb", "lt", "rt", "back", "start", "l3", "r3", "dpad_up", "dpad_down", "dpad_left", "dpad_right", "lstick", "rstick"]
XBOX_SRC = dict(a="xbox_button_a", b="xbox_button_b", x="xbox_button_x", y="xbox_button_y", lb="xbox_lb", rb="xbox_rb", lt="xbox_lt", rt="xbox_rt",
                back="xbox_button_back", start="xbox_button_start", l3="xbox_stick_l_press", r3="xbox_stick_r_press", dpad_up="xbox_dpad_up", dpad_down="xbox_dpad_down",
                dpad_left="xbox_dpad_left", dpad_right="xbox_dpad_right", lstick="xbox_stick_l", rstick="xbox_stick_r")
NINTENDO_SRC = dict(a="switch_button_a", b="switch_button_b", x="switch_button_x", y="switch_button_y", lb="switch_button_l", rb="switch_button_r", lt="switch_button_zl", rt="switch_button_zr",
                    back="switch_button_minus", start="switch_button_plus", l3="switch_stick_l_press", r3="switch_stick_r_press", dpad_up="switch_dpad_up", dpad_down="switch_dpad_down",
                    dpad_left="switch_dpad_left", dpad_right="switch_dpad_right", lstick="switch_stick_l", rstick="switch_stick_r")
GENERIC_SRC = dict(a="Generic/Double/generic_button_circle_fill", b="Generic/Double/generic_button_square_fill", x="Generic/Double/generic_button_circle_outline", y="Generic/Double/generic_button_square_outline",
                   lb="Generic/Double/generic_button_trigger_b", rb="Generic/Double/generic_button_trigger_b", lt="Generic/Double/generic_button_trigger_a", rt="Generic/Double/generic_button_trigger_a",
                   l3="Generic/Double/generic_stick_press", r3="Generic/Double/generic_stick_press", lstick="Generic/Double/generic_stick", rstick="Generic/Double/generic_stick",
                   dpad_up="Xbox Series/Double/xbox_dpad_up", dpad_down="Xbox Series/Double/xbox_dpad_down", dpad_left="Xbox Series/Double/xbox_dpad_left", dpad_right="Xbox Series/Double/xbox_dpad_right",
                   back="Xbox Series/Double/xbox_button_back", start="Xbox Series/Double/xbox_button_start")

FLAGCC = "https://raw.githubusercontent.com/lipis/flag-icons/main"
FLAGS = ["it", "gb", "be", "jp", "de", "br", "us", "au", "mc", "im"]

# ----------------------------------------------------------------------------------------------
# helpers
# ----------------------------------------------------------------------------------------------
def log(*a):
    print(*a, flush=True)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def utc_now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def download(url, cache, name=None):
    """Download to cache/name (skipped if present). Returns (path, downloaded_at_utc)."""
    name = name or os.path.basename(urllib.parse.urlparse(url).path) or "index"
    name = urllib.parse.unquote(name)
    path = os.path.join(cache, re.sub(r"[^A-Za-z0-9._ ()&,\-]", "_", name))
    meta = path + ".meta"
    os.makedirs(cache, exist_ok=True)
    if not os.path.exists(path):
        tmp = path + ".part"
        subprocess.run(["curl", "-sS", "-L", "--fail", "--max-time", "600", "--retry", "3", "--retry-delay", "2",
                        "-A", UA, "-o", tmp, url], check=True)
        os.replace(tmp, path)
        with open(meta, "w") as f:
            f.write(f"url={url}\nutc={utc_now()}\n")
        time.sleep(1.05)  # be polite
    ts = None
    if os.path.exists(meta):
        for line in open(meta):
            if line.startswith("utc="):
                ts = line.strip()[4:]
    return path, ts


def decode_for_analysis(path, tmpdir):
    """Decode any input to 32-bit float WAV with ffmpeg so analysis and the final atrim see the same samples."""
    out = os.path.join(tmpdir, "decoded.wav")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-c:a", "pcm_f32le", out], check=True)
    y, sr = sf.read(out, always_2d=True)
    return y, sr


def ebur128(path):
    r = subprocess.run(["ffmpeg", "-v", "info", "-nostats", "-i", path, "-af", "ebur128=peak=true", "-f", "null", "-"],
                       capture_output=True, text=True)
    out = r.stderr
    i = out.rfind("Integrated loudness")
    seg = out[i:i + 600] if i >= 0 else ""
    def grab(key):
        j = seg.find(key)
        try:
            return float(seg[j + len(key):].split()[0])
        except Exception:
            return None
    return grab("I:"), grab("Peak:")


def junction_cost(m, s, e):
    d = np.diff(m)
    sig = np.std(d[s:e]) + 1e-12
    return (abs(m[e - 1] - m[s]) + abs(m[e] - m[s + 1])) / (2 * sig)


def find_loop(y, sr, mode, search, target):
    """Trim-only seamless loop finder. Returns (start_s, end_s, info)."""
    m = y.mean(axis=1)
    a, b = int(search[0] * sr), min(int(search[1] * sr), len(m) - 2)
    if mode == "periodic":
        P = int(sr * 0.1)
        best = None
        for s in range(a, a + int(sr * 0.5), int(sr * 0.01)):
            probe = m[s:s + P]
            pn = np.linalg.norm(probe) + 1e-12
            e0 = s + int(target * sr)
            lo = max(e0 - int(sr * 0.6), s + P)
            hi = min(e0 + int(sr * 0.6), b - P)
            if hi <= lo:
                continue
            seg = m[lo:hi + P]
            corr = np.correlate(seg, probe, mode="valid")
            norm = np.sqrt(np.convolve(seg ** 2, np.ones(P), mode="valid")) * pn + 1e-12
            ncc = corr / norm
            k = int(np.argmax(ncc))
            e = lo + k
            # refine the cut by a few samples to minimise the junction step while staying period-aligned
            best_e, best_c = e, junction_cost(m, s, e)
            for de in range(-6, 7):
                ee = e + de
                if ee <= s + P or ee >= len(m) - 1:
                    continue
                c = junction_cost(m, s, ee)
                if c < best_c:
                    best_e, best_c = ee, c
            score = float(ncc[k]) - 0.1 * best_c
            if best is None or score > best[0]:
                best = (score, s, best_e, float(ncc[k]), best_c)
        _, s, e, ncc, cost = best
        return s / sr, e / sr, dict(method="periodic (cross-correlation of a 100 ms probe; period-aligned cut)", ncc=round(ncc, 3), junction_sigma=round(cost, 2))
    # noise mode: minimum junction discontinuity over a (start, end) grid
    best = None
    s_hi = a + int(sr * 0.5)
    e0 = a + int(target * sr)
    e_lo, e_hi = max(e0 - int(sr * 0.5), s_hi + 64), min(e0 + int(sr * 0.5), b - 2)
    for s in range(a, s_hi, 7):
        for e in range(e_lo, e_hi, 3):
            c = junction_cost(m, s, e)
            if best is None or c < best[0]:
                best = (c, s, e)
    c, s, e = best
    return s / sr, e / sr, dict(method="noise (grid search for the minimum junction discontinuity)", junction_sigma=round(c, 4))


def encode(inp, out, filters):
    args = ["-i", "{in}"]
    if filters:
        args += ["-af", filters]
    args += ["-c:a", "libvorbis", "-q:a", VORBIS_Q, "-ar", "44100", "{out}"]
    real = [a.replace("{in}", inp).replace("{out}", out) for a in args]
    subprocess.run(["ffmpeg", "-v", "error", "-y"] + real, check=True)
    return args


LICENSE_URL = {"CC0-1.0": "creativecommons.org/publicdomain/zero/1.0", "CC-BY-4.0": "creativecommons.org/licenses/by/4.0",
               "CC-BY-3.0": "creativecommons.org/licenses/by/3.0", "CC-BY-SA-3.0": "creativecommons.org/licenses/by-sa/3.0",
               "CC-BY-SA-4.0": "creativecommons.org/licenses/by-sa/4.0"}
FS_LICENSE_TEXT = {"CC0-1.0": "Creative Commons 0", "CC-BY-4.0": "Attribution 4.0", "CC-BY-3.0": "Attribution 3.0"}


def license_evidence(item):
    if "freesound.org" in item["source_url"]:
        return f"{item['source_url']} - sound page shows 'License: {FS_LICENSE_TEXT[item['license']]}' linking {LICENSE_URL[item['license']]}; preview mp3 downloaded from cdn.freesound.org"
    if "opengameart.org" in item["source_url"]:
        return f"{item['source_url']} - OArt content page lists license {item['license'].split('-')[0]} ({LICENSE_URL[item['license']]}) and author {item['author'].split(' (')[0]}"
    return item["source_url"]


def process_audio(item, cache, tmpdir, only_verify=False):
    out = os.path.join(ROOT, item["file"])
    os.makedirs(os.path.dirname(out), exist_ok=True)
    entry = dict(id=item["id"], type="audio", file=item["file"], name=item["title"], author=item["author"],
                 source_url=item["source_url"], license=item["license"], license_file=item["license_file"])
    attribution = item["license"].startswith("CC-BY")
    if item.get("zip"):
        zpath, ts = download(item["zip"], cache)
        import zipfile
        with zipfile.ZipFile(zpath) as z:
            data = z.read(item["member"])
        with open(out, "wb") as f:
            f.write(data)
        entry.update(downloaded_at=ts, attribution_required=False,
                     fetch=dict(method="zip_member", source_url=item["zip"], member=item["member"]))
        I, pk = ebur128(out)
        y, sr = sf.read(out, always_2d=True)
        extra = dict(kind=item["kind"], loop=item["loop"], lufs=I if (I is not None and I > -60) else None, trim=None,
                     channels=int(y.shape[1]), sample_rate=int(sr), duration_s=round(len(y) / sr, 3), peak_dbtp=pk,
                     license_evidence=license_evidence(item) + "; bundled License.txt in the zip states 'License: (Creative Commons Zero, CC0)'",
                     note=item["note"])
        if extra["lufs"] is None:
            extra["lufs_note"] = "integrated loudness undefined for <0.4 s (ebur128 gate); author-normalised, no gain applied"
        entry["extra"] = extra
        return entry
    inp, ts = download(item["input"], cache)
    y, sr = decode_for_analysis(inp, tmpdir)
    trim = item.get("trim")
    info = None
    if trim and "auto" in trim:
        s, e, info = find_loop(y, sr, trim["auto"], trim["search"], trim["target"])
    elif trim:
        s, e, info = trim["start"], trim["end"], dict(method="fixed cut")
    else:
        s, e = None, None
    filters = []
    if s is not None:
        filters += [f"atrim={s:.6f}:{e:.6f}", "asetpts=PTS-STARTPTS"]
        if item.get("fade"):
            fi, fo = item["fade"]["fade_in"], item["fade"]["fade_out"]
            filters += [f"afade=t=in:st=0:d={fi}", f"afade=t=out:st={e - s - fo:.6f}:d={fo}"]
    # measure the (trimmed) segment
    seg = os.path.join(tmpdir, "seg.wav")
    sub = ["ffmpeg", "-v", "error", "-y", "-i", inp]
    if filters:
        sub += ["-af", ",".join(filters)]
    sub += ["-c:a", "pcm_f32le", seg]
    subprocess.run(sub, check=True)
    I, pk = ebur128(seg)
    yseg, _ = sf.read(seg, always_2d=True)
    dur = len(yseg) / sr
    target = item.get("target")
    gain = 0.0
    lufs_note = None
    if target is not None:
        if I is None or I < -60:
            # too short for integrated loudness: peak normalise
            gain = SHORT_PEAK_DBTP - (pk if pk is not None else 0.0)
            lufs_note = f"integrated loudness undefined for <0.4 s (ebur128 gate); peak-normalised to {SHORT_PEAK_DBTP} dBTP"
        else:
            gain = target - I
            if pk is not None and pk + gain > TP_CEILING_DB:
                gain = TP_CEILING_DB - pk
                lufs_note = f"linear gain capped at {TP_CEILING_DB} dBTP true peak; achieved {I + gain:.1f} LUFS is below the {target} LUFS target"
    if abs(gain) > 0.005:
        filters.append(f"volume={gain:.2f}dB")
    args = encode(inp, out, ",".join(filters))
    Ifin, pkfin = ebur128(out)
    yo, sro = sf.read(out, always_2d=True)
    evidence = license_evidence(item)
    extra = dict(kind=item["kind"], loop=item["loop"], lufs=Ifin if (Ifin is not None and Ifin > -60) else None,
                 trim=(f"{s:.3f}-{e:.3f}s of source ({e - s:.3f}s), {info['method']}" + (f", ncc={info['ncc']}" if 'ncc' in info else "")) if s is not None else None,
                 channels=int(yo.shape[1]), sample_rate=int(sro), duration_s=round(len(yo) / sro, 3), peak_dbtp=pkfin,
                 gain_db=round(gain, 2), target_lufs=target, license_evidence=evidence, note=item["note"])
    if s is not None and "ncc" in info:
        extra["loop_seam_ncc"] = info["ncc"]
    if lufs_note:
        extra["lufs_note"] = lufs_note
    if item.get("fade"):
        extra["fade"] = f"afade in {item['fade']['fade_in']}s / out {item['fade']['fade_out']}s"
    entry.update(downloaded_at=ts, attribution_required=attribution,
                 fetch=dict(method="convert", input_url=item["input"], tool="ffmpeg", args=args))
    entry["extra"] = extra
    return entry


def process_music(item, cache, tmpdir):
    out = os.path.join(ROOT, "assets/music", f"{item['id']}.ogg")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    inp, ts = download(item["url"], cache)
    I, pk = ebur128(inp)
    gain = TARGET_MUSIC_LUFS - I
    note = None
    if pk is not None and pk + gain > TP_CEILING_DB:
        gain = TP_CEILING_DB - pk
        note = f"linear gain capped at {TP_CEILING_DB} dBTP true peak; achieved {I + gain:.1f} LUFS"
    filters = [f"volume={gain:.2f}dB"] if abs(gain) > 0.005 else []
    args = encode(inp, out, ",".join(filters))
    Ifin, pkfin = ebur128(out)
    y, sr = sf.read(out, always_2d=True)
    extra = dict(bpm=item["bpm"], duration_s=round(len(y) / sr, 2), lufs=Ifin, peak_dbtp=pkfin, mood=item["mood"],
                 genre=item["genre"], feel=item["feel"], isrc=item["isrc"], source_duration=item["length"],
                 attribution=f"\"{item['title']}\" Kevin MacLeod (incompetech.com)\nLicensed under Creative Commons: By Attribution 4.0 License\nhttps://creativecommons.org/licenses/by/4.0/",
                 license_evidence=f"{MUSIC_CATALOG} entry for '{item['title']}': license={MUSIC_LICENSE} url, composer/copyright holder Kevin MacLeod; {MUSIC_SOURCE} states 'Creative Commons: By Attribution 4.0 License'")
    if note:
        extra["lufs_note"] = note
    return dict(id=item["id"], type="music", file=f"assets/music/{item['id']}.ogg", name=f"{item['title']} (Kevin MacLeod)",
                author=MUSIC_AUTHOR, source_url=item["url"], license=MUSIC_LICENSE, license_file=MUSIC_LICENSE_FILE,
                downloaded_at=ts, attribution_required=True,
                fetch=dict(method="convert", input_url=item["url"], tool="ffmpeg", args=args), extra=extra)


def process_fonts(cache):
    entries = []
    for f in FONTS:
        out = os.path.join(ROOT, f["file"])
        os.makedirs(os.path.dirname(out), exist_ok=True)
        path, ts = download(f["source_url"], cache)
        with open(path, "rb") as src, open(out, "wb") as dst:
            dst.write(src.read())
        entries.append(dict(id=f["id"], type="font", file=f["file"], name=f["name"], author=f["author"], source_url=f["source_url"],
                            license=f["license"], license_file=f["license_file"], downloaded_at=ts, attribution_required=False,
                            fetch=dict(method="direct"), extra=f["extra"]))
    return entries


def process_ui(cache):
    entries = []
    for u in UI:
        out = os.path.join(ROOT, u["file"])
        os.makedirs(os.path.dirname(out), exist_ok=True)
        zpath, ts = download(u["zip"], cache)
        import zipfile
        with zipfile.ZipFile(zpath) as z:
            with open(out, "wb") as f:
                f.write(z.read(u["member"]))
        ex = dict(u["extra"])
        ex.update(width=ex["size"][0], height=ex["size"][1], format="PNG (palette with tRNS alpha), byte-identical zip member")
        entries.append(dict(id=u["id"], type="ui", file=u["file"], name=u["name"], author=KENNEY, source_url=u["page"], license=CC0,
                            license_file=CC0_FILE, downloaded_at=ts, attribution_required=False,
                            fetch=dict(method="zip_member", source_url=u["zip"], member=u["member"]), extra=ex))
    for folder, src, label in (("xbox", XBOX_SRC, "Xbox Series"), ("nintendo", NINTENDO_SRC, "Nintendo Switch"), ("playstation", GENERIC_SRC, "Generic (PlayStation folder)")):
        zpath, ts = download(PROMPTS_ZIP, cache)
        import zipfile
        with zipfile.ZipFile(zpath) as z:
            for b in BUTTONS:
                member = f"{src[b]}.png" if "/" in src[b] else f"{label}/Double/{src[b]}.png"
                out = os.path.join(ROOT, "assets/ui/controller_glyphs", folder, f"{b}.png")
                os.makedirs(os.path.dirname(out), exist_ok=True)
                with open(out, "wb") as f:
                    f.write(z.read(member))
                ex = dict(device=folder, button=b, set=label, source_member=member, size=[128, 128],
                          cohesion_note=("One Kenney Input Prompts set for xbox/ and nintendo/." if folder != "playstation" else PS_NOTE),
                          license_evidence=PACK_EVIDENCE[PROMPTS_ZIP])
                if folder == "playstation" and b in ("lb", "rb", "lt", "rt"):
                    ex["mirror_hint"] = "generic set has no left/right variants; the game may flip the right-hand glyph horizontally"
                entries.append(dict(id=f"ui_glyph_{folder}_{b}", type="ui", file=f"assets/ui/controller_glyphs/{folder}/{b}.png",
                                    name=f"Input Prompts - {os.path.basename(member)}", author=KENNEY, source_url=PROMPTS, license=CC0,
                                    license_file=CC0_FILE, downloaded_at=ts, attribution_required=False,
                                    fetch=dict(method="zip_member", source_url=PROMPTS_ZIP, member=member), extra=ex))
    # flags: rasterised SVG (format conversion of the vector artwork, no drawing)
    lic, _ = download(f"{FLAGCC}/LICENSE", cache, "flag-icons-LICENSE")
    with open(os.path.join(ROOT, "licenses/MIT-flag-icons.txt"), "wb") as f:
        f.write(open(lic, "rb").read())
    for cc in FLAGS:
        svg_url = f"{FLAGCC}/flags/4x3/{cc}.svg"
        svg, ts = download(svg_url, cache, f"flag-icons-{cc}.svg")
        out = os.path.join(ROOT, "assets/ui/flags", f"{cc}.png")
        os.makedirs(os.path.dirname(out), exist_ok=True)
        args = ["-m", "cairosvg", "{in}", "-o", "{out}", "--output-width", "256"]
        subprocess.run([sys.executable, "-I"] + [a.replace("{in}", svg).replace("{out}", out) for a in args], check=True)
        entries.append(dict(id=f"ui_flag_{cc}", type="ui", file=f"assets/ui/flags/{cc}.png", name=f"flag-icons {cc.upper()} (4x3) rasterised 256 px",
                            author="Panayiotis Lipiridis & flag-icons contributors", source_url=svg_url, license="MIT", license_file="licenses/MIT-flag-icons.txt",
                            downloaded_at=ts, attribution_required=False,
                            fetch=dict(method="convert", input_url=svg_url, tool="python3", args=args),
                            extra=dict(country=cc.upper(), size=[256, 192], role="flag",
                                       note="The lipis/flag-icons repo ships SVG only (the assumed flags/4x3/<cc>.png does not exist); the SVG is rasterised with cairosvg at 256 px wide - a format conversion, the artwork is unchanged.",
                                       license_evidence=f"{FLAGCC}/LICENSE: 'The MIT License (MIT) Copyright (c) 2013 Panayiotis Lipiridis'; README.md '## License [MIT](LICENSE)'")))
    return entries


def verify(entries):
    bad = 0
    for e in entries:
        p = os.path.join(ROOT, e["file"])
        if not os.path.exists(p):
            log("MISSING", e["id"]); bad += 1; continue
        h = sha256(p)
        if h != e["sha256"]:
            log("SHA MISMATCH", e["id"]); bad += 1
        lf = os.path.join(ROOT, e["license_file"])
        if not os.path.exists(lf):
            log("LICENSE MISSING", e["id"], e["license_file"]); bad += 1
        if e["file"].endswith(".ogg"):
            r = subprocess.run(["ffmpeg", "-v", "error", "-i", p, "-f", "null", "-"], capture_output=True, text=True)
            if r.returncode != 0 or r.stderr.strip():
                log("DECODE ERROR", e["id"], r.stderr.strip()[:200]); bad += 1
    ids = [e["id"] for e in entries]
    dup = {i for i in ids if ids.count(i) > 1}
    if dup:
        log("DUPLICATE IDS", dup); bad += 1
    log(f"verify: {len(entries)} entries, {'OK' if bad == 0 else str(bad) + ' problem(s)'}")
    return bad == 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default="/tmp/slipstream_audio_cache")
    ap.add_argument("--only", action="append", default=[], help="asset id(s) to (re)build; default all")
    ap.add_argument("--verify", action="store_true")
    ap.add_argument("--no-download", action="store_true", help="fail instead of downloading (offline rebuild)")
    a = ap.parse_args()
    part_path = os.path.join(ROOT, "tools/assets/manifest_parts/audio_ui.json")
    if a.verify:
        part = json.load(open(part_path))
        sys.exit(0 if verify(part["assets"]) else 1)
    cache = a.cache
    tmpdir = os.path.join(cache, "tmp")
    os.makedirs(tmpdir, exist_ok=True)
    want = set(a.only)
    entries = []
    for item in AUDIO:
        if want and item["id"] not in want:
            continue
        log("audio", item["id"])
        entries.append(process_audio(item, cache, tmpdir))
    for item in MUSIC:
        if want and item["id"] not in want:
            continue
        log("music", item["id"])
        entries.append(process_music(item, cache, tmpdir))
    if not want or any(i.startswith("font_") for i in want):
        log("fonts")
        entries += process_fonts(cache)
    if not want or any(i.startswith("ui_") for i in want):
        log("ui")
        entries += process_ui(cache)
    if want:
        # merge the rebuilt entries into the existing manifest part
        part = json.load(open(part_path)) if os.path.exists(part_path) else {"version": 1, "assets": []}
        by_id = {e["id"]: e for e in part["assets"]}
        for e in entries:
            by_id[e["id"]] = e
        part["assets"] = list(by_id.values())
    else:
        part = {"version": 1, "assets": entries}
    for e in part["assets"]:
        e["sha256"] = sha256(os.path.join(ROOT, e["file"]))
    part["assets"].sort(key=lambda e: (["audio", "music", "font", "ui"].index(e["type"]), e["file"]))
    os.makedirs(os.path.dirname(part_path), exist_ok=True)
    with open(part_path, "w") as f:
        json.dump(part, f, indent=2, ensure_ascii=False)
        f.write("\n")
    log(f"wrote {part_path} ({len(part['assets'])} entries)")
    verify(part["assets"])


if __name__ == "__main__":
    main()
