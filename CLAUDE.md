# CLAUDE.md

Guidance for Claude Code (and humans) working on this fork of **Open Saber Plus**.
The fork's goal is to **re-tool input so the game plays on a TV without a VR headset.**
Most of this file is a code review of the input pipeline, written with that goal in mind.

> Line numbers are from commit `9828627` (branch `godot-4-port`). Check them against the current code before you rely on them.

---

## 1. Project facts

| | |
|---|---|
| Engine | Godot **4.6** (`config/features="4.6"`, BUILDNOTES.txt). README still says 4.3, which is out of date. |
| XR | OpenXR (`[xr] openxr/enabled=true`), Meta vendors plugin v4, hand tracking on, passthrough on. WebXR path in `game/scripts/webxr/`. |
| Main scene | `res://game/BeepSaber_Game.tscn` (root node `BeepSaber`, script `game/BeepSaber_Game.gd`) |
| Renderer | `mobile` |
| Physics | `common/physics_fps=72`. In VR, `vr_autoload.gd` raises physics ticks to the headset's maximum refresh rate. `3d/physics_engine="Bullet"` is a Godot 3 leftover and does nothing in Godot 4. |
| Upstream | Fork of arpruss' Open Saber Plus, which forks NeoSpark314's BeepSaber. `OQ_Toolkit/` is a partly ported Godot-3 Oculus Quest Toolkit. Expect dead code in it. |
| Autoloads | `Constants`, `Utils`, `MixedReality`, `Scoreboard`, `Settings`, `vr` (OQ_Toolkit/vr_autoload.gd), `Highscores`, `PlayCount`, `StopwatchFactory`, `UI_AudioEngine`, `GlobalReferences` |

Android build: Project > Install Android build template, then copy `android_build_src_main_AndroidManifest.xml` to `android/build/src/main/AndroidManifest.xml`.

Running without a headset already works. If OpenXR fails to initialise, `vr.inVR == false`, and `BeepSaber_Game._ready()` (l.238) adds `Feature_VRSimulator.tscn` under the `XROrigin3D`. That keyboard/mouse simulator is the closest thing to a "TV mode" today (see §3.6).

Validate GDScript with `godot --headless --check-only` or the ARGOS `argos_check` tool. The project enables typed-GDScript warnings (`untyped_declaration`, `unsafe_*`), so keep new code statically typed.

---

## 2. Scene graph relevant to input

```
BeepSaber (Node3D, BeepSaber_Game.gd)
├─ SpectatorWindow (Window, separate OS window, Camera3D cull_mask=2 "Desktop"; disabled on Android/Web)
├─ XROrigin3D  (z = 1)
│  ├─ XRCamera3D  (cull_mask=1 "VR", y=1.8)
│  │  ├─ PlayerHead (Area3D, small sphere r≈0.07)  → wall/obstacle detection
│  │  └─ VRGoggles (layer 2, visible only to the spectator camera)
│  ├─ LeftController  (XRController3D + BeepSaberController.gd, tracker=left_hand,  pose=aim)
│  │  └─ LeftLightSaber (Area3D, LightSaber.gd, type=0)
│  │     ├─ RayCast3D (floor burn marks)
│  │     ├─ SwingableRayCast  → emits area_collided → LightSaber._handle_area_collided
│  │     └─ UIRaycast (menu laser pointer, controller=../..)
│  └─ RightController (same, tracker=right_hand, type=1)
├─ Track (spawned notes, bombs, walls, arcs, chains)
├─ *_Canvas (OQ_UI2DCanvas: 2D Controls rendered into SubViewports on quads in 3D space)
└─ Keyboard_* (OQ_UI2DKeyboard: in-world virtual keyboards)
```

Game flow is a state object swapped by `_transition_game_state()` (`game/scripts/GameState/*.gd`). Each state's `_ready()` shows/hides canvases and sabers and turns swing casts and UI raycasts on or off. Only `Playing` has per-frame logic.

---

## 3. Input pipeline: how it works today

Input reaches gameplay through **four separate channels**. A TV port has to replace or feed each one.

