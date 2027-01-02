class_name DriveScene
extends Node3D

# Where the player's car waits, hidden, while the menu or an AI hot lap runs.
const PARK_SPAWN := Transform3D(Basis(), Vector3(0, 0.7, 0))
const HOT_LAP_LEVEL := 5.0
## What the loading card says while the web build warms its shaders up.
const WARMUP_STAGE := "Preparing the graphics"
const SOLO_RUN_UP := 60
const Drizzle := preload("res://scripts/rain/drizzle.gd")

@onready var car: Car = $Car
@onready var track: RaceTrack = $RaceTrack
@onready var receiver: PhoneReceiver = $PhoneReceiver
@onready var camera: ChaseCamera = $ChaseCamera
@onready var hud: DriveHud = $UI/Hud
@onready var pairing: PairingPanel = $UI/Pairing
@onready var tuning_panel: TuningPanel = $UI/TuningPanel

var shaper: SteeringShaper
var schema: TuningSchema
var remote: TuningRemote
var feedback: CarFeedback
var audio: CarAudio
var haptics: HapticsLink
var players: LocalPlayers
## Split screen, on desktop only. Its scripts are left out of the iOS and web builds, so
## these have no types and stay null there.
var split
var split_debug
## The SplitGarage, or null like the split view.
var garage
var race: RaceDirector
var recorder: LapRecorder
var time: TimeControl
var ghost: GhostRacer
var guard: BoundsGuard
var line_view: RacingLineView
var assist: DriverAssist
# The difficulty turned the racing line on, so an unassisted one turns it off again.
var _line_helped := false
var planner_view: PlannerView
var ai_tuner: AiTuner
var playground: Playground
## The scene being built for the next track (see rebuild_for_track).
var _next: DriveScene
var _next_track: RaceTrack
var _next_line: RacingLine
var _next_job: LoadJob
## Main-thread work starts at phase 0 on web and iPhone, or phase 2 after
## a desktop worker finishes. Track, racing line, scenery, then done.
var _pacer: BuildPacer
var _paced_phase := 0
var _next_args := {}
var _queued := {}
## The menu went back to this scene's own track while a worker was building another.
var _unwanted := false
var _finishing := false
## The track being built is for a drawing that isn't saved yet (see build_ahead).
var _ahead := false
var watched: Competitor
var rig: GraphicsRig
var _desktop: Node
var drizzle: Drizzle
var _metal_rays: Node
var _metal_support := -1
var view: View3D
var menu: FrontEnd
var showroom: Showroom
var refill_pad: RefillPad
var _inspecting_drive := false
var _resume_drive := false
var _hidden_for_tuning: Array[Node] = []
var menu_ui: MenuUi
var track_sketch: TrackSketch
var pause_menu: PauseMenu
var hud_layout: HudLayout
var car_controls: CarControls
var roadster_console: RoadsterConsole
var roadster_radio: RoadsterRadio
var settings_panel: SettingsPanel
var touch: TouchControls
## The web build's shader warm-up while it runs (see ShaderWarmup), what covers the
## picture meanwhile (a held frame; at startup the page's loading screen does), and
## what to do once it's done.
var warmup: ShaderWarmup
## The web's baked far shadow (FarShadow), when the graphics have one.
var far_shadow: FarShadow
var cover: CanvasLayer
var _after_warmup := Callable()
var _playground_queued := false
var _after_playground := Callable()
## Web: what waits for content packs (WebContent), oldest first: [paths, what is coming,
## then, whether it still should (a Callable, or none for always), whether it's the
## menu's start], and the busy card shown for them.
var _fetches: Array = []
var _content_card := ""
var _build_waits := ""
var _car_wait_most := 0.0
var _car_wait_since := 0
## Called once the far shadow has baked (see warm_up_first).
var _after_bake := Callable()
var open_menu := -1
## Set by rebuild_for_track on the scene that replaces this one: the track to build,
## the settings and playground to keep, the menu step to open on and a mode to start
## straight away.
var track_choice := ""
var carried_settings: RaceSettings
var carried_playground: Playground
var menu_screen := "car"
var start_after := ""
var place := "track"
var solo_hot_lap := false
## A racing line already built for this scene's track (by the scene that built it in
## the background, or the web boot scene), so RaceDirector.build_line doesn't load it again.
var prebuilt_line: RacingLine

# Fastest speed (m/s) since the car last started or reset, and the best of the
# session, shown on the playground.
var run_top := 0.0
var best_top := 0.0
var lap_time := -1.0
var last_lap := -1.0
var best_lap := -1.0
## Lap times since the mode was started, without laps a rewind undid.
var laps := PackedFloat32Array()

var _keyboard_steer := 0.0
var _last_buttons := 0
var flight_tune := preload("res://scripts/drive/flight_tune.gd").new()
var _fly_down := false
var _air_time := 0.0
var _neutral := Vector3.ZERO
var _phone_pilot := false
var _clock := 0.0
var _lap_start := -1.0
var _track_index := -1
var _grip_seen := -1.0
var _grip_steady := 0.0
var _car_index := -1
var _paint_index := -1
var _lighting_index := -1
var _shown_skies := {}
var _graphics_index := -1
var _line_was := false
var _trace := PackedFloat32Array()
var _best_trace := PackedFloat32Array()
## The lap before this one, for a rewind back over the line.
var _last_trace := PackedFloat32Array()

## The drive scene in the tree. A different track means a new scene (see
## rebuild_for_track), so anything that keeps a DriveScene should read this.
static var current: DriveScene
static var _bench_started := false
static var _display_rate := 120


func _enter_tree() -> void:
	current = self
	if not _bench_started and OS.get_environment("PHONE_RACER_BENCH") != "":
		_bench_started = true
		var bench: Node = load(OS.get_environment("PHONE_RACER_BENCH")).new()
		get_tree().root.add_child.call_deferred(bench)
	resolve_track()
	if _wants_menu() or OS.has_feature("web"):
		_pick_car_before_ready()


## Car builds its model before the scene is ready. Give it the launch choice
## up front so it never builds a placeholder Porsche on the way to the menu.
func _pick_car_before_ready() -> void:
	var c := get_node("Car") as Car
	if c == null or c.is_node_ready() or c.definition != null or c.tuning != null:
		return
	var s := carried_settings
	if s == null:
		s = RaceDirector.load_settings(_wants_menu())
	c.definition = CarCatalog.get_car(present_car(clampi(int(roundf(s.car)), 0, CarCatalog.count() - 1)))


## Picks the track this scene builds and hands it to its RaceTrack. It reads only this
## scene's settings and the saved ones, so the web boot scene calls it before the scene
## enters the tree, to build the track first.
func resolve_track() -> void:
	var id := track_choice
	# Tests and SKETCH_TRACK hand over a drawing directly; they win over
	# the saved choice when nothing picked a track explicitly. The saved choice only
	# applies when the front end opens, so scripts and tests that drive straight away
	# stay on the circuit.
	var handed := not RaceTrack.sketch_stroke.is_empty() or OS.get_environment("SKETCH_TRACK") != ""
	if id == "" and not handed and _wants_menu():
		var s := carried_settings if carried_settings != null else RaceDirector.load_settings(true)
		if UserTracks.is_user_id(s.track) and UserTracks.exists(s.track):
			id = s.track
	(get_node("RaceTrack") as RaceTrack).track_id = id


