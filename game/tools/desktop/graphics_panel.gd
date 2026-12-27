extends MenuDraw
## Desktop only. Read presentation state back from the window and the renderer.
## The launcher picks the initial configuration, changes here apply immediately.

enum { PRESET, RAYS, DISPLAY, RESOLUTION, VSYNC, LIMIT, COUNTER, UPSCALING, GENERATION, BACK }
const SR := 1
const FG := 2
const TITLES := ["Quality", "Ray tracing", "Display mode", "Resolution", "VSync", "Frame limit", "FPS counter", "Upscaling", "Frame generation"]
const AutoQuality := preload("auto_quality.gd")
const PITCH := 55.0
const PANEL := Vector2(1136, 750)
# How long a race may stay on a level that is too slow while queued shaders compile, in
# ms. Two cores need about 40 s after the first launch. Later the freeze is worth it.
const STEP_DOWN_WAIT := 60000

# Keep the user's choice across track changes without saving to disk.
static var _show_counter := false
# Keep the levels Auto has ruled out at this size, or every new track tries them again.
static var _auto: AutoQuality
static var _last_size := Vector2i.ZERO
# The instance IDs of the viewports whose GPU time is measured. The window outlives the
# track, and so does this.
static var _measured: Array[int] = []
var counter := preload("fps_counter.gd").new()
var drive: DriveScene
var focus := PRESET
var _player := ClassDB.class_has_method(&"RenderingDevice", &"dlss_get_status")
var _tiers := ["AUTO"]
var _limits := [0, 60, 90, 120, 144, 165]
var _limit_labels := []
var _last_frame := 0
var _drawn := 0
# The level Auto wants, or -1. Changing level freezes the picture for a moment, so a
# higher one waits for the garage.
var _wanted := -1
# When to change to a lower level even if shaders are still compiling.
var _deadline := 0
# The empty background task queued behind the shader pipelines for this request, or -1.
var _marker := -1
# Markers no request waits for any more. The engine keeps a task until someone waits for
# it, and waiting for an unfinished one blocks, so they are collected once they have run.
static var _spent: Array[int] = []
# rt/effect.gd, once Auto prepares a traced level.
var _effect: Script
var _initial_window_size := Vector2i.ZERO
var _args := NativeDevice.launch_args()
# Benchmarks and captures set up their own window, whatever the player saved.
var _scripted := "--script" in _args or "-s" in _args


func _init(scene: DriveScene) -> void:
	super()
	drive = scene
	if _auto == null:
		_auto = AutoQuality.new()


func _ready() -> void:
	# A packaged player on unsupported hardware still offers preset/native.
	if _player and not _status().available:
		_player = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	hide()
	counter.name = "FpsCounter"
	counter.drive = drive
	counter.presentation_status = _status
	drive.hud.add_child(counter)
	counter.set_enabled(_show_counter)
	# Keep custom --max-fps values selectable throughout an A/B comparison.
	if Engine.max_fps not in _limits:
		_limits.append(Engine.max_fps)
		_limits.sort()
	for limit in _limits:
		_limit_labels.append("NO CAP" if limit == 0 else str(limit))
	for index in Graphics.tier_count():
		var tier := Graphics.tier_name(index)
		_tiers.append("ULTRA RT" if tier == "rt" else tier.to_upper())
	get_window().size_changed.connect(_resize_scene)
	RenderingServer.frame_post_draw.connect(_frame_drawn)
	_resize_scene.call_deferred()
	if drive.carried_settings == null and not _scripted:
		_restore_display.call_deferred()


