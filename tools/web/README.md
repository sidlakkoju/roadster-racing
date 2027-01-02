# Web version

The [landing page](https://sidlakkoju.github.io/roadster-racing/) and
[game](https://sidlakkoju.github.io/roadster-racing/play/) share a GitHub Pages
deployment. The repository owns the entire `/roadster-racing/` path, including
the landing page assets. The portfolio redirects old `/phone-racer/` bookmarks.

The `Web` workflow builds the landing page from the portfolio's `main` branch
with `ROADSTER_PAGES=1` and puts the export from `tools/build_web.sh` in
`play/`. It publishes on pushes to `main` that touch the game. Pull requests
build without publishing. After a landing-only change in the portfolio, run
the `Web` workflow on `main` to publish it immediately.

- **Desktop browsers** play with the keyboard, or with the iPhone controller app
  (scan the code under Pair phone in the menu).
- **Phones and tablets** get the touch version: tilt to steer, press the left or
  right side for brake and throttle, as in the iPhone game. `?touch=1` or `?touch=0`
  forces either version.
- **Browsers inside other apps** (Instagram, TikTok, YouTube, Facebook; `phoneRacer.inApp`)
  start a race by themselves, with a small hint about opening a real browser. Their page may
  never rotate or never ask for motion access, so nothing waits for either.
- **An upright phone** gets the game drawn sideways (`body.sideways` in `shell.html`): CSS
  turns the canvas, and the page reports swapped sizes and turned touches to the engine. If
  the browser rotates, the page is wide and this stands aside.
- **Without tilt** (refused, or never answered) a pedal thumb steers by sliding sideways
  (`TouchControls.thumb_steer`).
- **A first visit** starts with Race and the easiest AI selected
  (`RaceDirector.first_visit`), not the owner's saved choices in `game/tuning/race.tres`.

## Build and run locally

```bash
tools/build_web.sh --serve      # then open http://localhost:8060
```

Use Godot 4.8 stable on `PATH` or point `GODOT` at its executable.
The first run installs Emscripten 6.0.12 (in `~/.local/emsdk-6.0.12`, or `$EMSDK`), a
pinned nightly Rust toolchain (`rust_nightly` in the script) with the `wasm32-unknown-emscripten` target, and the
[web engine](#the-web-engine). It builds the Rust library as a wasm side module
(`tools/web/build_lib.sh`, which the `Web` workflow runs only when its inputs change) and exports
`game/` with the `Web` preset to `build/web`. Set `PHONE_RACER_SIGNAL` to the pairing
server's `wss://` URL to bake it into `config.js`; `?signal=` overrides it.

The export is single-threaded with the Compatibility (WebGL 2) renderer, so:

- Work the native build does on threads runs inline (`spawn_detached` in
  `sim/godot/src/lib.rs`, the inline mode in `audio_bank.gd`).
- The sound effects the native build synthesises on worker threads are baked
  instead: `build_web.sh` runs `game/tools/bake_sfx.gd` before the export, which
  saves the clips to `game/audio/baked/sfx_bank.res` (removed again after the
  export; `game/tests/baked_sfx_test.gd` checks a bake against a fresh render). The
  web build plays those bytes and keeps every clip for the session, so a track
  rebuild renders nothing. If you export by hand (`godot --export-pack Web`), run
  `godot --headless --path game --script res://tools/bake_sfx.gd` first, or the
  page renders the clips itself at load and freezes for a few seconds.
- Shaders do their colour maths through `compat_color.gdshaderinc`, because
  Compatibility treats colours and textures as sRGB.
- WebGL compiles a shader for each material and kind of light the first time it is
  drawn, which used to hitch the first lap. `ShaderWarmup`
  (`game/scripts/world/shader_warmup.gd`) draws the materials of the loaded
  cars and scenery, hidden ones included, in each light context they can meet
  (none, omni, spot, both, shadowed spot, shadowed spot with an omni). Meshes and instanced meshes share
  a single triangle in front of the warm-up camera. The spare Roadster also
  prepares its exhaust and mist shaders for the first auto-landing, which
  can happen crossing the meadow from the playground to the circuit. The pass
  runs offscreen while the first garage is open. The hidden car also enters
  cockpit view to prepare the instruments and interior shadows. The Roadster
  panel lights the cabin with a small point light on WebGL so it can reuse
  the existing light programs through the first camera switch. The stock
  terrain collision body joins the scene after the shadow bake. Touch builds
  read that map back in four 1024 × 1024 tiles to limit temporary allocations.
  A drive waits for both. Track rebuilds use the loading card.
  The first switch to another sky in the menu or pause screen holds the last
  3D picture while the visible materials compile in small batches. The controls
  stay live and a new selection cancels the previous pass. The scene keeps
  the sky textures and up to two daylight shadow maps for repeat visits.
  The floodlight grid is calculated in WASM on the first Night selection.
  The godot-dlss engine lets the browser compile several of these shaders at once
  (`viewport_set_defer_shader_compilation`), for the warm-up and for the menu's
  first picture: it leaves out what isn't ready and the pass waits until nothing is.
  Godot's own engine compiles them one at a time, which takes two to four times as long.
  Only desktop Chrome and its relatives do this (`ShaderWarmup.overlaps_in`): in the iPhone
  simulator, Safari lost its WebGL context in some runs. Test a browser before adding it.
  Native builds skip the shader warm-up. `PHONE_RACER_WARMUP=1` forces it on
  for a test (`game/tests/shader_warmup_test.gd`).
- `shell.html` answers WebGL state queries the engine makes every frame from state
  it tracks, since each one stalls the page waiting for the GPU process.
- `shell.html` also reports Apple's 16 texture units as 32, the combined limit, so
  Godot's own textures sit at units 21-30 instead of colliding with a material's.
  Shaders still have to read 16 textures at most, so the terrain leaves out its
  detail normal maps on the web, and shaders only declare the floodlight textures
  they read.
- `tools/web/bake_start.gd` runs in the web copy after import. It stores the
  generated circuit elevation, terrain and solid mask, and the opening models'
  collision shapes and shadow meshes. For interactive garage models it saves
  exact pick triangles by resource path for visible meshes averaging at most
  1,024 triangles per surface. This avoids many WebGL buffer reads on first
  input while limiting the extra download. Denser meshes and the detailed
  GT3 RS still build their pick shapes at runtime. The export checks that the
  samples, hulls and pick triangles survive saving and loading. Drawn tracks
  still build as usual, and a tune that changes hull geometry uses the usual
  car hull builder.
- Touch screens use the web profile with 2x MSAA. The canvas uses at most
  2x density and a 1080p screen area budget, down to 1x. This bounds the
  window and swap buffers even when 3D resolution is already limited.
  The HUD always uses the canvas resolution.
- The export runs from a copy of `game/` in `build/web-game`, where
  `web_textures.py` imports the large 3D textures VRAM compressed (many are
  Lossless in `game/`, which the web would decode on load and keep uncompressed on
  the GPU). Its rules list per texture group which formats and size limits apply;
  `python3 tools/web/web_textures.py --list game` prints the result.
  The core includes the smaller GT3 RS for its parked grid slot. The detailed
  model stays in its own pack and replaces the preview on selection. All three
  cars appear on the opening screen without waiting for that download.
  It also imports the copy's models without shadow meshes, a second
  position-only copy of each mesh: the shadow pass draws the full meshes instead.
- There are two packs: `index.pck` with the textures in desktop GPU formats
  (S3TC/BPTC/RGTC) and `index.mobile.pck` with phone ones (ETC2/ASTC). `shell.html`
  loads the one the GPU can sample; `?pack=desktop` or `?pack=mobile` forces either.
- Before hashing the export, `pack_handoff.py` adjusts the loader so MEMFS can
  keep the downloaded core pack's buffer. This saves a second pack-sized
  allocation at startup. Buffers supplied by callers still get copied.
  Run `node tools/web/test_pack_handoff.mjs` after a build to check the loader
  when upgrading Godot.
- After the export, `reblock_pack.py` recompresses the packs' scenes, meshes and
  fonts. Godot stores them as zstd in 4 KiB blocks, which compress poorly and
  don't shrink further under the server's gzip; each becomes a single level-19
  block, which Godot reads the same way. The packs download about 12 MB smaller.
  It uses the `zstd` tool, or Python 3.14's `compression.zstd`; on CI it fails
  without either.
- Each reblocked pack is then split (`split_pck.py`, by the rules in `packs.json`) into
  a core that the page boots with (about half the bytes) and later packs: `drive`
  (the baked sounds), `skies` (the Golden and Night panoramas), `storm`
  (Rain's cloud cover and tree line), `car-gt3rs`,
  `playground` and `extras` (the small and medium venues' buildings and the drawn
  tracks' structures). Only resources move; scripts, shaders and settings stay in
  the core. `pack_check.gd` fails the build if a resource in one pack refers to
  one in a later pack (car definitions on the web name their model by path,
  `web_cars.py`, so a car's model can wait in its own pack).
- The page starts fetching audio during circuit construction. On touch it
  offers tilt steering at the same time.
  The page downloads the later packs one at a time at low
  priority, writes each into the engine's file system between frames and the game
  mounts it (`WebContent`, `game/scripts/web/web_content.gd`, about 1 ms each).
  On desktop and touch, `storm`, `car-gt3rs` and `extras` wait for a request.
  This avoids buffering unused packs in the service worker during startup.
  Picking the GT3 RS, a sky, the playground or starting a drive waits
  behind a "Downloading" card with the bytes so far, and the car or sky changes
  when it is in. The menu opens on the Roadster from the core pack. A saved
  sky downloads during construction with daylight available until it arrives.
  A download that makes no progress for 20 s is dropped and retried; after two failures the card says it
  can't download it and is retrying.
  `?packs=hold` downloads nothing until asked (to test the waits), `?packs=lazy`
  or `?packs=eager` picks either behaviour, and `phoneRacer.packState()` reports
  each pack's bytes and state.
- The depth prepass is off on the web (`project.godot`): it drew every opaque
  object twice, and Apple's GPUs hide overdraw themselves.
- The page measures refresh rate during download. It uses the fastest median
  across six 15-frame windows so shader compilation started by a cache hit
  cannot hide an earlier steady refresh rate. Run `node tools/web/test_refresh.mjs`
  to exercise the sampler. Desktop browsers default to the 120 FPS setting,
  touch devices to 60 FPS. Saved settings win. The page
  skips whole display frames when needed, so a 120 Hz screen can show every frame
  at 120 or every other frame at 60. A 60 Hz screen still draws once per refresh.
- Desktop can use twice the baseline 3D pixels (1.65 pixels per CSS pixel,
  1800 rows), up to the canvas and 4K area. Touch uses the canvas up to
  1920 × 1080 pixels by area on every tier. `?GFX_OUTPUT=<fraction>` overrides
  that starting size.
- FrameGuard steps down when a quarter of a second's frames miss 60 fps (or
  the display rate if lower). Desktop trades 4x MSAA for 2x and reduces the
  scale to 70% of baseline. Touch steps down to 75% of the starting size,
  without an additional tier multiplier. Recovery takes at least eight good
  seconds per step. The last automatic step disables blur. Changing shadow mode
  would compile shaders mid-drive, so that only happens by hand.
  `?GFX_GUARD=<0-6>` holds a level. 5 draws the sun shadow only near the camera
  and 6 turns it off.
- Motion blur (`MotionBlur`, `game/scripts/world/motion_blur.gd`) is drawn in the
  same pass as FXAA (`web_post.gdshader`), on the 3D's own pixels. At canvas
  resolution the final picture runs the shader directly. Only a smaller 3D
  image needs an intermediate render target before upscaling. Motion blur acts
  by the camera's motion over an 8 ms shutter, from 60 km/h up to full strength at
  200 km/h, at most 3% of the picture's height (2% and 6 taps on touch). Without
  a depth buffer, each pixel's depth is taken from the road's plane under the car;
  the interface, the followed car and the nearest others on the screen (six in
  all) stay sharp: each pixel's ray is tested against each car's box, wings
  included, so the mask follows the box's outline. So does the hood, from its
  front edge down (per car, through the live lens). There is none in the menu,
  while paused or rewinding, in the cockpit and overhead views, while looking back
  or around from the hood or bumper, or for a moment after a cut (the chase
  camera's snap or blend, or a teleport); a long frame is not a cut. At night it
  is at half strength, and the FrameGuard turns it off from its last level. It is
  a setting (Settings, Motion blur), off by default on touch screens and when
  the browser asks for reduced motion. `?GFX_BLUR=1` or `=0` forces it on or off, and
  `?GFX_BLUR_NIGHT=<x>` sets the night strength, for comparisons.
- `?perf=1` shows frame times, missed frames, WebGL calls and draws per frame, the
  canvas and 3D sizes and the guard's level in a corner, and returns them from
  `phoneRacer.perf()`.
- Each car gets a soft contact shadow under its body and tyres
  (`CarContactShadow`, `game/scripts/car/car_contact_shadow.gd`): one draw per car,
  laid on the ground under it. `?CONTACT_SHADOW=<x>`
  scales its strength and `?CONTACT_SHADOW=0` turns it off, for comparisons.
- The page waits up to 350 ms for the service worker on a first visit.
  If the page downloads the engine, extension and core pack before the worker
  takes control, the next visit can reuse those files from the HTTP cache.
  The worker looks up each exact hashed URL with `only-if-cached` and keeps
  valid files in its own cache. It still fetches the pack's part list for
  future updates. A miss or a browser without that option leaves the usual
  downloads unchanged.
- The export writes deterministic `.gz.bin` copies of the engine, extension
  and core packs. On a cache miss the service worker tries the compact file,
  decompresses it and checks the file signature before returning the original
  bytes and MIME type. Progress can advance a whole file at a time. Browsers
  without gzip support and failed transfers use the ordinary files. Both
  paths share the same cache key. Run `node tools/web/test_boot_delivery.mjs`
  to check decoding, repeat loads and fallback without building the game.
- A browser with no service workers, such as Instagram's on iOS, unpacks the core pack's
  `.gz.bin` in the page instead (`unpackHere` in `shell.html`): 35 MB rather than 62.
  If that fails, the engine's loader retries with the ordinary file. Nothing is kept
  for the next visit beyond the HTTP cache.
- After a deploy, a returning player downloads only the changed parts of the core
  pack. `hash_names.py` cuts each core pack where its files start: a file of 32 KB or
  more is a part of its own, small neighbours share one. The `.gz.bin` stays an
  ordinary gzip file, with a zlib full flush after each part, so any run of parts
  decompresses on its own. `<pack>.parts.json` lists their sizes and SHA-256
  prefixes. The worker keeps that list with the pack, copies the parts both versions
  share and requests the rest with HTTP Range. It checks every part's hash, copied
  ones too. If anything doesn't match, or more than half the pack changed, it
  downloads the whole file as on a first visit. `serve.py` and `http.server`
  ignore Range, so there it always does. GitHub Pages compresses `.gz.bin` again
  for clients that accept gzip; browsers ask for ranges uncompressed, and the
  worker refuses a range whose `Content-Range` total isn't the plain file's size.
- The big files are named after their content (`index.<hash>.pck`,
  `index.<hash>.side.wasm`, `racer_godot.<hash>.wasm`, `config.<hash>.js`, the
  fonts...; `hash_names.py`), and a service worker (`game/web/sw.js`) keeps them on
  the device: hashed files come from its cache, the rest (the page, the manifest,
  the icons) from the network first. GitHub Pages revalidates every file after 10
  minutes with an ETag that changes on every deploy, so without it each deploy
  downloaded the whole game again. A deploy shows on the next load, and a visit
  after one downloads only the files that changed. `?sw=0` removes the worker and
  its cache; use it too to test a pack exported by hand over a build's hashed one
  (`mainPack` in `index.html`), which the worker would otherwise serve from its
  copy. Godot's own worker (the export's Progressive Web App option) isn't used: it
  keeps everything under one version per export, so each deploy downloads
  everything anyway, and it serves the page from its cache until every tab is
  closed.
- `manifest.webmanifest` (landscape, full screen) and the icons made from
  `game/icon_ios.png` (`web_icons.gd`) let a phone add the game to its home screen.
  iPhone Safari has no fullscreen for a page, so there the page suggests that
  instead (closing the hint is remembered).
- `shell.html` resumes the engine's AudioContext from its own "Tap to drive" (iOS
  only starts sound inside a tap, and the engine only sees taps on the canvas),
  quiets it while the page is hidden and tells the game, which pauses a race on
  touch as the iOS app does (`web_page.gd`), and answers a lost WebGL context with
  a message and a Reload button instead of the engine's alert.

## The web engine

The page doesn't run Godot's official web template. `tools/web/template.py` pins one
from [godot-dlss](https://github.com/sidlakkoju/godot-dlss), the fork the PC players use,
by release and SHA-256. It has no DLSS. It starts the game sooner because it skips the
default version of every scene shader, which nothing here draws. It also prepares
terrain collision faster.

- **Go back to Godot's engine:** set `USE = "stock"` in `template.py` and merge. The
  engine files are named after their content, so players get the other engine on their
  next visit and download nothing else.
- **Update it:** publish a release of the fork with the file its `Web template` workflow
  built, then change the tag in `FORK` and its SHA-256.
- **Compare both:** `RACER_WEB_TEMPLATE=stock tools/build_web.sh` or `=fork`.

A download with another SHA-256 stops the build, and so does an export whose engine isn't
the pinned one. `python3 tools/web/test_template.py` tests this.

## The phone link

Browsers can't take UDP, so the controller app talks to the game over a WebRTC data
channel (unordered, no retransmits) that carries the same packets as UDP. The two
find each other through a small pairing server, `web/signal/`: a Cloudflare Worker
with one Durable Object per room that only relays the offer, answer and ICE
candidates. Rooms are 10-character codes the browser keeps in `user://`, and the QR
code is `phoneracer://pair?room=<code>&signal=<wss URL>`. Game side:
`game/scripts/input/web_phone_link.gd`; phone side:
`controller/PhoneRacer/WebRTCLink.swift`.

Deploy the pairing server (needs a Cloudflare API token with the "Edit Cloudflare
Workers" template):

```bash
cd web/signal && npm install && CLOUDFLARE_API_TOKEN=... npx wrangler deploy
gh variable set PHONE_RACER_SIGNAL --body "wss://<worker>.workers.dev"
```

## Tests

Run `node tools/web/test_preloader.mjs` after a web export to check that
the generated loader retries an interrupted core pack and reports a failure
after four unsuccessful attempts. This test runs without a browser or server.

Run `node tools/web/test_entry.mjs` after the packaging step to verify the
landing page, game, and installed app paths in the Pages artifact.

CI launches the exported game in headless Chrome and waits for the car menu.
This catches missing engine methods and script errors specific to the WebGL
template. To repeat it locally with Chrome installed, serve the web build,
run `npm ci --prefix tools/web` and then `node tools/web/test_boot.mjs`.

After building and serving locally, run the touch startup check in Playwright
WebKit. It tries the steering button during and after loading, holds optional
packs, checks the canvas and render sizes at both ends of the automatic scale,
and reports time to the menu from the page's `phone-racer-menu` mark. The
test simulates tilt input, taps both Track buttons, alternates between the
built-in tracks twelve times, then reverses from Roadster Playground toward
Monkey Raceway. It checks that the jets fire without linking a new exhaust
program during the drive and that the page stays loaded.
Check permission prompts, frame rate and memory on a physical phone.

```bash
cd tools/web
npm ci
npx playwright install webkit
node test_touch_start.mjs http://localhost:8060
```

`test_inapp.mjs` opens the game as Instagram's iPhone browser does, upright and with a motion
prompt nobody answers, and checks that it reaches a race and drives without a tap on
anything. CI has no GPU and only checks as far as asking for the race (`software`), so run
the whole test yourself after changing the page, the menu or the touch controls.

```bash
node tools/web/test_inapp.mjs http://localhost:8060
```

`test_texture_units.mjs` drives by day, at night and in Rain with WebGL limited to what
Apple devices allow (16 textures per shader, 32 in all). Linux and Windows browsers
allow 32 per shader, so a shader over the limit, or Godot's own textures sharing a
unit with a material's (which turned the grass white on Macs and iPhones), only
shows up there. Run it after changing a shader:

```bash
node tools/web/test_texture_units.mjs http://localhost:8060
```

`test_phone_link.mjs` pairs the game in Chrome or Firefox with a fake phone
(`fake_phone.html`) and checks the whole link: input echoes and round-trip time,
state and menu packets, haptics while driving and reconnecting.

```bash
cd tools/web && npm install
python3 serve.py ../../build/web 8060 &
(cd ../../web/signal && npx wrangler dev --port 8787) &
node test_phone_link.mjs http://localhost:8060 ws://127.0.0.1:8787 chrome
```

## Visit counts

The published page counts its visits with [GoatCounter](https://sidlakkoju.goatcounter.com),
which sets no cookies. It also sends these events, each at most once per page load:

| Event | When |
|---|---|
| `play-online-start` | The game has loaded and shows the garage |
| `play-online-failed` | The page shows its error card |
| `engine-loaded` | The download finished and the engine runs |
| `quit-downloading`, `quit-building` | The player left before the garage showed, in that part of loading |
| `inapp-browser` | The page opened in another app's browser |
| `tilt-granted`, `-denied`, `-silent`, `-timeout` | How asking for tilt went: allowed and working, refused, no readings, no answer in 8 s |
| `race-start`, `hotlap-start`, `free-start`, `topspeed-start` | The player starts that mode. A race the page started itself counts from the first touch |
| `steer-tilt`, `steer-thumbs` | How a phone steered when that happened |
| `sideways-play` | The game was drawn sideways on an upright phone then |
| `driving-15s` | A key or touch at least 15 s after the first mode began: still driving |
| `exp-<name>-<a or b>` and the same with `-race`, `-drove` | A visitor in that experiment, who started a race, who was still driving at 15 s |
| `race-finish` | Player 1 finishes a race |
| `pair-phone` | A phone's first input arrives |
| `played-5min`, `played-15min`, `played-30min` | Minutes with the game loaded and its page showing |

GoatCounter counts a repeated event from the same visitor once per 8 hours, so the numbers
are players, not races. Add an event with `WebPage.count("name")`.

Nothing is sent by the native apps, whose App Store privacy label is "Data Not Collected",
or by local builds, CI, automated browsers and visitors who send Do Not Track. To leave out
your own visits, open the game once with `?nogc=1`, or
<https://sidlakkoju.github.io/#toggle-goatcounter>, in each browser. Test with a local build:
never open the published page in a browser that counts.

### Experiments

On a first visit outside other apps, half the visitors get the menu (`a`) and half go straight
to a quick race (`b`). `?exp=start-b` shows that one without counting. `tools/experiments.py`
prints how each variant does. To end an experiment, keep the winner and delete the other branch
of `pr.quickStart` in `shell.html`. The site's guide says how to read the results.

`test_experiment.mjs` checks who is put in it and what is counted, with GoatCounter
intercepted. It races, so it needs a GPU and CI doesn't run it.

```bash
node tools/web/test_experiment.mjs build/web
```

The rest of the site's events and how to query them are in the
[site's analytics guide](https://github.com/sidlakkoju/sidlakkoju.github.io/blob/main/site/ANALYTICS.md).