func _ready() -> void:
	var saved := SavePath.read(TuningSchema.SHAPER_PATH)
	shaper = load(saved) if ResourceLoader.exists(saved) else SteeringShaper.new()
	receiver.process_physics_priority = -20
	pairing.port = receiver.port
	process_physics_priority = -10
	process_mode = Node.PROCESS_MODE_ALWAYS
	track.process_mode = Node.PROCESS_MODE_PAUSABLE
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	car.track = track
	if track.frontier != null:
		($ProvingGround as ProvingGround).remove_plane()
		camera.far = Frontier.VIEW_FAR
	feedback = CarFeedback.new()
	feedback.name = "CarFeedback"
	feedback.car = car
	feedback.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(feedback)
	audio = CarAudio.new()
	audio.name = "CarAudio"
	audio.car = car
	audio.feedback = feedback
	audio.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(audio)
	haptics = HapticsLink.new()
	haptics.name = "HapticsLink"
	haptics.receiver = receiver
	haptics.feedback = feedback
	haptics.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(haptics)
	race = RaceDirector.new()
	race.name = "RaceDirector"
	race.track = track
	race.process_mode = Node.PROCESS_MODE_PAUSABLE
	if carried_settings != null:
		race.settings = carried_settings
	elif _wants_menu():
		race.settings = RaceDirector.load_settings(true)
	add_child(race)
	playground = carried_playground if carried_playground != null else Playground.new()
	carried_playground = null
	playground.name = "Playground"
	playground.process_mode = Node.PROCESS_MODE_PAUSABLE
	playground.cars_source = _marking_cars
	# The web builds the playground's pieces and parked cars when it's first wanted
	# (playground_first), unless the saved choice opens on it.
	# On the web its pieces can also still be on their way (WebContent).
	playground.defer_pieces = ShaderWarmup.enabled() and (race.settings.track != "playground"
		or not WebContent.has_all(Playground.content_paths()))
	var carried := playground.complete
	add_child(playground)
	if carried:
		playground.reset_lineup()
	audio.race = race
	_apply_car_choice()
	race.set_wet(_wet_pavement(roundi(race.settings.lighting)), car.tuning)
	race.build_line(car.tuning, prebuilt_line)
	prebuilt_line = null
	recorder = LapRecorder.new()
	recorder.name = "LapRecorder"
	recorder.car = car
	recorder.line = race.line
	recorder.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(recorder)
	line_view = RacingLineView.new()
	line_view.name = "RacingLineView"
	line_view.car = car
	line_view.race = race
	line_view.track = track
	add_child(line_view)
	race.line_built.connect(line_view.refresh, CONNECT_DEFERRED)
	race.line_built.connect(_on_line_built, CONNECT_DEFERRED)
	_on_line_built()
	if track.surfaces != null and track.surfaces.marks != null:
		track.surfaces.marks.cars = _marking_cars
	if track.furniture != null:
		track.furniture.race = race
		track.furniture.cars_source = _marking_cars
		if track.furniture.garages != null:
			track.furniture.garages.drive = self
	refill_pad = RefillPad.new()
	refill_pad.setup(self)
	track.add_child(refill_pad)
	planner_view = PlannerView.new()
	planner_view.name = "PlannerView"
	planner_view.race = race
	planner_view.visible = false
	add_child(planner_view)
	ai_tuner = AiTuner.new()
	ai_tuner.name = "AiTuner"
	ai_tuner.car = car
	ai_tuner.race = race
	add_child(ai_tuner)
	ai_tuner.tuned.connect(_on_ai_tuned)
	time = TimeControl.new()
	time.name = "TimeControl"
	time.drive = self
	add_child(time)
	ghost = GhostRacer.new()
	ghost.name = "Ghost"
	ghost.drive = self
	add_child(ghost)
	guard = BoundsGuard.new()
	guard.name = "BoundsGuard"
	guard.car = car
	guard.track = track
	guard.respawn = func() -> void:
		run_top = 0.0
		_lap_start = -1.0
		return_to_road(car, race.player)
	guard.returned.connect(_on_returned)
	guard.in_view = func() -> bool: return watched == null
	guard.cover(hud)
	add_child(guard)
	schema = TuningSchema.new(car, shaper)
	schema.register("race", race.settings, RaceDirector.SETTINGS_PATH, RaceDirector.ROWS)
	schema.register("difficulty", race.difficulty(), DifficultyPreset.tuning_path(race.settings.difficulty), DifficultyPreset.ROWS)
	assist = DriverAssist.new(race)
	apply_difficulty()
	schema.register("haptics", haptics.tuning, HapticsLink.TUNING_PATH, HapticsLink.ROWS)
	schema.register("audio", audio.tuning, audio.TUNING_PATH, audio.ROWS)
	schema.register("engine", _engine_sound(), car.definition.engine_sound_path(), audio.ENGINE_ROWS)
	remote = TuningRemote.new(receiver, schema, goto)
	remote.on_racing_line = toggle_racing_line
	remote.on_watch = watch
	remote.on_overlay = toggle_planner
	remote.on_garage_close = close_garage_panel
	camera.target = car
	camera.receiver = receiver
	camera.time = time
	hud.car = car
	hud.receiver = receiver
	hud.drive = self
	tuning_panel.schema = schema
	players = LocalPlayers.new()
	players.name = "LocalPlayers"
	players.drive = self
	add_child(players)
	audio.players = players
	if players.can_split():
		split = load("res://scripts/split/desktop/split_view.gd").new()
		split.drive = self
		add_child(split)
	rig = GraphicsRig.new()
	rig.cars_source = _marking_cars
	rig.furniture = track.furniture
	add_child(rig)
	if Graphics.env_tier_set():
		race.settings.graphics = float(Graphics.tier_index())
	elif carried_settings == null and not ResourceLoader.exists(SavePath.of(RaceDirector.SETTINGS_PATH)):
		if Graphics.mobile():
			race.settings.graphics = float(Graphics.TIERS.find("low"))
		elif not Graphics.web() and DisplayServer.get_name() != "headless":
			race.settings.auto_quality = true
			if Graphics.tier_count() > Graphics.TIERS.size():
				race.settings.graphics = float(Graphics.ALL_TIERS.find("rt"))
	# The web always draws the 3D through a View3D: its size is how the web scales
	# the 3D, in one upscale (see Graphics.view_output and FrameGuard.WEB_STEPS).
	if Graphics.mobile() or Graphics.web() or Graphics.settings.output < 1.0:
		view = View3D.new()
		add_child(view)
	if Graphics.mobile() or Graphics.web():
		if race.settings.frame_rate <= 0.0:
			if Graphics.web():
				# Aim for one frame per refresh on fast desktop displays. The page
				# matches the actual display rate and respects a saved 60 fps choice.
				race.settings.frame_rate = 60.0 if WebPage.touch() else 120.0
			else:
				race.settings.frame_rate = float(Graphics.mobile_default_frame_rate())
		_apply_frame_rate()
	if Graphics.web():
		var guard := FrameGuard.new()
		guard.name = "FrameGuard"
		guard.viewport = view_3d()
		guard.drive = self
		add_child(guard)
	if FarShadow.enabled():
		far_shadow = FarShadow.new()
		far_shadow.sun = lighting().sun
		far_shadow.caster_roots = [track, playground]
		far_shadow.receivers_source = _far_receivers
		add_child(far_shadow)
	_apply_lighting()
	_apply_graphics()
	# The standalone rain film installs its own shaders and a mirror.
	if race.settings.metal_rays and OS.get_environment("PHONE_RACER_BENCH") != "res://tools/rain/rain.gd":
		set_metal_rays(true)
	_build_menu()
	WebPage.on_race(quick_race)
	if _wants_menu():
		menu.open(menu_screen)
		if start_after != "":
			menu.start.call_deferred()
	else:
		goto("track")
	if ShaderWarmup.enabled():
		if track.defer_terrain_collision:
			_warm_up(Callable(), track.build_terrain_collision, true)
		else:
			_warm_up()
	elif ShaderAhead.enabled():
		add_child(ShaderAhead.new(self))


## Builds what a launch needs before this scene enters the tree, on a worker like a
## track change, so the desktop boot scene (boot_desktop.gd) can keep drawing.
func prebuild() -> void:
	resolve_track()
	var rt := get_node("RaceTrack") as RaceTrack
	var settings := RaceDirector.load_settings(_wants_menu())
	var chosen := CarCatalog.get_car(clampi(roundi(settings.car), 0, CarCatalog.count() - 1))
	# Plan with wet grip like RaceDirector.build_line, which keeps this line.
	var plan := RaceDirector.planning_tuning(chosen.load_tuning(), _wet_pavement(roundi(settings.lighting)))
	var limits := CarLimits.new(plan)
	var line: Array[RacingLine] = []
	# The garage grid and playground show the whole lineup. Start this job first: the track job
	# starts one for its models only if it counts no other beside it (LoadJob.has_room).
	var cars_job := LoadJob.new(func() -> void:
		for index in CarCatalog.LINEUP:
			CarCatalog.get_car(index).model_scene()
			CarCatalog.get_car(index).baked_geometry()
	, "Load launch cars")
	var track_job := LoadJob.new(func() -> void:
		rt.prepare()
		var solved := RacingLine.new(rt, limits)
		solved.build()
		line.append(solved)
	, "Build launch track")
	await _join_launch_job(cars_job)
	# Cook the pick meshes alongside the circuit so the first garage frame
	# and the first switch to another car only have to attach the bodies.
	var shapes := await CarPicker.prepare_shapes()
	var picks := RaceTrack.cook_shapes(shapes) if not shapes.is_empty() else {}
	await _join_launch_job(track_job)
	prebuilt_line = line[0]
	rt.prepare_terrain_space()
	var pacer := BuildPacer.new()
	# Only the spinner draws meanwhile, so favour the build.
	pacer.minimum_usec = BuildPacer.MAX_SLICE_USEC
	await rt.finish(pacer)
	while not picks.get("done", true):
		await pacer.frame()


static func _join_launch_job(job: LoadJob) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	while not job.done():
		await tree.process_frame
	job.finish()


## Which catalogue track this scene was built with: "circuit", "user:<id>", or
## "sketch" for a drawing from a test or SKETCH_TRACK.
func built_track_id() -> String:
	return track.built_id


func drawn_track_id() -> String:
	return track.built_id if UserTracks.is_user_id(track.built_id) else ""


## Builds the scene again around another track: the track, its terrain, furniture,
## racing line and AI all derive from the layout, so a fresh scene is the one path
## that resets everything. The settings object carries over, and the menu reopens on
## `screen` (and starts `mode` straight away when one is given). The new circuit
## builds on a worker or in slices while this menu keeps running. The old scene
## leaves the tree before the new one enters, with the last frame held in between.
## Asking again for the track being built updates where the menu goes afterwards; asking for
## a different one queues it, and the stale build is dropped when it finishes.
func rebuild_for_track(id: String, screen := "track", mode := "") -> void:
	menu._flush_save()
	_unwanted = false
	if _next != null:
		if _next_args["id"] == id and not _next_track.abandoned:
			_next_args["screen"] = screen
			_next_args["mode"] = mode
			_queued = {}
			if _ahead:
				_ahead = false
				_next_track.ahead = false
				# The name can be typed after the build began.
				if _next_track.structures != null and _next_track.structures.signs != null:
					_next_track.structures.signs.set_title(TrackCatalog.display_name(id))
			return
		if _pacer == null:
			if _ahead:
				_ahead = false
				_next_track.abandoned = true
			_queued = {"id": id, "screen": screen, "mode": mode}
			return
		# A build on the main thread can stop where it is, so the new one starts now.
		_cancel_paced()
	_begin_build(id, screen, mode)


