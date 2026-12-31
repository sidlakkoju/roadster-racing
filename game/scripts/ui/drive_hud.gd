class_name DriveHud
extends Control

const TEXT := Graphite.CREAM
const DIM := Graphite.DIM
const MUTED := Graphite.MUTED
const GOOD := Graphite.GREEN
const WARN := Graphite.AMBER
const BAD := Graphite.RED
const ACCENT := Graphite.AMBER
const WHEEL_NAMES := ["FL", "FR", "RL", "RR"]
const TRACE_BIN := 5.0
const M := 45.0
const TOP := 40.0
const CARD_W := 362.0
const TOWER_W := 362.0
const ROW := 34.0
const MAP := Vector2(300, 210)
const SPEED := Vector2(210, 174)
const SPEED_BOTTOM := 22.0
const COMPACT_MAP := 132.0
## What the phone can choose from the results, as [DriveScene.goto place, label].
const RESULTS := [["race", "Race again"], ["track", "Free drive"], ["menu", "Main menu"]]
const RESULTS_DELAY := 1.0
const RESULTS_GUARD := 0.8

## Whose HUD this is while the screen is split (LocalPlayers). Null for the drive's own.
var player: LocalPlayer
## Covers one player's pane of a split screen (SplitView), not the window.
var in_pane := false
## Fills the free cell beside three panes with the whole track and the standings.
var board := false
var car: Car
var receiver: PhoneReceiver
var drive: DriveScene
var input_source := ""
var steer_input := 0.0
var show_details := false
var flight_panel: FlightPanel
var minimap_overview := false
var _local_map_pinned := false
var _map_hit := Rect2()
var minimap_zoom := 1.1
var watched: Competitor
var compact := false
var _xf := Transform2D.IDENTITY

var springs := Graphite.Springs.new()
var _ai_bottom := 0.0
var _alert_bottom := 0.0
var _trace := PackedFloat32Array()
var _best_trace := PackedFloat32Array()
var _trace_of: Competitor
var _trace_laps := -1
var _map_of: RaceTrack
var _map_pts := PackedVector2Array()
var _map_hint := -1
var results_focus := 0
var _results_for := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	springs.step(delta)
	_results_for = _results_for + delta if showing_results() else 0.0
	if _results_for == 0.0:
		results_focus = 0
	_track_hot_lap()
	if flight_panel != null and flight_panel.visible:
		if not _can_inspect_flight() or drive.menu.active or showing_results():
			flight_panel.hide()
		else:
			flight_panel.update_sample()
	queue_redraw()


func _can_inspect_flight() -> bool:
	return drive != null and not compact and drive.rocket_available()


func toggle_flight_panel() -> void:
	if not _can_inspect_flight() or showing_results():
		return
	if flight_panel == null:
		flight_panel = FlightPanel.new()
		flight_panel.drive = drive
		flight_panel.position = Vector2(M, TOP)
		flight_panel.hide()
		add_child(flight_panel)
	flight_panel.visible = not flight_panel.visible
	show_details = false


## The local player this HUD belongs to.
func who() -> LocalPlayer:
	return player if player != null else drive.players.list[0]


## Their race entry. Null outside a race.
func entry() -> Competitor:
	if player != null:
		return player.competitor
	return drive.race.player


func view_car() -> Car:
	return watched.car if watched != null and is_instance_valid(watched.car) else car


func showing_results() -> bool:
	if player != null or board:
		return false
	var race := drive.race if drive != null else null
	return race != null and race.in_race() and not race.hot_lap and race.player != null and race.player.finished and not drive.time.paused


## The phone keeps its pedals for a moment after the line, then gets the menu pad.
func results_ready() -> bool:
	return _results_for > RESULTS_DELAY and showing_results()


func navigate_results(action: String) -> void:
	match action:
		"left":
			results_focus = posmod(results_focus - 1, RESULTS.size())
		"right":
			results_focus = posmod(results_focus + 1, RESULTS.size())
		"select", "back":
			# A thumb coming off the throttle must not dismiss the results.
			if _results_for < RESULTS_DELAY + RESULTS_GUARD:
				return
			var id: String = RESULTS[results_focus][0] if action == "select" else "track"
			if id == "menu":
				drive.menu.open("car")
			else:
				drive.goto(id)


# Draw in the existing HUD coordinate system. The editor and touch controls
# share viewport coordinates even when the phone HUD is inset and scaled.
func _widget(key: String, r: Rect2) -> void:
	_xf = Transform2D.IDENTITY
	var base := Rect2(position + r.position * scale, r.size * scale)
	# Saved places are parts of the whole screen, so panes keep the standard layout.
	var target := base if in_pane else drive.hud_layout.place(key, base)
	if key == "map":
		_map_hit = target
	if target != base:
		var k := target.size / base.size
		_xf = Transform2D(0, k, 0, (target.position - position) / scale - r.position * k)
	draw_set_transform_matrix(_xf)


func _end_widget() -> void:
	_xf = Transform2D.IDENTITY
	draw_set_transform_matrix(_xf)


func toggle_map() -> void:
	if not _local_map_pinned or show_details or compact:
		minimap_overview = not minimap_overview
	_local_map_pinned = false
	queue_redraw()


func map_contains(point: Vector2) -> bool:
	return _map_hit.has_point(point) and is_visible_in_tree() and drive != null \
		and drive.race.in_race() and not drive.menu.active and not drive.time.paused \
		and not drive.hud_layout.visible and not showing_results()


func cycle_map() -> void:
	minimap_overview = not minimap_overview
	_local_map_pinned = not compact and not show_details and not minimap_overview
	queue_redraw()


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.device == InputEvent.DEVICE_ID_EMULATION or Input.emulate_touch_from_mouse:
			return
	elif not event is InputEventScreenTouch or compact:
		return
	if event.pressed and not in_pane and map_contains(event.position):
		cycle_map()
		get_viewport().set_input_as_handled()


