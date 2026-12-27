class_name SplitView
extends CanvasLayer
## Draws every player's view while more than one shares the screen: a SubViewport for
## each, showing the main world through a copy of that player's camera. Player 1's pane
## copies the window's current camera, as View3D does. A forced aspect uses one pane for
## a player alone.

## The least HUD a pane lays out, in UI units. Smaller panes scale it down.
const HUD_MIN := Vector2(1100, 620)
## The aspect the chase lenses are made for. Other panes trade height against width.
const LENS_ASPECT := 16.0 / 9.0

var drive: DriveScene
var active := false
## The players shown, in pane order.
var shown: Array[LocalPlayer] = []
var _panes: Array[Pane] = []
var _back: ColorRect
var _board: DriveHud
var _area := Rect2()
## What the panes were laid out and set up for, to notice changes.
var _layout_key := []
var _graphics_key := []
var _heroes: Array[Car] = []
var _dlss := 0
## The panes show the players' cars in the garage, below the menu's top bar.
var garage_shown := false
## The cell nobody uses there, in the UI's coordinates.
var spare := Rect2()


class Pane:
	var rect := Rect2()
	var viewport: SubViewport
	var camera: Camera3D
	var picture: TextureRect


func _init() -> void:
	name = "SplitView"
	layer = -90
	process_mode = Node.PROCESS_MODE_ALWAYS
	# After the chase cameras and the desktop passes that follow them.
	process_priority = 1000000


## Called every frame: follows the players, the layout settings, the window and the graphics.
func refresh() -> void:
	var split := drive.players.splitting()
	var garage: bool = drive.picking_cars()
	var on := split or garage or (SplitDebug.aspect > 0.0 and not drive.menu.active)
	if on != active:
		if on:
			_start()
		else:
			_stop()
	if not on:
		return
	var players := drive.players.list.slice(0, 1)
	if split:
		players = drive.players.playing()
	elif garage:
		players = drive.garage.players()
	var window := Vector2(get_tree().root.size)
	var ui := drive.get_viewport().get_visible_rect().size
	var direction := SplitDebug.direction if SplitDebug.direction != "" else drive.race.settings.split_direction
	var output := drive.view.output if drive.view != null else 1.0
	var key := [players, window, ui, direction, SplitDebug.aspect, output, drive.hud_layout.visible, garage]
	if key != _layout_key:
		_layout_key = key
		shown = players
		garage_shown = garage
		_lay_out(window, ui, direction, output)
	if garage:
		_set_heroes(drive.garage.cars())
	key = [drive._graphics_index, Graphics.settings.hash(), Graphics.guard_msaa, drive.race.settings.native_resolution]
	if key != _graphics_key:
		_graphics_key = key
		for p in _panes:
			Graphics.apply_pane(p.viewport, drive.race.settings.native_resolution)
	_rest_root(true)


## The player's pane in the UI's coordinates, or the whole screen without a split.
func pane(index: int) -> Rect2:
	for i in shown.size():
		if active and shown[i].index == index:
			return _to_ui(_panes[i].rect)
	return drive.get_viewport().get_visible_rect()


## Every pane's viewport. Together they draw all of the 3D.
func viewports() -> Array[Viewport]:
	var out: Array[Viewport] = []
	for p in _panes:
		out.append(p.viewport)
	return out


func _start() -> void:
	active = true
	_back = ColorRect.new()
	_back.name = "Dividers"
	_back.color = Color.BLACK
	_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_back)
	_stop_dlss()


func _stop() -> void:
	active = false
	while not _panes.is_empty():
		_drop_pane()
	_back.free()
	_back = null
	_drop_board()
	shown = []
	_layout_key = []
	_graphics_key = []
	garage_shown = false
	spare = Rect2()
	_set_heroes([])
	for p in drive.players.list:
		if p.index > 0 and p.hud != null:
			p.hud.hide()
	_full(drive.hud)
	_rest_root(false)
	_resume_desktop()


