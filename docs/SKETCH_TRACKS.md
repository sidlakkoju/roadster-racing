# Drawn tracks

The player draws a rough loop and the game turns it into a drivable circuit with elevation, kerbs, run-off, furniture, a racing line and a tuned AI. Isolated crossings get bridges or tunnels. Where several roads meet, open flyovers carry the upper levels.

The track pipeline is driven entirely by control points, so most of the work is turning a drawing into good control points and teaching the ground, physics and AI about two roads at one place.

## Results on the test drawings

| Step | Result | Time |
| --- | --- | --- |
| Clean the drawing into a circuit | 6 synthetic strokes (oval, figure eight, shallow eight, trefoil with 3 crossings, scribble with a pen loop and touching hairpin arms, unclosed stroke) meet the rules below; the tightest corner comes out at 15–16 m against the 18 m target | 1–60 ms |
| Elevation with grade separation | every crossing 6.8 m road to road; grade ≤ 11%, crests ≤ 0.35 g, compressions ≤ 0.9 g still hold | 1–2.5 s |
| Ground, deck and wheels | a ray from above lands on the deck, from under it on the lower road (both within 1 cm) | part of the build |
| Racing line (GDScript solver) | builds as on the built-in track | < 1 s |
| AI tuning (`racer_tune`, 22 threads) | figure eight: 30 of 30 verification laps clean, levels calibrated | 200 s |
| AI in the game | untuned: 66.6, 76.3, 68.2 s laps, 6 offs, 5 spins, 2 resets. Tuned: 53.97, 53.50, 53.50 s, clean. A 6-car Alien race: 0 contacts, 0 resets, 0 wall hits | |

## Cleaning a drawing (`sim/core/src/sketch.rs`)

`clean_sketch(stroke, params)` takes points in any units (screen pixels) and returns control points for `Track::new`, centred on x = 0 and starting at z = 0. In order:

1. Close the loop, scale it to the target length (default 2.4 km; the built-in circuit is 1.55 km) and resample every 5 m.
2. Cut out loops shorter than 260 m: a pen wobble, not a crossing.
3. Smooth away hand jitter (Gaussian, σ about 17 m).
4. Find the stretch that best makes a start/finish straight (300 m, or down to 165 m if the drawing has nothing straighter) and lay it straight. It stays away from crossings. If nothing is close to straight, the drawing is kept as drawn, and the circuit has no pit lane.
5. Relax the shape, at most 800 iterations:
   - smooth locally where a corner is tighter than 18 m radius;
   - push apart parts of the track that come within 37.8 m (two road widths, kerbs, verges and room for barriers) without crossing;
   - twist both roads at a crossing shallower than 40° until it is at least 40°, so the structure's span stays reasonable;
   - restore the length every 10 iterations.
6. Start the lap so the line sits on the straight, then resample control points every 16 m.

`audit` measures the result. `examples/sketch_report.rs` writes an SVG of each test drawing and its elevation profile; `tests/sketch.rs` checks the rules and the crossings.

## Crossings

`find_crossings` finds where the sampled track crosses itself. Each isolated crossing gets a seeded choice of bridge or tunnel. Elevation decides which road goes over.

**Repeated crossings.** If two crossings would share an approach, the generator groups their overlapping stretches along the lap, including across the start line. Each stretch has one place in the height order. For example, four passes through one point give six pairs of roads, three elevated decks and one road on the ground. The elevation search checks the gap across the whole overlap of each pair, including skewed approaches. It leaves room beyond the overlap for the deck to meet the hillside.

The terrain follows the lowest road. Each continuous upper stretch gets one collision surface, one steel deck and two parapets. Hammerhead piers can stand only where the full cap clears every road below. Each overhead crossing still has its own sound region. On both the upper and lower roads the barriers stay close, so the game omits gravel traps and paved run-off there and keeps the racing line off the kerbs. Only drawings with a flyover need fresh line and tuning caches. Saved strokes and layout hashes stay the same.

**One physical model for both.** The road on top always runs on a deck: the triangles in `Track::deck`, which `Track::ground_ray` raycasts alongside the terrain (the nearer hit wins) and which `collision_faces` gives to Jolt. The terrain ignores the over road along the deck span (`TerrainBuild::new` takes a skip mask), so the ground follows the road underneath. A bridge and a tunnel differ only in their walls and looks. This keeps the terrain a heightfield and keeps the wheels, the AI tuner and the game on one surface model.

