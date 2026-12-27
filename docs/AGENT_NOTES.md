# Things the code doesn't tell you

Read this before your first change. The workflow is in [CONTRIBUTING.md](../CONTRIBUTING.md).

## Assets

- **Don't commit `game/tuning/*.tres`.** They are the owner's saved tuning from the in-game panel.
- **High-resolution sky and ground textures are not in git** (`game/env/hd/sky/`, `game/env/hd/surfaces/`, `art/env/source/`). `tools/env/build_env_assets.sh` downloads the CC0 sources and builds them. Without them the game falls back to the small committed versions. The track furniture models and their textures (`game/env/hd/*.glb`, `game/env/hd/textures/`) are committed, because they are built in Blender from `art/env/scripts/` and have no small fallback. New downloads must be CC0 and go in [CREDITS.md](../CREDITS.md).

## Phone

- **Phone protocol compatibility.** The phone and the game are updated independently, so every change must stay compatible both ways. Old packet sizes keep working, and unknown commands are ignored. The format is defined in `game/scripts/input/phone_receiver.gd` and `controller/PhoneRacer/ControllerLink.swift`.
- **Players 2 to 4 have one panel.** Their phones get `nav: "spec"` while they pick a car in the split-screen garage, and `menu_nav` for that panel is the only command the game takes from them.
- **Keep UDP packets under about 1.2 KB.** Larger ones fragment over Wi-Fi and get lost; the tuning reply is chunked for this reason.
- **Use `PHONE_RACER_PORT=0` for test runs.** Otherwise a test run takes UDP port 47800 from a running game, and the phone stops controlling it.

## Game

- **Frame-rate policy:** visual fidelity first. The target is 120 fps, 100 is acceptable, and 60 fps including 1% lows is the hard floor. Measure with `tests/race_fps.gd`, fullscreen at native resolution, with the screen unlocked and nothing else rendering. Godot reports no GPU time on Metal, so use Xcode's Metal System Trace for per-pass costs.
- **AI tuning depends on the car.** Each car has its own tune in `game/ai/<car>/`: the GT3 RS and the Roadster at tyre grip 1.30, plus a grip table. Rerun `CAR=<car> tools/tune_track.sh` after changing that car or the track; a car without a tune drives on untuned defaults and runs wide.
- **Physics interpolation is on project-wide.** MultiMesh instances that are rewritten every frame need `physics_interpolation_mode = OFF`, or they ghost between positions.
