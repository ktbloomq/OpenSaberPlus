# TV mode plan: Joy-Con wrist flicks on Linux

**Status: approved 12 Dec 2026. Phase 0 in progress.** This is the working plan for the fork. Read `CLAUDE.md` first: it describes how the current input pipeline works.

## 0. Decisions so far

| Decision | Choice | Why it matters |
|---|---|---|
| Controllers | **Original Switch 1 Joy-Cons**, one per hand, over Bluetooth | The mainline kernel `hid-nintendo` driver (since 5.16) and SDL3's HIDAPI driver both read their IMU. Joy-Con 2 has no mainline gyro support (Linux 7.4 is USB-only and has no IMU), so it's out of scope. |
| Play model | **Physical wrist flick**: the gyro detects the swing direction, judged against the next note of that hand's colour (Wii-style) | Needs a new judging path. The physics and raycast cut path can't be fed by orientation-only data (CLAUDE.md §3.3). |
| Engine | **Godot 4.7.2-stable** (18 Aug 2026) | The joypad motion API (`Input.*joy_motion*`, `get_joy_gyroscope`) arrived in 4.7 and is still marked *experimental*. 4.8 shipped on 10 Dec 2026; reconsider it after it has had a patch release. |
| VR | **Dropped (13 Dec 2026).** First treated as abandoned code (12 Dec 2026: no headset to test with). Phase 5 removes VR support outright, because the 3D, pointer-driven menus don't fit gesture play. The deeper code removal is Phase 8. | Refactors no longer keep XR behaviour. Menus are flat 2D screens. |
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

### 1a. Hardware results (Phase 0, user's Fedora 45 box, 12 Dec 2026)
- SDL's HIDAPI driver owns both Joy-Cons; `hid_nintendo` is built into the kernel. With the launcher hints there are 2 devices, both with `motion=true` at an SDL rate of 200 Hz. joycond and Steam aren't involved. A keyboard's "System Control" node also shows up as a joypad.
- Buttons seen during play are consistent with the SDL map: R=10, R-SL=18. Gripping presses SL/SR by accident.
- Godot's distinct-sample rate is **~66–75 Hz** on the right Joy-Con, which is one SDL report per frame.
- **The left Joy-Con's radio link was bad in every recording:** 15–30 Hz, gaps up to 660 ms, and a disconnect about 2 minutes into the song session. In the earlier `--report` run without audio playing it ran at 88 Hz. Prime suspect: Bluetooth audio (Nothing Ear earbuds were paired, and Godot reported 240 ms of output latency, which is typical of BT audio) sharing the radio. Re-record the left hand with wired or HDMI audio before tuning anything for it.
- Gyro peaks reach ~36 rad/s (≈2000 °/s), the Joy-Con's full-scale range, so fast slashes **saturate**.