### 3.1 Buttons: `game/scripts/BeepSaberController.gd`
- `extends XRController3D`. Each physics tick it polls OpenXR actions with `is_button_pressed()` (l.58–61): `ax_button`, `by_button`, `trigger` or `select_button`, `menu_button`.
- It stores current and last-frame booleans and exposes `*_pressed / *_just_pressed / *_just_released` for `ax`, `by`, `trigger`, `menu`.
- Polling only happens while `get_is_active()` is true (l.89+). With no XR tracker the fields never change, unless someone else writes to them (the simulator does).
- It also owns **`movement_aabb`**, which grows with the controller's global position every tick while the game is unpaused. Scoring uses it (§3.3).
- It also owns **haptics**: `simple_rumble()` → `trigger_haptic_pulse("haptic", …)`.

Consumers of the buttons (this is the complete list, from grepping the repo):

| Where | What |
|---|---|
| `GameState/Playing.gd:45` | **Pause** = *left* controller `by_just_pressed()` or `menu_just_pressed()` |
| `BeepSaber_Game.gd:171-177` | Extend/sheathe a saber with `ax`/`by` while no song is playing |
| `UIRaycast.gd:35` | Menu click = `trigger_just_pressed/released` of the owning controller |
| `vr_slider.gd:45-52` | Menu list scrolling: *right* controller trigger-drag (pitch + height) or `get_vector2("primary")` thumbstick |
| `OQ_UI2DNotificationWindow.gd:16` | Dismiss with `ax_just_pressed()` on either hand |

### 3.2 Pose: what actually swings the saber
- Each saber is a **child of its XRController3D**, so the saber's transform is the controller's tracked `aim` pose, plus `offset_pos/rot`, the user setting `*_saber_offset_*`, and `second_extra_offset_rot` (-45° when the profile is `khr/simple_controller`, i.e. hand tracking; see `_on_*_controller_profile_changed`).
- `LightSaber.gd:16`: `controller := get_parent() as BeepSaberController`. **This is a hard type coupling.** If you re-parent the saber under anything else, `as` silently returns `null`, and `_handle_area_collided` crashes on `controller.simple_rumble`.

### 3.3 Hit detection and scoring: physics-driven, needs real motion
1. `SwingableRayCast` (child of the saber) keeps N=8 rays along the blade. Each physics tick it casts each ray from its **previous world position to its current one**, so a fast swing is swept between ticks. Sweeps shorter than `MIN_SWEPT_LENGTH_THRESHOLD = 0.035` m are skipped. Any `Area3D` hit emits `area_collided`.
2. `LightSaber._handle_area_collided` (l.223) computes:
   - `controller_speed = (saber_end - saber_end_past) / last_dt`: the blade tip's velocity over one tick
   - `cutplane` from controller origin, tip now, and tip last tick (corrected for track speed)
   - then calls `Cuttable.cut(saber, speed, plane, controller)`.
3. `BeepCube.cut` (l.~135):
   - **Direction gate:** `dot(cube_up, -cut_dir_xy)` has to exceed **0.7** (about ±45°). Below that, `cut_angle_accuracy == 0` and `Scoreboard.note_cut` records **"bad angle"**, a miss with a health penalty. Dots, and maps with arrows disabled, skip this check.
   - Correct saber colour is required unless `Map.one_saber` or `Settings.handedness != 0`.
   - `cut_distance_accuracy` measures how close the cut plane passes to the cube centre.
   - `beat_accuracy` comes from the cube's world z when cut (best at z≈0, which is 1 m in front of a recentred player at z=1).
   - `travel_distance_factor` comes from `controller.movement_aabb` (needs more than 0.5 m of travel since the last cut for any bonus), then `reset_movement_aabb()`.
4. **`Settings.swing_scoring` defaults to `true`** (Settings.gd l.241). In that mode `LightSaber` logs blade-pointing history every tick (`_update_history`, a 300-entry ring). Score is then based on **pre-swing angle (target 100°)** and **follow-through angle (target 60°)** of blade *rotation*, settled 200 ms after the cut. Any input that only translates the saber, or flicks it over a few degrees, will score badly in this mode.
5. Bombs: any contact is a bad cut. Chains: right colour is enough. Arcs: visual only, magnet starts when the head cube is cut.

### 3.4 Head / body: walls
- `PlayerHead` Area3D on the camera: `area_entered` with group `wall` sets `_in_wall`, which drains health, ducks the music, and rumbles. Dodging walls means **moving the camera**.
- `recenter()` (l.475) yaws and translates the origin so the camera ends up at (0, y, 1). It runs on `vr.pose_recentered` and at startup.