## Starts building the track of a drawing before it is saved, out of sight, so little is left
## to wait for on Save. Saving asks for the same id (rebuild_for_track), which takes the
## build over wherever it has got to. drop_ahead() ends it. Does nothing while a track the
## player chose is building.
func build_ahead(id: String) -> void:
	if track_building() or ahead_id() == id:
		return
	drop_ahead()
	if _next != null:
		# A worker is still ending the last one.
		_unwanted = false
		_queued = {"id": id, "screen": "track", "mode": "", "ahead": true}
		return
	_begin_build(id, "track", "", true)


## The unsaved drawing whose track is being built or is ready ("" when none).
func ahead_id() -> String:
	if _queued.get("ahead", false):
		return _queued["id"]
	return _next_args["id"] if _ahead else ""


func drop_ahead() -> void:
	if ahead_id() == "":
		return
	_ahead = false
	if _next_track != null:
		_next_track.abandoned = true
	cancel_build()


## Drops the build in progress. One on a worker can't stop, so it goes when it finishes.
func cancel_build() -> void:
	_queued = {}
	_ahead = false
	if _pacer != null:
		_cancel_paced()
	else:
		_unwanted = _next != null


## True while a track is being built for the scene that replaces this one.
func track_building() -> bool:
	return _next != null and not _unwanted and ahead_id() == ""


## Which track is being built ("" when none).
func building_track_id() -> String:
	if ahead_id() != "":
		return ""
	if not _queued.is_empty():
		return _queued["id"]
	return _next_args.get("id", "") if _next != null else ""


## 0..1 progress of the background build and what it is doing.
func track_build_progress() -> float:
	if _next == null:
		return 0.0
	if _finishing:
		return 0.95
	if _pacer != null:
		return paced_progress(_next_track, _next_line, _paced_phase) * 0.95
	var line := _next_line
	if line != null:
		return 0.62 + 0.18 * line.solve_progress
	return _next_track.build_progress * 0.62 / 0.8


func track_build_stage() -> String:
	if _next == null:
		return ""
	if _build_waits != "":
		var failing := WebContent.failures(menu.car_def().model_paths()) >= WebContent.FAILS_SHOWN
		return ("Can't download %s, retrying" if failing else "Downloading %s") % _build_waits
	if _finishing:
		return "Finishing up"
	if _pacer != null:
		return paced_stage(_next_track, _paced_phase)
	if _next_line != null:
		return "Finding the racing line"
	return _next_track.build_stage


## 0..1 progress of a paced build (see _paced_build): the track, then the line, then
## the structures and furniture. Shared with the web boot scene.
static func paced_progress(rt: RaceTrack, line: RacingLine, phase: int) -> float:
	match phase:
		0:
			return rt.build_progress / 0.8 * 0.65
		1:
			return 0.65 + 0.2 * (line.solve_progress if line != null else 0.0)
		2:
			return 0.85 + 0.15 * clampf((rt.build_progress - 0.8) / 0.2, 0.0, 1.0)
	return 1.0


static func paced_stage(rt: RaceTrack, phase: int) -> String:
	if phase == 1:
		return "Finding the racing line"
	return rt.build_stage


## Web has no workers. Keep iPhone model loads off the pool used by Metal
## shader compilation during track changes, just as on the opening splash.
static func paced_builds() -> bool:
	return OS.has_feature("nothreads") or OS.has_feature("ios_metal") or OS.get_environment("PHONE_RACER_PACED") == "1"


func _begin_build(id: String, screen: String, mode: String, ahead := false) -> void:
	var fresh: DriveScene = load(scene_file_path).instantiate()
	fresh.track_choice = id
	var rt := fresh.get_node("RaceTrack") as RaceTrack
	rt.track_id = id
	rt.ahead = ahead
	_ahead = ahead
	# A track picked in the menu replaces a drawing handed over directly.
	RaceTrack.sketch_stroke = PackedVector2Array()
	var limits := CarLimits.new(car.tuning)
	_next = fresh
	_next_track = rt
	_next_line = null
	_next_args = {"id": id, "screen": screen, "mode": mode}
	if paced_builds():
		_pacer = BuildPacer.new()
		_paced_phase = 0
		_paced_build(rt, limits, _pacer)
		return
	_next_job = LoadJob.new(func() -> void:
		rt.prepare()
		if rt.abandoned:
			return
		var line := RacingLine.new(rt, limits)
		_next_line = line
		# Loads the line saved for this layout, or solves it and saves it for next time.
		# The new scene refreshes it for its car (RaceDirector.build_line).
		line.build()
	, "Build track")


## On web and iPhone, the next scene is built here on the main thread, a
## few milliseconds a frame, while this scene and its menu keep drawing. It also places
## the structures and furniture before the scene enters the tree, which a worker thread
## can't, so the swap only has the tree entry left. A cancelled build stops at its next
## yield and never resumes.
func _paced_build(rt: RaceTrack, limits: CarLimits, pacer: BuildPacer) -> void:
	await rt.prepare(pacer)
	var line := RacingLine.new(rt, limits)
	_next_line = line
	_paced_phase = 1
	await line.build(pacer)
	await _finish_track(rt, pacer)


func _finish_track(rt: RaceTrack, pacer: BuildPacer) -> void:
	_paced_phase = 2
	await pacer.frame()
	await rt.finish(pacer)
	if pacer == _pacer:
		_paced_phase = 3


## Drops the scene being built on the main thread, mid-build.
func _cancel_paced() -> void:
	_pacer.cancelled = true
	_pacer = null
	_next.free()
	_next = null
	_next_track = null
	_next_line = null


## During a web track change, show the first available model until the
## selected car downloads. The menu keeps the player's selection.
static func present_car(i: int) -> int:
	if WebContent.has_all(CarCatalog.get_car(i).model_paths()):
		return i
	for k in CarCatalog.LINEUP:
		if CarCatalog.available(k) and WebContent.has_all(CarCatalog.get_car(k).model_paths()):
			return k
	return i


## The new scene builds the chosen car, whose model may still be on its way on the web
## (WebContent): true while it is, and the build card says so.
## Without progress for a while, the new scene builds a car from the core instead
## (present_car).
func _car_waits() -> bool:
	var def := menu.car_def()
	if WebContent.has_all(def.model_paths()):
		_build_waits = ""
		return false
	WebContent.want(def.model_paths())
	var got := WebContent.progress(def.model_paths()).x
	var now := Time.get_ticks_msec()
	if _build_waits == "" or got > _car_wait_most:
		_car_wait_most = got
		_car_wait_since = now
	elif now - _car_wait_since > WebContent.PATIENCE * 1000.0:
		_build_waits = ""
		return false
	_build_waits = def.name_shown()
	return true


## Returns true when this scene has just handed over to the new one.
func _poll_build() -> bool:
	if _finishing:
		# One frame has shown "Finishing up"; that frame is held while the swap runs.
		_finishing = false
		if _queued.is_empty() and not _unwanted:
			_swap_to_next()
			return true
	elif _pacer != null:
		# A track built ahead waits here for its drawing to be saved.
		if _paced_phase < 3 or _ahead or _car_waits():
			return false
		_pacer = null
	elif _next_job == null or not _next_job.done():
		return false
	else:
		_next_job.finish()
		_next_job = null
		if _queued.is_empty() and not _unwanted:
			_next_track.prepare_terrain_space()
			# Keep the loading card live while the main thread places the scenery.
			_pacer = BuildPacer.new()
			_finish_track(_next_track, _pacer)
			return false
	if _unwanted:
		_unwanted = false
		_next.free()
		_next = null
		return false
	if not _queued.is_empty():
		var q := _queued
		_queued = {}
		_next.free()
		_next = null
		_begin_build(q["id"], q["screen"], q["mode"], q.get("ahead", false))
		return false
	_finishing = true
	# Entering the new scene into the tree can't be split up: say so on the page, whose
	# animation runs while the game can't draw (a frame shows it before the swap).
	if menu_ui != null and menu.active:
		WebPage.busy("Finishing up", menu_ui.build_title, menu_ui.build_card, get_viewport().get_visible_rect().size)
	else:
		WebPage.busy("Finishing up")
	return false


