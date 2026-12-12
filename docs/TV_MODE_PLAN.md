# TV mode plan: Joy-Con wrist flicks on Linux

**Status: approved 12 Dec 2026. Phase 0 in progress.** This is the working plan for the fork. Read `CLAUDE.md` first: it describes how the current input pipeline works.

## 0. Decisions so far

| Decision | Choice | Why it matters |
|---|---|---|
| Controllers | **Original Switch 1 Joy-Cons**, one per hand, over Bluetooth | The mainline kernel `hid-nintendo` driver (since 5.16) and SDL3's HIDAPI driver both read their IMU. Joy-Con 2 has no mainline gyro support (Linux 7.4 is USB-only and has no IMU), so it's out of scope. |
| Play model | **Physical wrist flick**: the gyro detects the swing direction, judged against the next note of that hand's colour (Wii-style) | Needs a new judging path. The physics and raycast cut path can't be fed by orientation-only data (CLAUDE.md §3.3). |
| Engine | **Godot 4.7.2-stable** (18 Aug 2026) | The joypad motion API (`Input.*joy_motion*`, `get_joy_gyroscope`) arrived in 4.7 and is still marked *experimental*. 4.8 shipped on 10 Dec 2026; reconsider it after it has had a patch release. |
| VR | **Keep it working.** TV mode is an additional mode, chosen at runtime. | Every phase ends with a VR regression check that the user runs on the headset. |
| Target box | Linux desktop or HTPC connected to the TV, using the Linux/X11 export preset. Not Android TV. | Android has no joypad gyro in the Godot 4.7 API. |

## 1. What we verified (12 Dec 2026)

These were checked against the actual Godot 4.7.2 sources and binary, not taken from docs.

1. **Godot 4.7.2 bundles SDL 3.2.28 with the HIDAPI Switch/Joy-Con driver built in**, plus the evdev path (`drivers/sdl/SCsub`). Joy-Con sensors are registered at **200 Hz** (`SDL_hidapi_switch.c:869`).
2. **SDL merges two Joy-Cons into one device by default** (`SDL_HIDAPI_combine_joycons = true`). On a merged device, the *right* Joy-Con's IMU appears as `SDL_SENSOR_GYRO`, and the left one only appears as `SDL_SENSOR_GYRO_L` (`SDL_hidapi_switch.c:866-880`). Godot's `JoypadSDL` only reads `SDL_SENSOR_GYRO`/`ACCEL` (`joypad_sdl.cpp:297-298`). **So with default settings we'd get gyro for the right hand only.** The fix is to launch with:
   ```sh
   SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS=0   # two separate devices, each with its own gyro
   SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS=1  # single Joy-Con held upright: vertical button map, no axis swap
   ```
   Godot doesn't set either hint itself; it only sets `SDL_HINT_JOYSTICK_THREAD` and `NO_SIGNAL_HANDLERS`. SDL reads hints from the environment, so they have to be set **before the process starts**. `OS.set_environment()` called from a script runs too late, so this needs a launcher script (Phase 3).
3. **Godot reads only the newest sensor sample on each main-loop iteration** (`SDL_GetGamepadSensorData`, `joypad_sdl.cpp:288-305`). At 60 fps we see roughly 1 of every 3–4 IMU samples. A flick lasts about 80–150 ms, so we still get 5–9 samples per flick. That's enough, but the detector has to avoid relying on a single peak sample.
4. **The project runs headless on 4.7.2 in the dev container.** `--headless --import` finishes with exit 0. There are 2 asset errors that already exist upstream (missing `endpath.mtl.mtl` and `_albedo.png`), plus a few "invalid UID, using text path" warnings. Running the main scene for 600 frames gives: OpenXR fails to start, the game falls back to the non-VR path, and **there are no script errors.** The only runtime error is one pre-existing `Node not found: ""` in `BeatSageUI`.
5. **The headless audio clock advances in real time.** With the default and Dummy drivers, `AudioStreamPlayer.get_playback_position()` tracks wall time to within about 40 ms. That means headless gameplay simulation is possible (Phase 4), as long as tests run in real time; `Engine.time_scale` doesn't speed up audio.
6. The OpenXR vendors plugin isn't in the repo (it's gitignored at `/addons/godotopenxrvendors`). It must be **≥ v4.3.1**, which includes the "space warp crash on Godot 4.7" fix. v5.x requires Godot 4.6 or newer, which is also fine.