### 3.5 Menus: 3D laser pointer into SubViewports
- All UI (main menu, settings, BeatSaver/BeatSage/YouTube panels, pause, end score, name selector, keyboards) is a 2D `Control` re-parented at runtime into an `OQ_UI2DCanvas` SubViewport and shown on a quad in the world.
- `UIRaycast` (on each saber) raycasts 3 m, and `helper_UIArea.gd` turns the hit point into a synthetic `InputEventMouseMotion` / `InputEventMouseButton` that it `push_input`s into that viewport. **Nothing else navigates menus.** There is no focus navigation, and no joypad or `ui_*` handling in game code.
- Only one laser is active, chosen by `Settings.left_handed` (`BeepSaber_Game.on_settings_changed`).
- `OQ_UI2DCanvas._input` (l.30) forwards **every** `InputEventKey` into **every** canvas viewport, including hidden ones. The virtual keyboards inject keys with `Input.parse_input_event`, so they reach all canvases too, and the right one only reacts because it holds focus.
- `project.godot [input]` **redefines `ui_accept/left/right/up/down/end` with keyboard events only**. That replaces Godot's built-in defaults, so the stock joypad bindings (D-pad, A button) for `ui_*` are **gone**.

### 3.6 Desktop simulator: `OQ_Toolkit/OQ_ARVROrigin/scripts/Feature_VRSimulator.gd`
- Ctrl or Alt + WASD / right-drag moves the left or right "controller" (actually Node3Ds parented to the camera, copied onto the XRControllers). Space = duck. Shift = fly. LMB/0 = trigger, 7 = B/Y, 1 = A/X. R = reset.
- It writes straight into `vr.leftController.trigger/ax/by` and `*_last_frame`. **Both hands get identical button state.** `menu` is never set, but pause still works because B/Y on the left hand also pauses.
- It's fine for debugging, but you can't play with it: you can't make a timed ±45° directional flick with keyboard rotation.

---

## 4. Findings (bugs / smells that matter for the port)

| # | Severity | Where | Issue |
|---|---|---|---|
| 1 | **Bug** | `BeepSaber_Game.tscn:329` | Connects `RightController.button_pressed` → `_on_right_controller_button_pressed`, but **that method doesn't exist** in `BeepSaber_Game.gd`. Godot reports an error, either at scene load or the first time a right-controller button fires. Delete the connection or implement the method. |
| 2 | **Bug** | `Constants.gd:67-68` | `DIFFICULTY_HANDEDNESS_IGNORE == DIFFICULTY_HANDEDNESS_FORCE_RIGHT == 0x800000`, so highscore/difficulty keys can't tell "Ignore Side" from "Right Only". It probably should be `0x400000\|0x800000`. Check how the bits are packed before changing it, because existing saved highscore keys would shift. |
| 3 | Smell | `vr_autoload.gd:140-141` | `dominantController/nonDominantController` are initialised from `null` at autoload time, and `set_dominant_controller_left()` is never called, so both are always `null`. Unused today. Either delete them or make them the single "which hand drives UI" source. |
| 4 | Smell | `vr_slider.gd` | Hard-codes `vr.rightController`, ignoring `Settings.left_handed`. Scrolling also uses controller *pitch and height* as the drag axis, which has no equivalent off-headset. |
| 5 | Smell | `Feature_VRSimulator.gd:116-128` | The `*_last_frame` assignment block is duplicated verbatim. Harmless, but it shows nobody owns this file. |
| 6 | Coupling | `LightSaber.gd:16`, `Cuttable.cut(..., controller: BeepSaberController)`, `BeepCube.cut`, `UIRaycast.controller` | Gameplay asks the **XR node** for buttons, motion volume and haptics. The game has no input abstraction, which is the main obstacle to the port. |
| 7 | Coupling | `MixedReality.gd` | Uses absolute `/root/BeepSaber/...` node paths. Fragile if you restructure the scene for a TV camera rig. |
| 8 | Timing | `BeepSaber` `_physics_process` runs before its children's | Game logic reads controller state that was updated on the previous tick, which adds one tick of latency. That's harmless at 72–120 Hz. Don't "fix" it by reading in `_process`, because the swept raycasts and history are tick-based. |
| 9 | Perf | `OQ_UI2DCanvas._process` | Toggles collision on every canvas every frame. Fine, but worth knowing if you add a 2D overlay mode. |