func _draw() -> void:
	_map_hit = Rect2()
	if car == null:
		return
	# Don't leave countdown lights, key hints or gauges behind a modal.
	var editing := drive.hud_layout.visible
	if not editing and drive.time.paused and not drive.time.rewinding and not drive.time.frozen:
		return
	var racing := drive.race.in_race()
	if board:
		_draw_board(racing)
		return
	var inspecting := flight_panel != null and flight_panel.visible and not editing
	var details := show_details and not racing and not compact
	var speed_r := speedo_rect()
	if compact or racing:
		var shade := Color(0, 0, 0, 0.65 if compact else 0.55)
		var clear := Color(0, 0, 0, 0)
		draw_polygon(PackedVector2Array([Vector2(-1000.0, -400.0), Vector2(size.x + 1000.0, -400.0), Vector2(size.x + 1000.0, TOP + 110.0), Vector2(-1000.0, TOP + 110.0)]), PackedColorArray([shade, shade, clear, clear]))
	if showing_results():
		_draw_alerts(true)
		_draw_results(drive.race)
		_draw_tag()
		return
	if in_pane and racing and entry() != null and entry().finished:
		_draw_finish(entry())
		_draw_tag()
		return
	_widget("speedo", speed_r)
	_draw_speedo(speed_r)
	_end_widget()
	var rpm := rpm_rect(speed_r)
	_widget("rpm", rpm)
	_draw_rpm(rpm)
	_end_widget()
	if drive.rocket_available():
		var supply := Rect2(size.x - M - 250, speed_r.position.y - (290 if details else 144), 250, 96)
		if compact:
			supply = compact_copv_rect()
		var levels: Vector3 = car._core.copv_levels(drive.time.displayed_frame())
		# A pane has no room to spare for full tanks.
		if not in_pane or levels.y < 0.995:
			_widget("copv", supply)
			_draw_copv(supply, levels)
			_end_widget()
	var map_r := Rect2(Vector2(M, size.y - 40.0 - MAP.y), MAP)
	var playground := drive.in_playground()
	var left_bottom := size.y - 40.0
	if compact:
		if not playground:
			map_r = Rect2(Vector2(size.x - M - COMPACT_MAP, TOP - 6.0), Vector2(COMPACT_MAP, COMPACT_MAP))
			_widget("map", map_r)
			if minimap_overview or not racing:
				_draw_minimap_compact(map_r)
			else:
				_draw_minimap(map_r)
			_end_widget()
	elif not inspecting and not playground and (not racing or in_pane or show_details or minimap_overview or _local_map_pinned):
		if in_pane:
			map_r = Rect2(M, size.y - 24.0 - MAP.y * 0.8, MAP.x * 0.8, MAP.y * 0.8)
		_widget("map", map_r)
		_draw_minimap(map_r)
		_end_widget()
		left_bottom = map_r.position.y - 14.0
	if watched != null:
		_draw_watch(watched, Vector2(size.x - M - 392, speed_r.position.y - 300.0))
	elif details:
		var inputs := Rect2(M, left_bottom - 150.0, 300, 150)
		_widget("inputs", inputs)
		_draw_inputs(inputs.position)
		_end_widget()
	if details:
		var link := Rect2(Vector2(size.x - M - 300.0, speed_r.position.y - 180.0), Vector2(300, 128))
		_widget("link", link)
		_draw_link(link)
		_end_widget()
	if racing and drive.race.hot_lap:
		_draw_hot_lap(drive.race)
	elif racing:
		_draw_race(drive.race, inspecting)
	else:
		if details:
			_widget("wheels", Rect2(M, TOP, 418, 270))
			_draw_wheels(Vector2(M, TOP))
			_end_widget()
		if drive.solo_hot_lap and player != null:
			_timer_card("Hot lap", "", TimingBoard.lap_text(player.lap_time), "best " + TimingBoard.lap_text(player.best_lap), NAN, "last " + TimingBoard.lap_text(player.last_lap))
		elif drive.solo_hot_lap:
			_draw_solo_lap(drive)
		elif playground:
			_draw_top_speed()
		else:
			_draw_lap()
	if editing:
		return
	_draw_alerts(racing)
	_draw_tag()
	if not compact and not in_pane and (receiver == null or not receiver.local):
		var hint := "F1 details    M map    Esc pause" if not racing else "F1 standings    M map    P pause"
		if watched == null and car.definition.id == "roadster":
			hint += "    I display"
			if _can_inspect_flight():
				if inspecting:
					hint = "F2 close lab    F3 next tab    Click a jet to inspect    Hold Backspace to rewind"
				else:
					hint += "    F2 flight lab"
		if show_details:
			hint = "F1 hide details   Tab tuning   R reset   C camera   V line   B mirror   [ ] watch   M map   P pause   Hold ⌫ rewind"
		if watched != null and not drive.race.hot_lap:
			hint = "[ ] next car    \\ own car    O plan    F1 standings    M map    P pause"
		Graphite.text_c(self, Vector2(size.x * 0.5, size.y - 16), hint, Graphite.title(650), 16, Color(TEXT, 0.84))
	_draw_time(drive.time)


func _draw_copv(r: Rect2, levels: Vector3) -> void:
	_card(r, 0.6)
	var labels := ["COPV pressure", "Supply left", "Available thrust"]
	for i in 3:
		var y := r.position.y + 26 + 28 * i
		var color := ACCENT if i == 2 else TEXT
		_caps(Vector2(r.position.x + 14, y), labels[i], 15, color)
		Graphite.text_r(self, Vector2(r.end.x - 14, y), "%d%%" % roundi(levels[i] * 100), Graphite.mono(650), 19, color)


func speedo_rect() -> Rect2:
	if compact:
		return Rect2(roundf(size.x * 0.5) - 78, size.y - SPEED_BOTTOM - 102, 156, 102)
	return Rect2(Vector2(size.x - M - SPEED.x, size.y - SPEED_BOTTOM - SPEED.y), SPEED)


func compact_timer_rect() -> Rect2:
	return Rect2(size.x * 0.5 - 220, TOP, 440, 80)


func compact_copv_rect() -> Rect2:
	return Rect2(size.x - M - 250, TOP + COMPACT_MAP + 10, 250, 96)


func _card(r: Rect2, tint := Graphite.GLASS) -> void:
	draw_rect(r, Color(Graphite.BLACK, tint + 0.12))


func _caps(pos: Vector2, s: String, size_px: int, col: Color, max_w := -1.0) -> void:
	var f := Graphite.caps()
	var t := s.to_upper()
	if max_w > 0.0:
		t = Graphite.fit(t, f, size_px, max_w)
	Graphite.text(self, pos, t, f, size_px, col)


func _caps_r(pos: Vector2, s: String, size_px: int, col: Color) -> void:
	Graphite.text_r(self, pos, s.to_upper(), Graphite.caps(), size_px, col)


func _alert(text: String, bg: Color, fg: Color) -> void:
	var f := Graphite.caps()
	var w := Graphite.width(f, text, 17) + 46.0
	var r := Rect2(Vector2(size.x * 0.5 - w * 0.5, _alert_bottom + 2.0), Vector2(w, 42))
	Graphite.tape(self, Rect2(r.position + Vector2(0, 5), r.size), Color(0, 0, 0, bg.a * 0.22))
	Graphite.tape(self, r, bg)
	Graphite.text_c(self, Vector2(r.get_center().x, r.get_center().y + 6), text, f, 17, fg)
	_alert_bottom = r.end.y + 10.0


func _draw_alerts(racing: bool) -> void:
	_alert_bottom = TOP + (90.0 if compact and not showing_results() else 0.0)
	var me := entry() if racing and not drive.race.hot_lap else null
	var refilling := RefillHud.on_pad(self)
	var off := not refilling and car.wheels.any(func(w): return w.grounded and w.surface < 0.8)
	var off_k := springs.value("off_track", 1.0 if off else 0.0, 14.0, 0.9)
	if me != null and me.finished:
		_alert("FINISHED · P%d" % me.position, GOOD, Graphite.GREEN_INK)
	elif me != null and drive.race.state == RaceDirector.State.RACING and me.crossings == drive.race.laps and drive.race.laps > 1:
		_alert("FINAL LAP", TEXT, Graphite.INK)
	if off_k > 0.02 and watched == null:
		var y0 := _alert_bottom
		_alert_bottom += (1.0 - off_k) * -20.0
		_alert("! OFF TRACK !", Color(WARN, off_k), Color(Graphite.INK, off_k))
		_alert_bottom = lerpf(y0, _alert_bottom, off_k)
	_alert_bottom = RefillHud.card(self, _alert_bottom)
	_ai_bottom = _alert_bottom
	if not compact and player == null:
		var ai_text := drive.ai_tuner.status_text()
		if ai_text != "":
			var max_w := 520.0
			var w := clampf(_width(ai_text, 14) + 56.0, minf(420.0, max_w), max_w)
			var lines := Graphite.wrap(ai_text, Graphite.mono(500), 14, w - 44.0)
			var running := drive.ai_tuner.running()
			var r := Rect2(Vector2(size.x * 0.5 - w * 0.5, _alert_bottom + 2.0), Vector2(w, 40 + 19 * (lines.size() - 1) + (10 if running else 0)))
			_card(r)
			for i in lines.size():
				Graphite.text_c(self, Vector2(size.x * 0.5, r.position.y + 25 + 19 * i), lines[i], Graphite.mono(500), 14, TEXT)
			if running:
				var bar := Rect2(Vector2(r.position.x + 22, r.end.y - 14), Vector2(w - 44, 6))
				Graphite.dotted_bar(self, bar, Color(1, 1, 1, 0.25), 8.0, 1.5)
				Graphite.pill(self, Rect2(bar.position, Vector2(maxf(bar.size.x * drive.ai_tuner.progress(), 6.0), 6)), ACCENT)
			_ai_bottom = r.end.y