Still unverified (only hardware can answer these; Phase 0):
- Whether the user's distro gives SDL access to `/dev/hidraw*` (the HIDAPI path), or whether SDL falls back to evdev with `hid-nintendo`. SDL 3's Linux backend can attach the kernel's separate "Joy-Con IMU" evdev node as a sensor, but we haven't confirmed that with Godot.
- Duplicate devices. Godot PR #87925 has a report of one Joy-Con using 2 slots.
- Interference from `joycond` or Steam Input.
- Real axis signs, button indices in vertical mode, and the actual sensor rate Godot reports.

## 2. Core design

### 2.1 Runtime layering
```
Input providers (one per hand)            Gameplay consumers
─────────────────────────────             ──────────────────────────────────
XRSaberInput    (XRController3D)  ┐       LightSaber visual + SwingableRayCast  (VR cut path, unchanged)
SimSaberInput   (keyboard/mouse)  ├─►  SaberInput  ─►  UIRaycast menus (laser)
JoyConSaberInput(SDL joypad)      │   (Node3D pose,   Pause / buttons / rumble
ReplaySaberInput(trace file)      │    buttons,       FlickDetector ─► FlickJudge ─► Cuttable.judge_flick()
BotSaberInput   (scripted)        ┘    rumble)                                        (TV cut path, new)
```
- `SaberInput` is the abstraction introduced in CLAUDE.md §5.2. It covers pose, buttons, `movement_aabb`, rumble, and `pause_just_pressed()`.
- **The Joy-Con pose is orientation-only, pivoting around a fixed virtual wrist** (default world positions (±0.3, 1.1, 0.9) when the player stands at z≈1). The visible saber therefore moves the way you'd expect. The **existing `UIRaycast` laser works in menus unchanged**: point the Joy-Con, press ZR/ZL to click. This avoids building a separate menu-cursor system.
- In TV mode the sabers' `SwingableRayCast` is **disabled**, and notes are judged only by `FlickJudge`. The physics cut path stays exactly as it is for VR.
- `Settings.input_mode` takes `auto | xr | motion | sim`. In `auto`: if `vr.inVR`, use XR; otherwise, if a saved controller assignment (§2.1a) is connected, use motion; otherwise open the controller setup screen.