---

## 5. Re-tooling for TV: recommended plan

### 5.1 Decide the play model first

"Playable on a TV" can mean two very different input models. The current scoring code favours the first.

**A. Pose-driven (keeps the real game feel).** Something supplies a 3D pose for each hand every physics tick, and the existing collision and scoring run unchanged. Candidate sources, roughly from best to worst fidelity:
1. **SteamVR/OpenXR controllers with base stations and no HMD.** Possible through SteamVR null-driver / `requireHmd=false` hacks. Godot still sees OpenXR controllers, so almost no code changes, but the setup is fragile and PC-only.
2. **Joypad gyro + accelerometer** (DualSense, DualShock 4, Switch Pro, Joy-Con). **Godot 4.7** added `Input.set_joy_motion_sensors_enabled / get_joy_gyroscope / get_joy_accelerometer / get_joy_gravity` (marked *experimental*). **This project is on 4.6, which doesn't have them**, so you'd upgrade to 4.7 or use a GDExtension. Gyro gives good *orientation* and drifts on *position*. The good fit is "saber pivots around a fixed virtual wrist": swing scoring is rotation-based (§3.3.4) and the direction gate only needs tip velocity, so orientation-only input still scores well.
3. Phone as controller (WebSocket streaming of device orientation) or Wiimote/IR. Orientation-only, same "pivot" model.
4. Webcam pose estimation (e.g. MediaPipe). Gives position and dodging, but latency (usually 50–100 ms or more) and jitter hurt rhythm timing.

**B. Discrete (gamepad/keyboard rhythm-game mode).** Buttons or stick flicks choose a direction, and the game resolves the nearest note in a timing window. This is reliable and cheap, and needs **a new judging path**, because the physics path can't produce the required ±45° swept cut on its own. You can either:
- *synthesise a swing*: on a flick, tween the saber through the target cube along the flick direction over 2–3 physics ticks, with a large enough rotation that `SwingableRayCast` sweeps it and swing scoring sees a pre-swing and follow-through. Little new code, but it's hacky, timing depends on tick rate, and note selection is awkward.
- or (preferred) *judge directly*: add `Cuttable.judge(direction: Vector2, hand: int, time_offset: float)` that computes `beat_accuracy` from time error and `cut_angle_accuracy` from the flick direction, then calls `Scoreboard.note_cut` with `swing_scoring` forced off (or a TV-specific scoring branch), and plays `_start_cut_pieces` with a plane built from the flick direction.

A and B can coexist behind the same abstraction (§5.2). A good first milestone is **B plus a gyro-pivot option of A**.

### 5.2 Introduce an input abstraction (do this before adding any device)

Move device handling out of `XRController3D` into a provider interface, so gameplay never touches XR types:

```gdscript
# game/scripts/input/SaberInput.gd
class_name SaberInput extends Node3D   # its global_transform IS the hand pose
# buttons (same API as BeepSaberController today, so call sites barely change)
func trigger_pressed() -> bool / trigger_just_pressed() / ... ax_* / by_* / menu_*
func pause_just_pressed() -> bool              # replaces "left by/menu" special case
var movement_aabb: AABB; func reset_movement_aabb()
func simple_rumble(intensity: float, duration: float) -> void
func is_simple_rumbling() -> bool
func ui_pointer() -> Variant                   # optional: 3D ray, 2D cursor, or null (focus nav)
```

Implementations:
- `XRSaberInput`: wraps today's `BeepSaberController` logic. Either keep it on the `XRController3D` or make it a child that copies the controller's transform. Haptics go through `trigger_haptic_pulse`.
- `SimSaberInput`: replaces the duplicated writes in `Feature_VRSimulator`.
- `GyroSaberInput` / `GamepadSaberInput`: Godot `Input` joypad API. Haptics through `Input.start_joy_vibration(device, weak, strong, duration)`.