func _draw_time(time: TimeControl) -> void:
	if not time.paused:
		return
	var cx := size.x * 0.5
	var max_w := size.x - 2.0 * M
	if time.rewinding or time.frozen:
		var title := "◀◀ Rewind" if time.rewinding else "Rewound"
		var detail := "−%.1f s · %.1f s more available" % [time.rewind_offset(), time.history_seconds()]
		var resume := "Press throttle to resume · P resume · hold Backspace to rewind further" if time.frozen else ""
		if compact and time.frozen:
			resume = "Press throttle to resume"
		elif time.frozen and flight_panel != null and flight_panel.visible:
			resume = "P resume  ·  Hold Backspace to rewind"
		var w := clampf(maxf(_width(detail, 15), _width(resume, 15)) + 64.0, 480.0, max_w)
		var r := Rect2(Vector2(cx - w * 0.5, maxf(size.y * 0.18, _ai_bottom + 16.0)), Vector2(w, 150 if time.frozen else 118))
		_card(r)
		Graphite.text_c(self, Vector2(cx, r.position.y + 48), title.to_upper(), Graphite.display(), 27, WARN if time.rewinding else TEXT)
		Graphite.text_c(self, Vector2(cx, r.position.y + 76), _fit(detail, 15, w - 48.0), Graphite.mono(500), 15, MUTED)
		var bar := Rect2(r.position + Vector2(32, 92), Vector2(r.size.x - 64, 10))
		Graphite.dotted_bar(self, bar, Color(1, 1, 1, 0.28), 12.0, 2.0)
		var total := maxf(time.history_seconds() + time.rewind_offset(), 0.01)
		Graphite.pill(self, Rect2(bar.position + Vector2(0, 1), Vector2(maxf(bar.size.x * time.history_seconds() / total, 8.0), 8)), WARN)
		if time.frozen:
			Graphite.text_c(self, Vector2(cx, r.position.y + 132), _fit(resume, 15, w - 48.0), Graphite.mono(700), 15, TEXT)


func _draw_minimap(r: Rect2) -> void:
	if drive.track == null or drive.track.points.is_empty():
		return
	_card(r)
	var track := drive.track
	var me := view_car()
	var car_xf := me.get_global_transform_interpolated()
	var car_pos := Vector2(car_xf.origin.x, car_xf.origin.z)
	var heading := Vector2(-car_xf.basis.z.x, -car_xf.basis.z.z)
	if heading.length_squared() < 1e-6:
		heading = Vector2(0, -1)
	var inner := r.grow(-14)
	var center := inner.get_center()
	var clip_shape := _rounded(inner, 16.0)
	var xf: Transform2D
	if minimap_overview:
		xf = TrackCatalog.fit(track.bounds.grow(-RaceTrack.VERGE_WIDTH + 10.0), inner)
	else:
		var rot := -heading.angle() - PI / 2.0
		xf = Transform2D(rot, Vector2(minimap_zoom, minimap_zoom), 0.0, center + Vector2(0, inner.size.y * 0.18)) * Transform2D(0.0, -car_pos)
	if _map_of != track or _map_pts.size() != track.points.size() + 1:
		_map_of = track
		_map_pts.clear()
		for i in track.points.size() + 1:
			var p := track.points[i % track.points.size()]
			_map_pts.append(Vector2(p.x, p.z))
	var line: PackedVector2Array = xf * _map_pts
	var width := 0.0 if minimap_overview else RaceTrack.HALF_WIDTH * 2.0 * minimap_zoom
	for segment: PackedVector2Array in Geometry2D.intersect_polyline_with_polygon(line, clip_shape):
		if segment.size() > 1:
			if minimap_overview:
				draw_polyline(segment, Color(0, 0, 0, 0.35), 10.0, true)
				draw_polyline(segment, Color(1, 1, 1, 0.92), 5.0, true)
			else:
				draw_polyline(segment, Color(1, 1, 1, 0.9), maxf(width + 4.0, 7.0), true)
				draw_polyline(segment, Color(0.1, 0.1, 0.1, 0.95), maxf(width, 3.5), true)
	var start := track.points[0]
	var start_side := track.tangents[0].cross(Vector3.UP).normalized() * RaceTrack.HALF_WIDTH * 1.3
	var s0: Vector2 = xf * Vector2(start.x + start_side.x, start.z + start_side.z)
	var s1: Vector2 = xf * Vector2(start.x - start_side.x, start.z - start_side.z)
	if Geometry2D.is_point_in_polygon(s0, clip_shape) and Geometry2D.is_point_in_polygon(s1, clip_shape):
		draw_line(s0, s1, BAD, 4.0, true)
	RefillHud.marker(self, xf, clip_shape)
	if drive.race.in_race():
		for c: Competitor in drive.race.competitors:
			if c.car == me or not is_instance_valid(c.car) or not c.car.visible:
				continue
			var cp := c.car.get_global_transform_interpolated().origin
			var dot_pos: Vector2 = xf * Vector2(cp.x, cp.z)
			if Geometry2D.is_point_in_polygon(dot_pos, clip_shape):
				draw_circle(dot_pos, 6.5, Color(0.81, 0.81, 0.81), true, -1.0, true)
				draw_circle(dot_pos, 3.0, c.color, true, -1.0, true)
	_draw_ghost(xf, clip_shape)
	_draw_players(xf, inner)
	var car_screen: Vector2 = xf * car_pos
	var dir := Vector2.UP
	if minimap_overview:
		dir = (xf * (car_pos + heading.normalized()) - car_screen).normalized()
		car_screen = Vector2(clampf(car_screen.x, inner.position.x, inner.end.x), clampf(car_screen.y, inner.position.y, inner.end.y))
	var side := Vector2(-dir.y, dir.x)
	draw_circle(car_screen, 10.5, Graphite.INK, true, -1.0, true)
	var mine := who().color() if in_pane else ACCENT
	draw_circle(car_screen, 8.0, mine, true, -1.0, true)
	draw_colored_polygon(PackedVector2Array([car_screen + dir * 18.0, car_screen + dir * 9.0 + side * 6.0, car_screen + dir * 9.0 - side * 6.0]), mine)
	if not minimap_overview:
		_map_hint = track.nearest(Vector3(car_pos.x, 0, car_pos.y), _map_hint if _map_hint < track.points.size() else -1)
		var nearest := track.points[_map_hint]
		var target: Vector2 = xf * Vector2(nearest.x, nearest.z)
		if not Geometry2D.is_point_in_polygon(target, clip_shape):
			var toward := (target - center).normalized()
			var reach := _edge_distance(inner, toward) - 6.0
			var tip := center + toward * reach
			var perp := Vector2(-toward.y, toward.x)
			draw_colored_polygon(PackedVector2Array([tip, tip - toward * 14.0 + perp * 8.0, tip - toward * 14.0 - perp * 8.0]), WARN)
			_caps(Vector2(inner.position.x + 6, inner.end.y - 6), "to track", 12, WARN)


static func _edge_distance(r: Rect2, d: Vector2) -> float:
	var h := r.size * 0.5
	var tx := h.x / maxf(absf(d.x), 1e-4)
	var ty := h.y / maxf(absf(d.y), 1e-4)
	return minf(tx, ty)