func _restore_display() -> void:
	if not is_inside_tree():
		return
	var prefs := drive.race.settings
	if prefs.desktop_limit in _limits and "--max-fps" not in _args:
		Engine.max_fps = prefs.desktop_limit
	if prefs.desktop_vsync >= 0 and "--disable-vsync" not in _args:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if prefs.desktop_vsync else DisplayServer.VSYNC_DISABLED)
	if _player and prefs.desktop_upscaling >= 0 and not (Graphics.forced("aa") or Graphics.forced("scale")):
		var state := _status()
		var temporal := prefs.desktop_upscaling > 0
		var flags := SR if prefs.desktop_upscaling == 2 else 0
		if temporal and prefs.desktop_generation:
			flags |= FG
		ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", flags & state.available)
		Graphics.set_desktop_upscaling(drive.view_3d(), temporal)
	if prefs.desktop_mode < 0:
		return
	for flag in ["--resolution", "--fullscreen", "--windowed", "--maximized", "-f", "-w", "-m"]:
		if flag in _args:
			return
	get_window().mode = Window.MODE_FULLSCREEN if prefs.desktop_mode else Window.MODE_WINDOWED
	if not prefs.desktop_mode and prefs.window_size != Vector2i.ZERO:
		_window_size(prefs.window_size)
	_resize_scene()


func _window_size(target: Vector2i) -> void:
	var window := get_window()
	var screen := DisplayServer.screen_get_usable_rect(window.current_screen)
	window.size = target.clamp(Vector2i(640, 360), screen.size)
	window.position = screen.get_center() - window.size / 2


func _scene_size() -> Vector2i:
	var size_px := get_window().size
	var height := drive.race.settings.fullscreen_height
	if not _fullscreen() or height <= 0 or height >= size_px.y:
		return size_px
	return Vector2i(roundi(float(size_px.x) * height / size_px.y), height)


func _resize_scene() -> void:
	if not is_inside_tree() or Graphics.env("GFX_OUTPUT") != "":
		return
	var target := _scene_size()
	if target.y <= 0:
		return
	if drive.view == null and target != get_window().size:
		drive.view = View3D.new()
		drive.add_child(drive.view)
		Graphics.apply(drive.view_3d())
		drive.apply_resolution()
	if drive.view != null:
		drive.view.set_output(float(target.y) / get_window().size.y)


func _reset_auto() -> void:
	_auto.reset(Graphics.tier_count() - 1)
	_last_frame = 0
	_cancel()


# Auto times drawn frames. Script and physics work before _update varies from frame
# to frame, so times taken there jitter by milliseconds at a steady 60 FPS.
func _frame_drawn() -> void:
	_drawn = Time.get_ticks_usec()


# The viewports that draw a race. The window draws the 3D itself, or only the HUD when a
# lower resolution or a split screen gives the 3D viewports of its own.
func _drawing() -> Array[Viewport]:
	var views: Array[Viewport] = [get_tree().root]
	if drive.split != null and drive.split.active:
		views.append_array(drive.split.viewports())
	elif drive.view != null:
		views.append(drive.view.viewport)
	return views


# Measures the GPU time of these viewports and no others. Only Auto needs it, so a fixed
# preset passes none and doesn't pay for it.
func _measure_gpu(views: Array[Viewport]) -> void:
	var ids: Array[int] = []
	for view in views:
		ids.append(view.get_instance_id())
	if ids == _measured:
		return
	for id in _measured:
		var gone := instance_from_id(id) as Viewport
		if gone != null and id not in ids:
			RenderingServer.viewport_set_measure_render_time(gone.get_viewport_rid(), false)
	for view in views:
		RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	_measured = ids
	# A viewport keeps its last time while it isn't drawn. Wait until that is replaced.
	_last_frame = 0
	_auto.pause()


# The GPU time of a frame in ms, or 0 while any of its viewports has none yet.
func _gpu_time() -> float:
	var total := 0.0
	for id in _measured:
		var view := instance_from_id(id) as Viewport
		var time := RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid()) if view != null else 0.0
		if time <= 0.0:
			return 0.0
		total += time
	return total


func _update(_delta: float) -> void:
	_collect()
	if _scripted or not drive.race.settings.auto_quality or Graphics.env_tier_set():
		_cancel()
		_measure_gpu([])
		return
	_measure_gpu(_drawing())
	var output := _scene_size()
	if _last_size != output:
		_last_size = output
		_reset_auto()
	var tier := drive.menu.graphics_index()
	var lower := _wanted >= 0 and _wanted < tier
	var late := lower and Time.get_ticks_msec() >= _deadline
	if _wanted >= 0 and (lower or drive.menu.active):
		if late or _level_ready(_wanted) and _pipelines_ready():
			_set_level(_wanted)
			return
	else:
		# A higher level waits for the next garage, and a race queues more shaders.
		_drop_marker()
	if lower or drive.menu.active or drive.time.paused or not get_window().has_focus() or drive.race.state != RaceDirector.State.RACING:
		_last_frame = 0
		_auto.pause()
		return
	if _drawn == _last_frame:
		return
	var next := _auto.observe((_drawn - _last_frame) * 0.000001, tier, _gpu_time()) if _last_frame else tier
	_last_frame = _drawn
	if next != tier:
		_wanted = next
		_deadline = Time.get_ticks_msec() + STEP_DOWN_WAIT
	elif _auto.score > 0:
		_wanted = -1


