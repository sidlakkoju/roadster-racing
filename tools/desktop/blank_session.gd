extends SceneTree


func _initialize() -> void:
	await create_timer(2.0).timeout
	preload("shaders_used.gd").save()
	quit()