static func _rounded(r: Rect2, rad: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var corners := [Vector2(r.end.x - rad, r.position.y + rad), Vector2(r.end.x - rad, r.end.y - rad), Vector2(r.position.x + rad, r.end.y - rad), Vector2(r.position.x + rad, r.position.y + rad)]
	for k in 4:
		for j in 5:
			pts.append(corners[k] + Vector2.from_angle(-PI * 0.5 + PI * 0.5 * k + PI * 0.5 * j / 4.0) * rad)
	return pts


func _clock(at: Vector2, value: String, px: int, color: Color) -> void:
	if compact:
		# The compact timer sits directly over the sky, without the desktop card.
		draw_string_outline(Graphite.display(), at, value, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 4, Color(Graphite.BLACK, 0.46))
	Graphite.over_scene(self, at, value, Graphite.display(), px, color)


func _timer_card(caption: String, right: String, big: String, best: String, delta: float, foot: String, foot_col := MUTED, unit := "") -> void:
	if compact:
		_widget("timer", compact_timer_rect())
		_timer_compact(caption, right, big, best, delta, unit)
		_end_widget()
		return
	var has_foot := foot != ""
	var h := 150.0 + (26.0 if has_foot else 0.0)
	var r := Rect2(Vector2(size.x - M - CARD_W, TOP), Vector2(CARD_W, h))
	_widget("timer", r)
	_card(r)
	var x0 := r.position.x + 24.0
	var x1 := r.end.x - 24.0
	_caps(Vector2(x0, r.position.y + 32), caption, 15, DIM, x1 - x0 - 110.0)
	_caps_r(Vector2(x1, r.position.y + 32), right, 15, TEXT)
	var f := Graphite.display()
	var idle := big.begins_with("-")
	if idle:
		big = "0:00.000"
	var ux := x1
	if unit != "":
		var uw := Graphite.width(Graphite.caps(), unit, 15)
		_caps_r(Vector2(x1, r.position.y + 100), unit, 15, Graphite.SOFT)
		ux = x1 - uw - 8.0
	var fs := Graphite.display_size(big, 74, ux - x0)
	var bw := Graphite.width(f, big, fs)
	_clock(Vector2(ux - bw, r.position.y + 104), big, fs, Color(TEXT, 0.5) if idle else TEXT)
	var y := r.position.y + 134.0
	var px := x1
	if not is_nan(delta):
		var dt := ("−%.3f" if delta < 0.0 else "+%.3f") % absf(delta)
		var dw := Graphite.width(Graphite.mono(700), dt, 15) + 22.0
		var good := delta <= 0.0
		var k := springs.value("delta_good", 1.0 if good else 0.0, 14.0, 0.9)
		var bg := WARN.lerp(GOOD, k)
		var fg := Graphite.INK.lerp(Graphite.GREEN_INK, k)
		Graphite.tape(self, Rect2(Vector2(x1 - dw, y - 19), Vector2(dw, 28)), bg)
		Graphite.text(self, Vector2(x1 - dw + 11, y), dt, Graphite.mono(700), 15, fg)
		px = x1 - dw - 12.0
	if best != "":
		Graphite.text_r(self, Vector2(px, y), best.to_upper(), Graphite.mono(700), 15, MUTED)
	if has_foot:
		_caps(Vector2(x0, y + 28), foot, 13, foot_col, x1 - x0)
	_end_widget()


func _timer_compact(caption: String, right: String, big: String, best: String, delta: float, unit: String) -> void:
	var cx := size.x * 0.5
	var f := Graphite.display()
	var idle := big.begins_with("-")
	if idle:
		big = "0:00.000"
	var fs := 60
	var bw := Graphite.width(f, big, fs)
	var uw := Graphite.width(Graphite.caps(), unit, 16) + 8.0 if unit != "" else 0.0
	var x := cx - (bw + uw) * 0.5
	var y := TOP + 46.0
	var col := Color(TEXT, 0.85) if idle else TEXT
	_clock(Vector2(x, y), big, fs, col)
	if unit != "":
		Graphite.text(self, Vector2(x + bw + 8.0, y + 2.0), unit, Graphite.caps(), 16, Color(0, 0, 0, 0.4))
		Graphite.text(self, Vector2(x + bw + 8.0, y), unit, Graphite.caps(), 16, Graphite.SOFT)
	if not is_nan(delta):
		var dt := ("−%.3f" if delta < 0.0 else "+%.3f") % absf(delta)
		var dw := Graphite.width(Graphite.mono(700), dt, 16) + 22.0
		var good := delta <= 0.0
		var k := springs.value("delta_good", 1.0 if good else 0.0, 14.0, 0.9)
		var pr := Rect2(Vector2(x + bw + 14.0, y - 34.0), Vector2(dw, 28))
		Graphite.tape(self, pr, WARN.lerp(GOOD, k))
		Graphite.text(self, Vector2(pr.position.x + 11, pr.position.y + 20), dt, Graphite.mono(700), 16, Graphite.INK.lerp(Graphite.GREEN_INK, k))
	var parts: PackedStringArray = []
	for part: String in [caption, right, best]:
		if part.strip_edges() != "":
			parts.append(part.to_upper())
	var line := Graphite.fit(" · ".join(parts), Graphite.caps(), 17, size.x - 2.0 * M - 2.0 * COMPACT_MAP - 40.0)
	Graphite.over_scene(self, Vector2(cx - Graphite.width(Graphite.caps(), line, 17) * 0.5, y + 24.0), line, Graphite.caps(), 17, TEXT)


func _draw_minimap_compact(r: Rect2) -> void:
	if drive.track == null or drive.track.points.is_empty():
		return
	var track := drive.track
	var xf := TrackCatalog.fit(track.bounds.grow(-RaceTrack.VERGE_WIDTH + 10.0), r)
	if _map_of != track or _map_pts.size() != track.points.size() + 1:
		_map_of = track
		_map_pts.clear()
		for i in track.points.size() + 1:
			var p := track.points[i % track.points.size()]
			_map_pts.append(Vector2(p.x, p.z))
	var line: PackedVector2Array = xf * _map_pts
	draw_polyline(line, Color(0, 0, 0, 0.4), 8.0, true)
	draw_polyline(line, Color(1, 1, 1, 0.88), 3.5, true)
	RefillHud.marker(self, xf)
	var me := view_car()
	if drive.race.in_race():
		for c: Competitor in drive.race.competitors:
			if c.car == me or not is_instance_valid(c.car) or not c.car.visible:
				continue
			var cp := c.car.get_global_transform_interpolated().origin
			var dp: Vector2 = xf * Vector2(cp.x, cp.z)
			draw_circle(dp, 5.0, Color(0.1, 0.1, 0.1, 0.8), true, -1.0, true)
			draw_circle(dp, 3.5, c.color, true, -1.0, true)
	_draw_ghost(xf)
	_draw_players(xf, r)
	if board:
		return
	var mp := me.get_global_transform_interpolated().origin
	var ms: Vector2 = xf * Vector2(mp.x, mp.z)
	draw_circle(ms, 8.5, Graphite.INK, true, -1.0, true)
	draw_circle(ms, 6.5, who().color() if in_pane else ACCENT, true, -1.0, true)


func _draw_ghost(xf: Transform2D, clip := PackedVector2Array()) -> void:
	if not drive.ghost.shown():
		return
	var at := drive.ghost.car.global_position
	var dot: Vector2 = xf * Vector2(at.x, at.z)
	if clip.is_empty() or Geometry2D.is_point_in_polygon(dot, clip):
		draw_circle(dot, 6.0, Graphite.INK, true, -1.0, true)
		draw_circle(dot, 4.5, drive.ghost.color(), true, -1.0, true)


func _draw_lap() -> void:
	if player != null:
		_timer_card("Free drive", "last " + TimingBoard.lap_text(player.last_lap) if player.last_lap > 0.0 else "", TimingBoard.lap_text(player.lap_time), "best " + TimingBoard.lap_text(player.best_lap), NAN, "")
		return
	var foot := ""
	var foot_col := MUTED
	if drive.best_lap > 0.0 and not in_pane:
		var refs := drive.race.tune.reference_laps if drive.race.tune != null else PackedFloat32Array()
		var lvl := AiSkill.suggest(drive.best_lap, refs)
		foot = "Your pace ≈ AI level %.2f (%s) · L to race" % [lvl, AiSkill.level_name(roundf(lvl))]
	var caption := "Free drive"
	var delta := NAN
	if drive.ghost.on() and not in_pane:
		foot = drive.ghost.status()
		delta = drive.ghost.delta()
		if compact and drive.ghost.lap != null:
			caption = "vs " + drive.ghost.lap.title
	_timer_card(caption, "last " + TimingBoard.lap_text(drive.last_lap) if drive.last_lap > 0.0 else "", TimingBoard.lap_text(drive.lap_time) if drive.lap_time >= 0.0 else "--:--.---", "best " + TimingBoard.lap_text(drive.best_lap), delta, foot, foot_col)


func _draw_top_speed() -> void:
	var top := player.run_top if player != null else drive.run_top
	var best := player.run_top if player != null else drive.best_top
	var other := SpeedUnits.from_mps(top, not SpeedUnits.metric)
	var unit := SpeedUnits.label()
	_timer_card("Top speed", "%d %s" % [roundi(other), SpeedUnits.label(not SpeedUnits.metric)], "%d" % roundi(SpeedUnits.from_mps(top)), "best %d %s" % [roundi(SpeedUnits.from_mps(best)), unit], NAN, "", MUTED, unit.to_upper())


func _draw_race(race: RaceDirector, inspecting: bool) -> void:
	var me := entry()
	if me != null:
		var lap := clampi(me.crossings, 1, race.laps)
		var current := race.race_clock - me.lap_start if me.lap_start >= 0.0 and not me.finished else -1.0
		if compact:
			_timer_card("Lap %d/%d" % [lap, race.laps] if not me.finished else "Finished", "P%d of %d" % [me.position, race.competitors.size()], TimingBoard.lap_text(current), "best " + TimingBoard.lap_text(me.best_lap), NAN, "")
		else:
			var pos := "P%d" % me.position
			var lap_text := "LAP %d / %d" % [lap, race.laps] if not me.finished else "FINISHED"
			if not inspecting:
				_widget("position", Rect2(M, TOP, 380, 96))
				var pos_px := Graphite.display_size(pos, 106, 380 - 194 - 24)
				Graphite.over_scene(self, Vector2(M, TOP + 48 + pos_px * 0.36), pos, Graphite.display(), pos_px, TEXT)
				var x := M + minf(Graphite.width(Graphite.display(), pos, pos_px) + 40.0, 380 - 194)
				var badge := Rect2(x, TOP + 25, 194, 46)
				Graphite.tape(self, badge, TEXT)
				Graphite.text_c(self, badge.get_center() + Vector2(0, 9), lap_text, Graphite.display(), 24, Graphite.BLACK)
				_end_widget()
			_widget("timer", Rect2(size.x - M - CARD_W, TOP, CARD_W, 100))
			var clock := TimingBoard.lap_text(current) if current >= 0.0 else "0:00.000"
			var px := Graphite.display_size(clock, 53, CARD_W - 10)
			var w := Graphite.width(Graphite.display(), clock, px)
			_clock(Vector2(size.x - M - w - 10, TOP + 53), clock, px, TEXT)
			if inspecting:
				Graphite.text_r(self, Vector2(size.x - M, TOP + 88), pos + "  /  " + lap_text, Graphite.title(750), 19, TEXT)
			elif show_details:
				var sub := "AI %s  /  BEST %s  /  LAST %s" % [AiSkill.level_name(race.level), TimingBoard.lap_text(me.best_lap), TimingBoard.lap_text(me.last_lap)]
				Graphite.text_r(self, Vector2(size.x - M, TOP + 88), sub, Graphite.title(750), 19, TEXT)
			_end_widget()
			if show_details:
				_draw_tower(race, Vector2(M, TOP + 114))
	if drive.hud_layout.visible:
		return
	if race.state == RaceDirector.State.COUNTDOWN or (race.state == RaceDirector.State.RACING and race.race_clock < 1.2):
		_draw_lights(race)


func _row_name(c: Competitor, local: LocalPlayer, me: bool) -> String:
	if me:
		return "YOU"
	return local.title().to_upper() if local != null else c.name.to_upper()


func _row_color(local: LocalPlayer) -> Color:
	return local.color() if local != null else Color(0.88, 0.88, 0.88)


## The other people at this computer on a map, in their colours.
func _draw_players(xf: Transform2D, area: Rect2) -> void:
	if not (in_pane or board):
		return
	for p in drive.players.playing():
		if p == who() and not board:
			continue
		var at := p.car.get_global_transform_interpolated().origin
		var dot: Vector2 = xf * Vector2(at.x, at.z)
		if not area.has_point(dot):
			continue
		draw_circle(dot, 9.0, Graphite.INK, true, -1.0, true)
		draw_circle(dot, 7.0, p.color(), true, -1.0, true)
		Graphite.text_c(self, dot + Vector2(0, 4), str(p.index + 1), Graphite.mono(700), 11, Graphite.INK)


## Whose pane this is.
func _draw_tag() -> void:
	if not in_pane or drive.players.playing().size() < 2:
		return
	var r := Rect2(size.x * 0.5 - 27.0, 8.0, 54.0, 28.0)
	Graphite.tape(self, r, who().color())
	Graphite.text_c(self, r.get_center() + Vector2(0, 7), "P%d" % (who().index + 1), Graphite.display(), 19, Graphite.INK)


## What a player sees after the line while the others race on. Player 1 gets the table.
func _draw_finish(me: Competitor) -> void:
	var c := Vector2(size.x * 0.5, size.y * 0.42)
	_card(Rect2(c - Vector2(210, 130), Vector2(420, 260)), 0.6)
	_caps(Vector2(c.x - 180, c.y - 92), "Finished", 17, DIM)
	_caps_r(Vector2(c.x + 180, c.y - 92), "of %d" % drive.race.competitors.size(), 17, DIM)
	Graphite.text_c(self, c + Vector2(0, 40), "P%d" % me.position, Graphite.display(), 120, who().color())
	Graphite.text_c(self, c + Vector2(0, 98), "%s   BEST %s" % [TimingBoard.lap_text(me.finish_time), TimingBoard.lap_text(me.best_lap)], Graphite.mono(700), 18, TEXT)


func _draw_board(racing: bool) -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Graphite.INK)
	var map := Rect2(Vector2.ZERO, size).grow(-M)
	if racing:
		var h := 16.0 + ROW * drive.race.competitors.size()
		_draw_tower(drive.race, Vector2(M, maxf((size.y - h) * 0.5, 0.0)))
		map.position.x += TOWER_W + M
		map.size.x -= TOWER_W + M
	if not drive.in_playground():
		_draw_minimap_compact(map)


