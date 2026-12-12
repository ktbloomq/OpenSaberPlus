# Joy-Con probe (Phase 0)

A standalone Godot 4.7 tool that answers the question "can Godot see both Joy-Cons' gyros on this Linux box?". It also records the labelled traces that the Phase 3/4 tests replay. See `docs/TV_MODE_PLAN.md` §4, Phase 0.

| File | What it is |
|---|---|
| `run.sh` | Launcher. Sets `SDL_JOYSTICK_HIDAPI_COMBINE_JOY_CONS=0` and `SDL_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS=1`. `--no-hints` runs without them, for comparison. |
| `diagnose.sh` | Read-only system check: kernel driver, joycond/Steam, Bluetooth, hidraw permissions, udev rules. |
| `probe.gd` | Dashboard, recorder, `--report` and `--self-test`. |
| `trace_io.gd` | JSONL trace format v1. Phase 3 moves it into the game for `ReplaySaberInput`. |
| `analyze.py` | Trace analysis (stdlib Python): sample rate, drift, per-direction gyro signature, timing, direction separability. |
| `selftest.sh` | Headless self-check (synthetic trace → reader → analyzer). The agent and CI run it. |

Requirements: Godot **4.7.x** (4.7.2-stable recommended). Point `GODOT` at the binary, or put `godot4` on your PATH.

## Checklist for the user (H0)

Do this on the Linux box that drives the TV. Keep the wrist straps on.

1. **Prepare.**
   - Quit Steam.
   - Stop joycond if you have it: `sudo systemctl stop joycond`.
   - Pair each Joy-Con over Bluetooth: hold the small sync button on the rail until the LEDs sweep, then pair from your desktop's Bluetooth settings or `bluetoothctl`.
2. **Diagnose.** Run `./diagnose.sh > diag.txt`.
3. **Report with the hints, then without them.**
   ```sh
   GODOT=~/bin/Godot_v4.7.2-stable_linux.x86_64 ./run.sh --report > report_hints.txt
   GODOT=... ./run.sh --report --no-hints > report_nohints.txt
   ```
   Expected *with* hints: two devices named like `... Joy-Con (L)` and `... (R)`, each with `"motion":true`, and `observed_rate_hz` ≥ 60.
   If `motion` is false, or only one device appears:
   - Check the hidraw lines in `diag.txt`. "NO ACCESS" means SDL can't use its HIDAPI driver.
   - Add a udev rule, then reconnect the Joy-Cons and retry step 3:
     ```
     # /etc/udev/rules.d/70-nintendo-joycon.rules
     KERNEL=="hidraw*", ATTRS{idVendor}=="057e", MODE="0660", TAG+="uaccess"
     KERNEL=="hidraw*", KERNELS=="*057E:2006*", MODE="0660", TAG+="uaccess"
     KERNEL=="hidraw*", KERNELS=="*057E:2007*", MODE="0660", TAG+="uaccess"
     ```
     Then run `sudo udevadm control --reload && sudo udevadm trigger`. The Steam `steam-devices` package ships equivalent rules.
4. **Interactive check.** Run `./run.sh` and work through these:
   - Press **V**. Each Joy-Con buzzes in turn. Check that the `hand=` shown matches the one that buzzed.
   - Spot-check the button map. It's already worked out in `test/fixtures/joycon/README.md`. The dashboard shows Godot's names, such as `10 RIGHT_SHOULDER` and `TRIG_R +1.00`. Press ZR, SL, SR and the stick on each Joy-Con, then tick the rows that match.
   - Press **C** with both Joy-Cons lying flat on the table (gyro calibration, 3 s).
5. **Record the trace set.** A "session" is one recording. Start one from the button list on the left of the probe window, or with its key. The probe writes one `.jsonl` file per session when it ends, into **`tools/joycon_probe/recordings/`**. The window shows that path and the files saved so far; **Open recordings folder** opens it. The folder is gitignored. Esc stops a session early (the partial file is kept and marked "aborted").

   **How the prompts work.** The instructions stay on screen for about 2.5 s. After that, every action is a bar of three beeps at a steady tempo:
   Each session starts with a **count-in** of low beeps at its tempo, numbered down on screen (3 2 1), so you have the beat before the first action. A stream's second part counts in at its new, faster rate.
   - **beat 1**: a rising **chime** if the action is new, so read the screen. If it's the same action as last time, it's a plain low beep.
   - **beat 2**: a low beep
   - **beat 3**: a **HIGH beep**: do it now

   A falling chime means the session is finished.

   **Ready stance**: hold each Joy-Con like a sword hilt: upright, stick on top, centred in front of you. The game imagines the saber extending forward from your fist toward the screen. **Use wired or HDMI audio while recording.** Bluetooth earbuds share the radio with the Joy-Cons and wrecked the left Joy-Con's data last time. Slash from the wrist and forearm, and come back to the ready stance after each slash.

   | Key | Session | What you do |
   |---|---|---|
   | 1 | Rest, 60 s | Joy-Cons flat on the table, hands off. Measures sensor drift. |
   | 2 | Ready stance, 10 s | Hold the ready stance completely still from the HIGH beep to the end chime. |
   | 3 / 4 | Single slashes, left / right (40 slashes, ~75 s, 100 BPM) | An arrow shows the direction. Slash on each HIGH beep. |
   | 5 / 6 | Down-up streams, left / right (~25 s, 120 BPM) | Chime, low, low, then slash on **every** high beep: ↓ ↑ ↓ ↑… First 2 per second, then a new chime and 4 per second. |
6. **Send it back.**
   - Copy `tools/joycon_probe/recordings/*.jsonl` into `test/fixtures/joycon/` at the repo root.
   - Put `diag.txt`, `report_*.txt` and the button list in `test/fixtures/joycon/README.md`.
   - Commit everything to the `tv/p0-probe` branch.
   - Optionally run `python3 analyze.py test/fixtures/joycon/*.jsonl` and paste the output.

Phase 0 is done when we have:
- two separate devices, each reporting `motion=true`
- an observed rate of at least 60 Hz
- the button map spot-checked
- at least 3 labelled trace files

## Agent / CI
```sh
GODOT=/path/to/godot-4.7.2 ./selftest.sh          # headless; exit 0 = pass
./run.sh --report                                  # works headless (SDL joypads initialise without a display)
godot --headless --path . -- --auto=4 --out=/tmp/x # drives a prompted session without a keyboard
```