func _swap_to_next() -> void:
	var fresh := _next
	var args := _next_args
	_next = null
	var tree := get_tree()
	var screen: String = args["screen"]
	if screen == "track" and menu.active and menu.screen in FrontEnd.SCREENS:
		screen = menu.screen
	fresh.carried_settings = race.settings
	fresh.open_menu = 1
	fresh.menu_screen = screen
	fresh.prebuilt_line = _next_line
	if _next_line.unsaved:
		_next_line.save_cache()
	_next_line = null
	fresh.name = name
	# The playground is the same on every track, and slow to build.
	if playground.complete:
		remove_child(playground)
		fresh.carried_playground = playground
	var parent := get_parent()
	var at := get_index()
	var was_current := tree.current_scene == self
	# Hold the last frame on screen while the old scene goes and the new one finishes
	# (and, on the web, warms its shaders up behind it).
	var still := _hold_frame()
	var warms := ShaderWarmup.enabled()
	if warms:
		fresh.cover = still
		fresh.start_after = args["mode"]
	parent.remove_child(self)
	if current == self:
		current = null
	queue_free()
	tree.process_frame.connect(func() -> void:
		parent.add_child(fresh)
		parent.move_child(fresh, mini(at, parent.get_child_count() - 1))
		if was_current:
			tree.current_scene = fresh
		if not warms:
			if args["mode"] != "":
				# Starting the drive takes a while too, so it gets a frame of its own.
				await tree.process_frame
				if is_instance_valid(fresh) and fresh.is_inside_tree():
					fresh.menu.start()
			still.queue_free()
	, CONNECT_ONE_SHOT)


## Puts the frame on screen now over everything until the returned layer is freed.
func _hold_frame() -> CanvasLayer:
	var still := CanvasLayer.new()
	still.layer = 100
	var shot := TextureRect.new()
	var image := get_viewport().get_texture().get_image() if DisplayServer.get_name() != "headless" else null
	if image != null and not image.is_empty():
		shot.texture = ImageTexture.create_from_image(image)
	shot.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shot.stretch_mode = TextureRect.STRETCH_SCALE
	# The image is the window's full pixel size; without this the rect grows to it and
	# the held frame is drawn zoomed in and cropped.
	shot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	# Clicks and taps on the held frame go nowhere.
	shot.mouse_filter = Control.MOUSE_FILTER_STOP
	still.add_child(shot)
	get_tree().root.add_child(still)
	return still


## Runs the shader warm-up (see ShaderWarmup), with `then` called when it's done.
## `prepare`, when given, is awaited first, a frame in, to add what is to be warmed.
func _warm_up(then := Callable(), prepare := Callable(), background := false, preview := false) -> void:
	_after_warmup = then
	warmup = ShaderWarmup.new()
	warmup.drive = self
	warmup.prepare = prepare
	warmup.background = background
	warmup.preview = preview
	add_child(warmup)


## On the web the playground's pieces and parked cars wait until it's first wanted
## (Playground.defer_pieces). This builds them, a piece a frame behind the busy card,
## warms their shaders up and bakes the far shadow again with them, then calls `then`.
## Returns false when they're built already.
func playground_first(then := Callable()) -> bool:
	if playground == null or playground.complete:
		return false
	# A quick second tap or Start while the first menu warms must share
	# the same build, cover and shadow bake. Keep the latest destination.
	if then.is_valid():
		_after_playground = then
	if _playground_queued:
		return true
	# On the web its pieces may still be on their way (WebContent): the menu stays live
	# under the download card until they're in.
	if not WebContent.has_all(Playground.content_paths()):
		if not _fetches.any(func(f: Array) -> bool: return f[1] == "the playground"):
			# The menu's pick (no `then`) is dropped if the player picks another track.
			var keep := func() -> bool: return _after_playground.is_valid() or menu == null or menu.track_id() == "playground"
			_fetch(Playground.content_paths(), "the playground", playground_first, keep)
		return true
	_playground_queued = true
	_warm_up_behind(_build_playground, func() -> void:
		_playground_queued = false
		var resume := _after_playground
		_after_playground = Callable()
		if resume.is_valid():
			resume.call()
	)
	return true


func _build_playground() -> void:
	await playground.build_pieces()
	playground.set_lighting(lighting().preset)
	if far_shadow != null:
		far_shadow.casters_changed()


## Shows something the warm-up hasn't drawn yet (a car the menu picks on the web, see
## Showroom): `change` puts it in the scene behind the busy card, then the warm-up
## draws it, so its shaders don't hold the page the first time it's seen.
func warm_up_change(change: Callable) -> void:
	_warm_up_behind(change, Callable())


func _warm_up_behind(prepare: Callable, then: Callable) -> void:
	if warmup != null:
		# One at a time: this one follows the warm-up under way.
		var before := _after_warmup
		_after_warmup = func() -> void:
			if before.is_valid():
				before.call()
			_warm_up_behind(prepare, then)
		return
	cover = _hold_frame()
	WebPage.busy(WARMUP_STAGE)
	_warm_up(then, prepare)


## Called by the menu before it starts driving, before warm_up_first. On the web the
## drive may need content still on its way (WebContent): the car's model, the sounds,
## the sky, the playground. Then this asks for it first, waits behind the page's busy
## card and calls `then` once it's in, unless the player left the menu's screen by then.
## Returns false when there's nothing to wait for.
func fetch_first(then: Callable) -> bool:
	var paths := PackedStringArray()
	var what := ""
	for part: Array in _drive_content():
		paths.append_array(part[1])
		if what == "" and not WebContent.has_all(part[1]):
			what = part[0]
	if WebContent.has_all(paths):
		# Opening on the playground on the web, its pieces may still be to build.
		return menu.track_id() == "playground" and playground_first(then)
	# A newer start replaces one still waiting.
	_fetches = _fetches.filter(func(f: Array) -> bool: return not f[4])
	# Dropped if the player leaves the screen it was pressed on, or the menu.
	var screen := menu.screen
	_fetch(paths, what, then, func() -> bool: return menu != null and menu.active and menu.screen == screen, true)
	return true


## Calls `then` once `paths` are in, showing the busy card for `what` meanwhile.
func _fetch(paths: PackedStringArray, what: String, then: Callable, keep := Callable(), start := false) -> void:
	_fetches.append([paths, what, then, keep, start])
	WebContent.ready_for(paths, what)


## What driving with the menu's choices loads that may come in a later pack on the web:
## [what to call it, paths].
func _drive_content() -> Array:
	var def := menu.car_def()
	var i := menu.lighting_index()
	var out := [[def.name_shown(), def.model_paths()], ["the sounds", PackedStringArray([AudioBank.BAKED])],
		["the %s sky" % Lighting.preset_title(i).to_lower(), Lighting.content_paths(i)]]
	if menu.track_id() == "playground":
		out.append(["the playground", Playground.content_paths()])
	return out


## Shows the page's busy card while something waits for a content pack (WebContent), and
## calls what waited once it's in, or drops what no longer should (see _fetches).
func _poll_content() -> void:
	for f: Array in _fetches.duplicate():
		if (f[3] as Callable).is_valid() and not (f[3] as Callable).call():
			_fetches.erase(f)
			# Whatever still waits for the pack asks for it again.
			WebContent.give_up(f[0])
		elif WebContent.ready_for(f[0], f[1]):
			_fetches.erase(f)
			(f[2] as Callable).call()
	var wait := WebContent.waiting()
	if wait.is_empty():
		if _content_card != "":
			_content_card = ""
			if warmup != null and warmup.preview:
				WebPage.busy("Lighting", lighting().preset.title)
			else:
				WebPage.idle()
		return
	if _content_card == "":
		WebPage.busy(wait[1], wait[0])
	else:
		WebPage.busy_stage(wait[1])
	_content_card = wait[1]


## Called by the menu before it starts driving: when the lighting or graphics changed
## since the shaders were last warmed up, warms them up first, behind the last frame
## held on screen, and calls `then` after. It also waits for a far shadow still
## baking (a lighting changed and changed back needs no warm-up, but a bake). Returns
## false when there's nothing to do.
func warm_up_first(then: Callable) -> bool:
	if ShaderWarmup.enabled():
		if warmup != null:
			# A fast start can catch the first menu still preparing the drive.
			# Hold the selected mode and show progress until it can launch.
			if warmup.background and cover == null:
				cover = _hold_frame()
				WebPage.busy(WARMUP_STAGE)
			# After the one under way and whatever waits on it (a car the menu swaps
			# in starts its own), check again.
			var before := _after_warmup
			_after_warmup = func() -> void:
				if before.is_valid():
					before.call()
				if not warm_up_first(then):
					then.call()
			return true
		if ShaderWarmup.warmed_key != ShaderWarmup.state_key():
			cover = _hold_frame()
			WebPage.busy(WARMUP_STAGE)
			_warm_up(then)
			return true
	return _wait_for_bake(then)


## Holds the last frame while the far shadow finishes baking, then calls `then`.
## False when no bake is under way or due.
func _wait_for_bake(then: Callable) -> bool:
	if far_shadow == null or not far_shadow.busy():
		return false
	var waiting := _after_bake.is_valid()
	_after_bake = then
	if not waiting:
		if cover == null:
			cover = _hold_frame()
		WebPage.busy(WARMUP_STAGE)
	return true


func _poll_bake() -> void:
	if far_shadow != null and far_shadow.busy():
		return
	if cover != null:
		cover.queue_free()
		cover = null
	var then := _after_bake
	_after_bake = Callable()
	then.call()


