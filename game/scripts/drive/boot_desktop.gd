extends CanvasLayer
## The desktop main scene. Loading the game used to hold the engine's still splash
## until the first garage frame, several seconds that looked like a hang. This draws
## the same picture with a spinner, builds the circuit on a worker the way a track
## change does (DriveScene.rebuild_for_track), then hands over to the game.
##
## Keep game classes out of the types here. Naming one compiles its scripts before
## this scene can draw its first frame.

const DRIVE := "res://scenes/drive.tscn"
const BAKED_SHADERS := "res://.godot/shader_cache"
const SAVED_SHADERS := "user://shader_cache"

var _closing := false


func _ready() -> void:
	var tree := get_tree()
	if DisplayServer.get_name() == "headless":
		# Nothing to watch. Let scripted starts reach the game in a frame.
		await tree.process_frame
		_enter(_new_drive(load(DRIVE)))
		return
	# Quitting while the workers run can crash or hang the engine, so a window closed
	# during loading quits once they are done.
	tree.auto_accept_quit = false
	tree.root.close_requested.connect(func() -> void: _closing = true)
	await RenderingServer.frame_post_draw
	if OS.has_feature("template") and OS.has_feature("macos"):
		drop_replaced_shaders(SAVED_SHADERS, BAKED_SHADERS)
	ResourceLoader.load_threaded_request(DRIVE)
	while ResourceLoader.load_threaded_get_status(DRIVE) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await tree.process_frame
	var drive := _new_drive(ResourceLoader.load_threaded_get(DRIVE))
	if not _closing:
		await drive.prebuild()
		await tree.process_frame
	tree.auto_accept_quit = true
	if _closing:
		drive.free()
		tree.quit()
		return
	_enter(drive)
	# Stay up over the first two garage draws, which compile its shaders.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	queue_free()


func _new_drive(scene: PackedScene) -> Node:
	var drive := scene.instantiate()
	drive.open_menu = 1
	return drive


func _enter(drive: Node) -> void:
	var tree := get_tree()
	tree.root.add_child(drive)
	tree.current_scene = drive
	if DisplayServer.get_name() == "headless":
		queue_free()


static func drop_replaced_shaders(saved: String, baked: String) -> int:
	if not DirAccess.dir_exists_absolute(baked) or not DirAccess.dir_exists_absolute(saved):
		return 0
	var folder := DirAccess.open(saved)
	if folder == null or folder.is_link(ProjectSettings.globalize_path(saved)):
		return 0
	var dropped := 0
	for file in folder.get_files():
		if not folder.is_link(file) and FileAccess.file_exists(baked.path_join(file)) and folder.remove(file) == OK:
			dropped += 1
	for child in folder.get_directories():
		if not folder.is_link(child):
			dropped += drop_replaced_shaders(saved.path_join(child), baked.path_join(child))
	return dropped