func _exit_tree() -> void:
	View3D.eyes.clear()
	if active and get_tree().root != null:
		_rest_root(false)
		_resume_desktop()


## The window, or View3D's picture where there is one, draws no 3D under the panes.
func _rest_root(rest: bool) -> void:
	var view := drive.view if is_instance_valid(drive.view) else null
	get_tree().root.disable_3d = rest or view != null
	if view != null:
		view.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED if rest else SubViewport.UPDATE_ALWAYS


func _lay_out(window: Vector2, ui: Vector2, direction: String, output: float) -> void:
	_area = SplitLayout.letterbox(window, SplitDebug.aspect)
	if garage_shown:
		var bar := roundf(SplitGarage.BAR * window.y / ui.y)
		_area = Rect2(_area.position + Vector2(0, bar), _area.size - Vector2(0, bar))
	var cells := SplitLayout.cells(shown.size(), _area.size, direction)
	while _panes.size() > shown.size():
		_drop_pane()
	while _panes.size() < shown.size():
		_add_pane()
	for i in _panes.size():
		var p := _panes[i]
		p.rect = Rect2(_area.position + cells[i].position, cells[i].size)
		p.viewport.size = Vector2i((p.rect.size * output).round().max(Vector2.ONE))
		var r := _to_ui(p.rect)
		p.picture.position = r.position
		p.picture.size = r.size
	spare = _to_ui(Rect2(_area.position + cells[-1].position, cells[-1].size)) if garage_shown and cells.size() > shown.size() else Rect2()
	if garage_shown:
		_drop_board()
		for p in drive.players.list:
			if p.hud != null:
				p.hud.hide()
		return
	for p in drive.players.list:
		if p.hud != null and p.index > 0:
			p.hud.visible = shown.has(p) and not drive.hud_layout.visible
	for p in shown:
		_fit_hud(p.hud, pane(p.index))
	if drive.hud_layout.visible:
		# The editor moves player 1's widgets on the whole screen.
		_full(drive.hud)
	if cells.size() > shown.size() and not drive.hud_layout.visible:
		if _board == null:
			_board = DriveHud.new()
			_board.name = "Board"
			_board.board = true
			_board.car = drive.car
			_board.drive = drive
			_board.receiver = drive.receiver
			drive.hud.add_sibling(_board)
		_fit_hud(_board, _to_ui(Rect2(_area.position + cells[-1].position, cells[-1].size)))
	else:
		_drop_board()
	_set_heroes(drive.players.cars())


func _to_ui(r: Rect2) -> Rect2:
	var k := drive.get_viewport().get_visible_rect().size / Vector2(get_tree().root.size)
	return Rect2(r.position * k, r.size * k)


static func _fit_hud(hud: DriveHud, r: Rect2) -> void:
	var k := minf(1.0, minf(r.size.x / HUD_MIN.x, r.size.y / HUD_MIN.y))
	hud.set_anchors_preset(Control.PRESET_TOP_LEFT)
	hud.scale = Vector2(k, k)
	hud.size = r.size / k
	# After the size: the scene's HUD grows from its middle.
	hud.position = r.position
	hud.clip_contents = true
	hud.in_pane = true


static func _full(hud: DriveHud) -> void:
	hud.scale = Vector2.ONE
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.clip_contents = false
	hud.in_pane = false


func _add_pane() -> void:
	var p := Pane.new()
	p.viewport = SubViewport.new()
	p.viewport.name = "Pane%d" % (_panes.size() + 1)
	p.viewport.world_3d = get_tree().root.find_world_3d()
	p.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	p.viewport.handle_input_locally = false
	p.viewport.gui_disable_input = true
	p.viewport.physics_object_picking = false
	p.camera = Camera3D.new()
	p.camera.name = "Eye"
	p.camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	p.viewport.add_child(p.camera)
	add_child(p.viewport)
	p.camera.make_current()
	p.picture = TextureRect.new()
	p.picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	p.picture.stretch_mode = TextureRect.STRETCH_SCALE
	p.picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	p.picture.texture = p.viewport.get_texture()
	add_child(p.picture)
	_panes.append(p)
	View3D.eyes.append(p.camera)
	_graphics_key = []


