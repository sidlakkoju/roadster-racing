# DLSS Quality

The Linux and Windows x86-64 downloads enable DLSS Super Resolution Quality
when the active Vulkan device and NVIDIA driver support it. The first frame
uses two thirds of the output width and height. Use the Graphics menu to
switch between DLSS, FSR 2 and native TAA. Launch with `GODOT_DLSS=0` to skip
NGX discovery. A missing runtime or unsupported adapter keeps the normal
renderer. If a dispatch fails, the next frame uses FSR 2.

The engine is [godot-dlss](https://github.com/sidlakkoju/godot-dlss), our public
fork of Godot 4.8 stable. Its README covers how the integration behaves and its
limits. `release.py` pins the release and commit we build. The project turns DLSS
on with `rendering/dlss/enabled` in `game/project.godot`.

## Changing the engine

Change the fork, not this repo:

1. Open a pull request against its `4.8-dlss` branch and wait for its CI.
2. Tag the merged commit with the next release, such as `4.8-dlss.2`.
3. Set `TAG` and `COMMIT` in `release.py`, then run the checks under
   [Verify](#verify).

To try a local change first, point `ENGINE` at your clone and `TAG` and `COMMIT` at
a tag in it.

## Building a release template

Use Python 3.13, SCons 4.11.1, zstandard 0.26.0 and Git. Use MSVC x64 with
the Windows SDK on Windows, or Clang, LLD and Godot's X11 and Wayland build
dependencies on Linux. Review the [NVIDIA SDK terms](https://github.com/NVIDIA/DLSS/blob/v310.9.16/LICENSE.txt)
before downloading or distributing the runtime.

Run `python tools/dlss/release.py` from the repo root. Set
`GODOT_CUSTOM_TEMPLATE` to the printed path when running
`python tools/build_desktop.py`. The packager includes the release runtime
and its license alongside the executable. CI caches all three files together.
Set `PHONE_RACER_DLSS_OBJECTS` to a directory to keep the compiled objects there.
CI does, so a new engine release recompiles only the files it affects.
The engine and the SDK stay in `build/dlss-source`.

### What goes into a desktop player

`PLAYER_MODULES` in `release.py` applies only to the Linux and Windows downloads.
The editor still imports all the source assets. The comparison player below
runs source projects and keeps the normal Godot modules.

| What the game needs | What to keep |
| --- | --- |
| Garage, track drawing and HUD | 2D nodes, controls and the text input menu. FreeType and the advanced text server shape the variable fonts, symbols and user-entered track names. |
| Driving, flight and picking | Jolt, 3D physics and physics ray queries. The simulation builds its own racing line without Godot navigation. GPU ray queries run through RenderingDevice. |
| Scenery | FastNoiseLite and Meshoptimizer. `FrontierScatter` calls `SurfaceTool.generate_tangents()` on the boulders at runtime. |
| Shaders and upscaling | glslang, Forward+, Vulkan and the OpenGL fallback. |
| Textures | Core PNG, WebP and BC decoding for compressed textures and sky bands. The woodland atlas test also decodes the ASTC import. The editor turns GLB into scenes and imports JPEG, SVG and HDR as textures. |
| Sound | Godot's WAV and polyphonic playback, native mixing and FLAC clips decoded in Rust. |
| Phone pairing | UDP, the native links and mbedTLS for random pairing keys. GDScript resolves the WebRTC and WebSocket types in WebPhoneLink even on desktop. |

Keep deprecated APIs enabled for the extension's version lookup and for
`Image.create()` in scripts. When adding a file format, check what the exported
pack stores and whether any code opens the original file directly.

Build the matching simulation library with `tools/build_desktop.py`. The
threaded Rust bindings look up methods at launch, including methods on
classes the game never calls. `player_api()` gives godot-rust the types from
its pinned API and limits method bindings to the classes needed by the
extension and godot-rust itself. Add a class there when the native library
starts calling it. The normal editor library, Web and Apple builds keep
their existing bindings.

### Measure an exported Linux player

Run the same export on a 1920×1080 display for each player. Warm the shader
cache once, then alternate players and compare the medians. Run each player
beside its own library, pack and NVIDIA runtime.

```sh
PHONE_RACER_PORT=0 PHONE_RACER_NO_SAVE=1 PHONE_RACER_LINKS=0 \
GODOT_DLSS=1 GFX_TIER=default GFX_DLSS=0 GFX_AA=taa GFX_SCALE=1 \
PHONE_RACER_BENCH="$PWD/tools/dlss/player_bench.gd" \
tools/heavy.py --gb 10 tools/isolated.sh "build/desktop/Roadster Racing.x86_64" \
  --display-driver x11 --rendering-driver vulkan --fullscreen --resolution 1920x1080 \
  --disable-vsync --audio-driver Dummy
```

Startup ends at the first draw after the loading screen leaves. The bench
opens a 12-car race, then uses the grid and fast corner cameras from
`frontier_bench.gd` in Free Drive. It waits 180 frames at each position,
times the next 800 with the monotonic clock and reports throughput and
frame time percentiles across both views.

## Linux comparison and 2× Frame Generation experiment

The separate Linux experiment lets you compare rendering modes and try
2× interpolation. Frame generation is experimental and stays out of the
release templates.

### Run

Use an X11 or XWayland session, an RTX driver with NGX, Godot 4.8 stable,
the project's Rust toolchain, Git, Zsh, uv, Clang, LLD and the normal
[Godot Linux build dependencies](https://docs.godotengine.org/en/4.8/engine_details/development/compiling/compiling_for_linuxbsd.html).
Review the [NVIDIA SDK terms](https://github.com/NVIDIA/DLSS/blob/v310.9.16/LICENSE.txt)
before downloading. The script downloads the engine and NVIDIA's SDK to a private
build directory. No SDK library or engine binary is checked in.

From the repo root, run the following once and repeat after relevant changes.

```sh
tools/build_native.sh
PHONE_RACER_PORT=0 godot --headless --path game --import
tools/dlss/build.sh
RAIN=1 tools/dlss/run.sh dlss --fullscreen
```

The script builds a release player from the same godot-dlss release, with its
`dlss_frame_generation` option, using four compile jobs by default. Set
`PHONE_RACER_DLSS_JOBS` to change that.
Both scripts use `PHONE_RACER_DLSS_CACHE` or `~/.cache/phone-racer/dlss` under
the XDG cache directory. If the engine checkout there has local changes that
conflict with a new release, choose a fresh cache. Only use this player with
trusted projects. Path and script overrides are enabled to run from a source checkout.

The launcher defaults to Path lighting and disables saving. Use `GFX_TIER=max`
for raster lighting. To pair a phone, connect it to the same LAN and scan
the desktop game's QR code in Roadster Racing Controller. Interactive play uses UDP 47800.
Close any other desktop game using that port. Headless and script runs default
to an ephemeral port. An explicit `PHONE_RACER_PORT` overrides either default.

- `tools/dlss/run.sh dlss` requests Quality at two-thirds width and height.
  Look for `[DLSS] Super Resolution Quality dispatched` and both image sizes.
- `tools/dlss/run.sh 2x --fullscreen` adds one generated frame between renders.
  Use an SDR display with VSync enabled. Look for `[DLSS-G] Presenting` to
  confirm activation. The default remains Super Resolution alone.
- `tools/dlss/run.sh fsr2` uses Godot's FSR2 at the same input resolution.
- `tools/dlss/run.sh native` runs full-resolution TAA.

### Compare settings in the same drive

Open **Settings → Graphics** from the main menu (Tab) or from Pause. Click a
setting, or use ↑/↓ to select and ←/→ to change it. Esc returns to Settings.
Changes apply immediately. Launch arguments set the starting mode on each run.

| Upscaling | 3D input size | Frame generation |
| --- | --- | --- |
| Native TAA | Full resolution | Off |
| FSR 2 | Two-thirds on each axis | Off or 2× |
| DLSS Quality | Two-thirds on each axis | Off or 2× |

Use FSR 2 for a matched comparison with DLSS. Path lighting scales with the
3D input size. Use Native TAA for a full-resolution baseline. Switching to
native turns off generation because it bypasses the upscaler's motion inputs.
Keep the same camera, quality and Resolution. In a window, Resolution sets the
window size. In fullscreen it sets the 3D scene's output size, and the HUD
stays at the display's native size.

**Live output** shows the resolution and the active renderer. Rendered FPS
counts the game's own frames. The frame limit applies to these frames. The
separate 2× indicator requires a successful extra presentation. Cuts and
resizes can interrupt it for a frame. The unmodified desktop Forward+ player
keeps its Preset/Native options and shows generation as unavailable.

Toggle **Settings → Graphics → FPS counter** to see rendered frames per
second while driving. The counter defaults off each launch. It updates every
half second and shows **AVG** and **1% LOW** over the last ten seconds of play.
The average is the frame count divided by elapsed time. The low uses the
reciprocal of the 99th-percentile frame time, matching `race_fps.gd`, and
shows a dash until 100 frames are available. All three readings measure
rendered frames.

With interpolation active, **FG OUT** shows the number of images submitted
per second, including both rendered and generated images. The counter reads
successful Vulkan presents over the same interval. A skipped midpoint adds
nothing. A compositor can still drop or replace images before display.

Pausing, leaving gameplay, resizing the window or switching away clears the
sample history. Resume and allow ten seconds for a full comparison window.

### When to try 2×

Use a high-refresh screen with room above the game's rendered frame rate.
With a 165 Hz display and FIFO presentation, 2× can cap the game at roughly
82 rendered frames per second. Steering and physics cannot benefit from the
extra images. Keep `dlss` for lower latency. Disabling VSync can bunch the
two submissions together. A submission count alone cannot establish smooth
motion or the number of images visible on the display.

The Linux integration is experimental. On the RTX 5080 with driver 620.85.02
and SDK 310.9.16, Khronos validation reports image layout and write-after-write
hazards inside NGX frame generation. These also reproduce in an isolated
Vulkan program using the SDK without Godot. Keep this out of production.
Fine rain and disoccluded edges can soften in the interpolated image.

## Verify

```sh
tools/dlss/test.sh
for mode in native dlss fsr2 2x; do
  env PHONE_RACER_PORT=0 CAR=2 LIGHTING=3 SECONDS=40 tools/dlss/run.sh "$mode" --audio-driver Dummy --script res://tests/race_fps.gd
done
```

The race benchmark turns off VSync to measure throughput. Its FPS and 1% low
include the cost of generating extra frames. The viewport GPU timer excludes
the final compositor and presentation. Use the steering test below for
VSync, input timing and submission counts.

The first command requires room for a windowed 1920×1080 viewport. It writes
paired PNGs and logs to a temporary directory or the output directory passed
as its first argument. It checks the dispatch sizes in the log so a driver
fallback cannot pass as DLSS. It measures change over three successive frame
pairs on the parked GT3 RS front rim and the distant car, then checks repaint,
cockpit motion, a resize and a switch back to native resolution. The fixed-step
captures are for visual inspection. Use the separate real-time benchmark for
frame pacing.

With `TEST_DLSSG=1` the test also starts a native session, opens the
Graphics page, checks live GPU status through mode changes and resizes,
then toggles generation while paused and resumes Free Drive in fullscreen.
It also tests the FPS counter on and off. Use a dedicated display for this test.
Run `PHONE_RACER_PORT=0 godot --headless --path game --script res://tools/desktop/fps_counter_test.gd`
for the timing checks with synthetic frames.

### Measure steering response

Run the two modes at the same resolution and refresh rate, with default
threading and real time. The benchmark sends 48 steering pulses from a
separate thread to an ephemeral loopback port in a wet 12-car race.

```sh
TEST_DLSSG=1 tools/dlss/test.sh
out=$(mktemp -d)
for mode in dlss 2x; do
  PHONE_RACER_PORT=0 GODOT_DLSS_FG_TIMING=1 tools/dlss/run.sh "$mode" --fullscreen \
    --audio-driver Dummy --script "$PWD/tools/dlss/steering.gd" >"$out/$mode.log" 2>&1
done
python3 tools/dlss/analyze.py --expect 1x "$out/dlss.log"
python3 tools/dlss/analyze.py --expect 2x "$out/2x.log"
```

The script timestamps packet send and the first pre-draw with visible front
wheel rotation. It joins that marker to the first rendered frame submitted
to Vulkan. When supported, it calls `vkWaitForPresentKHR` only for that
response. The wait can affect subsequent frame timing. `STEER_SKIP=1`
provides a straight-line control without steering or waits. This excludes
the physical controller, Wi-Fi and panel response. The experiment measures
submission and driver completion times, with no claim of input-to-photon
latency. The normal launcher disables this instrumentation.

## Integration

The engine uses Godot's FSR2 viewport mode to provide full-resolution output,
camera jitter, reverse-Z depth, HDR color and motion vectors before tone mapping.
Godot normally leaves a (-1, -1) marker in the motion buffer for static geometry.
FSR2 resolves that marker internally. The experiment uses Godot's depth-based
camera motion pass before dynamic objects write their velocities. NGX receives
unjittered previous-minus-current motion in input pixels.

The player discovers NGX and prepares the Vulkan swapchain at launch in all
four modes. RenderingDevice exposes a request mask and reports supported,
requested and active effects. The render thread samples requests once per
frame. Bit 0 selects DLSS Quality and bit 1 enables interpolation.

One viewport owns the NGX history. A cut, skipped render frame or replacement
output resets it. A resize waits for the graphics queue before releasing the old
feature. The render graph declares sampled inputs and general output access to
cover both NGX's clear and its compute writes. The first frame of a new history
also resolves FSR2 in case NGX rejects creation. Unsupported sizes, additional
views and unavailable NGX use FSR2. A later evaluation failure disables DLSS for
the process and resumes FSR2 on the next frame.

Frame generation runs after tone mapping on a single full-window SDR view.
The player saves the scene before the HUD, interpolates that image using
the corresponding depth, motion and camera history, then restores pixels
changed by the canvas. The standard NGX blend preserves detail on moving
cars and line markers. Cuts and resize frames display only the real image.

The graphics queue submits the finished render first. It keeps that image
intact while acquiring a second image for a single midpoint blit. The queue
presents the midpoint followed by the original. Each blit has its own fence
and acquire semaphore. The destination image owns its presentation semaphore.
This avoids two full-resolution copies and two staging buffers.

The swapchain requests one image above the surface minimum when supported.
If the blit slot is busy or acquisition exceeds one 60 Hz interval, the
original still goes to the display. Incompatible surfaces skip interpolation.
The two modes share the NGX session.