### 1b. What the recordings taught us about flicks (right hand; `tools/flick_lab`)
1. **The player points the Joy-Con at the screen like a saber** (top end forward, rail side up; corrected 13 Dec 2026, earlier text said "upright like a hilt"). The saber is the Joy-Con's long axis (device −Z). Left/right slashes are rotations about the *vertical* axis, and up/down are rotations about the horizontal *right* axis: swipe = tip velocity = `(-ω_world.y, ω_world.x)`.
2. **Judge in the world frame, never the device frame.** The Joy-Con rolls in the hand over a song (seen in the data: the device's "toward player" axis wandered over ±180° at rest). The gyro measures real rotation, so world-frame ω doesn't care about grip. The tilt reference comes from gravity, so pitch is reliable.
3. **Yaw drifts**, through saturation, sample loss and no magnetometer. Pure integration was fine for about 90 s, then up/down flipped. The fix is **self-calibrating yaw**: an up/down-ish flick rotates about the world right axis, so after each flick its horizontal axis's mod-180° deviation from X is fed back with gain 0.3. The device-face guard idea failed (point 2), so it's not used.
4. **Results, second recording set (wired headset, left link healthy at 66–73 Hz):**

   | Fixture | Hit |
   |---|---|
   | Singles L / R | 39/40, 39/40 |
   | Streams L / R (incl. 4/s) | 30/32, 27/32 |
   | Song, Expert, R / L (new session) | **210/256 (82 %) / 221/273 (81 %)** |
   | Song, R (first session, BT audio) | 214/256 (84 %) |

   Most song misses are notes with no slash at all (the player skipped them while air-playing). The v1 target of ≥ 80 % is met by the Python reference.
5. **Timing:** with Bluetooth earbuds, slashes peaked ~130–170 ms after the beep. With a wired headset it's ~−25 to +50 ms (Godot reports 40–55 ms output latency). In songs, 90 % of slashes land within ~±140 ms of the note. So the latency offset has to be a **global, per-audio-output setting** (§2.4), and the window must forgive early and late slashes.
6. **Fast streams** never let |ω| drop below OFF between strokes. The fix is to split the active flick at a |ω| valley (< 70 % of its peak) when the swipe reverses. That's +4 to +55 hits on streams and songs, and singles are unchanged.
7. **Yaw can lock in upside down.** The per-flick yaw correction works mod 180°, and after a large disturbance it can settle 180° off, which mirrors up↔down; left/right are unaffected. In the second song session it happened within ~10 s. The quiet-lean and device-face references both proved unreliable. The fix is chart-assisted: after 3 consecutive flicks that only match vertically mirrored, flip (2–4 times per song). That raised the second session from 27 % to 82 %.

## 2. Core design

### 2.1 Runtime layering
```
Input providers (one per hand)            Gameplay consumers
─────────────────────────────             ──────────────────────────────────
XRSaberInput    (XRController3D)  ┐       LightSaber visual + SwingableRayCast  (VR cut path, unmaintained)
SimSaberInput   (keyboard/mouse)  ├─►  SaberInput  ─►  UIRaycast menus (laser)
JoyConSaberInput(SDL joypad)      │   (Node3D pose,   Pause / buttons / rumble
ReplaySaberInput(trace file)      │    buttons,       FlickDetector ─► FlickJudge ─► Cuttable.judge_flick()
BotSaberInput   (scripted)        ┘    rumble)                                        (TV cut path, new)
```
- `SaberInput` is the abstraction introduced in CLAUDE.md §5.2. It covers pose, buttons, `movement_aabb`, rumble, and `pause_just_pressed()`.
- **The Joy-Con pose is orientation-only, pivoting around a fixed virtual wrist** (default world positions (±0.3, 1.1, 0.9) when the player stands at z≈1). The visible saber therefore moves the way you'd expect. The **existing `UIRaycast` laser works in menus unchanged**: point the Joy-Con, press ZR/ZL to click. This avoids building a separate menu-cursor system.
- In TV mode the sabers' `SwingableRayCast` is **disabled**, and notes are judged only by `FlickJudge`. The physics cut path is left in place for VR but no longer maintained.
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

### 2.3 Flick detector (per controller, pure function of the sample stream; unit-testable)
Reference implementation: `tools/flick_lab/flick_lab.py`. The GDScript port must reproduce it and reach its baselines on the same fixtures.
- **Attitude:** quaternion from gyro integration. Tilt is pulled toward gravity while |ω| < 3 rad/s and |a|≈g. The initial yaw puts device +Z (SDL "toward the player") on world +Z.
- **Swipe vector:** world ω, virtual saber pointing forward: `swipe = (-ω_w.y, ω_w.x)` (§1b.1).
- **State machine:** `IDLE` → `ACTIVE` when |ω| > 6 rad/s. → emit `Flick{hand, dir, strength, t_peak}` when |ω| < 3 rad/s. → 60 ms refractory. Direction is the |ω|-weighted swipe over samples at or above 50 % of the peak, which is robust to sample loss and saturation.
- **Yaw self-calibration** after each flick (§1b.3).
- **Return strokes aren't suppressed.** Recoils are handled by the judge's window (§2.4).
- **Valley split** for fast streams (§1b.6).
- The game needs one hook beyond the Python reference: when the judge flips the vertical sign (§2.4), the detector rotates its attitude 180° about vertical, so its yaw correction continues from the right half-plane.

### 2.4 Flick judge (TV mode only)
- **Global latency setting** `Settings.audio_latency_ms`. It's used by **every** mode (VR, TV, sim) to shift both judging and note visuals against the audio. Values are **remembered per audio output device** (`AudioServer.output_device`), because Bluetooth earbuds (~240 ms) and a wired headset (~40 ms) differ a lot. It's set in Settings, or measured by a calibration screen: flick or press along to a metronome for 8 bars, take the median offset, confirm. Results screens show the session's median offset and offer to apply it.
- Song time for judging = `song_player.get_playback_position() + AudioServer.get_time_since_last_mix() - audio_latency`.
- Each live `Cuttable` knows its hit time, derived from its z position and the track speed (`BEAT_DISTANCE * bpm / 60` m/s).
- **Timing window: early or late slashes still count.** A flick cuts the nearest unjudged note of its hand's colour whose time is within **±300 ms** (configurable) and whose direction matches (dot > 0.7, the same threshold as `BeepCube.cut`; dots and arrows-off maps match any direction). Respect `Map.one_saber` and `Settings.handedness` the same way the VR path does. Being off-beat lowers the score, it doesn't turn the slash into a miss (next bullet).
  - Direction doesn't match: **don't penalise yet.** Keep the note live until its window closes. A later matching flick can still cut it, and if none comes it becomes a normal miss. This is what makes recoils and wind-ups harmless.
  - A flick with no note in its window does nothing (air swings aren't penalised).
  - **Vertical-sign recovery** (§1b.7): 3 consecutive flicks that match only when mirrored vertically → flip the sign for that hand and tell its detector.
- Scoring reuses the VR formula, using time instead of distance. **Timing accuracy** is 1.0 within ±50 ms and falls linearly to a floor of 0.2 at the window's edge, replacing `beat_accuracy`'s z-based term for TV mode. `cut_angle_accuracy` comes from the dot product. Distance accuracy is fixed at 1.0, and the travel bonus is replaced by a strength term. This goes through `Scoreboard.note_cut(..., swing_scoring=false)`, which needs an override parameter because the function currently reads the global setting.
- Cut visuals: `_start_cut_pieces(Plane)` with the plane built from the flick direction through the cube centre. Rumble on the matching Joy-Con.
- **Multi-note swings** (stacks, sliders, curved swings): same-colour notes on the same beat, or up to 1/4 beat apart with compatible directions, form one swing. **Only the centremost note is judged** (closest to the grid centre for a stack, the temporal middle for a slider). The others are cut along with it, scored the same. The Expert map of the user's test song has 13 such right-hand swings. *Stretch (Phase 6):* judge each note of the swing separately (a long or curved swing must pass through all of them).
- Chains: cutting the head cuts its links. Arcs: unchanged (visual only).
- Misses: the judge calls `on_miss()` when the late window closes. Cuttable's own `MISS_Z` check stays as a backstop.
- **Bombs and walls in v1:** TV mode forces "No Bombs" (the existing `DIFFICULTY_BOMBS` toggle) and a new "No Walls". Phase 6 can bring back bombs (using the saber's pointing direction to decide which lane is "hit") and walls (left-stick lean and duck).
- **Buttons during a song:** exactly **one** mapped button per controller, the minus/plus button (`JOY_BUTTON_BACK` on the left, `JOY_BUTTON_START` on the right), which pauses. Everything else is ignored while playing, because the grip presses SL/SR (and sometimes R) by accident. Menus use the profile's select/back roles.
- **Highscores:** add a `DIFFICULTY_TV_FLICK` bit to the free upper bits so TV scores never mix with VR scores. Fix the `HANDEDNESS_IGNORE`/`FORCE_RIGHT` collision (CLAUDE.md finding #2) first, so the bit layout is settled before we add to it.

## 3. Test strategy (the agent works headless; the user has the hardware)

| Tier | What | Runs where | Tooling |
|---|---|---|---|
| **T0 static** | `--headless --import` succeeds. No new parse errors. The typed-GDScript warnings already in use apply to new files. | Agent | Godot 4.7.2 binary |
| **T1 unit** | AttitudeFilter, FlickDetector, FlickJudge, the time↔z maths, SaberInput edge detection, device assignment | Agent | **GdUnit4 6.2.x** (supports 4.5–4.7.1, run against 4.7.2 in Phase 1). Its CLI runner needs `--ignoreHeadlessMode`; that's safe because these suites don't call `simulate_*`. |
| **T2 trace replay** | **Real Joy-Con recordings** from the user's hardware, stored in `test/fixtures/joycon/*.jsonl`, replayed through `ReplaySaberInput`. Personal or copyrighted data (the song session and its map) lives in the gitignored `test/fixtures/local/`; tests that need it skip when it's absent. `tools/flick_lab/flick_lab.py` is the reference harness. Assert direction accuracy, timing error, false-positive rate, and drift while still. | Agent | The Phase 0 recorder produces *labelled* traces: it prompts "flick ↓ on the click" 8 directions × N times, so the labels come from the prompts. |
| **T3 headless gameplay** | Boot `BeepSaber_Game.tscn` headless, force `input_mode=bot`, and play the bundled `TheFatRat_Timelapse/EasyStandard` for 30–60 s in real time (§1.5). The perfect bot must get 0 misses. The wrong-direction bot must get 0 cuts. The bot with recoils must get 0 bad cuts. VR-path regression: the sim provider boots with no script errors. | Agent | GdUnit4 scene runner or a plain `-s` test script with a hard timeout. Judge results from the JUnit report and the log, because Godot's exit code is unreliable in headless mode. |
| **T4 visual smoke** (optional) | Screenshots of the TV camera, HUD and menus | Agent, only if Xvfb and lavapipe/OpenGL are installable in the container | `--rendering-driver opengl3` under Xvfb. The agent inspects the images. |
| **H hardware acceptance** | A per-phase checklist run on the TV box with the Joy-Cons. Short reports or new traces get committed back. | User | §5 |

All tiers run with one command, `test/run_tests.sh`. The agent runs it before every push and reports the result in the PR. No hosted CI: it's optional and was dropped (12 Dec 2026).

Workflow: each phase is a branch `tv/pN-<name>` with a PR into `godot-4-port`. The agent pushes code once `test/run_tests.sh` passes. The user pulls it, runs the H checklist, and posts results or traces. A phase merges only when `test/run_tests.sh` and H are both green.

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

Status (12 Dec 2026): **right hand passed, left hand needs a re-record.** Results are in §1a/§1b; 7 traces are committed, and the song session is kept locally only (`test/fixtures/local/`, gitignored). Remaining H0 item: re-record left-hand slashes and streams with Bluetooth audio off (§1a). Also re-record the right-hand streams if you like, now that the probe counts in properly.

Exit: two separate devices, both reporting `has_joy_motion_sensors == true`, a sensor rate of at least 60 Hz, a documented button map, and at least 3 labelled trace files. If this fails, fallback options: a GDExtension that reads `hid-nintendo` evdev directly, or a small DSU/cemuhook bridge. Decide on one before Phase 3.

### Phase 1: Engine upgrade and test harness
- Bump `config/features` to 4.7 and re-import. Fix the `uid://` warnings by re-saving the affected scenes. Remove the inert `3d/physics_engine="Bullet"`. Update the README and BUILDNOTES (Godot 4.7.2, vendors plugin ≥ v4.3.1).
- Add GdUnit4 under `addons/gdUnit4`, `test/`, `test/run_tests.sh`, and the T3 boot smoke test.
- Fix CLAUDE.md finding #1 (the dangling `_on_right_controller_button_pressed` connection).

Agent tests: T0, T3-boot.
H: open the project in Godot 4.7.x on the TV box; it imports without new errors and plays the bundled song in desktop (non-VR) mode.
Exit: `test/run_tests.sh` green.

### Phase 2: `SaberInput` refactor (no behaviour change)
- `SaberInput`, `XRSaberInput`, `SimSaberInput`.
- Retype `LightSaber.controller`, `Cuttable.cut`/`BeepCube`/`ChainLink`/`Bomb`, `UIRaycast.controller`, and `vr.left/rightController`.
- Route pause through `pause_just_pressed()`.
- Add a `pause` InputMap action (Escape, joypad Start/+). Restore joypad events on `ui_*`.
- Fix finding #4 (`vr_slider` hand choice).

Agent tests: T1 for SaberInput edge logic, T3 boot with the sim provider, and a grep check that no gameplay file references `BeepSaberController` any more.

**Done (tv/p2-input).** As built:
- `game/scripts/input/`: `SaberInput` (Node3D, one per hand: pose = its transform, button edges, `movement_aabb`, rumble, `pause_just_pressed()`, `get_thumbstick()`), `SaberInputProvider` (base), `XRSaberInput`, `SimSaberInput`.
- Each hand holds an ordered provider list, and the **first active provider wins**. The XR provider is registered first and is active only while OpenXR tracks the controller. The simulator registers its own providers, active when not in VR. Phase 3 inserts the Joy-Con provider the same way. On handover, a button that's already held isn't reported as a fresh press.
- Scene: `XROrigin3D/LeftHand` and `RightHand` (SaberInput) now carry the sabers. `LeftXRController` and `RightXRController` are plain tracked XR nodes that the XR provider reads from.
- `vr.ui_controller()` replaces the never-set `dominantController` (finding #3). `vr_slider` uses it (finding #4). The simulator's duplicated button block is gone (finding #5).
- The `pause` action is Escape, joypad Start (+) and Back (−). `ui_accept` and the arrow actions have their joypad events back (A, D-pad, left stick). Space stays out of `ui_accept` because it's the simulator's duck key.
H: desktop mode still works: menus, a full song, pause/resume, left-handed mode.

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

**Built (tv/p3-joycon).**
- `game/scripts/input/`:
  - `AttitudeFilter` is the GDScript port of the flick_lab attitude code, plus `recenter()`.
  - `JoypadSource` is the device backend: live Input, or `TraceJoypadSource` for replaying probe JSONL.
  - `ControllerProfile` holds the blade axis, roles (`select`/`pause`/`recenter`), stick axes and Godot gyro calibration. The Joy-Con defaults come from the fixtures README.
  - `ControllerRegistry` is the autoload **`Controllers`**. It holds defaults, manual choices and hot-plug state, saved to `user://controllers.cfg`.
  - `MotionSaberInput` and `ReplaySaberInput`.
- **Pose:** the blade axis is rotated by the filter and pivots at a virtual wrist at camera + (±0.22, −0.3, −0.3). Hold the stick in for 0.5 s while pointing at the screen to recenter. The Settings "Recenter" button also recenters both hands.
- **Buttons:** ZL/ZR = select (the laser click), −/+ = pause, stick click = recenter. **While a song plays, only pause is reported** (`SaberInput.in_song`), so grip presses (SL, SR, L, R) do nothing.
- **Setup screen** (`game/ui/ControllerSetup`). A 2D overlay with keyboard, mouse and joypad focus navigation, opened in three ways: from Settings → "Controllers…", with F2, or automatically when motion controllers are connected but a hand is unassigned. It covers:
  - the device list, with a motion badge, the measured rate and a live gyro meter (non-motion devices are greyed out);
  - assigning a hand by pressing a button on the controller;
  - swap, reset to defaults, gyro calibration (Godot API, stored per device), aim calibration (point at the screen: the blade axis is levelled for your grip), and the input mode;
  - a warning when the Joy-Cons are merged (started without `run-tv.sh`).
- `Settings.input_mode`: `auto | motion | sim` (no `xr` option, since XR is abandoned).
- `run-tv.sh` sets the two SDL hints and runs an exported `OpenSaber.x86_64` next to it, or the project in Godot.
- Tests:
  - T1: the filter (9), the registry (9) and the motion provider (7).
  - T2 on the fixtures: in the ready stance (pointing at the screen), after a recenter at the start, the blade stays within 4.4°/3.5° of level and 4.8°/3.6° of the screen direction (L/R; gate 10°). Prompted slashes move the tip the prompted way on 39/40 per hand. Rest drift 0.22 °/min for R after 5 s of bias calibration (gate 3 °/min), matching flick_lab.
  - T3: boot with fake Joy-Cons. The hands switch to motion, − pauses, grip buttons don't, and the setup screen auto-opens and assigns by button.
- **Fixes after the first hardware test (H3):**
  - **Saber axis.** The "ready stance" recordings were the player **pointing both sabers at the screen**, not holding them upright. So the blade is the Joy-Con's long axis, device −Z (its top end), for both hands. Two pieces of data back this up. During that stance device Z is level to within 1° with the rail side up. And on the prompted singles, the tip velocity of a −Z saber (`w × (0,0,−1)`) points the prompted way on 39/40 slashes for each hand, with no yaw correction (a T2 test). An attempted "gravity sign fix" (13 Dec 2026) was wrong and has been reverted. SDL's accelerometer points up, but **Godot negates it** (`drivers/sdl/joypad_sdl.cpp`), so `get_joy_accelerometer()` points down at rest, as flick_lab assumed.
  - **Pointing axis.** The saber is tilted −48° inside the hand node (a VR grip offset), so mapping the device axis onto hand −Z made the saber sweep a cone when the controller rolled. Now the actual saber/laser axis (`SaberInput.pointing_axis()`) is mapped onto the device blade axis.
  - **Setup screen.** It was positioned off-screen (an anchor bug), and the only way to close it was the Done button. It now uses a full-window layout with a scrolling middle and buttons that stay visible; a test checks every button is inside a 960×540 window. It closes with Done, Esc, F2 or −/+.
  - **Recenter without the keyboard.** Press **Home** (right Joy-Con) or **Capture** (left) while pointing at the screen, or hold the stick in for 0.5 s. You get one buzz when it worked, or two weak buzzes if the saber points too steeply up or down. The setup screen also has Recenter (3-2-1) and **Calibrate aim** (point both at the screen and hold still; it levels the blade axis for your grip, then recenters). R on the keyboard and Settings → Recenter still work. When the controller is held still, recenter also resets tilt from gravity. Recentering is off while a song plays (only −/+ are live).
  - **Joy-Con A.** Positional button 1 now also counts as ui_accept, so the Nintendo A button confirms.
- Deferred: `BotSaberInput` moves to Phase 4, where the judge gives it something to test. The main-menu button is not added (Settings and F2 cover it). A Linux export preset can't place `run-tv.sh` next to the binary, so copy it there by hand.

### Phase 4: Flick detector and judge (the gameplay)
- `FlickDetector` (port of `tools/flick_lab`), `FlickJudge` (±300 ms window, sign recovery), the global `Settings.audio_latency_ms` (per output device, applied in all modes), `Cuttable.judge_flick()`, the `Scoreboard.note_cut` override, cut visuals, chains, misses, forced No Bombs and No Walls, and the TV highscore bit (after the Constants fix).

Agent tests:
- T1: detector state machine on synthetic signals; judge rules (window, wrong direction then right direction, recoil, stacks, one-saber, handedness).
- T2: the GDScript detector replays the committed fixtures and the local song session (skipped when absent). It must match or beat `tools/flick_lab` (right hand today: singles ≥ 38/40, streams ≥ 24/32, song ≥ 60 % hit), with ≤ 1 false flick per minute on the rest trace. Tune against the fixtures, not by guessing. Target for v1: song ≥ 80 % hit.
- T3: perfect, wrong-direction and recoil bots on Timelapse Easy.
H: play Timelapse Easy and one downloaded Normal or Hard map on the TV. Report whether misses felt fair, and record any session that felt wrong, using the probe's in-game record flag.

**Built (tv/p4-gestures).** In TV mode the sabers are gone from gameplay. Notes are cut by wrist gestures, and each gesture goes to the next notes of its hand's colour.
- **When TV mode is on:** a song starts with no headset while a motion controller drives a hand, or with input mode "motion". `TvPlay.active` is set for that song.
- **What changes in a TV song:**
  - Sabers are hidden and their collisions turned off.
  - Bombs and walls are removed.
  - The notes each hand would cut next are drawn 1.2× bigger ("targeted").
  - Notes are no longer auto-missed when they fly past MISS_Z. The judge decides hits and misses, with a far backstop.
- `game/scripts/input/FlickDetector.gd`: the flick_lab detector, ported. It runs on the hand's shared AttitudeFilter, so recentering helps gestures too.
- `game/scripts/tv/FlickJudge.gd`: the judge rules from §2.4, kept pure. Swing grouping and the centremost note come from flick_lab. When the judge decides a hand is upside down, `on_flip` rotates that controller's yaw by 180°.
- `game/scripts/tv/TvPlay.gd` connects it all:
  - It converts flick timestamps to song time.
  - Hits cut every note of the swing plus any chain links of its head. Cut pieces fly along the gesture direction, and the matching controller rumbles.
  - Score = timing (1.0 within ±50 ms, falling to 0.2 at ±300 ms) + angle + a fixed distance part, plus up to 100 % strength bonus (peak 6 to 16 rad/s).
  - Misses are declared 0.25 s after a window closes, because detection finishes only once the wrist slows down.
- **Global audio delay:**
  - `BeepSaber_Game.song_time()` = playback position + time since last mix − (`AudioServer.get_output_latency()` + `Settings.audio_offset_ms`). It drives note spawning in **all** modes and gesture judging.
  - The latency reported by the driver follows the output device: Bluetooth earbuds measured 0.24 s and a wired headset 0.05 s.
  - The offset is in Settings ("Audio delay offset (ms)"). The calibration screen is Phase 6.
- **Highscores:** the `DIFFICULTY_TV_GESTURES` bit (0x4000000) is added, and the bombs bit is never set in TV mode. CLAUDE.md finding #2 is fixed: `HANDEDNESS_IGNORE` now has both handedness bits, so it no longer equals `FORCE_RIGHT`.
- **Fix to an existing bug:** `Utils.custom_thread_call/wait` now take a lock around their bookkeeping. Map loading starts threads from several threads at once, and the unlocked array occasionally returned null, so a map failed to load (about 1 in 3 full test runs).
- **Tests:**
  - T1 detector (6): directions, peak, threshold, stream split, yaw feedback.
  - T1 judge (12): window, wind-up, recoil, expiry, hands/any-hand, dots, ±45°, stack centremost, slider middle, opposite directions, flip, left/right not mirrored.
  - T2 GDScript on the fixtures:
    - singles 39/40 L, 39/40 R, 38/40 R (earlier session);
    - streams 30/32 L, 27/32 R;
    - local song 211/256 R (82 %) and 224/273 L (82 %), the same as flick_lab or better;
    - no false flicks at rest.
  - T3 bots on Timelapse Easy (20 s, 17 swings), plus checks that the audio offset shifts song time and that upcoming notes are highlighted:
    - perfect bot: 17/17, no misses;
    - 90°-off bot: 0 hits;
    - fully mirrored bot: recovered by flips;
    - wind-up + 200 ms late + recoil bot: 17/17, no misses.
- **Startup fix (after H4):** the game started with the menu and results panel together, and the sabers frozen. Launching the project without the editor doesn't refresh Godot's `class_name` cache, so the scripts that use the new Phase 4 classes (`Scoreboard`, `HighscoreTable`, the main game script) failed to compile. `run-tv.sh` now re-imports when any script or scene is newer than `.godot/global_script_class_cache.cfg`. Reproduced by removing the classes from the cache: launching directly fails, and `run-tv.sh` re-imports once and then starts cleanly. A boot test for this comes in Phase 5.
- **Fixes after the second H4 run (13 Dec 2026):** the game "still played with sabers" and the gyro had regressed.
  - **Saber yaw:** `FlickDetector` wrote its yaw self-correction, and the judge's up/down flips, into the hand's shared `AttitudeFilter`. Replaying the song recording, that turned the visible saber by up to 180°, with 130–150 jumps of more than 5° per 0.1 s. The correction is now private to the detector (`yaw_corr`, reset on recenter and at the start of each song). The filter's yaw changes only on recenter (T2 regression test). Gesture accuracy is unchanged (211/256 R, 224/273 L). Dropping the correction entirely would have cost 7–8 points (74–75 %).
  - **Hilts:** `LightSaber._hide()` only retracts the blade, and its Show/Hide animations key `visible`. TV songs now hide each hand node, so no saber or hilt is shown (T3).
  - **Log lines:** `TV mode: gesture judging ON for '<song>' …` when a song starts, a summary (hits, misses, flicks, flips) when it ends, or `TV mode: OFF (sabers) - <reason>`.
- **H4 feedback, third run (13 Dec 2026). NEXT SESSION STARTS HERE.**
  - Gestures work decently when the slash is exactly on time, but badly when it's off-beat, **especially early**.
  - In the user's words: "when you slash early, it either waits for the note to arrive, then vibrates and slashes, or it doesn't slash at all. You should be able to slash early, and it will register immediately. The current implementation feels disconnected because of the delay between swinging, and the slash being registered."
  - **Goal:** the cut, its feedback (pieces and rumble) and the score happen at the moment of the swing, not when the note arrives. An early slash still counts, for fewer points.
  - **Suspected causes, to verify first:**
    1. **Late emission.** `FlickDetector` reports a flick only when |ω| falls below `off_threshold` (3 rad/s), at the end of the movement, not at its peak. A follow-through or slow return keeps |ω| above 3 and delays the cut, sometimes until the note arrives. Measure emit time minus peak time on the fixtures and the song recording.
    2. **Early window too small.** A flick more than 300 ms before the note has no candidate and is dropped silently ("doesn't slash at all"). Consider a larger early window for the *next* unjudged swing of that hand (e.g. up to 1 beat or about 600 ms, scored lower), and whether a stray motion may then cut a note too early.
    3. **Feedback only on a judged hit.** Rumble and cut pieces only follow a judged hit. Consider instant feedback for any detected flick (a light buzz) plus the cut when it matches.
  - **Fix direction:** commit a flick as soon as its peak is known and its direction is stable (e.g. |ω| has dropped about 30 % below the peak, or a fixed 40–60 ms after the peak), not when the motion ends. Judge it at once, and cut a target that is not spawned yet as soon as it appears.
  - **Gates:** keep T2 at its current level (singles ≥95 %, streams ≥80 %, song ≥78 %). Add a T2 metric for swing-to-cut latency (target: median under 60 ms after the peak), and a T3 bot that slashes 250 ms and 450 ms early, then asserts that the cut happens within a frame of the flick.
  - Phase 5 (flat menus) waits until this is fixed and checked on the TV.
- **Not yet:**
  - Chains are cut only through their head note.
  - 360°/90° lane rotation maps are judged in screen space, ignoring lane rotation.
  - Phase 6 stretch: bombs, walls, and judging each note of a multi-note swing.

### Phase 5: Flat, controller-navigable menus (VR dropped)

**Why.** Each menu today is a 2D panel drawn onto a quad in the 3D scene and clicked with a saber laser pointer. Joy-Cons only give orientation, and gameplay no longer uses sabers (Phase 4), so the pointer and the visible saber hilts don't fit. The H4 screenshot (13 Dec 2026) showed the hilts frozen in their default pose, plus the results panel's placeholder text in front of the menu. That was a separate bug, a stale class cache (fixed in `run-tv.sh`, see Phase 4). The new menus are flat 2D screens like Beat Saber's menus, simplified, and driven entirely by the controller.

**Decisions (13 Dec 2026)**
- **VR support is dropped in this phase.** The 3D canvases, UI raycasts, VR keyboards, VR sliders and the in-world results/pause panels are deleted, and OpenXR is no longer started (`xr/openxr/enabled=false`). Removing the remaining XR code is Phase 8.
- **Holding:** one Joy-Con **vertical**, as during play. Either hand can navigate.
  - Stick: move focus, auto-repeating after 0.4 s, then every 0.08 s.
  - **A** confirms and **B** goes back. On the left Joy-Con, which has no A or B, the d-pad buttons in the same positions do it: **→ confirms** and **↓ goes back**.
  - **−/+** pauses during a song; that is unchanged.
  - Keyboard arrows/Enter/Esc and the mouse also work.
- **Text entry** (song search, BeatSaver search, highscore name) uses the **physical keyboard** for now. A controller keyboard can come later.
- **Look:** simplified Beat Saber, with the current colours and fonts. 1080p-first, and it must also fit 960×540.
- **No sabers in menus.** Hilts and pointer lasers are hidden whenever no song is playing.

**Screens.** A top tab bar (Songs · Download · Settings) is reachable by pushing the stick up from any screen.
1. **Songs**, in three columns.
   - Left: a **highscores side panel** for the selected song and difficulty, using the TV-gestures table (Phase 4).
   - Centre: the playlist tabs, a search field (typing anywhere on this screen goes there) and the song list.
   - Right: the details. Cover, title, artist, mapper, BPM and length, then the **difficulty tabs**, a compact modifiers row (Health, Speed, Arrows off, Handedness), Favourite, and a large **Play** button. Delete sits behind a confirm dialog.
   - Moving through the list plays the song preview, as it does now.
2. **Download** (BeatSaver), the second side screen.
   - Search field (keyboard) and sort tabs (Latest, Rating, Plays).
   - A results list with a cover, title, mapper, difficulties and rating.
   - A **Download** button with progress. Afterwards the song appears in Songs with nothing to refresh by hand.
   - BeatSage and YouTube auto-mapping are **left out of the new menus** (their code stays until Phase 8). The LAN upload URL is shown as a footer line.
3. **Settings:** a single scrolling, grouped list (Gameplay, Audio including the audio delay offset, Visuals, Controllers…, Recenter, Licenses).
   - Settings only the sabers used (claws, saber size/thickness) are hidden.
   - The Controllers… entry opens the existing setup screen, restyled.
4. **Pause** overlay: Resume, Restart and Menu. Resume runs a 2D 3-2-1 countdown.
5. **Results:** grade, percent, score, record, hits and misses, and full-combo and new-record badges. Then Retry or Continue.
   - On a new highscore, a name field (physical keyboard, pre-filled with the last name used) and recent-name chips appear before Continue.
   - The screen is only ever shown by the game state, with real values (regression test).

**Structure**
- `game/ui/flat/`:
  - `FlatUI.tscn` is a CanvasLayer holding a `ScreenStack` (push/pop, restores the last focus on back).
  - One scene per screen.
  - A shared `Theme`.
  - `MenuNav` turns the stick and button roles from `Controllers` into `ui_*` actions with auto-repeat.
- Non-UI logic moves out of the old panels into testable classes:
  - `SongLibrary`: playlists, sorting, favourites, search filter, delete (now in `BeepSaberMainMenu.gd`).
  - `BeatSaverClient`: query, parse, download and unzip (now in `BeatSaverPanel.gd`).
- Game states call `ui.show(screen)` instead of toggling about a dozen 3D canvases. The HUD (score, multiplier, percent) stays in the 3D world until Phase 6 adds the TV HUD.

**PRs**
- **5a:** framework, `MenuNav`, Songs with the highscores panel, pause, results and name entry; remove the 3D menus and VR start-up.
- **5b:** Download, Settings, licenses and restyling the controller setup screen; delete the old panel scenes.

**Agent tests**
- **T1**
  - `SongLibrary` on bundled and fixture maps: sorting, playlists, favourites, the search filter.
  - `BeatSaverClient` against recorded API JSON and a small zip, with no network.
  - `MenuNav` repeat timing and the left Joy-Con d-pad mapping.
- **T3**, driven only by simulated Joy-Con stick and button events:
  - boot, then Songs with the first song focused;
  - move to the second song, switch difficulty and press Play, and the song starts;
  - − pauses, then Resume and the countdown;
  - end the song, the results show real values, then Continue;
  - set a new highscore and enter a name with key events;
  - open Download with a stubbed client, search, download, and the song appears in Songs;
  - toggle a setting.
- **Every screen:**
  - all visible controls can be reached by walking the focus graph with ui_up/down/left/right from the default focus;
  - every control lies inside both 960×540 and 1920×1080;
  - Back always leads back to Songs.
- **Boot guard** in `test/run_tests.sh`. Start the game headless for 120 frames and fail on any `SCRIPT ERROR`. A second run does the same against a deliberately stale class cache through `run-tv.sh`. Today's startup bug was in neither check.

**H5 (user, Joy-Cons only, keyboard only for typing):**
1. Browse, search, switch playlist and difficulty, and play.
2. Pause and resume.
3. Results and name entry.
4. Download a song from BeatSaver and play it.
5. Change a setting.
6. Re-run the controller setup.

### Phase 6: TV presentation and latency
- `TVCamera` (third-person framing, like SpectatorWindow) and a CanvasLayer HUD.
- Latency calibration screen for `Settings.audio_latency_ms` (§2.4): flick or press to a metronome and store the median offset for the current audio output. Results screens offer the session's measured offset. Tell the user to enable the TV's Game Mode.
- Sensitivity and threshold settings, left-handed swap, battery and low-signal warnings if SDL exposes them.

Agent tests: T3 with a non-zero offset (the bot is delayed by the offset and must still get 0 misses), headless Linux export (`--export-release "Linux/X11"`), and optional T4 screenshots.
H: a full session on the TV, menu to results, without touching the keyboard.

### Phase 7: Stretch goals
- Lane-aware pointing: use the pivot pose to pick a lane, which brings back bombs.
- Lean and duck walls on the left stick.
- A per-direction sensitivity editor.
- Multi-block swings: judge every note of a stack, slider or curved swing, instead of only the centremost one (§2.4).
- Re-evaluate Godot 4.8 or 4.8.1. Phase 0 fact #3 (one sample per frame) may change; a per-sample event API would improve the detector.

### Phase 8: Remove the remaining XR code
- Phase 5 drops VR support and its menus. What's left is to delete the rest of the OpenXR/Quest paths: `XRSaberInput`, the OQ_Toolkit XR parts and the `vr` autoload, `MixedReality`, the vendors plugin setup, and the Quest export preset. This shrinks the codebase and the input abstraction.

## 5. Risks

| Risk | Likelihood | Mitigation |
|---|---|---|
| hidraw permissions, joycond or Steam stop SDL from seeing the gyro | Medium | Phase 0 checklist, udev rule documented in README, `run-tv.sh` checks and warns |
| The motion API is experimental and changes in 4.8 | Medium | Every engine call sits behind `JoyConSaberInput`, pinned to 4.7.2 |
| Recoils cause wrong-direction cuts in fast streams | Medium | The judge waits for a matching flick before penalising (§2.4), and the T2/T3 recoil tests cover it |
| TV, HDMI and Bluetooth latency of 50–150 ms | High | Calibration offset (Phase 5); timing is judged at the peak time |
| Sample loss at low frame rates | Low–medium | Accumulated-direction detector, and physics/main loop held at ≥60 Hz in TV mode |
| Leftover XR code rots | Accepted | VR dropped in Phase 5. The remaining code is deleted in Phase 8, and boot tests keep it compiling until then |
| Players hitting the TV or people nearby | Real | Tell players to wear the wrist straps; show a "clear space" notice on first launch |
