# Open Saber Plus VR
This is a fork of [Beep Saber by NeoSpark314](https://github.com/NeoSpark314/BeepSaber) ported to Godot 4.7 and OpenXR (WIP)
(The OQ Toolkit is only partially ported/patched for it to work on Godot 4 with OpenXR, most features that are not used in this project will not work)

This fork tries to improve the experience and make it more of it's own game instead of just a demo.



This is a basic implementation of the beat saber game mechanic for VR using the [Godot Game Engine](https://godotengine.org/) and the [Godot Oculus Quest Toolkit](https://github.com/NeoSpark314/godot_oculus_quest_toolkit). The main objective of this project is to show how a VR game can be implemented using
the Godot game engine.

The main target platform is the Oculus Quest but it should also work with SteamVR if you add the OpenVR plugin to the addons folder in the godot project.

Originally this game was (and still is) a demo game as part of the Godot Oculus Quest Toolkit. To keep the demo implementation small
this stand alone version was forked so that it can be changed and developed independent of the original demo.

![screenshot01](doc/images/OS0.4.0_1.gif)
![screenshot02](doc/images/OS0.4.0_2.gif)
![screenshot03](doc/images/OS0.4.0_3.gif)
# About the implementation
This game uses Godot 4.7.2 (see BUILDNOTES.txt). The implementation supports to load and play maps from [BeatSaver](https://beatsaver.com/).
To export for android headsets the godot openxr vendors plugin may be needed

There is one demo song included that is part of the deployed package.

You can play custom songs by downloading them in the in-game menu. 

# Tests
`test/run_tests.sh` runs every headless check: import, GdUnit4 suites in `test/gdunit/`, the Joy-Con flick reference (`tools/flick_lab`) and the probe self-test.

# TV mode (work in progress)
This fork is adding a non-VR "TV mode" driven by Joy-Con wrist flicks. See `docs/TV_MODE_PLAN.md`.
Start it with `./run-tv.sh` (Linux): it keeps the two Joy-Cons separate, so both gyros work, and refreshes Godot's script caches after a pull. If you launch with `godot --path .` instead, run `godot --headless --path . --import` once after pulling, or new scripts fail to compile. In the game, press F2 or use Settings → Controllers… to assign controllers. In songs there are no sabers. Flick your wrist in the arrow's direction and the gesture cuts the next notes of that hand's colour (the highlighted ones). Early or late still counts, for fewer points. − / + pause. If notes feel early or late with your headphones, adjust Settings → "Audio delay offset (ms)". To aim, point a Joy-Con at the screen and press Home (right) or Capture (left), or hold its stick in for half a second. The OpenXR/VR code is currently unmaintained (no headset to test with).

# Credits
The included Music Track is Time Lapse by TheFatRat (https://www.youtube.com/watch?v=3fxq7kqyWO8)

# Licensing
The source code of the godot beep saber / open saber game in this repository is licensed under an MIT License.