# Compile a traced level's passes on another thread before switching to it.
func _level_ready(level: int) -> bool:
	var name := Graphics.tier_name(level)
	if name not in Graphics.TRACED_TIERS:
		return true
	if _effect == null:
		_effect = load("res://tools/desktop/rt/effect.gd")
		# Not when this scene goes: a new track takes over what is compiling.
		var forget := Callable(_effect, "forget")
		if not get_tree().root.tree_exiting.is_connected(forget):
			get_tree().root.tree_exiting.connect(forget)
	return _effect.prepare(name == "path")


# Changing level waits for every shader pipeline the engine still has queued: half a
# minute on two cores just after the first launch. They start in order, so a task queued
# behind them tells when they have run.
func _pipelines_ready() -> bool:
	if _marker < 0:
		_marker = WorkerThreadPool.add_task(Time.get_ticks_usec)
	if not WorkerThreadPool.is_task_completed(_marker):
		return false
	_drop_marker()
	return true


# A marker only speaks for the shaders queued before it, so no later request may use it.
func _drop_marker() -> void:
	if _marker >= 0:
		_spent.append(_marker)
		_marker = -1
		_collect()


static func _collect() -> void:
	for i in range(_spent.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_spent[i]):
			WorkerThreadPool.wait_for_task_completion(_spent[i])
			_spent.remove_at(i)


func _cancel() -> void:
	_wanted = -1
	_drop_marker()


func _exit_tree() -> void:
	_cancel()


func _set_level(level: int) -> void:
	_cancel()
	if drive.metal_rays_available():
		drive.set_metal_rays(level >= Graphics.TIERS.find("max"))
	drive.set_graphics(level)


func open() -> void:
	_initial_window_size = Vector2i.ZERO
	focus = PRESET
	springs.snap("open", 0.0)
	show()


func _status() -> Dictionary:
	if _player:
		return ClassDB.class_call_static(&"RenderingDevice", &"dlss_get_status")
	return {"available": 0, "requested": 0, "active": 0}


func _fullscreen() -> bool:
	return get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


func _resolution_list() -> Array[Vector2i]:
	var screen := DisplayServer.screen_get_usable_rect(get_window().current_screen)
	var sizes: Array[Vector2i] = [get_window().size]
	if _fullscreen():
		var native := get_window().size
		for h in [540, 720, 900, 1080, 1440, 1800, 2160]:
			if h < native.y and h * 4 >= native.y:
				sizes.append(Vector2i(roundi(float(native.x) * h / native.y), h))
		sizes.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y)
		return sizes
	# Keep a custom starting size selectable after stepping away from it.
	if _initial_window_size == Vector2i.ZERO:
		_initial_window_size = get_window().size
	var initial := _initial_window_size
	if initial.x <= screen.size.x and initial.y <= screen.size.y and initial not in sizes:
		sizes.append(initial)
	# Include the display's own aspect ratio alongside standard 16:9 sizes.
	var monitor := DisplayServer.screen_get_size(get_window().current_screen)
	for h in [540, 720, 900, 1080, 1440, 1800, 2160]:
		for aspect in [16.0 / 9.0, float(monitor.x) / monitor.y]:
			var candidate := Vector2i(2 * roundi(h * aspect / 2), h)
			if candidate.x <= screen.size.x and candidate.y <= screen.size.y and candidate not in sizes:
				sizes.append(candidate)
	sizes.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x * a.y < b.x * b.y)
	return sizes