func _gap_text(race: RaceDirector, order: Array, i: int) -> String:
	var c: Competitor = order[i]
	var leader: Competitor = order[0] if order.size() > 0 else null
	if i == 0:
		return "Leader" if not c.finished else TimingBoard.lap_text(c.finish_time)
	if c.finished and leader != null and leader.finished:
		return "+%.3f" % (c.finish_time - leader.finish_time)
	var ahead: Competitor = order[i - 1]
	var laps_down := int(floorf((leader.progress - c.progress) / race.line.length)) if leader != null else 0
	return "+%d lap" % laps_down if laps_down >= 1 else "+%.3f" % race.gap_seconds(ahead, c)


func _draw_tower(race: RaceDirector, pos: Vector2) -> void:
	var order := race.standings()
	var r := Rect2(pos, Vector2(TOWER_W, 16.0 + ROW * order.size()))
	_card(r)
	var f := Graphite.mono(500)
	var fb := Graphite.mono(700)
	for i in order.size():
		var c: Competitor = order[i]
		var y := pos.y + 8.0 + springs.value("tower:%s" % c.name, ROW * i, 13.0, 0.72)
		var rr := Rect2(Vector2(pos.x + 8, y), Vector2(TOWER_W - 16, ROW))
		var local := drive.players.player_of(c.car) if c.is_player else null
		var me := c == entry() and not board
		if me or c == watched:
			Graphite.tape(self, rr, TEXT if me else Color.TRANSPARENT, ACCENT if c == watched else Color.TRANSPARENT)
		var col := Graphite.INK if me else _row_color(local)
		var cy := rr.get_center().y + 6
		Graphite.text(self, Vector2(rr.position.x + 14, cy), "P%d" % c.position, fb if me else f, 16, Graphite.INK if me else DIM)
		draw_circle(Vector2(rr.position.x + 62, cy - 6), 4.0, c.color, true, -1.0, true)
		var name := _row_name(c, local, me)
		var nw := Graphite.width(fb if me else f, name, 16)
		Graphite.text(self, Vector2(rr.position.x + 74, cy), name, fb if me else f, 16, col)
		var gap := _gap_text(race, order, i).to_upper()
		var gw := Graphite.width(fb if me else f, gap, 16)
		Graphite.text(self, Vector2(rr.end.x - 14 - gw, cy), gap, fb if me else f, 16, col)
		Graphite.leader(self, rr.position.x + 74 + nw + 10, rr.end.x - 14 - gw - 10, cy - 1, Graphite.LEADER_ON if me else Graphite.LEADER)