### 2.1a Controller setup screen (any gyro controller, user-chosen)
The game isn't tied to Nintendo hardware. The goal is to support third-party Joy-Cons, DualSense/DS4, Switch Pro, Wiimotes with MotionPlus (SDL 3.2.28 bundles a HIDAPI Wii driver with MotionPlus support; untested), and anything else SDL exposes with motion sensors.
- **List every connected joypad, including non-motion devices like the keyboard's "System Control" node.** Show each one's name, vendor:product, a motion yes/no badge, the sample rate, and a live gyro meter. Devices without motion sensors are shown greyed out and can't be chosen as a saber. (They could later serve as a menu/pause-only device.)
- **Defaults:** Nintendo Joy-Cons (vendor 057E, name containing `(L)`/`(R)`) are pre-assigned left/right and sorted to the top. Everything else is chosen manually.
- **Assignment:** "Left saber" and "Right saber" slots. Fill a slot by pressing any button on the device ("press a button on your LEFT controller"), or by picking from the list. One device can drive both slots for one-saber maps.
- **Per-device profile:** grip orientation (a "hold it like a sword and press a button" capture), axis sign and swap overrides, flick sensitivity, and button roles (*select*, *pause*, *recenter*) captured with "press the button you want for…". The Joy-Con defaults come from `test/fixtures/joycon/README.md`, and a built-in default profile exists for any SDL-standard gamepad.
- **Persistence:** profiles are keyed by **GUID**, plus serial number when SDL provides one (Joy-Cons do), so two identical controllers stay distinguishable. They're stored in `user://controllers.cfg`. Reconnecting restores the assignment without visiting the screen.
- **Navigation:** the screen has to work with **no assignment yet**. Any joypad's D-pad/stick + south/east buttons, or the keyboard, use standard `ui_*` focus navigation (this needs the `ui_*` joypad bindings restored in Phase 2). It isn't laser-pointer driven.
- The SDL launcher settings stay in `run-tv.sh` (they only affect Joy-Con merging and don't hurt other controllers).

### 2.2 Attitude filter (per Joy-Con)
- Integrate `Input.get_joy_gyroscope(dev)` (rad/s) into a quaternion every `_physics_process`, using the real dt between distinct samples.
- Correct pitch and roll with gravity from `Input.get_joy_gravity(dev)`, or from a low-passed accelerometer, using a complementary filter (α≈0.98, tunable).
- Yaw has no reference, so it drifts. Two corrections:
  1. **Recenter.** Hold a button combination (proposed: stick-click for 0.5 s) while pointing at the TV.
  2. **Optional idle leak.** While the hand is still, pull yaw slowly toward forward.
- Run `start/stop_joy_motion_sensors_calibration()` at startup with an "Put both Joy-Cons down" prompt, and again from settings.

### 2.3 Flick detector (per Joy-Con, pure function of the sample stream; unit-testable)
- Blade axis `b` is the Joy-Con's long axis, captured at grip calibration. Tip velocity direction is `v = ω_world × b_world`. Project `v` onto the screen plane (world XY, since the player faces −Z) to get a 2D swipe vector. This is the same quantity the VR path compares with the cube's arrow (`BeepCube.cut`, `cut_direction_xy`).
- State machine:
  1. `IDLE`
  2. → `ACTIVE` when |ω⊥b| > `T_on` (start at ~6 rad/s ≈ 340°/s)
  3. While active, accumulate the swipe vector, weighted by |ω|, and track the peak time.
  4. → emit a `Flick{hand, dir: Vector2, strength, t_peak}` when |ω| < `T_off` (hysteresis), or when a maximum duration is reached.
  5. → `REFRACTORY` for ~60 ms.
- The swing direction is the **accumulated** swipe vector, not the peak sample. This is more robust against the sample loss described in §1.3.
- **The return stroke isn't suppressed here.** In Beat Saber, alternating down/up flicks are the normal pattern, so the recoil is often the next intended swing. Recoils are handled by the judge's window instead (below).

### 2.4 Flick judge (TV mode only)
- Song time = `song_player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency() - Settings.tv_input_offset`. The last term is the user's calibration offset for TV, HDMI and Bluetooth latency (Phase 5).
- Each live `Cuttable` knows its hit time, derived from its z position and the track speed (`BEAT_DISTANCE * bpm / 60` m/s).
- For each flick: find the earliest **unjudged note of that hand's colour** with |dt| ≤ `window`. Respect `Map.one_saber` and `Settings.handedness` the same way the VR path does.
  - Direction matches (dot > 0.7, the same threshold as `BeepCube.cut`), or the note is a dot or the map has arrows off: **cut it**, along with any other same-colour notes in that beat with a compatible direction (stacks and sliders).
  - Direction doesn't match: **don't penalise yet.** Keep the note live until its window closes. A later matching flick can still cut it, and if none comes it becomes a normal miss. This is what makes recoils harmless.
  - A flick with no note in its window does nothing (air swings aren't penalised).
- Scoring reuses the VR formula, using time instead of distance. `beat_accuracy` uses the existing `clamp((1-|z|)/0.5)` with `z = dt * speed`. `cut_angle_accuracy` comes from the dot product. Distance accuracy is fixed at 1.0, and the travel bonus is replaced by a strength term. This goes through `Scoreboard.note_cut(..., swing_scoring=false)`, which needs an override parameter because the function currently reads the global setting.
- Cut visuals: `_start_cut_pieces(Plane)` with the plane built from the flick direction through the cube centre. Rumble on the matching Joy-Con.
- Chains: cutting the head cuts its links. Arcs: unchanged (visual only).
- Misses: the judge calls `on_miss()` when the late window closes. Cuttable's own `MISS_Z` check stays as a backstop.
- **Bombs and walls in v1:** TV mode forces "No Bombs" (the existing `DIFFICULTY_BOMBS` toggle) and a new "No Walls". Phase 6 can bring back bombs (using the saber's pointing direction to decide which lane is "hit") and walls (left-stick lean and duck).
- **Highscores:** add a `DIFFICULTY_TV_FLICK` bit to the free upper bits so TV scores never mix with VR scores. Fix the `HANDEDNESS_IGNORE`/`FORCE_RIGHT` collision (CLAUDE.md finding #2) first, so the bit layout is settled before we add to it.

## 3. Test strategy (the agent works headless; the user has the hardware)

| Tier | What | Runs where | Tooling |
|---|---|---|---|
| **T0 static** | `--headless --import` succeeds. No new parse errors. The typed-GDScript warnings already in use apply to new files. | Agent container and CI | Godot 4.7.2 binary |
| **T1 unit** | AttitudeFilter, FlickDetector, FlickJudge, the time↔z maths, SaberInput edge detection, device assignment | Agent and CI | **GdUnit4 6.2.x** (supports 4.5–4.7.1, run against 4.7.2 in Phase 1). Its CLI runner needs `--ignoreHeadlessMode`; that's safe because these suites don't call `simulate_*`. |
| **T2 trace replay** | **Real Joy-Con recordings** from the user's hardware, stored in `test/fixtures/joycon/*.jsonl`, replayed through `ReplaySaberInput`. Assert direction accuracy, timing error, false-positive rate, and drift while still. | Agent and CI | The Phase 0 recorder produces *labelled* traces: it prompts "flick ↓ on the click" 8 directions × N times, so the labels come from the prompts. |
| **T3 headless gameplay** | Boot `BeepSaber_Game.tscn` headless, force `input_mode=bot`, and play the bundled `TheFatRat_Timelapse/EasyStandard` for 30–60 s in real time (§1.5). The perfect bot must get 0 misses. The wrong-direction bot must get 0 cuts. The bot with recoils must get 0 bad cuts. VR-path regression: the sim provider boots with no script errors. | Agent and CI | GdUnit4 scene runner or a plain `-s` test script with a hard timeout. Judge results from the JUnit report and the log, because Godot's exit code is unreliable in headless mode. |
| **T4 visual smoke** (optional) | Screenshots of the TV camera, HUD and menus | Agent, only if Xvfb and lavapipe/OpenGL are installable in the container | `--rendering-driver opengl3` under Xvfb. The agent inspects the images. |
| **H hardware acceptance** | A per-phase checklist run on the TV box and the Quest. Short reports or new traces get committed back. | User | §5 |

CI: `.github/workflows/test.yml` on `ubuntu-latest` downloads the Godot 4.7.2 Linux binary, caches it, then runs T0 → T1 → T2 → T3 on every push and PR.

Workflow: each phase is a branch `tv/pN-<name>` with a PR into `godot-4-port`. The agent pushes code with green CI. The user pulls it, runs the H checklist, and posts results or traces. A phase merges only when CI and H are both green.

## 4. Phases

### Phase 0: Hardware spike and recorder (blocks everything else)
Build: `tools/joycon_probe/`, a standalone Godot 4.7.2 mini-project with a launcher `run.sh` that sets the SDL environment variables.
- Lists joypads: name, GUID, `has_joy_motion_sensors`, `get_joy_motion_rate`, vibration support.
- Shows live gyro, accel and gravity values plus button indices, so we can map buttons in vertical mode.
- Records labelled JSONL traces: `{t_usec, dev, gyro[3], accel[3], gravity[3], buttons, axes, prompt}`. Modes: still (60 s on a table), grip-neutral, 8-direction prompted flicks, alternating ↓↑ streams at 2 and 4 notes per second.

Agent tests: T0, plus the probe runs headless with zero joypads and exits cleanly.

H (user):
1. Pair both Joy-Cons over Bluetooth. Make sure `joycond` is stopped or uninstalled and Steam is closed.
2. Run the probe **with and without** the environment variables. Report the device list each time.
3. If motion sensors aren't detected, add a udev rule for hidraw access (the Steam `steam-devices` rules cover Nintendo) and retry.
4. Record the trace set and commit it to `test/fixtures/joycon/`.

Exit: two separate devices, both reporting `has_joy_motion_sensors == true`, a sensor rate of at least 60 Hz, a documented button map, and at least 3 labelled trace files. If this fails, fallback options: a GDExtension that reads `hid-nintendo` evdev directly, or a small DSU/cemuhook bridge. Decide on one before Phase 3.

### Phase 1: Engine upgrade and test harness
- Bump `config/features` to 4.7 and re-import. Fix the `uid://` warnings by re-saving the affected scenes. Remove the inert `3d/physics_engine="Bullet"`. Update the README and BUILDNOTES (Godot 4.7.2, vendors plugin ≥ v4.3.1).
- Add GdUnit4 under `addons/gdUnit4`, `test/`, the CI workflow, and the T3 boot smoke test.
- Fix CLAUDE.md finding #1 (the dangling `_on_right_controller_button_pressed` connection).

Agent tests: T0, T3-boot.
H: Quest build installs and a song is playable. PCVR, if available, also plays.
Exit: CI green, VR OK.

### Phase 2: `SaberInput` refactor (no behaviour change)
- `SaberInput`, `XRSaberInput`, `SimSaberInput`.
- Retype `LightSaber.controller`, `Cuttable.cut`/`BeepCube`/`ChainLink`/`Bomb`, `UIRaycast.controller`, and `vr.left/rightController`.
- Route pause through `pause_just_pressed()`.
- Add a `pause` InputMap action (Escape, joypad Start/+). Restore joypad events on `ui_*`.
- Fix finding #4 (`vr_slider` hand choice).

Agent tests: T1 for SaberInput edge logic, T3 boot with the sim provider, and a grep check that no gameplay file references `BeepSaberController` any more.
H: VR regression (menus, a full song, pause/resume, left-handed mode).

### Phase 3: Motion-controller provider, setup screen, pose and menus
- `MotionSaberInput` (generic over any SDL motion joypad): AttitudeFilter, pivot pose, grip and gyro calibration flow, recenter, rumble through `Input.start_joy_vibration`. Button roles come from the device profile.
- `ControllerRegistry` (autoload): enumerates joypads, builds the Nintendo default assignment, handles hot-plug and reconnect, and loads/saves `user://controllers.cfg` keyed by GUID+serial.
- Controller setup screen (§2.1a), reachable from the main menu and settings, and opened automatically when nothing is assigned.
- `ReplaySaberInput` and `BotSaberInput`.
- `Settings.input_mode` plus a settings-panel entry.
- Launcher `run-tv.sh`. A Linux export preset that ships it next to the binary.

Agent tests:
- T1: filter maths, recenter; registry defaults with fake device lists (2 Joy-Cons + keyboard → Joy-Cons auto-assigned, keyboard listed but not assignable; third-party pad → listed and manually assignable; profile save/load round-trip; same GUID with different serials).
- T2: still-trace drift below X°/min after gravity correction; grip-neutral trace points forward to within Y°. Set the thresholds from the Phase 0 data.
H: on the TV, open controller setup, check that the Joy-Cons are pre-assigned and the keyboard is listed, swap hands and back, then point and click through the main menu, settings and song select with Joy-Cons only, then pause and resume. If you have a non-Nintendo gyro pad, assign it too.

### Phase 4: Flick detector and judge (the gameplay)
- `FlickDetector`, `FlickJudge`, `Cuttable.judge_flick()`, the `Scoreboard.note_cut` override, cut visuals, chains, misses, forced No Bombs and No Walls, and the TV highscore bit (after the Constants fix).

Agent tests:
- T1: detector state machine on synthetic signals; judge rules (window, wrong direction then right direction, recoil, stacks, one-saber, handedness).
- T2: on the labelled traces, direction accuracy ≥ 95%, median timing error ≤ 30 ms, and ≤ 1 false flick per minute on the still trace. Tune thresholds against the fixtures, not by guessing.
- T3: perfect, wrong-direction and recoil bots on Timelapse Easy.
H: play Timelapse Easy and one downloaded Normal or Hard map on the TV. Report whether misses felt fair, and record any session that felt wrong, using the probe's in-game record flag.

### Phase 5: TV presentation and latency
- `TVCamera` (third-person framing, like SpectatorWindow) and a CanvasLayer HUD.
- Latency calibration screen: flick on a metronome, store the mean offset in `Settings.tv_input_offset`, and tell the user to enable the TV's Game Mode.
- Sensitivity and threshold settings, left-handed swap, battery and low-signal warnings if SDL exposes them.

Agent tests: T3 with a non-zero offset (the bot is delayed by the offset and must still get 0 misses), headless Linux export (`--export-release "Linux/X11"`), and optional T4 screenshots.
H: a full session on the TV, menu to results, without touching the keyboard.

### Phase 6: Stretch goals
- Lane-aware pointing: use the pivot pose to pick a lane, which brings back bombs.
- Lean and duck walls on the left stick.
- A per-direction sensitivity editor.
- Re-evaluate Godot 4.8 or 4.8.1. Phase 0 fact #3 (one sample per frame) may change; a per-sample event API would improve the detector.

## 5. Risks

| Risk | Likelihood | Mitigation |
|---|---|---|
| hidraw permissions, joycond or Steam stop SDL from seeing the gyro | Medium | Phase 0 checklist, udev rule documented in README, `run-tv.sh` checks and warns |
| The motion API is experimental and changes in 4.8 | Medium | Every engine call sits behind `JoyConSaberInput`, pinned to 4.7.2 |
| Recoils cause wrong-direction cuts in fast streams | Medium | The judge waits for a matching flick before penalising (§2.4), and the T2/T3 recoil tests cover it |
| TV, HDMI and Bluetooth latency of 50–150 ms | High | Calibration offset (Phase 5); timing is judged at the peak time |
| Sample loss at low frame rates | Low–medium | Accumulated-direction detector, and physics/main loop held at ≥60 Hz in TV mode |
| A VR regression we can't see headless | Medium | H-check on the Quest every phase; the XR code path is only touched in Phase 2 |
| Players hitting the TV or people nearby | Real | Tell players to wear the wrist straps; show a "clear space" notice on first launch |
