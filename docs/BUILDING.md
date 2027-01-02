# Building Roadster Racing

- [Run from source](#run-from-source)
- [Phone controller](#phone-controller)
- [The game on iPhone and iPad](#the-game-on-iphone-and-ipad)
- [iOS Simulator](#ios-simulator)
- [Web](#web)
- [Desktop downloads](#desktop-downloads)
- [Rain demo](#rain-demo)
- [Useful switches](#useful-switches)

## Run from source

You need Rust, Zsh and [Godot 4.8 stable](https://godotengine.org/download/archive/4.8-stable/) (on Arch, `pacman -S godot`). Check that `godot --version` starts with `4.8.stable`.

```bash
tools/play.sh
```

This builds the Rust library, imports the assets and starts the game. It can also run someone else's change without touching your checkout:

```bash
tools/play.sh modeling-agent/door-cards    # a branch
tools/play.sh 17                           # a pull request
```

Those run in a separate worktree next to your checkout (`../roadster-racing-play`), which is reset every time. Your menu settings are copied into it.

To do the steps by hand:

```bash
tools/build_native.sh                   # again after changing sim/
godot --headless --path game --import   # again after pulling or changing editor
godot --path game
```

If you have several editors, set `GODOT` to the 4.8 one. On a Mac the scripts also look for `~/.cache/phone-racer/godot-4.8/Godot.app`.

No phone? Use the keyboard, or send fake phone input with `python3 tools/fake_phone.py`.

## Phone controller

Needs a Mac with Xcode, XcodeGen and Blender.

1. Plug in the iPhone, tap **Trust**, and turn on **Settings → Privacy & Security → Developer Mode**.
2. Run `tools/install_phone.sh`.
3. Trust the developer in **Settings → General → VPN & Device Management**.
4. Open Roadster Racing Controller and scan the QR code the game shows.

Free signing expires after 7 days. Run the script again to renew it.

To measure input delay, turn on diagnostics in the app. [Controller links](CONTROLLER_LINKS.md) explains the connections. To log a drive on the computer:

```bash
PHONE_RACER_LOG=logs/packets.csv godot --path game
python3 tools/analyze_log.py logs/packets.csv
```

`tools/link_bench.py` measures the game's share of the delay without a phone.

## The game on iPhone and iPad

This is a separate app from the controller (`com.phoneracer.game.p3x24ujsh2`).

You need a Mac with Xcode signed in to team **P3X24UJSH2**, Rust through `rustup`, and Godot 4.8 stable. `GODOT_IOS` picks a different editor for iOS only.

Once per Mac:

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
tools/ios/install_templates.sh
```

The second command gets [the engine](#the-ios-engine) ready, which takes about 20 minutes the first time.

Then, with the device plugged in, unlocked, trusted and in Developer Mode:

```bash
tools/build_native.sh
tools/ios/install_game.sh          # or: install_game.sh debug, for logs in Xcode's console
```

The first build takes several minutes, later ones about a minute. Free signing expires after 7 days here too.

**If signing fails** ("No Accounts" or "No profiles"), open `build/ios/PhoneRacerGame.xcodeproj` in Xcode, choose team **P3X24UJSH2** under Signing & Capabilities, pick your device and press Run.

**If a release export says the Metal shaders were not fully baked,** run it again. Godot sometimes gives two shader compilers the same temporary file, and one shader is lost. If it keeps failing, look in `build/ios/export.log`.

**Good to know:**

- The export briefly opens a Godot window. It compiles the Metal shaders into the app, which doesn't work headless.
- Install `zstd` or use Python 3.14+ to shrink the game pack before Xcode signs a Release build. Without either, the export warns and keeps Godot's original pack. Debug and Simulator builds skip this step.
- The 3D world renders at 2/3 of the screen size and MetalFX scales it up. `GFX_OUTPUT` changes that. The HUD stays at full resolution.
- Without the [high-resolution sky and ground](AGENT_NOTES.md#assets), the app uses small versions. If the GPU can't read the HD sky's format, the app decodes it at half size on a worker thread.
- The device export turns on Metal's own hazard tracking, so the ray tracing pass can safely share a texture with Godot.

**Benchmark on a device:**

```bash
APP=com.phoneracer.game.p3x24ujsh2
xcrun devicectl device copy to --device <id> --domain-type appDataContainer --domain-identifier $APP \
  --source game/tests/mobile_bench.gd --destination Documents/mobile_bench.gd
xcrun devicectl device process launch --device <id> --environment-variables \
  '{"PHONE_RACER_BENCH":"user://mobile_bench.gd","PHONE_RACER_NO_SAVE":"1","BENCH_LOG":"run1"}' $APP
```

Then copy `Documents/run1.log` back. It has frame times, 1% lows, draw calls, shader compiles and the thermal state. Add `BENCH` to pick steps: `menu_idle,cars,lights,race,race_lights,tracks`.

### The iOS engine

The app doesn't run Godot's official template. `tools/ios/template.py` pins one from [godot-dlss](https://github.com/sidlakkoju/godot-dlss), the fork the PC players and the web version use, by tag, commit and SHA-256. It has no DLSS.

The pinned release has no iOS template to download yet, so the scripts compile it from the tag, once for each Mac. That needs about 3 GB of free space while it runs. The scripts fetch the Python it needs.

They also compile an editor from the same commit and export with it. The export compiles the Metal shaders into files named after the editor's commit. An engine from another commit doesn't find them, so the phone would compile every shader itself while the game starts. An export with the wrong editor stops with an error.

- **Go back to Godot's engine:** set `USE = "stock"` in `template.py` and merge. `RACER_IOS_TEMPLATE=stock` does it for one command.
- **Update it:** publish a release of the fork with the `ios.zip` that its `iOS template` workflow built for the tag. Then change the tag, commit and SHA-256 in the `FORK` line.
- **Compile it anyway:** set `RACER_IOS_TEMPLATE=build-from-fork`, or run `tools/ios/install_templates.sh --build-from-fork`.

`python3 tools/ios/test_template.py` tests this.

## iOS Simulator

```bash
tools/ios/build_simulator.sh
```

The app lands in `build/ios-sim/dd/Build/Products/Debug-iphonesimulator/PhoneRacerGame.app`. The first run also compiles an arm64 Simulator library from [the same engine](#the-ios-engine). Later builds reuse it.

Use the simulator to check input and app switching. It draws in software with OpenGL, so it can take seconds per frame. Test graphics, frame rate and haptics on a real device. The build includes `game/tests/`, so capture scripts run with `--script res://tests/<script>.gd`.

## Web

```bash
tools/build_web.sh --serve
```

See the [web build guide](../tools/web/README.md).

## Desktop downloads

To package the game for the computer you're on, from a clean checkout:

```bash
python3 tools/build_desktop.py
```

You need Python 3.10+, Rust, `zstd`, Godot 4.8 and its export templates, and on a Mac also Xcode and `rustup`. The ZIP lands in `build/`. Set `GODOT_CUSTOM_TEMPLATE` to use a custom player, in a folder with only that player and its runtime files.

The exporter imports a fresh copy in `build/desktop-game/` and runs `tools/web/bake_start.gd` there. The pack includes the stock circuit's elevation and terrain, plus collision hulls and shadow meshes for the native car models. Drawn tracks and hulls with modified geometry still build at runtime. Running from source needs no bake.

### Metal shaders in the Mac app

Without precompiled shaders, the first launch on a Mac compiles thousands of them before the garage opens. The Mac export includes them, which needs an Apple silicon Mac and Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`). Anywhere else the build warns and leaves them out. In CI it fails.

1. `tools/desktop/bake_materials.gd` runs the game with nothing drawn: the garage, then a race and the cockpit in each car, at Max and at the default graphics level. It saves a copy of every material it meets, because Godot's exporter only compiles shaders for saved materials. It also switches the road's ray tracing shader on and off itself, because the build machine's GPU may not support ray tracing.
2. The export compiles them for macOS 14 and later.
3. `tools/web/reblock_pack.py --shaders` drops the source text stored beside each library.
4. The compiled shaders are kept in `build/mac-shaders/`, and in CI's cache. A later build reuses them while everything they depend on is the same: Godot, the Metal compiler and SDK, the build scripts, every game file that isn't a script, and the list of materials from step 1. `shader_key()` in `tools/build_desktop.py` has the details.
5. Every build, including one that reuses them, fails if the pack has an uncompiled shader, or lacks one that Godot created in step 1.

Build machines can't draw the game, so also play the packaged game once on a real Mac after changing materials. This fails if it had to compile a shader:

```bash
python3 tools/build_desktop.py --check-shaders "build/desktop/Roadster Racing.app"
```

Godot reads the player's saved shaders before the ones in the pack, so shaders saved by an older version would hide them. The loading screen deletes each saved shader that the pack also has (`game/scripts/drive/boot_desktop.gd`). It does this once for each set of shipped shaders, so a Mac that has to compile one itself keeps its own copy.

The Intel half of the app draws with Vulkan and ignores these shaders, so its first launch still compiles its own.

### Releases

On `main`, the [Desktop workflow](../.github/workflows/desktop.yml) builds and tests all three systems and updates the [desktop release](https://github.com/sidlakkoju/roadster-racing/releases/tag/desktop). See [releases and Mac signing](../tools/desktop/README.md) and [DLSS](../tools/dlss/README.md).

## Rain demo

A separate desktop scene with standing water, reflections and drivers in the cars. It uses its own water and grip model, and it doesn't save settings.

```bash
tools/rain.sh onboard gt3rs
```

| Mode | What you get |
| --- | --- |
| `drive` | chase camera with the HUD |
| `onboard` | driver's seat without the HUD |
| `film` | the AI drives and the camera cuts between shots. Esc exits. |
| `bench` | a 12-car benchmark |

Follow the mode with `roadster` (the default), `gt3rs` or `classic`. In free drive, **1**, **2** and **3** switch cars, **L** starts a race and **T** returns to free drive.

| Variable | Effect |
| --- | --- |
| `RAIN_SKY=overcast` | flat light instead of low sun |
| `RAIN_GRIP=dry` | normal grip on the wet track |
| `RAIN_STEADY=1` | normal camera motion |
| `RAIN_DRIVER=0` | hides the Roadster and GT3 RS drivers |
| `RAIN_PAINT=red` | the red road car, without a driver |

## Useful switches

Set these before `godot --path game` or `tools/play.sh`:

| Variable | Effect |
| --- | --- |
| `GFX_TIER=max`, `rt` or `path` | start on that graphics preset |
| `RAIN=1` | start in the rain (`?RAIN=1` on the web) |
| `GFX_REALISM=0` | the lighter renderer, for comparison |
| `GODOT_DLSS=0` | don't look for DLSS |
| `PHONE_RACER_PORT` | the UDP port for phones (47800) |
| `PHONE_RACER_LINKS=0` | phones connect over Wi-Fi only |
| `BLENDER` | the Blender used by the art scripts |

[Graphics notes](GRAPHICS_MAX_SPEC.md) covers how the ray-traced presets work.