func _draw_watch(c: Competitor, pos: Vector2) -> void:
	var race := drive.race
	var vc := view_car()
	var dr := c.driver
	var r := Rect2(pos, Vector2(392, 250))
	var w := r.size.x - 48.0
	_card(r)
	var x := pos.x + 24.0
	draw_circle(Vector2(x + 5, pos.y + 27), 5.0, c.color, true, -1.0, true)
	_caps(Vector2(x + 18, pos.y + 32), "Watching", 13, DIM)
	var place := "P%d / %d" % [c.position, race.competitors.size()] if not race.hot_lap else "hot lap"
	_caps_r(Vector2(r.end.x - 24, pos.y + 32), place, 14, TEXT)
	var level := ""
	if dr != null and dr.skill != null:
		level = AiSkill.level_name(dr.skill.level_value)
	var who := c.name + ("  ·  " + level if level != "" else "") + ("  ·  you" if c.is_player else "")
	Graphite.text(self, Vector2(x, pos.y + 62), Graphite.fit(who, Graphite.title(), 22, w), Graphite.title(), 22, TEXT)
	var shown := SpeedUnits.from_mps(absf(vc.speed))
	Graphite.text(self, Vector2(x, pos.y + 92), "%d %s" % [roundi(shown), SpeedUnits.label().to_upper()], Graphite.mono(700), 17, TEXT)
	if dr != null:
		var plan := SpeedUnits.from_mps(dr.target_speed)
		var gap := plan - shown
		var col := GOOD if gap > 3.0 else (BAD if gap < -3.0 else WARN)
		Graphite.text(self, Vector2(x + 130, pos.y + 92), _fit("PLAN %d  (%+d)" % [roundi(plan), roundi(gap)], 15, w - 130.0), Graphite.mono(500), 15, col)
	_steer_bar(Rect2(Vector2(x, pos.y + 104), Vector2(w, 12)), clampf(vc.input_steer, -1.0, 1.0))
	_vbar(Rect2(Vector2(x, pos.y + 124), Vector2((w - 8) * 0.5, 22)), vc.input_throttle, GOOD, "THR")
	_vbar(Rect2(Vector2(x + 8 + (w - 8) * 0.5, pos.y + 124), Vector2((w - 8) * 0.5, 22)), vc.input_brake, BAD, "BRK")
	var lines := _intent(c)
	for i in mini(lines.size(), 3):
		Graphite.text(self, Vector2(x, pos.y + 170 + 21 * i), _fit(lines[i], 14, w), Graphite.mono(500), 14, ACCENT if i == 0 else TEXT)
	var foot := ""
	if dr != null and dr.skill != null:
		var pv := drive.planner_view
		foot = "planner %.0f Hz" % (1.0 / maxf(dr.skill.replan, 0.01))
		if pv != null and pv.visible and pv.builds > 0:
			foot += " · overlay %.2f ms" % (pv.build_usec / 1000.0)
		elif pv != null and not pv.visible:
			foot += " · O shows the plan"
	Graphite.text(self, Vector2(x, r.end.y - 14), _fit(foot, 12, w), Graphite.mono(500), 12, DIM)


func _intent(c: Competitor) -> PackedStringArray:
	var out: PackedStringArray = []
	var dr := c.driver
	if dr == null:
		out.append("Driven by you" if c.is_player else "No AI driver")
		return out
	if dr.mode == "cooldown":
		out.append("Cool-down lap")
	if dr.evading != 0.0:
		out.append("Evading to the %s" % _side(dr.evading))
	if dr.attack_target != null:
		var how := "passing on the %s" % _side(dr.pass_side) if dr.pass_side != 0 else "waiting for a run"
		out.append("Attacking %s · %s" % [dr.attack_target.name, how])
	if dr.defend_side != 0:
		out.append("Defending the %s" % _side(dr.defend_side))
	if dr.following != null:
		out.append("Following %s" % dr.following.name)
	var lane := (dr.plan_lane - 5) * 2
	out.append("Aiming for the racing line" if lane == 0 else "Aiming %d m %s of the racing line" % [absi(lane), _side(lane)])
	if dr.mistake_zone >= 0:
		out.append("Mistake rolled for corner %d" % (dr.mistake_zone + 1))
	return out


static func _side(v: float) -> String:
	return "right" if v > 0.0 else "left"


func _track_hot_lap() -> void:
	if drive == null or drive.race == null or not drive.race.hot_lap or drive.race.competitors.is_empty():
		_trace_of = null
		return
	var race := drive.race
	var c: Competitor = race.competitors[0]
	var bins := int(ceil(race.line.length / TRACE_BIN)) + 1
	if c != _trace_of:
		_trace_of = c
		_trace.resize(bins)
		_trace.fill(-1.0)
		_best_trace = PackedFloat32Array()
		_trace_laps = c.lap_times.size()
	if c.lap_times.size() != _trace_laps:
		var filled := 0
		for v in _trace:
			if v >= 0.0:
				filled += 1
		var last: float = c.lap_times[c.lap_times.size() - 1] if c.lap_times.size() > 0 else -1.0
		if filled > bins * 0.9 and last > 0.0 and absf(last - c.best_lap) < 0.0005:
			_best_trace = _trace.duplicate()
		_trace.fill(-1.0)
		_trace_laps = c.lap_times.size()
	if c.lap_start >= 0.0:
		var b := clampi(int(c.s / TRACE_BIN), 0, bins - 1)
		if _trace[b] < 0.0:
			_trace[b] = race.race_clock - c.lap_start