## Reports the warm-up's progress while it runs, and clears up after it.
func _poll_warmup() -> void:
	if warmup.preview:
		var changed := menu.lighting_index() != _lighting_index
		if not changed and not warmup.done and (menu.active or time.paused):
			if _content_card == "":
				WebPage.busy_stage("Lighting", warmup.progress)
			return
		if warmup.done:
			_shown_skies[_lighting_index] = true
		view.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		if _content_card == "":
			WebPage.idle()
	# The far shadow bakes behind the same cover.
	elif not warmup.done or (far_shadow != null and far_shadow.busy()):
		if WebPage.is_ready():
			WebPage.busy_stage(WARMUP_STAGE, warmup.progress)
		else:
			WebPage.loading(WARMUP_STAGE, warmup.progress)
		return
	if OS.is_stdout_verbose() or OS.has_feature("web"):
		print("Shader warm-up: %d proxies %s in %d frames, %.0f ms (first picture %.0f ms in %d frames, cars %.0f ms, plan %.0f ms)" % [warmup.proxies, warmup.cell_jobs, warmup.frames, warmup.elapsed_usec / 1000.0, warmup.first_picture_usec / 1000.0, warmup.first_picture_frames, warmup.cars_usec / 1000.0, warmup.plan_usec / 1000.0])
	warmup.queue_free()
	warmup = null
	if cover != null:
		cover.queue_free()
		cover = null
	var then := _after_warmup
	_after_warmup = Callable()
	# If the pick changed while the previous pass was running, apply
	# it before a queued Start decides which shaders are ready.
	_apply_lighting()
	if then.is_valid():
		then.call()


func _exit_tree() -> void:
	if cover != null:
		cover.queue_free()
		cover = null
	if _pacer != null:
		_next_track.end_cook()
		_cancel_paced()
	# A build still running holds the scene it builds; let it finish before dropping both.
	if _next_job != null:
		_next_job.finish()
		_next_job = null
	if _next != null and not _next.is_inside_tree():
		_next.free()
		_next = null


func _on_ai_tuned(ok: bool, car_id: String) -> void:
	if ok and drawn_track_id() != "":
		UserTracks.mark_tuned(drawn_track_id(), car_id)


func _build_menu() -> void:
	menu = FrontEnd.new()
	menu.name = "FrontEnd"
	menu.drive = self
	add_child(menu)
	remote.on_menu = menu.handle_command
	remote.prepare_car = _prepare_phone_tuning
	showroom = Showroom.new()
	showroom.drive = self
	add_child(showroom)
	var ui := $UI
	menu_ui = MenuUi.new()
	menu_ui.name = "Menu"
	menu_ui.drive = self
	ui.add_child(menu_ui)
	track_sketch = TrackSketch.new()
	track_sketch.name = "TrackSketch"
	track_sketch.drive = self
	ui.add_child(track_sketch)
	car_controls = CarControls.new()
	car_controls.name = "CarControls"
	car_controls.drive = self
	ui.add_child(car_controls)
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	pause_menu.drive = self
	ui.add_child(pause_menu)
	settings_panel = SettingsPanel.new()
	settings_panel.name = "Settings"
	settings_panel.drive = self
	ui.add_child(settings_panel)
	if receiver.local:
		touch = TouchControls.new()
		touch.name = "TouchControls"
		touch.drive = self
		ui.add_child(touch)
		hud.show_details = false
		hud.minimap_overview = true
		TouchControls.apply_ui_scale(get_tree().root)
		if OS.has_feature("mobile") or WebPage.touch():
			Input.emulate_mouse_from_touch = false
		else:
			Input.emulate_touch_from_mouse = true
	hud_layout = HudLayout.new()
	hud_layout.name = "HudLayout"
	hud_layout.drive = self
	ui.add_child(hud_layout)
	ui.move_child(tuning_panel, -1)
	if players.can_split():
		garage = load("res://scripts/split/desktop/split_garage.gd").new()
		garage.drive = self
		add_child(garage)
		var toasts: Control = load("res://scripts/split/desktop/player_toasts.gd").new()
		toasts.name = "PlayerToasts"
		toasts.set("drive", self)
		ui.add_child(toasts)
		split_debug = load("res://scripts/split/desktop/split_debug_panel.gd").new()
		split_debug.name = "SplitDebug"
		split_debug.drive = self
		ui.add_child(split_debug)
	tuning_panel.visibility_changed.connect(_tuning_changed)


## Several players are picking their cars, each in their own part of the screen.
func picking_cars() -> bool:
	return garage != null and garage.active


func _wants_menu() -> bool:
	var forced := OS.get_environment("PHONE_RACER_MENU")
	if forced != "":
		return forced == "1"
	if open_menu >= 0:
		return open_menu == 1
	return get_tree().current_scene == self


## Straight from the menu to a race, for the page (WebPage.on_race).
func quick_race() -> void:
	if not menu.active:
		return
	if not "race" in menu.modes():
		menu.set_value("track", "circuit")
	menu.set_value("mode", "race")
	menu.start()


func start_mode(mode: String, track_id: String) -> void:
	WebPage.mode_started(mode)
	if drawn_track_id() != "":
		UserTracks.mark_raced(drawn_track_id())
	last_lap = -1.0
	best_lap = -1.0
	laps = PackedFloat32Array()
	_best_trace = PackedFloat32Array()
	if track_id == "playground":
		goto("runway" if mode == "topspeed" else "playground")
		return
	match mode:
		"race":
			goto("race")
		"hotlap":
			goto("solo")
		_:
			goto("track")


func enter_menu() -> void:
	guard.cancel()
	tuning_panel.visible = false
	time.clear()
	_watch(null)
	race.end_race()
	players.leave_all()
	solo_hot_lap = false
	show_planner(false)
	_line_was = line_view.visible
	line_view.visible = false
	settings_panel.close()
	car.reset_to(PARK_SPAWN)
	car.hold = true
	car.visible = false
	car.freeze = true
	car.process_mode = Node.PROCESS_MODE_DISABLED
	haptics.process_mode = Node.PROCESS_MODE_DISABLED
	hud.visible = false
	AudioServer.set_bus_mute(0, true)
	showroom.activate()


func exit_menu() -> void:
	showroom.deactivate()
	camera.make_current()
	car.freeze = false
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	car.visible = true
	car.hold = false
	haptics.process_mode = Node.PROCESS_MODE_PAUSABLE
	hud.visible = true
	line_view.visible = _line_was
	var show_line := race.difficulty().show_line_enabled > 0.5
	if show_line or _line_helped:
		line_view.visible = show_line
	_line_helped = show_line
	settings_panel.close()
	tuning_panel.visible = false
	AudioServer.set_bus_mute(0, false)
	_refresh_car()


## After another difficulty is chosen. The tuning panel edits the one in use.
func apply_difficulty() -> void:
	var preset := race.difficulty()
	schema.register("difficulty", preset, DifficultyPreset.tuning_path(preset.id()))
	car.help = preset
	car.apply_tuning()


func _prepare_phone_tuning(id: String, requesting_schema: bool) -> bool:
	if menu.active:
		if menu.car_def().id != id:
			return false
		if requesting_schema and car.definition != menu.car_def():
			_refresh_car()
	return car.definition.id == id


## Tuning edits the actual car, which otherwise keeps its previous definition
## until exit_menu. Wait for deferred web content just as the picker does.
func open_menu_tuning() -> void:
	if not menu.active:
		return
	showroom.lineup = false
	_refresh_car()
	if car.definition != menu.car_def():
		menu_ui.toast("Waiting for %s" % menu.car_def().name_shown())
		return
	tuning_panel.open_garage(showroom)


## Tab, Settings, touch and the pit bays all open the same panel. Borrow
## the grid camera and a display copy, leaving the race and chase pose intact.
func _tuning_changed() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	if tuning_panel.visible and not menu.active:
		_inspecting_drive = true
		_resume_drive = not time.paused
		time.pause()
		for node: Node in [hud, line_view, planner_view, car] + race.ai_cars():
			if is_instance_valid(node) and node.visible:
				_hidden_for_tuning.append(node)
				node.hide()
		showroom.activate()
		tuning_panel.open_garage(showroom)
	elif not tuning_panel.visible and _inspecting_drive:
		_inspecting_drive = false
		showroom.deactivate()
		camera.make_current()
		for node in _hidden_for_tuning:
			if is_instance_valid(node):
				node.show()
		_hidden_for_tuning.clear()
		if _resume_drive:
			time.resume()


func _refresh_car() -> bool:
	if not _apply_car_choice():
		return false
	schema.register("car", car.tuning, car.definition.tuning_path())
	schema.register("engine", _engine_sound(), car.definition.engine_sound_path())
	race.build_line(car.tuning)
	return true