Then:
1. Change the type of `LightSaber.controller`, `Cuttable.cut(... controller)`, `BeepCube.cut`, `ChainLink.cut`, `Bomb.cut`, `UIRaycast.controller`, and `vr.left/rightController` to `SaberInput`.
2. Re-parent the sabers under the `SaberInput` nodes. With XR, the input node follows the XRController3D. Without XR, it's driven by the provider.
3. Pick the provider at startup in `BeepSaber_Game._ready()`, where the simulator is added today (l.238). Base the choice on `vr.inVR` plus a new `Settings.input_mode`, and add the setting to `Settings.gd` (follow the existing `set_and_emit` pattern) and `settings_Panel`.
4. Route pause through `pause_just_pressed()` on *either* hand, and also an InputMap action `pause` bound to joypad Start and Escape.

### 5.3 Camera and body on a TV

- With `use_xr=false`, `XRCamera3D` renders as a normal Camera3D at the origin's height. For a TV, add a dedicated `TVCamera` (Camera3D, `current=true` when not in VR) with a wider FOV, placed slightly above and behind the player. It needs `cull_mask` = layers 1+2 if you want the goggles/avatar, or just 1. `SpectatorWindow`'s camera transform is a ready-made third-person framing to copy, but `SpectatorWindow` itself is a separate OS window and is disabled on Android, so it **isn't** a solution for Android TV.
- Walls need a head. Either drive `XRCamera3D`/`PlayerHead` with a stick or shoulder buttons (lean left/right, duck), or add a TV option that ignores obstacles. The simulator's duck (`Space` → `player_height * 0.4`) is the pattern to copy.
- The in-world HUD (`Multiplier_Label`, `Point_Label`, `Percent_Indicator`) is placed for a headset. On TV, consider a CanvasLayer HUD like `SpectatorWindow.on_scoreboard_update`.

### 5.4 Menus on a TV

Choose one:
1. **Virtual cursor** (smallest change). A `SaberInput.ui_pointer()` driven by the left stick moves a hit point over the active canvas. Reuse `helper_UIArea.ui_raycast_hit_event(pos, click, release)` unchanged, with A = click. Map the right stick to `vr_slider` scrolling (decouple it from `vr.rightController` first; finding #4).
2. **Native 2D UI** (best TV UX). When not in VR, re-parent each canvas's `ui_control` into a `CanvasLayer` instead of the SubViewport, set `focus_mode` and focus neighbours, `grab_focus()` on state entry, and restore joypad events on `ui_accept/ui_cancel/ui_up/down/left/right` in `project.godot` (§3.5 last bullet). Watch for: the virtual keyboards (`OQ_UI2DKeyboard`) become unnecessary on PC but are still needed on Android TV, and `OQ_UI2DCanvas._input` key forwarding must not double-deliver keys.

Every menu is driven by GameState `_ready()` show/hide calls, so the focus logic belongs there: one "default focused control" per state.

### 5.5 Gotchas to remember

- Keep all new pose and judging logic in `_physics_process`. The swept raycasts, `history`, and `movement_aabb` assume a fixed tick. Outside VR the tick is 72 Hz (`physics_fps`), and on a 60 Hz TV, vsync is disabled in project settings. Decide whether TV mode should set `Engine.physics_ticks_per_second` to match the display.
- `beat_accuracy` uses the cube's **world z** (perfect at z≈0). If a TV rig moves the player or origin, keep the player at z≈1 or rework this into a time-based offset, as `LightSaber._handle_area_collided` already does for `saber_visual.hit(time_offset)`.
- Cubes only enable collision when `rz > -3` and count as missed at `rz > MISS_Z (2.5)`. A discrete judge should use the same window, or a time-based one, so it doesn't fight `on_miss()`.
- `Settings.handedness`, `Map.one_saber` and `Settings.left_handed` all change which hand is "correct" or "active". Test TV mode with every combination, including the one-saber maps.
- A large share of `OQ_Toolkit` is unported Godot 3 code. Don't assume a toolkit feature works just because the file exists.

---

## 6. Conventions

- GDScript 2, statically typed, `class_name` for anything referenced across files. Respect the `@warning_ignore` style already in use instead of disabling warnings project-wide.
- Settings: add a typed var with a setter that calls `set_and_emit(&"key", value)`, add a default in the defaults dictionary, and react in the relevant `on_settings_changed(key)` `match`.
- Game state changes go through `BeepSaber_Game._transition_game_state()`. Each state's `_ready()` must set the **full** visibility/enable set, because states don't undo each other.
- Commit with small, focused messages. Don't commit `.godot/` or export artefacts.
