extends SceneTree
## LoadJob keeps loads out of a worker pool too small for them, and leaves larger pools
## as they were.
##
##   tools/gd.sh load_job_test

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	for processors in [1, 2, 3, 4]:
		_check(LoadJob.is_small(-1, processors), "%d processors make a small pool" % processors)
	for processors in [5, 8, 24]:
		_check(not LoadJob.is_small(-1, processors), "%d processors don't" % processors)
	_check(LoadJob.is_small(2, 24) and not LoadJob.is_small(8, 2), "The project setting replaces the processor count")

	var setting := "threading/worker_pool/max_threads"
	var was: Variant = ProjectSettings.get_setting(setting)
	# The pool keeps its size; only LoadJob's choice changes.
	for size in [2, 8]:
		ProjectSettings.set_setting(setting, size)
		var worker := [false]
		var job := LoadJob.new(func() -> void:
			OS.delay_msec(50)
			worker[0] = WorkerThreadPool.get_caller_task_id() >= 0
		, "Test")
		_check(not job.done(), "Pool of %d: the caller doesn't wait for the work" % size)
		while not job.done():
			await process_frame
		job.finish()
		_check(worker[0] == (size > LoadJob.SMALL_POOL), "Pool of %d: the work runs %s" % [size, "in the pool" if size > LoadJob.SMALL_POOL else "on its own thread"])
		# A load waits for the main thread to answer the renderer. finish() has to do that.
		var shader := Shader.new()
		shader.code = "shader_type spatial; uniform float amount;"
		var uniforms := [0]
		var asking := LoadJob.new(func() -> void:
			OS.delay_msec(50)
			uniforms[0] = shader.get_shader_uniform_list().size()
		, "Test renderer")
		asking.finish()
		_check(uniforms[0] == 1, "Pool of %d: finish() answers the renderer while it waits" % size)
		# A track build waits for its models from the worker or thread it runs on.
		var models: Array[Resource] = []
		var building := LoadJob.new(func() -> void:
			var loading := LoadJob.new(func() -> void:
				for path in FurnitureCatalog.missing_models(["armco"]):
					models.append(load(path))
			, "Test models")
			loading.finish()
		, "Test build")
		building.finish()
		_check(not models.is_empty() and models[0] is PackedScene, "Pool of %d: a build waits for its models" % size)
	ProjectSettings.set_setting(setting, was)
	print("RESULT load job test %s" % ("failed" if failures else "passed"))
	quit(1 if failures else 0)
