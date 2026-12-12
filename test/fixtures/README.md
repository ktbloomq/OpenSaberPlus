# Test fixtures

- `joycon/`: committed Joy-Con recordings from the probe (`tools/joycon_probe`). Replayed by `tools/flick_lab` and, from Phase 4, by the GDScript tests.
- `local/`: **gitignored**, for personal or copyrighted data that tests use when it's present and skip when it isn't. Expected layout:
  ```
  local/
    <anything>_free.jsonl      song-session recording (free recording in the probe)
    <map folder>/info.dat      the Beat Saber map that was played (plus Easy.dat … Expert.dat and the song)
  ```
  `tools/flick_lab/flick_lab.py` picks the difficulty that best matches the recording and aligns the times automatically.