**Elevation (`Separation` in `elevation.rs`).** For every candidate landscape, after the normal shaping:

- The road whose landscape is higher goes over, so the earthworks stay small.
- The over road gets a Gaussian hump and the under road a dip. Each is wide enough for the crest, compression and gradient rules at the speed the car arrives, and the depth is split so both need about the same length.
- The rules are then re-enforced by local smoothing only. The global rescale `shape_profile` uses would flatten the separation away.
- This repeats until both roads clear by `CLEARANCE` (6.5 m: 5.2 m headroom under a 1.3 m deck) in the middle, and the deck clears the lower road by `CORNER_CLEARANCE` (4.5 m) everywhere over the opening. On a slope and a skew one corner of the deck hangs much lower than its middle, and a tunnel's roof has to pass under it. Drawings lifted for a corner (`Track::pinched`) need fresh line and tuning caches. Candidates are scored with a penalty for earthworks and any missing clearance.
- The level start/finish zone gives way within 140 m of a crossing.

**Finding your own road.** `Track::nearest` and `RaceTrack.nearest` add a vertical penalty when a track has crossings, so a car on the bridge never snaps to the road underneath. The built-in track keeps the old 2D search.

**Drawing on the right road.** `NativeTrack.layered_heights_at` returns the first surface below a point given with a rough height. The road and kerb meshes use it, so the road on top is drawn on the deck.

**Furniture.** The barrier placer refuses to put a barrier within another stretch's clearance, and lays none beside a deck or beside the lower road where the structure's walls stand (see Barriers below). The structure supplies the parapets and walls there.

## What the built-in circuit keeps

Every new path is taken only when a track has crossings or was drawn.

## Drawing and saving in the front end

The track step lists the built-in circuit, the player's saved tracks (name, length, crossings, an outline, and the AI status), then **Draw a new track**.

- **Drawing screen** (`scripts/menu/track_sketch.gd`): draw one loop; the cleaned circuit is drawn over it with each crossing marked bridge or tunnel. Short, medium or long (1.6, 2.4, 3.4 km), a name (defaults to "Track N"), Clear, Save, Back. A line or an open stroke is refused with a message before cleaning.
- **Saving** (`scripts/world/user_tracks.gd`): one JSON file per track in `user://tracks/<id>.json` (`PHONE_RACER_TRACKS_DIR` moves it). It keeps the raw stroke (rounded to 0.1 px), the length, the name, created and last-raced dates, the best lap per car, the cars the AI has been tuned for, and `layout_hash` (`RaceTrack.layout_hash()` of the cleaned control points). The outline and crossings are stored too, only for thumbnails. The track itself is always rebuilt from the stroke and length, since `clean_sketch` is deterministic.
- **Picking a track** stores `user:<id>` in `RaceSettings.track`. The drive scene is built around one track, so choosing a different one rebuilds the scene (`DriveScene.rebuild_for_track`) with the same settings and reopens the menu on the same step; the 3D background then previews the chosen track. Stepping through the list waits 0.6 s before rebuilding. Picking the circuit again rebuilds the circuit, which resets everything drawn-track specific.
- **Rename and delete**: buttons on the track card, or R and Del; delete asks first.
- **AI**: `AiTuner` starts a drawn track from the default parameters on the solved line (an empty `TrackTune`), as `racer_tune` does for a drawing, and caches the result per layout and car as before. A drawn track no longer counts as covered by the circuit's shipped tune.
- Test: `tests/user_tracks_test.gd`.

## Trying it

- **In the game:** Track step → Draw a new track.
- **From a file:** `SKETCH_TRACK=stroke.json` (a JSON array of `[x, y]`) builds that drawing in place of the circuit, in the game or any test.
- **Tuning the AI for it:** `SKETCH=stroke.json WORK=… INSTALL=0 racer_tune pipeline`, then `TRACK_TUNE=…/track_tune.tres` loads the tune in the game.

## Known gaps