func goto(to: String) -> void:
	if (to == "playground" or to == "runway") and playground_first(goto.bind(to)):
		return
	if menu != null and menu.active:
		menu.close()
	tuning_panel.visible = false
	guard.cancel()
	time.clear()
	_watch(null)
	assist.restart()
	car.visible = true
	# Register both exhaust shaders before the first driving frame.
	if not ShaderWarmup.enabled():
		car.prepare_jets()
	# The test ground is gone, but an older phone app can still ask for it.
	if to == "ground":
		to = "track"
	place = to
	CarLights.floodlit = not in_playground()
	solo_hot_lap = false
	_lap_start = -1.0
	_track_index = -1
	if to == "hotlap" or to == "hotlap_level":
		players.leave_all()
		var lvl := HOT_LAP_LEVEL if to == "hotlap" else clampf(race.settings.ai_level, 1.0, 5.0)
		start_hot_lap(lvl)
		return
	players.gather()
	if to == "solo":
		race.end_race()
		car.reset_to(_solo_start())
		players.place(_solo_start())
		camera.snap()
		_trace = PackedFloat32Array()
		solo_hot_lap = true
		return
	run_top = 0.0
	if to == "playground" or to == "runway":
		race.end_race()
		car.reset_to(Playground.runway_start() if to == "runway" else Playground.spawn_transform())
		playground.reset_lineup()
		players.place(car.global_transform)
		camera.snap()
		return
	if to == "race":
		race.start_race(car, null, players.cars())
		players.take_competitors()
		camera.snap()
		return
	race.end_race()
	car.reset_to(track.start_transform())
	players.place(track.start_transform())
	camera.snap()


# Where free driving restarts: the playground while the car is there,
# otherwise the circuit's start line.
func home() -> String:
	return place if in_playground() else "track"


func in_playground() -> bool:
	return place == "playground" or place == "runway"


func in_garage_panel() -> bool:
	var f := track.furniture
	return f != null and f.garages != null and f.garages.opened_panel and tuning_panel.visible


func close_garage_panel() -> void:
	if in_garage_panel():
		tuning_panel.visible = false


func _solo_start() -> Transform3D:
	var i := track.points.size() - SOLO_RUN_UP
	var basis := Basis.looking_at(track.tangents[i], Vector3.UP)
	return Transform3D(basis, track.points[i] + Vector3(0, 0.7, 0))


func hot_lap_delta() -> float:
	if not solo_hot_lap or _lap_start < 0.0 or _track_index < 0 or _best_trace.size() != track.points.size():
		return NAN
	var ref := _best_trace[_track_index]
	return lap_time - ref if ref >= 0.0 else NAN


func _record_trace(idx: int) -> void:
	var n := track.points.size()
	if _trace.size() != n:
		_trace.resize(n)
		_trace.fill(-1.0)
	if _lap_start >= 0.0 and _trace[idx] < 0.0:
		_trace[idx] = _clock - _lap_start


func start_hot_lap(lvl: float) -> void:
	guard.cancel()
	time.clear()
	_watch(null)
	race.end_race()
	car.reset_to(PARK_SPAWN)
	car.hold = true
	car.visible = false
	var rival := race.start_hot_lap(car.tuning, lvl)
	_lap_start = -1.0
	_track_index = -1
	if rival == null:
		car.visible = true
		car.hold = false
		return
	# Hot laps replace the field without emitting race_started.
	if drizzle != null:
		drizzle.refresh_grid()
	show_planner(true)
	_watch(rival)


func next_hot_lap() -> void:
	var lvl := race.level - 1.0 if race.hot_lap else HOT_LAP_LEVEL
	start_hot_lap(HOT_LAP_LEVEL if lvl < 1.0 else roundf(lvl))


func watch(dir: int) -> void:
	if dir == 0 or not race.in_race() or race.competitors.is_empty():
		watch_own()
		return
	var order := race.standings()
	var current := watched if watched != null else race.player
	var at := order.find(current)
	if at < 0:
		at = 0 if dir > 0 else order.size() - 1
	else:
		at = posmod(at + dir, order.size())
	_watch(order[at])


func watch_own() -> void:
	if race.hot_lap and not race.competitors.is_empty():
		_watch(race.competitors[0])
		return
	_watch(null)


func watched_car() -> Car:
	return watched.car if watched != null else car


func _watch(c: Competitor) -> void:
	if c != null and c.is_player and c.car == car:
		c = null
	watched = c
	var target := watched_car()
	camera.set_target(target)
	hud.watched = watched
	line_view.car = target
	planner_view.follow(watched if watched != null else race.player)


func toggle_planner() -> void:
	show_planner(not planner_view.visible)


func show_planner(on: bool) -> void:
	planner_view.visible = on
	camera.overhead_allowed = on
	if not on and camera.mode == ChaseCamera.OVERHEAD:
		camera.set_mode(camera.default_mode)


func rocket_available() -> bool:
	return car != null and car.definition != null and car.definition.id == "roadster" and watched == null


## The phone's pose. Pitch and heading are radians. The existing steering angle supplies roll.
static func pilot_angles(r: PhoneReceiver) -> Vector3:
	return Vector3(-r.flight_angles.x, r.flight_angles.y, -r.steer_rad)


func _pilot_target() -> Vector3:
	var angles := pilot_angles(receiver)
	if not angles.is_finite():
		return Vector3.ZERO
	if not _phone_pilot:
		_neutral = angles
		_phone_pilot = true
	return pilot_axes(receiver, angles, _neutral)


func pilot_axes(r: PhoneReceiver, angles: Vector3, neutral: Vector3) -> Vector3:
	var relative := angles - neutral
	var use_stick := (r.buttons & PhoneReceiver.STICK) != 0
	if use_stick and r.buttons & PhoneReceiver.ABSOLUTE_ROLL:
		# Steering already includes the phone's trim. Preserve takeoff neutral for live switches.
		relative.z = angles.z
	var axes := flight_tune.phone_input(relative)
	if use_stick:
		var stick := r.flight_stick
		var amount := clampf(inverse_lerp(0.08, 1.0, stick.length()), 0.0, 1.0)
		var command := stick.normalized() * amount
		axes.x = command.y # Push forward to pitch down.
		axes.y = -command.x
	return axes


func _physics_process(delta: float) -> void:
	if get_tree().paused or menu.active:
		_last_buttons = receiver.buttons
		return
	_clock += delta
	var arrows := not tuning_panel.visible and not debugging_split()
	var left := Input.is_physical_key_pressed(KEY_A) or (arrows and Input.is_physical_key_pressed(KEY_LEFT))
	var right := Input.is_physical_key_pressed(KEY_D) or (arrows and Input.is_physical_key_pressed(KEY_RIGHT))
	var up := Input.is_physical_key_pressed(KEY_W) or (arrows and Input.is_physical_key_pressed(KEY_UP))
	var down := Input.is_physical_key_pressed(KEY_S) or (arrows and Input.is_physical_key_pressed(KEY_DOWN))
	var key_target := float(right) - float(left)
	var rate := car.tuning.keyboard_steer_rate * (2.0 if signf(key_target) != signf(_keyboard_steer) else 1.0)
	_keyboard_steer = move_toward(_keyboard_steer, key_target, rate * delta)
	var keyboard_active := left or right or up or down

	var steer := 0.0
	var throttle := 0.0
	var brake := 0.0
	if receiver.connected and not keyboard_active:
		steer = shaper.shape(receiver.steer_rad, race.settings.steering_sensitivity)
		throttle = receiver.throttle
		brake = receiver.brake
		hud.input_source = "Touch" if receiver.local else "Phone"
	else:
		steer = _keyboard_steer
		throttle = 1.0 if up else 0.0
		brake = 1.0 if down else 0.0
		hud.input_source = "Keyboard"
	var pressed := receiver.buttons & ~_last_buttons
	_last_buttons = receiver.buttons
	var pilot := car.pilot_mode()
	var fresh := receiver.connected and (receiver.local or receiver.last_packet_age_usec < 120000)
	# A held Fly becomes a new press when the starting grid releases the car.
	var rocket := rocket_available() and not car.hold
	var fly := rocket and (Input.is_physical_key_pressed(KEY_J) or (fresh and (receiver.buttons & PhoneReceiver.FLY) != 0))
	var boost := rocket and (Input.is_physical_key_pressed(KEY_SPACE) or (fresh and (receiver.buttons & PhoneReceiver.BOOST) != 0))
	var jets := guard.fresh_press((PhoneReceiver.FLY if fly else 0) | (PhoneReceiver.BOOST if boost else 0))
	fly = (jets & PhoneReceiver.FLY) != 0
	boost = (jets & PhoneReceiver.BOOST) != 0
	var wish := Vector3(steer, throttle, brake)
	if pilot == 0 and not in_playground():
		var helped := assist.drive(car, Vector3(steer, throttle, brake), delta)
		steer = helped.x
		throttle = helped.y
		brake = helped.z
		if assist.wants_rescue:
			guard.bring_back()
	# Arm on ordinary jumps too, even without a phone or coasting controls.
	# Leave short bumps and scripted stunts alone.
	var auto_arm: bool = flight_tune.values.margin > 0 or (fresh and flight_tune.values.coast > 0)
	if rocket and auto_arm and pilot == 0 and not fly and not car.hover_active() \
			and car.wheels.all(func(w): return not w.grounded):
		_air_time += delta
	else:
		_air_time = 0.0
	if rocket:
		# The small settling drop after a reset should leave the tanks full.
		var airborne := _air_time >= 0.10 and car.linear_velocity.length_squared() > 4.0
		if pilot == 0 and ((fly and not _fly_down) or (airborne and car._core.nitrogen_kg() >= 0.01)):
			car.start_flight("pilot")
			pilot = car.pilot_mode()
		var axes := Vector3.ZERO
		var control := fresh or not _phone_pilot
		if pilot != 0:
			var yaw := float(Input.is_physical_key_pressed(KEY_Q)) - float(Input.is_physical_key_pressed(KEY_E))
			if fresh:
				axes = _pilot_target()
			if keyboard_active or yaw != 0:
				control = true
				axes = Vector3(float(down) - float(up), yaw, -key_target)
			steer = 0.0
			throttle = receiver.throttle if fresh else 0.0
			brake = receiver.brake if fresh else 0.0
		else:
			_phone_pilot = false
		if pilot != 0 and car.easy_flying():
			var course := assist.fly(car, wish, delta, in_playground())
			car.fly_easily(boost and wish.z <= 0.0, fly, course.x, course.y, flight_tune.values)
		else:
			car.pilot_input(boost and brake <= 0.0, fly, flight_tune.rates(axes), flight_tune.values, control)
	elif pilot != 0 or not car._jet_forces.is_empty():
		car.pilot_input(false, false, Vector3.ZERO, flight_tune.values, false)
	_fly_down = fly
	car.input_steer = steer
	car.input_throttle = throttle
	car.input_brake = brake
	hud.steer_input = steer

	if pressed & 1:
		_reset_car()
	if in_playground():
		run_top = maxf(run_top, car.linear_velocity.length())
		best_top = maxf(best_top, run_top)
		return
	_update_lap()