func _choices(row_id: int, state: Dictionary) -> Array:
	match row_id:
		DISPLAY:
			return ["WINDOWED", "FULLSCREEN"]
		RAYS:
			if drive.metal_rays_available() or Graphics.tier_count() > Graphics.TIERS.size():
				return ["OFF", "ON"]
		VSYNC, COUNTER:
			return ["OFF", "ON"]
		LIMIT:
			return _limit_labels
		PRESET:
			return _tiers
		UPSCALING:
			if not _player:
				return ["PRESET", "NATIVE"]
			return ["NATIVE TAA", "FSR 2", "DLSS QUALITY"] if state.available & SR else ["NATIVE TAA", "FSR 2"]
		GENERATION:
			if state.available & FG and _selected(UPSCALING, state) != 0:
				return ["OFF", "2×"]
	return []


func _selected(row_id: int, state: Dictionary) -> int:
	match row_id:
		DISPLAY:
			return int(_fullscreen())
		VSYNC:
			return int(DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED)
		LIMIT:
			return _limits.find(Engine.max_fps)
		COUNTER:
			return int(_show_counter)
		PRESET:
			return 0 if drive.race.settings.auto_quality else drive.menu.graphics_index() + 1
		RAYS:
			return int(drive.race.settings.metal_rays if drive.metal_rays_available() else Graphics.ray_traced())
		UPSCALING:
			if not _player:
				return int(drive.menu.settings().native_resolution)
			if drive.view_3d().scaling_3d_mode != Viewport.SCALING_3D_MODE_FSR2:
				return 0
			return 2 if state.requested & state.available & SR else 1
		GENERATION:
			return int(bool(state.requested & FG))
	return 0


func _step(row_id: int, direction: int) -> void:
	if row_id == RESOLUTION:
		focus = RESOLUTION
		var sizes := _resolution_list()
		var target := sizes[posmod(sizes.find(_scene_size()) + direction, sizes.size())]
		var prefs := drive.race.settings
		prefs.desktop_mode = int(_fullscreen())
		if _fullscreen():
			prefs.fullscreen_height = 0 if target == get_window().size else target.y
			_resize_scene()
		else:
			prefs.window_size = target
			_window_size(target)
		drive.menu.save_display()
		return
	var state := _status()
	var labels := _choices(row_id, state)
	if not labels.is_empty():
		_select(posmod(_selected(row_id, state) + direction, labels.size()), row_id)