func _hot_lap_delta(c: Competitor, race: RaceDirector) -> float:
	if _best_trace.is_empty() or c.lap_start < 0.0:
		return NAN
	var x := c.s / TRACE_BIN
	var b := clampi(int(x), 0, _best_trace.size() - 2)
	var t0 := _best_trace[b]
	var t1 := _best_trace[b + 1]
	if t0 < 0.0 or t1 < 0.0:
		return NAN
	return (race.race_clock - c.lap_start) - lerpf(t0, t1, clampf(x - b, 0.0, 1.0))


func _draw_hot_lap(race: RaceDirector) -> void:
	var c: Competitor = race.competitors[0]
	var current := race.race_clock - c.lap_start if c.lap_start >= 0.0 else -1.0
	var delta := _hot_lap_delta(c, race)
	var ref := race.tune.reference_lap(race.level) if race.tune != null else -1.0
	var foot := "last %s · level ref %s" % [TimingBoard.lap_text(c.last_lap), TimingBoard.lap_text(ref)]
	if is_nan(delta):
		foot = "lap %d · %s" % [maxi(c.lap_times.size() + 1, 1), foot]
	_timer_card("AI hot lap", AiSkill.level_name(race.level), TimingBoard.lap_text(current), "best " + TimingBoard.lap_text(c.best_lap), delta, foot)


func _draw_solo_lap(d: DriveScene) -> void:
	var delta := d.hot_lap_delta()
	var foot := "last " + TimingBoard.lap_text(d.last_lap)
	if is_nan(delta) and d.lap_time < 0.0:
		foot = "cross the line to start the clock"
	_timer_card("Hot lap", "", TimingBoard.lap_text(d.lap_time), "best " + TimingBoard.lap_text(d.best_lap), delta, foot)


func _draw_lights(race: RaceDirector) -> void:
	var center := Vector2(size.x * 0.5, size.y * 0.3)
	var r := Rect2(center - Vector2(206, 46), Vector2(412, 92))
	_card(r)
	var lit := race.start_lights()
	var go := race.state == RaceDirector.State.RACING
	for i in 5:
		var p := center + Vector2((i - 2) * 76, 0)
		var on := go or i < lit
		var col := GOOD if go else (BAD if i < lit else Color(1, 1, 1, 0.1))
		if on:
			draw_circle(p, 34.0, Color(col, 0.18), true, -1.0, true)
		draw_circle(p, 27.0, col, true, -1.0, true)
	if go:
		var k := springs.value("go", 1.0, 16.0, 0.45)
		var s := "GO"
		var fs := 72
		var gw := Graphite.width(Graphite.display(), s, fs)
		draw_set_transform(center + Vector2(0, 122), 0.0, Vector2(k, k))
		Graphite.over_scene(self, Vector2(-gw * 0.5, 0), s, Graphite.display(), fs, TEXT)
		draw_set_transform(Vector2.ZERO)
	else:
		springs.snap("go", 0.6)


func _draw_results(race: RaceDirector) -> void:
	var order := race.standings()
	var top := _ai_bottom + 16.0
	var bottom := size.y - 24.0
	var pad := drive.receiver.connected
	var foot := 40.0 if pad else 0.0
	var pitch := minf(40.0, floorf((bottom - top - 120.0 - foot) / maxi(order.size(), 1)))
	var w := 640.0
	var h := 120.0 + foot + pitch * order.size()
	var r := Rect2(Vector2((size.x - w) * 0.5, clampf(size.y * 0.2, top, bottom - h)), Vector2(w, h))
	_card(r, 0.78)
	var x0 := r.position.x + 30.0
	var x1 := r.end.x - 30.0
	Graphite.text(self, Vector2(x0, r.position.y + 54), "RESULTS", Graphite.display(), 29, TEXT)
	_caps_r(Vector2(x1, r.position.y + 50), "AI %s" % AiSkill.level_name(race.level), 15, DIM)
	var f := Graphite.mono(500)
	var fb := Graphite.mono(700)
	for i in order.size():
		var c: Competitor = order[i]
		var rr := Rect2(Vector2(r.position.x + 16, r.position.y + 76 + pitch * i), Vector2(w - 32, pitch - 4))
		var local := drive.players.player_of(c.car) if c.is_player else null
		var me := c == race.player
		if me:
			Graphite.tape(self, rr, TEXT)
		var col := Graphite.INK if me else _row_color(local)
		var cy := rr.get_center().y + 6
		var ff := fb if me else f
		Graphite.text(self, Vector2(rr.position.x + 16, cy), "P%d" % c.position, ff, 17, Graphite.INK if me else DIM)
		draw_circle(Vector2(rr.position.x + 68, cy - 6), 4.5, c.color, true, -1.0, true)
		var name := _row_name(c, local, me)
		Graphite.text(self, Vector2(rr.position.x + 82, cy), name, ff, 17, col)
		var t := TimingBoard.lap_text(c.finish_time) if c.finished else "RUNNING"
		var best := "BEST " + TimingBoard.lap_text(c.best_lap)
		var bw := Graphite.width(f, best, 15)
		Graphite.text(self, Vector2(rr.end.x - 16 - bw, cy), best, f, 15, Color(0.3, 0.3, 0.3) if me else DIM)
		var tw := Graphite.width(ff, t, 17)
		var tx := rr.end.x - 16 - bw - 28 - tw
		Graphite.text(self, Vector2(tx, cy), t, ff, 17, col if c.finished else DIM)
		Graphite.leader(self, rr.position.x + 82 + Graphite.width(ff, name, 17) + 12, tx - 12, cy - 1, Graphite.LEADER_ON if me else Graphite.LEADER)
	if pad:
		var bw := (w - 32.0 - 24.0) / RESULTS.size()
		for i in RESULTS.size():
			var b := Rect2(Vector2(r.position.x + 16 + (bw + 12) * i, r.end.y - 16 - 50), Vector2(bw, 50))
			var on := i == results_focus
			draw_rect(b, TEXT if on else Color(1, 1, 1, 0.11))
			if on:
				draw_rect(b.grow(4), Graphite.AMBER, false, 4.0)
			Graphite.text_c(self, b.get_center() + Vector2(0, 6), RESULTS[i][1], Graphite.title(750), 17, Graphite.INK if on else TEXT)
		return
	_caps(Vector2(x0, r.end.y - 18), "Pause › Modes to race again" if compact else "L race again   ·   esc free drive", 13, Color(1, 1, 1, 0.55))


func rpm_rect(r: Rect2) -> Rect2:
	return Rect2(r.position.x + 4, r.end.y - (32 if compact else 48) - 8, r.size.x, 6)


func _draw_rpm(r: Rect2) -> void:
	var vc := view_car()
	var rpm := clampf(vc.engine_rpm / vc.tuning.redline_rpm, 0.0, 1.0)
	var shift := vc.engine_rpm > vc.tuning.shift_up_rpm * 0.92
	Graphite.tape(self, r, Graphite.BLACK)
	Graphite.tape(self, Rect2(r.position, Vector2(maxf(r.size.x * rpm, 1), r.size.y)), BAD if vc.limiter else (WARN if shift else TEXT))