func _update_lap() -> void:
	var idx := track.nearest(car.global_position, _track_index)
	var n := track.points.size()
	var near_track := absf(track.lateral_offset(car.global_position, idx)) < RaceTrack.NEAR_TRACK
	if _track_index >= 0 and near_track:
		if _track_index > n * 0.9 and idx < n * 0.1:
			if _lap_start >= 0.0:
				last_lap = _clock - _lap_start
				laps.append(last_lap)
				if drawn_track_id() != "":
					UserTracks.record_lap(drawn_track_id(), car.tuning.car_id, last_lap)
				var record := best_lap < 0.0 or last_lap < best_lap
				best_lap = last_lap if best_lap < 0.0 else minf(best_lap, last_lap)
				if solo_hot_lap and record and _trace.count(-1.0) < n * 0.1:
					_best_trace = _trace.duplicate()
				ghost.finish(idx, last_lap)
			_lap_start = _clock
			_last_trace = _trace
			_trace = PackedFloat32Array()
		elif _track_index < n * 0.1 and idx > n * 0.9:
			_lap_start = -1.0
			_trace = PackedFloat32Array()
	_track_index = idx
	if solo_hot_lap:
		_record_trace(idx)
	lap_time = _clock - _lap_start if _lap_start >= 0.0 else -1.0
	ghost.record(idx, lap_time)


func toggle_racing_line() -> void:
	line_view.visible = not line_view.visible


func _engine_sound() -> EngineSound:
	audio._resolve_engine()
	return audio.engine


func _apply_car_choice() -> bool:
	var ci := clampi(int(roundf(race.settings.car)), 0, CarCatalog.count() - 1)
	var pi := race.settings.paint_for(ci)
	var changed := false
	if ci != _car_index:
		var def := CarCatalog.get_car(ci)
		# On the web its model may still be on its way (WebContent): keep the car until then.
		if not WebContent.ready_for(def.model_paths(), def.name_shown()):
			return false
		_car_index = ci
		if car.definition != def:
			car.set_definition(def)
			changed = true
	if changed or pi != _paint_index:
		_paint_index = pi
		car.set_paint(car.definition.paint(pi))
	car.set_rims(race.settings.rims_for(car.definition.id))
	car.set_roadster_calipers(race.settings.roadster_calipers)
	return changed


func _on_line_built() -> void:
	track.surfaces.set_line(race.line)
	if track.furniture != null:
		track.furniture.set_line(race.line)


func _marking_cars() -> Array:
	if showroom != null and showroom.active:
		return showroom.cars()
	var out := [car]
	if players != null:
		out.append_array(players.cars())
	for c: Competitor in race.competitors:
		if c.car != null and not out.has(c.car):
			out.append(c.car)
	return out


## The materials that take the far shadow: the ground's.
func _far_receivers() -> Array:
	return [track.surfaces.road_material, track.surfaces.road_far_material, track.surfaces.curb_material,
			track.surfaces.terrain_material, playground.pad_material, playground.runway_material]


func lighting() -> Lighting:
	return ($ProvingGround as ProvingGround).lighting


func set_lighting(i: int) -> void:
	race.settings.lighting = float(i)
	_apply_lighting()


func _wet_pavement(i: int) -> bool:
	# The standalone film uses its own puddle-sensitive grip experiment.
	return i == Lighting.PRESETS.find("res://env/sky/rain.tres") and Graphics.env("RAIN_GRIP") != "dry" \
		and OS.get_environment("PHONE_RACER_BENCH") != "res://tools/rain/rain.gd"


func _apply_lighting() -> void:
	var i := clampi(int(roundf(race.settings.lighting)), 0, Lighting.count() - 1)
	if i != _lighting_index:
		# On the web the sky may still be on its way (WebContent): keep this one until then,
		# or at the start, use the core's meanwhile (the saved choice stays).
		if not WebContent.ready_for(Lighting.content_paths(i), "the %s sky" % Lighting.preset_title(i).to_lower()):
			if _lighting_index >= 0:
				return
			i = 0
		# Keep the 2D controls live over the last 3D frame while WebGL
		# links a new sky's materials. Never delay the opening view.
		var preview := ShaderWarmup.enabled() and view != null and menu != null \
			and (menu.active or time.paused) and (WebPage.is_ready() or not Graphics.web())
		if preview and warmup != null:
			return
		_lighting_index = i
		lighting().apply(i)
		var rain := lighting().preset.key == "rain"
		race.set_wet(_wet_pavement(i), car.tuning)
		car.set_rain(rain)
		_set_drizzle(rain)
		preload("res://scripts/rain/audio.gd").set_active(audio, rain)
		if view != null:
			view.set_day(lighting().preset.flood_energy <= 0.0)
		track.surfaces.set_lighting(lighting().preset)
		if track.furniture != null:
			track.furniture.set_lighting(lighting().preset)
		if track.frontier != null:
			track.frontier.set_lighting(lighting().preset)
		playground.set_lighting(lighting().preset)
		if track.structures != null:
			track.structures.set_lighting(lighting().preset)
		rig.relight()
		if _desktop != null:
			_desktop.weather(rain)
		if far_shadow != null:
			far_shadow.sky = lighting().preset.key
			far_shadow.refresh()
		if preview and not _shown_skies.has(i):
			view.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			WebPage.busy("Lighting", lighting().preset.title)
			_warm_up(Callable(), Callable(), true, true)
		else:
			_shown_skies[i] = true


func _set_drizzle(wet: bool) -> void:
	var portable := not Graphics.realistic()
	if drizzle != null and (not wet or drizzle.portable != portable):
		drizzle.stop()
		drizzle.free()
		drizzle = null
	if wet and drizzle == null:
		drizzle = Drizzle.new()
		drizzle.portable = portable
		drizzle.drive = self
		add_child(drizzle)


func debugging_split() -> bool:
	return split_debug != null and split_debug.visible


func view_3d() -> Viewport:
	return view.viewport if view != null else get_viewport()


## Native Metal runs independently of the Vulkan-only desktop presets.
func metal_rays_available() -> bool:
	if _metal_support < 0:
		var target := OS.has_feature("ios_metal") or OS.has_feature("macos")
		_metal_support = int(target and RenderingServer.get_current_rendering_method() in ["mobile", "forward_plus"] \
			and RenderingServer.get_current_rendering_driver_name() == "metal" and ClassDB.class_exists("NativeMetalRays") \
			and ClassDB.class_call_static("NativeMetalRays", "supported"))
	return _metal_support == 1


func set_metal_rays(enabled: bool) -> void:
	if enabled and not metal_rays_available():
		return
	race.settings.metal_rays = enabled
	if enabled and _metal_rays == null:
		_metal_rays = load("res://scripts/rain/metal_rays.gd").new()
		add_child(_metal_rays)
	elif not enabled and _metal_rays != null:
		_metal_rays.free()
		_metal_rays = null


func set_graphics(i: int) -> void:
	race.settings.graphics = float(i)
	_apply_graphics()


func set_frame_rate(fps: int) -> void:
	race.settings.frame_rate = float(fps)
	_apply_frame_rate()


func _apply_frame_rate() -> void:
	var fps := 60 if roundi(race.settings.frame_rate) == 60 else 120
	Engine.max_fps = fps if fps < 120 else 0
	if Graphics.web():
		# A cap would skip frames by the clock and beat against the display;
		# the page drops whole display frames instead (web/shell.html).
		Engine.max_fps = 0
		WebPage.set_frame_rate(fps)
		return
	if not OS.has_feature("ios") or not ClassDB.class_exists("NativeDevice"):
		return
	if fps == _display_rate or NativeDevice.set_display_rate(fps):
		_display_rate = fps
		Engine.max_fps = 0


## Use the desktop window's full pixel grid without enabling Max's extra effects.
## Keep explicit benchmark overrides, the phones' own scale and the browser's frame guard in control.
func apply_resolution() -> void:
	if Graphics.web() or Graphics.mobile() or Graphics.forced("scale"):
		return
	var native: bool = race.settings.native_resolution and Graphics.settings.aa != "fsr2"
	view_3d().scaling_3d_scale = 1.0 if native else Graphics.settings.scale