func _select(index: int, row_id: int) -> void:
	focus = row_id
	var state := _status()
	# Selecting the visible fallback acknowledges a failed request. Don't
	# carry unavailable features forward when the other toggle changes.
	var supported: int = state.requested & state.available
	var acknowledge: bool = row_id in [UPSCALING, GENERATION] and supported != state.requested
	if not acknowledge and index == _selected(row_id, state):
		return
	match row_id:
		DISPLAY:
			drive.race.settings.desktop_mode = index
			get_window().mode = Window.MODE_FULLSCREEN if index else Window.MODE_WINDOWED
			if index == 0 and drive.race.settings.window_size != Vector2i.ZERO:
				_window_size.call_deferred(drive.race.settings.window_size)
			_resize_scene.call_deferred()
			drive.menu.save_display()
		VSYNC:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if index else DisplayServer.VSYNC_DISABLED)
			drive.race.settings.desktop_vsync = index
			drive.menu.save_display()
		LIMIT:
			Engine.max_fps = _limits[index]
			drive.race.settings.desktop_limit = Engine.max_fps
			drive.menu.save_display()
		COUNTER:
			_show_counter = index == 1
			counter.set_enabled(_show_counter)
		PRESET:
			if index == 0:
				drive.race.settings.auto_quality = true
				drive.race.settings.native_resolution = false
				drive.apply_resolution()
				_reset_auto()
				drive.menu.save_display()
			else:
				drive.menu.set_value("graphics", index - 1)
		RAYS:
			if drive.metal_rays_available():
				drive.menu.set_metal_rays(index == 1)
			else:
				drive.menu.set_value("graphics", Graphics.ALL_TIERS.find("rt" if index else "max"))
		UPSCALING:
			if not _player:
				drive.menu.set_value("native_resolution", index)
				return
			# Both temporal upscalers supply the depth and motion used by 2×.
			var flags := supported & FG if index != 0 else 0
			if index == 2:
				flags |= SR
			ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", flags)
			Graphics.set_desktop_upscaling(drive.view_3d(), index != 0)
			drive.race.settings.desktop_upscaling = index
			drive.race.settings.desktop_generation = bool(flags & FG)
			drive.race.settings.auto_quality = false
			drive.menu.save_display()
		GENERATION:
			var flags := (supported & SR) | (FG if index else 0)
			drive.race.settings.auto_quality = false
			drive.race.settings.desktop_generation = index == 1
			drive.race.settings.desktop_upscaling = _selected(UPSCALING, state)
			drive.menu.save_display()
			ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", flags)


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event.is_pressed():
		return
	_keys_used = true
	var key := event as InputEventKey
	match key.physical_keycode:
		KEY_UP, KEY_DOWN:
			focus = posmod(focus + (1 if key.physical_keycode == KEY_DOWN else -1), BACK + 1)
		KEY_LEFT, KEY_RIGHT:
			if not key.is_echo():
				_step(focus, 1 if key.physical_keycode == KEY_RIGHT else -1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if not key.is_echo():
				if focus == BACK:
					hide()
				else:
					_step(focus, 1)
		KEY_ESCAPE, KEY_TAB:
			hide()
		_:
			return
	get_viewport().set_input_as_handled()


func _pixels(v: Vector2i) -> String:
	return "%d × %d" % [v.x, v.y]


func _disabled_reason(state: Dictionary) -> String:
	if not _player:
		return "Requires the DLSS player"
	if not (state.available & FG):
		return "Unavailable on this device"
	return "Choose FSR 2 or DLSS first" if state.available & SR else "Choose FSR 2 first"


func _draw_options(r: Rect2, row_id: int, state: Dictionary) -> void:
	var title: String = TITLES[row_id]
	if row_id == UPSCALING and not _player:
		title = "3D resolution"
	if focus == row_id:
		pill(r, Color(1, 1, 1, 0.09))
		pill(Rect2(r.position, Vector2(4, r.size.y)), ACCENT)
		ring(r.grow(-5))
	if row_id == RAYS and drive.metal_rays_available():
		title = drive.settings_panel._metal_label()
	if row_id == RESOLUTION:
		title = "Scene resolution" if _fullscreen() else "Window size"
		stepper(r.grow_individual(0, 0, -117, 0), title, _pixels(_scene_size()), focus == row_id,
			_step.bind(row_id, -1), _step.bind(row_id, 1), func() -> void: focus = row_id)
		return
	hit(r, func() -> void: focus = row_id)
	var left := Vector2(r.position.x + 16, r.get_center().y + 6)
	caps(left, title, TEXT if focus == row_id else DIM, 16)
	var choices := _choices(row_id, state)
	if choices.is_empty():
		var value := "Unavailable on this device" if row_id == RAYS else _disabled_reason(state)
		label_r(Vector2(r.end.x - 16, left.y), value, 15, DIM)
		return
	var w := 552 if row_id == PRESET or choices.size() > 6 else 452
	var control := Rect2(r.end.x - w - 4, r.position.y + 3, w, 46)
	segmented(title, control, choices, _selected(row_id, state), _select.bind(row_id), [], 12 if row_id == PRESET else 14)


func _hint() -> Array:
	match focus:
		DISPLAY, RESOLUTION:
			return ["Fullscreen scales the scene.", "Menus and HUD stay at the", "display’s native resolution."]
		RAYS:
			return ["Trace light and reflections.", "On Vulkan this selects", "Ultra RT or Max."]
		VSYNC:
			return ["Sync presentation to your", "display. Recommended with", "2× frame generation."]
		LIMIT:
			return ["Caps rendered frames per", "second. Extra frames from", "2× are outside this limit."]
		COUNTER:
			return ["FPS, AVG and 1% low count", "renders. FG OUT counts all", "frames sent per second."]
		PRESET:
			return ["Auto targets 60 FPS during", "races. Select a preset to", "keep quality fixed."]
		UPSCALING:
			if _player:
				return ["FSR 2 and DLSS Quality use", "the same input size. Native", "TAA uses every output pixel."]
			return ["Native renders the world at", "full size. Preset follows", "the selected quality level."]
		GENERATION:
			return ["With VSync, 2× limits FPS", "to half the refresh rate.", "Steering may feel slower."]
	return ["Changes apply immediately.", "Esc returns to Settings."]


func _readout(at: Vector2, state: Dictionary) -> void:
	var vp := drive.view_3d()
	var output: Vector2i = vp.size
	var source := Vector2i(Vector2(output) * vp.scaling_3d_scale)
	var temporal := vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2
	var method := "DLSS Quality" if state.active & SR else ("FSR 2" if temporal else "Native TAA")
	if not _player:
		method = "Native" if is_equal_approx(vp.scaling_3d_scale, 1.0) else "Preset"
	var generating := bool(state.active & FG)
	var x := at.x + 24
	var end := at.x + 310
	draw_rect(Rect2(at, Vector2(334, 506)), a(Color(1, 1, 1, 0.045)))
	caps(Vector2(x, at.y + 38), "Live output", TEXT, 16)
	var fps := str(roundi(Engine.get_frames_per_second()))
	heading(Vector2(x, at.y + 105), fps, 52)
	caps_r(Vector2(end, at.y + 103), "Rendered fps", DIM, 14)
	data_row(x, end, at.y + 147, "Render", _pixels(source), TEXT, 15)
	data_row(x, end, at.y + 180, "Output", _pixels(output), TEXT, 15)
	data_row(x, end, at.y + 213, "Scaling", method, ACCENT if state.requested & SR and not (state.active & SR) else TEXT, 15)
	data_row(x, end, at.y + 246, "Frame gen", "2× active" if generating else "Off", GOOD if generating else (ACCENT if state.requested & FG else TEXT), 15)
	draw_line(Vector2(x, at.y + 273), Vector2(end, at.y + 273), a(Graphite.LEADER))
	var title: String = TITLES[focus] if focus != BACK else "Settings"
	if focus == UPSCALING and not _player:
		title = "3D resolution"
	var text := _hint()
	if state.requested & ~state.available:
		text = ["Requested effect unavailable.", "Live output shows which", "effects are running."]
	elif state.requested != state.active:
		text = ["Requested effect inactive.", "Check live output after", "the next few frames."]
	caps(Vector2(x, at.y + 308), "Renderer" if state.requested != state.active else title, ACCENT, 14)
	var prefs := drive.race.settings
	var quality := _tiers[drive.menu.graphics_index() + 1] as String
	if prefs.auto_quality:
		quality = "AUTO  /  " + quality
	elif prefs.native_resolution or prefs.desktop_upscaling >= 0 or (drive.metal_rays_available() and not prefs.metal_rays):
		quality += "  /  CUSTOM"
	caps(Vector2(x, at.y + 443), quality, ACCENT, 15)
	if prefs.auto_quality and _auto.limited:
		label(Vector2(x, at.y + 475), "Below 60 FPS. Lower resolution.", 15, ACCENT)
	for i in text.size():
		label(Vector2(x, at.y + 342 + i * 23), text[i], 15, Graphite.SOFT)


func _draw() -> void:
	_begin()
	scrim(0.40)
	var origin := (size - PANEL) * 0.5
	var k := spring("open", 1.0, 16.0, 0.85)
	layer(k, origin + Vector2(0, (1.0 - k) * 14))
	panel(Rect2(Vector2.ZERO, PANEL), 0.75)
	heading(Vector2(36, 65), "GRAPHICS", 39)
	caps_r(Vector2(PANEL.x - 36, 61), RenderingServer.get_video_adapter_name(), DIM, 15)
	var state := _status()
	for i in BACK:
		var y := 115.0 + PITCH * i + (14 if i >= DISPLAY else 0)
		_draw_options(Rect2(32, y, 700, 52), i, state)
	_readout(Vector2(766, 123), state)
	draw_line(Vector2(36, 650), Vector2(1100, 650), a(Graphite.LEADER))
	button(Rect2(40, 673, 152, 50), "BACK", hide, focus == BACK)
	if focus == BACK:
		ring(Rect2(40, 673, 152, 50))
	caps_r(Vector2(1100, 702), "↑↓ select     ←→ change     esc back", DIM, 14)
	end_layer()
