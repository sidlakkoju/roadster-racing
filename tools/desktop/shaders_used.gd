extends RefCounted


static func save() -> void:
	var names := PackedStringArray()
	_add("user://shader_cache", "", names)
	FileAccess.open("user://shaders_used.txt", FileAccess.WRITE).store_string("\n".join(names))


static func _add(folder: String, prefix: String, names: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.ends_with(".metal.cache"):
			names.append(prefix + file)
	for child in DirAccess.get_directories_at(folder):
		_add(folder.path_join(child), prefix + child + "/", names)