func _draw_speedo(r: Rect2) -> void:
	var vc := view_car()
	var value := str(roundi(SpeedUnits.from_mps(absf(vc.speed))))
	var px := Graphite.display_size(value, 76 if compact else 112, r.size.x)
	var f := Graphite.display()
	var cx := r.get_center().x
	var h := 32.0 if compact else 48.0
	var y := r.end.y - h
	var base := Vector2(cx - Graphite.width(f, value, px) * 0.5, y - 14)
	Graphite.over_scene(self, base, value, f, px, Color.WHITE)
	var gear := "R" if vc.gear < 0 else ("N" if vc.gear == 0 else str(vc.gear))
	if vc.tuning.gear_ratios.size() == 1 and vc.gear > 0:
		gear = "D"
	var desc := "%s   /   %s" % [gear, SpeedUnits.label().to_upper()]
	var label_size := 19 if compact else 26
	var shift := vc.engine_rpm > vc.tuning.shift_up_rpm * 0.92
	var bg := BAD if vc.limiter else (WARN if shift else TEXT)
	var tape := Rect2(r.position.x, y, r.size.x, h)
	Graphite.tape(self, Rect2(tape.position + Vector2(0, 4), tape.size), Graphite.BLACK)
	Graphite.tape(self, tape, bg)
	Graphite.text_c(self, Vector2(cx, y + h * 0.73), desc, f, label_size, Graphite.BLACK)
	var flags := []
	if vc.tc_active:
		flags.append("TC")
	if vc.abs_active:
		flags.append("ABS")
	if vc.shifting > 0.0:
		flags.append("SHIFT")
	if flags.is_empty():
		return
	var widths := []
	var total := -6.0
	for fl: String in flags:
		widths.append(Graphite.width(Graphite.caps(), fl, 12) + 18.0)
		total += widths[-1] + 6.0
	# The rewind prompt sits directly above the touch speedometer.
	var fx := r.end.x + 28 if compact else r.get_center().x - total * 0.5
	var fy := r.position.y + 12 if compact else r.position.y - 32.0
	for i in flags.size():
		Graphite.tape(self, Rect2(Vector2(fx, fy), Vector2(widths[i], 24)), WARN)
		Graphite.text(self, Vector2(fx + 9, fy + 17), flags[i], Graphite.caps(), 12, Graphite.INK)
		fx += widths[i] + 6.0


func _steer_bar(r: Rect2, v: float) -> void:
	Graphite.dotted_bar(self, r, Color(1, 1, 1, 0.3), 10.0, 1.6)
	var mid := r.position.x + r.size.x * 0.5
	var sw := r.size.x * 0.5 * v
	Graphite.pill(self, Rect2(Vector2(minf(mid, mid + sw), r.position.y + 2), Vector2(maxf(absf(sw), 4.0), r.size.y - 4)), TEXT)
	draw_line(Vector2(mid, r.position.y - 3), Vector2(mid, r.end.y + 3), Color(1, 1, 1, 0.6), 1.5)


func _draw_inputs(pos: Vector2) -> void:
	var r := Rect2(pos, Vector2(300, 150))
	_card(r)
	var x := pos.x + 22.0
	var w := r.size.x - 44.0
	_caps(Vector2(x, pos.y + 30), "Input · %s" % input_source, 13, DIM, w)
	_steer_bar(Rect2(Vector2(x, pos.y + 42), Vector2(w, 12)), steer_input)
	Graphite.text(self, Vector2(x, pos.y + 78), _fit("WHEEL %+.1f°   SLIP %+.1f°" % [rad_to_deg(car.steer_angle), rad_to_deg(car.body_slip)], 13, w), Graphite.mono(500), 13, MUTED)
	_vbar(Rect2(Vector2(x, pos.y + 90), Vector2(w, 22)), car.input_throttle, GOOD, "THR")
	_vbar(Rect2(Vector2(x, pos.y + 118), Vector2(w, 22)), car.input_brake, BAD, "BRK")


func _vbar(r: Rect2, value: float, color: Color, label: String) -> void:
	Graphite.pill(self, r, Color(1, 1, 1, 0.08))
	if value > 0.01:
		Graphite.pill(self, Rect2(r.position, Vector2(maxf(r.size.x * value, r.size.y), r.size.y)), color)
	Graphite.text(self, r.position + Vector2(10, 16), label, Graphite.caps(), 12, Graphite.INK if value > 0.12 else TEXT)


func _draw_link(r: Rect2) -> void:
	_card(r)
	var x := r.position.x + 22.0
	var w := r.size.x - 44.0
	var f := Graphite.mono(500)
	if receiver.connected:
		draw_circle(Vector2(x + 5, r.position.y + 25), 4.5, GOOD, true, -1.0, true)
		_caps(Vector2(x + 16, r.position.y + 30), "Phone connected", 13, TEXT, w - 16)
		Graphite.text(self, Vector2(x, r.position.y + 52), _fit(receiver.peer_address, 12, w), f, 12, DIM)
		var stats := "lost %d · ignored %d · age %.1f ms" % [receiver.lost, receiver.ignored, receiver.last_packet_age_usec / 1000.0]
		Graphite.text(self, Vector2(x, r.position.y + 72), _fit(stats, 12, w), f, 12, DIM)
	else:
		draw_circle(Vector2(x + 5, r.position.y + 25), 4.5, WARN, true, -1.0, true)
		_caps(Vector2(x + 16, r.position.y + 30), "No phone", 13, WARN, w - 16)
		Graphite.text(self, Vector2(x, r.position.y + 52), "Pair from the menu", f, 12, DIM)
	var df := car.downforce_kg()
	var total := df.x + df.y
	var aero := "downforce %d kg" % roundi(total) + (" · %d%% front" % roundi(100.0 * df.x / total) if total > 5.0 else "")
	Graphite.text(self, Vector2(x, r.position.y + 94), _fit(aero + " · %d rpm" % roundi(car.engine_rpm), 12, w), f, 12, DIM)
	Graphite.text(self, Vector2(x, r.position.y + 114), "%d fps · physics %d Hz" % [Engine.get_frames_per_second(), Engine.physics_ticks_per_second], f, 12, DIM)


func _draw_wheels(pos: Vector2) -> void:
	var f := Graphite.mono(500)
	for i in 4:
		var w: Car.Wheel = car.wheels[i]
		var col := i % 2
		var row := i / 2
		var r := Rect2(pos + Vector2(col * 214, row * 140), Vector2(204, 130))
		_card(r)
		var usage := w.grip_usage
		var usage_color := GOOD if usage < 0.85 else (WARN if usage < 1.25 else BAD)
		var t := car.tuning
		var x := r.position.x + 20.0
		var tw := r.size.x - 40.0
		draw_circle(Vector2(x + 4, r.position.y + 22), 4.5, usage_color if w.grounded else Graphite.FAINT, true, -1.0, true)
		_caps(Vector2(x + 16, r.position.y + 27), WHEEL_NAMES[i], 14, TEXT)
		Graphite.text_r(self, Vector2(r.end.x - 20, r.position.y + 27), "%.2f KN" % (w.load / 1000.0), Graphite.mono(700), 14, TEXT)
		Graphite.text(self, Vector2(x, r.position.y + 50), _fit("SLIP RATIO %+.3f" % w.slip_ratio, 12, tw), f, 12, MUTED)
		Graphite.text(self, Vector2(x, r.position.y + 68), _fit("SLIP ANGLE %+.1f°" % rad_to_deg(w.slip_angle), 12, tw), f, 12, MUTED)
		Graphite.text(self, Vector2(x, r.position.y + 86), "GRIP USED %d%%" % roundi(minf(usage, 9.99) * 100.0), Graphite.mono(700), 12, usage_color)
		var comp := Rect2(Vector2(x, r.position.y + 96), Vector2(tw, 8))
		Graphite.pill(self, comp, Color(1, 1, 1, 0.1))
		Graphite.pill(self, Rect2(comp.position, Vector2(maxf(comp.size.x * clampf(w.compression / t.max_compression, 0.0, 1.0), 8.0), comp.size.y)), TEXT)
		Graphite.text(self, Vector2(x, r.position.y + 120), "%d RAD/S" % roundi(w.spin), f, 12, DIM)


func _width(s: String, font_size: int) -> float:
	return Graphite.width(Graphite.mono(500), s, font_size)


func _fit(s: String, font_size: int, max_w: float) -> String:
	return Graphite.fit(s, Graphite.mono(500), font_size, max_w)