func _drop_pane() -> void:
	var p: Pane = _panes.pop_back()
	View3D.eyes.erase(p.camera)
	p.picture.free()
	p.viewport.free()


func _drop_board() -> void:
	if is_instance_valid(_board):
		_board.free()
	_board = null


## Every player's car gets the detail the watched car has.
func _set_heroes(cars: Array[Car]) -> void:
	if cars == _heroes:
		return
	_heroes = cars
	drive.rig.set_heroes(cars)


func _process(_delta: float) -> void:
	if not active:
		return
	_rest_desktop()
	for i in _panes.size():
		var p := _panes[i]
		if garage_shown:
			# Null for a player who left this frame, until the next layout.
			var eye: Camera3D = drive.garage.camera_of(shown[i].index)
			if eye != null:
				View3D.copy_camera(eye, p.camera)
			continue
		var src: Camera3D = get_tree().root.get_camera_3d() if shown[i].index == 0 else shown[i].camera
		if src == null:
			continue
		View3D.copy_camera(src, p.camera)
		# The motion blur and traced passes on player 1's camera keep one view's state.
		p.camera.compositor = null
		if _panes.size() > 1 and p.camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
			p.camera.fov = pane_fov(src.fov, p.rect.size.aspect())


## A wide, low pane would show a tiny car between stretched edges, and a narrow one a car
## without its surroundings, so the lens gives up some height or width for the other. Wide
## panes give up less, or the car's wheels would drop out of the picture.
static func pane_fov(fov: float, aspect: float) -> float:
	var k := LENS_ASPECT / aspect
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(fov) * 0.5) * pow(k, 0.5 if k > 1.0 else 0.25)))


# The desktop's traced lighting and its puddle mirror follow one camera (view_3d()), and
# the traced material pass swaps that camera's environment. They pause while the panes
# draw, which leaves the Max tier's picture, and start afresh afterwards.
func _rest_desktop() -> void:
	var desktop := drive._desktop
	if is_instance_valid(desktop):
		var rays: Node = desktop.rays
		if rays != null and rays.is_processing():
			rays.set_process(false)
			rays._detach()
		var mirror: Node = desktop.reflection
		if mirror != null and mirror.is_processing():
			mirror.set_process(false)
			for road: ShaderMaterial in mirror.asphalt:
				road.set_shader_parameter("reflected_eye", Vector4.ZERO)
	if drive._metal_rays != null and drive._metal_rays.is_processing():
		drive._metal_rays.set_process(false)
		drive._metal_rays._disconnect_road()
	if drive.drizzle != null:
		# Its drops wrap around whichever camera draws them; only the culling box is player 1's.
		drive.drizzle.extra_cull_margin = 16384.0


func _resume_desktop() -> void:
	var desktop := drive._desktop
	if is_instance_valid(desktop):
		if desktop.rays != null and not desktop.rays.effect.failed:
			desktop.rays.set_process(true)
		if desktop.reflection != null:
			desktop.reflection.set_process(true)
	if drive._metal_rays != null and not drive._metal_rays.failed:
		drive._metal_rays.set_process(true)
	if drive.drizzle != null:
		drive.drizzle.extra_cull_margin = 0.0
	if _dlss != 0:
		ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", _dlss)
		_dlss = 0


# DLSS and its frame generation serve one view. The panes use TAA.
func _stop_dlss() -> void:
	if ClassDB.class_has_method(&"RenderingDevice", &"dlss_get_status"):
		var state: Dictionary = ClassDB.class_call_static(&"RenderingDevice", &"dlss_get_status")
		_dlss = int(state.requested) & int(state.available)
		if _dlss != 0:
			ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", 0)
