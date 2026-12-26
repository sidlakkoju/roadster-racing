class_name LoadJob
extends RefCounted
## Work that loads resources off the main thread.
##
## It runs in Godot's worker pool, which has one thread for each processor thread. A load
## keeps its worker while it waits for a shader to compile, and compiling needs a free
## worker too. Once loads hold every worker, the game freezes for good
## (godotengine/godot#125989). So load one resource after another in jobs like this, instead
## of requesting many at once. A job in the pool can hold two workers, its own and the one
## running its current load(), so at most two jobs may run there: that leaves a pool of five
## one worker for shaders. Ask has_room() before starting a job beside others. A pool of
## four or fewer can't spare even that: there each job gets a thread of its own, and nothing
## else may load resources in the pool.

const SMALL_POOL := 4
const MOST_IN_POOL := 2

## The most jobs that ever ran at one time, for load_job_test.
static var most_running := 0
static var _running := 0
static var _counting := Mutex.new()

var _task := -1
var _thread: Thread


func _init(work: Callable, name: String) -> void:
	_count(1)
	var counted := func() -> void:
		work.call()
		_count(-1)
	if small_pool():
		_thread = Thread.new()
		_thread.start(counted)
	else:
		_task = WorkerThreadPool.add_task(counted, false, name)


static func _count(change: int) -> void:
	_counting.lock()
	_running += change
	most_running = maxi(most_running, _running)
	_counting.unlock()


static func has_room() -> bool:
	return small_pool() or _running < MOST_IN_POOL


static func small_pool() -> bool:
	return is_small(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1), OS.get_processor_count()) \
		and not OS.has_feature("nothreads")


## Godot takes a negative setting as one worker for each processor thread.
static func is_small(setting: int, processors: int) -> bool:
	return (processors if setting < 0 else setting) <= SMALL_POOL


func done() -> bool:
	return not _thread.is_alive() if _thread != null else WorkerThreadPool.is_task_completed(_task)


## Waits for the work. Call it once, whether or not done() is true yet.
func finish() -> void:
	# Loads ask the renderer for a shader's parameters and wait for the main thread to
	# answer. Keep answering here, or quitting while a track loads never ends.
	while OS.get_thread_caller_id() == OS.get_main_thread_id() and not done():
		RenderingServer.force_sync()
		OS.delay_msec(1)
	if _thread != null:
		_thread.wait_to_finish()
	else:
		WorkerThreadPool.wait_for_task_completion(_task)