- **Tuning on creation.** The background tuner now runs for a saved track while it is shown in the menu or driven (about 75 s for the figure eight on this machine, paused while racing). Races are offered straight away; the AI is untuned until it finishes. A shorter "quick" pipeline could make that faster.
- **Visual gaps at crossings.** Grass under the deck is lowered as if under a road; the terrain shader's surface field near a crossing can pick the wrong road; the floodlights still light the road surface inside a tunnel.
- **Pit lane.** Only drawings with a start straight of about 165 m or more get one: the shortest lane is 60 m, and the approaches take the rest. The figure eight's pit building was dropped as overlapping a road.

## Bridges and tunnels

`game/scripts/world/track_structures.gd` assembles each crossing from the 2 m kit in `art/env/scripts/build_structures.py` (catalogue in [`art/env/ASSETS.md`](../art/env/ASSETS.md)). The variant is picked per crossing from a seed of the track's layout hash, so a drawing always gets the same structures.

| Variant | Kind | What it is |
|---|---|---|
| `beam` | bridge | precast concrete I-girders on bearing shelves, board-marked concrete abutments, concrete parapet with a steel rail |
| `steel` | bridge | half-through riveted plate girders (they are the parapets) with cross girders under the deck, coursed stone abutments |
| `arch` | bridge | concrete skew arch with spandrel faces; the vault is sheared to the crossing angle |
| `box` | tunnel | cut-and-cover box: tiled walls, ribbed slab roof, concrete portal with a hood |
| `brick` | tunnel | brick vault with wall lights, brick portal with stone voussoirs and string course |
| `green` | tunnel | precast concrete vault with ribs, stone headwall with a projecting concrete ring |

`STRUCTURE_VARIANT=<name>` forces isolated crossings to one variant without changing the roads or deck collision. A comma-separated list such as `STRUCTURE_VARIANT=steel,brick` gives each kind its own variant. Stacked crossings always use the open steel kit so that a wall or portal cannot block another level.

How a crossing is fitted:

- **Deck plane.** The deck is rarely level: `Crossing.deck_plane` fits a plane under the stretch of deck over the opening, and girders, bearing shelves and the arch hang a fixed depth below it, so a bridge on a grade slopes with its road.
- **Walls.** `Crossing.trace` scans the ground on each side of the lower road for the toe and the crest of the cut. Retaining walls stand just in front of the toe, as tall as the crest, and rake down to the ground at their ends. Wall modules are 12 m deep, so they follow any slope; a turf shelf closes the gap behind each wall. Return walls under the deck edges hide the end of the embankment.
- **Tunnels.** Lining rings follow the lower road. The crown rises with the road where it climbs towards a mouth, limited by the underside of the deck. Turf covers the roof from the deck out to the portals and blends into the ground at the sides. Three lamps per tunnel light the inside; lining materials ignore the circuit's floodlights.
- **Joints.** A kit module is modelled straight, so placing each one with its own rigid transform leaves a wedge open between neighbours on the outside of every bend, makes them overlap on the inside, and opens a step where the bank or the grade changes. Every run (deck, parapets, girders, return walls, retaining walls and copings, tunnel rings, linking barriers) is instead a list of joint frames, one per joint, and each module is bent between the two frames at its ends (`RunBend`, `game/scripts/world/run_bend.gd`): its start section is drawn in one frame and its end section in the next, so both modules at a joint put the same section in the same place. Deck frames carry the road's cross-fall, so parapets and slabs follow a banked deck; wall lines are mitred at every bend. The bent modules are baked into one mesh per eight modules and detail level.
- **Deck surface.** The kit's footway starts 7.5 m from the centre line, but the road mesh ends at 6.5 m and kerbs only run through corners. `TrackStructures.deck_mesh` moves the footway's inner edge under the road's edge, so the deck is closed from the road to the parapet.
- **Barriers.** Trackside barriers stop `LINK_POINTS` track points short of each deck end and wherever a tunnel, abutment or wing wall stands beside the lower road (`TrackStructures.keep_clear`); the structure is the barrier there. `link_barriers` carries each parapet on to the trackside barrier line with concrete barriers that swing out from the deck edge and settle onto the embankment. The first one takes the parapet's end section as its own, so the two meet square.
- **Checking it.** `tests/structure_audit.gd` (headless) builds the built-in circuit, five drawings with every kit variant and a five-level stack and walks every run: the distance between each module's end and the next one's start on both faces, stretches of wall face with no collision box behind them, the deck's surface between road and parapet, wall feet above the ground, pieces that float, are buried or stand on the road, parapets that do not meet a barrier, and tunnel roofs less than 3.1 m above the road. It exits 1 if anything is over tolerance. `tests/structure_shots.gd` takes close-ups of every crossing and of the tightest barrier bends.
- **Collision.** Parapets, retaining walls, tunnel walls, portal jambs and the linking barriers are boxes on `Car.WALL_LAYER` with friction 0.3. Nothing is added to the ground layer.
- **Limits.** Beam and steel abutments stand as close as 9.2 m to the lower road's centre line and arch and tunnel walls at 9.9 m, inside the ±13.9 m corridor that sets the deck's span, because the cut's toe is there. The arch's crown is 1.55 m under the road rather than 1.3 m. Headroom is printed for each crossing when the track loads; it is lowest (about 3.3 m at 40°) on shallow crossings where the upper road is on a grade.

