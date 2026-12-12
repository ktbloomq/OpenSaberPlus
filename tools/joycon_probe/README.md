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
   - Press **C** with both Joy-Cons flat on a table (gyro calibration).
5. **Record the trace set.** A "session" is one recording. Start one from the button list on the left of the probe window, or with its number key. Each one runs on its own: a 2-second lead-in, four count-in clicks, then the prompts. The probe writes one `.jsonl` file per session when it ends, into **`tools/joycon_probe/recordings/`**. The window shows that path, and the files saved so far, under the buttons; **Open recordings folder** opens it. The folder is gitignored, so nothing is committed until you copy files in step 6.

   Grip: hold each Joy-Con upright like a sword hilt, stick on top, buttons facing you. Flick from the wrist; don't swing your whole arm. Keep the audio on, because the timing comes from the clicks.
   - **1**: still, 60 s (Joy-Cons on the table)
   - **2**: grip neutral, 10 s
   - **3**: left-hand flicks (40 prompts, about 70 s). An arrow appears; flick in that direction **on the high click**.
   - **4**: right-hand flicks
   - **5** and **6**: left and right ↓↑ streams (2/s, then 4/s)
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