func _apply_graphics() -> void:
	var i := clampi(int(roundf(race.settings.graphics)), 0, Graphics.tier_count() - 1)
	if i == _graphics_index:
		return
	_graphics_index = i
	var was_rt := Graphics.ray_traced()
	Graphics.use_tier(Graphics.tier_name(i))
	# Rebuild on every transition involving tracing, including Ultra RT ↔ Path.
	if _desktop != null and (not Graphics.realistic() or was_rt or Graphics.ray_traced()):
		_desktop.restore()
		_desktop.free()
		_desktop = null
	if view != null and (Graphics.mobile() or Graphics.web() or Graphics.env("GFX_OUTPUT") != ""):
		view.refresh()
	Graphics.apply(view_3d())
	apply_resolution()
	lighting().refresh_graphics()
	track.surfaces.apply_graphics()
	if track.furniture != null:
		track.furniture.apply_graphics()
	if track.structures != null:
		track.structures.apply_graphics()
	if track.frontier != null:
		track.frontier.apply_graphics()
	rig.apply_graphics()
	if Graphics.realistic():
		if _desktop == null:
			_desktop = load("res://tools/desktop/scene.gd").new()
			add_child(_desktop)
			_desktop.start(self)
		_desktop.weather(lighting().preset.key == "rain")
	_set_drizzle(lighting().preset.key == "rain")
	if far_shadow != null:
		far_shadow.refresh()


func _watch_grip(delta: float) -> void:
	var grip := car.tuning.tire_grip
	if absf(grip - _grip_seen) > 0.0001:
		_grip_seen = grip
		_grip_steady = 0.0
		return
	_grip_steady += delta
	if _grip_steady > 0.5 and not race.in_race() and absf(grip - race.built_grip) > 0.001:
		race.build_line(car.tuning)


func capture_state() -> Array:
	return [_clock, _lap_start, _track_index, lap_time, last_lap, laps.size()]


func restore_state(s: Array) -> void:
	_clock = s[0]
	if s[1] < _lap_start:
		_trace = _last_trace
		ghost.unfinish()
	_lap_start = s[1]
	_track_index = s[2]
	lap_time = s[3]
	last_lap = s[4]
	guard.cancel()
	laps.resize(s[5])
	if _trace.size() == track.points.size():
		for i in range(maxi(_track_index + 1, 0), _trace.size()):
			_trace[i] = -1.0


func _process(delta: float) -> void:
	if _poll_build():
		return
	if split != null:
		split.refresh()
	if warmup != null:
		_poll_warmup()
	elif _after_bake.is_valid():
		_poll_bake()
	if warmup == null and not _after_bake.is_valid():
		WebPage.ready()
	var menu_live := warmup == null or (warmup.background and cover == null)
	if menu_live and not _after_bake.is_valid():
		if _next == null or ahead_id() != "":
			_poll_content()
			if _content_card == "" and (warmup == null or not warmup.preview):
				WebPage.idle()
	remote.process()
	if menu.active and tuning_panel.visible and car.definition != menu.car_def():
		# The phone can change the selection while the panel is open.
		tuning_panel.visible = false
	if watched != null and (not race.in_race() or not race.competitors.has(watched) or not is_instance_valid(watched.car)):
		watch_own()
	elif watched == null and planner_view.competitor != race.player:
		planner_view.follow(race.player)
	if not race.in_race() and not menu.active and _refresh_car():
		goto(home())
	_apply_lighting()
	_apply_graphics()
	rig.watched = showroom.display if showroom.active else watched_car()
	if Graphics.software_gl() and get_viewport().get_camera_3d() != null:
		get_viewport().get_camera_3d().far = Graphics.SOFTWARE_GL_FAR
	if not menu.active:
		_watch_grip(delta)
	var pair_k := menu_ui.pair_presence if menu.active else pause_menu.pair_presence
	pairing.visible = pair_k > 0.01 and not tuning_panel.visible and not settings_panel.visible
	pairing.modulate.a = smoothstep(0.4, 1.0, pair_k)
	pairing.players = players if (menu_ui.adding if menu.active else pause_menu.adding) else null
	# Above the pause menu's dimming, which would grey the code.
	pairing.z_index = 0 if menu.active else 1
	pairing.position = Vector2(MenuDraw.MARGIN, MenuUi.TOP - 16.0 * (1.0 - pair_k)) if menu.active else pause_menu.pair_position(pairing.size)


func _notification(what: int) -> void:
	if what != NOTIFICATION_APPLICATION_FOCUS_OUT and what != NOTIFICATION_APPLICATION_PAUSED:
		return
	if receiver == null or not receiver.local or menu == null:
		return
	menu._flush_save()
	if not menu.active and time != null and not time.paused and not time.rewinding:
		time.pause()


func can_open_roadster() -> bool:
	return car.visible and watched_car() == car and car.definition.id == "roadster" and car.model() != null \
		and not (menu.active or time.rewinding or time.frozen or tuning_panel.visible or settings_panel.visible or hud_layout.visible)


func open_roadster(page := "Home") -> void:
	if not can_open_roadster() or roadster_console != null:
		return
	roadster_console = RoadsterConsole.new()
	roadster_console.open(self, page)
	$UI.add_child(roadster_console)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo() or menu.active or settings_panel.visible or tuning_panel.visible:
		return
	var key := event as InputEventKey
	match key.physical_keycode:
		KEY_I:
			open_roadster()
		KEY_R:
			if key.shift_pressed:
				goto(home())
			else:
				_reset_car()
		KEY_T:
			goto("track")
		KEY_L:
			goto("race")
		KEY_F, KEY_K, KEY_U, KEY_Y:
			_flight_key(key)
		KEY_H:
			if key.shift_pressed:
				goto("hotlap_level")
			else:
				next_hot_lap()
		KEY_BRACKETRIGHT:
			watch(1)
		KEY_BRACKETLEFT:
			watch(-1)
		KEY_BACKSLASH:
			watch_own()
		KEY_O:
			toggle_planner()
		KEY_P:
			time.toggle_pause()
		KEY_V:
			toggle_racing_line()
		KEY_ESCAPE:
			if time.paused and not time.rewinding:
				time.resume()
			elif race.in_race():
				goto("track")
			elif not time.paused:
				time.pause()
		KEY_C:
			camera.cycle_mode()
		KEY_TAB:
			tuning_panel.visible = not tuning_panel.visible
		KEY_F1:
			hud.show_details = not hud.show_details
			if hud.flight_panel != null:
				hud.flight_panel.hide()
		KEY_F2:
			hud.toggle_flight_panel()
		KEY_F3:
			if hud.flight_panel != null and hud.flight_panel.visible:
				hud.flight_panel.next_page()
		KEY_M:
			hud.toggle_map()
		_:
			return
	get_viewport().set_input_as_handled()


func _flight_key(key: InputEventKey) -> void:
	if get_tree().paused or not rocket_available():
		return
	var code := key.physical_keycode
	if key.shift_pressed:
		if not in_playground():
			return
		# A separate reset shortcut lets the driver inspect the start before
		# pressing the same key without Shift to actually run the manoeuvre.
		goto("runway" if code == KEY_F else "playground")
		if code == KEY_K or code == KEY_U:
			car.reset_to(Playground.lineup_start())
		elif code == KEY_Y:
			car.reset_to(Playground.ramp_start())
		camera.snap()
		return
	if code == KEY_Y and (not in_playground() or not Playground.on_run_up(car.global_transform)):
		return
	car.start_flight({KEY_F: "launch", KEY_K: "flip", KEY_U: "jump", KEY_Y: "ramp"}[code])


func _reset_car() -> void:
	if guard.busy():
		return
	var held := car.hold
	if not held and guard.outside():
		guard.bring_back()
		return
	if race.in_race() and race.player != null and not held:
		race.rescue(race.player)
		camera.snap()
		return
	var xf := car.global_transform
	var heading := Vector3(-xf.basis.z.x, 0, -xf.basis.z.z)
	var basis := Basis.looking_at(heading.normalized(), Vector3.UP) if heading.length() > 0.1 else Basis()
	if Playground.contains(xf.origin, 20.0):
		var ground := playground.ground_height(xf.origin.x, xf.origin.z, xf.origin.y + 1.5)
		car.reset_to(Transform3D(basis, Vector3(xf.origin.x, ground + 0.7, xf.origin.z)))
	else:
		car.reset_to(track.reset_transform(xf.origin, basis, _track_index))
	run_top = 0.0
	car.hold = held
	camera.snap()
	_lap_start = -1.0


## A player's guard calls this once their view is black. A race rescue may wait for traffic.
func return_to_road(c: Car, entry: Competitor) -> void:
	if race.in_race() and entry != null:
		race.rescue(entry)
		return
	var others := _marking_cars().filter(func(o: Car) -> bool: return o != c)
	others.append_array(playground.lineup)
	c.reset_to(BoundsGuard.road_pose(track, c.global_position, solo_hot_lap or race.in_race() or race.difficulty().steering_help > 0.0, others))


func _on_returned() -> void:
	# The jump may have crossed the start line.
	_track_index = -1
	assist.restart()
	if watched == null:
		camera.snap()