## Limits for new models

- **Deck:** the over road's driving surface, from `Track::deck`. Half-width `DECK_HALF` = 8.9 m (6.5 m road, 1.4 m kerb, 1 m to the parapet). Banked up to 4.5° and possibly on a gentle crest. The structure sits under it; do not put anything on top of it but parapets.
- **Span:** the over road is on the deck for ±`span` track points (2 m each) around the crossing. That is about ±(13.9 / sin θ + 6) m, θ = crossing angle, 40–90°. Expect skewed spans.
- **Clearance:** road to road at least 6.5 m. The deck plus its structure must stay within 1.3 m below the over road (1.9 m for a tunnel roof).

## Sound in tunnels and under bridges

Cars sound different under a structure, as in recordings of real cars in tunnels (reference clips and an index in the gitignored `art/audio/reference/tunnel/`, measured in the PR that added this).

**What the recordings show:**

- **Entering a tunnel** lifts 1–4 kHz by about 5–8 dB within the first second. In a long tunnel the lift keeps building for several seconds, to +10–17 dB.
- **The bass does not change.** Below about 200 Hz it stays the same or dips slightly.
- **Inside a long tunnel** the tail rings for 1–2 s.
- **Leaving,** the lift collapses within about 0.3 s.
- **Under a bridge** there is about +1–2 dB above 1.5 kHz for a quarter of a second.

**How it works:**

- **The DSP.** `racer_core::tunnel_audio` models the early reflections between the walls, the roof and the road with image sources of the tunnel's box cross-section. An eight-line feedback delay network makes the tail, and its level builds with the distance travelled inside. Everything the structure adds is high-passed at 700–1000 Hz. The reflection off a portal's face is heard on the approach: its delay shortens as the face comes closer, and it merges into the roof's reflection at the portal.
- **The bus effect.** `NativeTunnelEffect` (`sim/godot/src/tunnel_bind.rs`) runs the DSP on a bus and passes the bus through untouched while nothing is overhead.
- **Where each structure is.** `TrackStructures.covers` records each crossing's covered stretch of the lower road: its length, roof height and wall distance. A tunnel is 32 m long at a right-angle crossing and up to about 64 m at 40°. A bridge covers the deck's width.
- **How each variant sounds.** `TunnelAcoustics` (`game/scripts/audio/tunnel_acoustics.gd`) holds the materials per variant. Box tunnels are the brightest and longest, brick the darkest. Bridges are open at the sides and much weaker.
- **Where the listener is.** `CarAudio` locates the listener by the followed car's track index plus the camera's offset along the road. A car on the deck has the upper road's indices, so it stays in the open.

**Buses.** The own car's `Own` bus gets the listener's tunnel. The `Opponents` bus hears the listener's tunnel, or, when the listener is in the open, the tunnel the loudest enclosed opponent is in.

**Tracks without structures.** The effect is only added when a track has structures, so the built-in circuit's audio is unchanged.

**Checking it:**

- `tests/audio_render.gd` with `SKETCH_TRACK` renders the lap through the tunnel effect; `TUNNEL_OFF=1` renders it without.
- `tests/tunnel_audio_capture.gd` records the live game in a race through the tunnels.
- `sim/core/examples/tunnel_wav.rs` runs any WAV through a tunnel at a set speed, for calibrating.
