# Joy-Con trace fixtures

These are real recordings from the user's hardware, made with `tools/joycon_probe`. The Phase 3/4 tests (tiers T2/T3 in `docs/TV_MODE_PLAN.md`) replay them. Don't edit the `.jsonl` files by hand.

## Hardware report (12 Dec 2026)

- Fedora 45 KDE (Wayland), kernel 7.3.8. `hid_nintendo` is built in and bound to both Joy-Cons. joycond and Steam aren't running.
- Fedora's packaged Godot is 4.7.1-stable. The first `--import` aborted on exit; that's harmless, and the report itself ran fine.
- **With the hints:** 2 devices, `Nintendo Switch Joy-Con (L)` (id 0) and `(R)` (id 1). Both report `motion=true` at an SDL rate of 200 Hz, and the probe observed about **88 Hz** of distinct samples at 145 fps. Vibration works, and the hand labels are correct (V buzzes L, then R). The GUIDs end in `68 0x`, which marks them as SDL's HIDAPI driver (`h`).
- **Without the hints:** one merged `Joy-Con (L/R)` device, plus "Couldn't find mapping" errors. This confirms the plan §1.2.
- A `Keychron Q13 Max System Control` (a keyboard's media keys) also shows up as a joypad with no motion sensors. Device selection has to filter on vendor 057E plus `has_joy_motion_sensors`.

## Button map (SDL vertical mode → Godot `JoyButton`/`JoyAxis`)

These come from reading SDL 3.2.28 `SDL_hidapi_switch.c` (`HandleCombinedControllerState{L,R}`); vertical mode uses the combined-pair layout. ✔ = confirmed on hardware.

| Physical | Left Joy-Con | Right Joy-Con | ✔ |
|---|---|---|---|
| ZL / ZR | **axis** `JOY_AXIS_TRIGGER_LEFT` (4) | **axis** `JOY_AXIS_TRIGGER_RIGHT` (5) | |
| L / R | `JOY_BUTTON_LEFT_SHOULDER` (9) | `JOY_BUTTON_RIGHT_SHOULDER` (10) | |
| SL | `JOY_BUTTON_PADDLE2` (17) | `JOY_BUTTON_PADDLE3` (18) | |
| SR | `JOY_BUTTON_PADDLE4` (19) | `JOY_BUTTON_PADDLE1` (16) | |
| Arrows / face | `DPAD_UP/DOWN/LEFT/RIGHT` (11–14) | positional: B=`A`(0), A=`B`(1), Y=`X`(2), X=`Y`(3) | |
| − / + | `JOY_BUTTON_BACK` (4) | `JOY_BUTTON_START` (6) | |
| Capture / Home | `JOY_BUTTON_MISC1` (15) | `JOY_BUTTON_GUIDE` (5) | |
| Stick click | `JOY_BUTTON_LEFT_STICK` (7) | `JOY_BUTTON_RIGHT_STICK` (8) | |
| Stick | `JOY_AXIS_LEFT_X/Y` (0, 1) | `JOY_AXIS_RIGHT_X/Y` (2, 3) | |

Confirmed in the recordings: right R = 10 and right SL = 18 (the grip presses them by accident). No left-hand buttons were recorded at all; that's either the bad left link or the grip.

## Recordings (12 Dec 2026, Godot 4.7.1 Fedora build, probe 0.1.0)

| File | Session | Notes |
|---|---|---|
| `20261212_132622_rest.jsonl` | Rest, 60 s | R drift 0.2 °/min after bias removal; L 1.5 °/min, but L only gives 16 Hz |
| `20261212_1331{38,55}_ready_stance.jsonl` | Ready stance | Long axis vertical: R device +X up, L device −X up |
| `20261212_133213_flicks_L.jsonl` | Left singles | **L link poor** (26 Hz, 512 gaps > 50 ms). Not used for tuning |
| `20261212_133337_flicks_R.jsonl` | Right singles | 70 Hz, no gaps. flick_lab: 39/40 |
| `20261212_133502_stream_L.jsonl` | Left streams | L link poor |
| `20261212_133530_stream_R.jsonl` | Right streams | 25/32. The count-in was messy (old probe) |

The song session (Panic! at the Disco, "The Greatest Show", Expert map by Stumi, played along at 77 BPM) is **not committed**. It lives in `test/fixtures/local/`; see `../README.md`.

### Notes
- Bluetooth audio (earbuds) was probably on during these recordings. Godot reported 240 ms of output latency. Re-record the left hand without it.
