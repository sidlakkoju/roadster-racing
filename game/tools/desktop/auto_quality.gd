extends RefCounted

# Ignore shader warm-up and require sustained slowness before dropping a tier.
# A faster tier can only be tried once per calibration to avoid oscillation.
const WINDOW := 2.0
# Each half second is slow or clean on its own, so one freeze can only spoil the
# half second it falls in, however long it was.
const SLICE := 0.5
# A slow slice adds 2 and a clean one takes 1 away: a full window of slow slices
# drops a tier, and so does a dropped frame every second, only later.
const SLOW := 2
const LIMIT := int(WINDOW / SLICE) * SLOW
# Halfway between 60 Hz and the next step on a 120 Hz display (25 ms). Frames a
# little over 16.7 ms are timing jitter when the slice still averages 60.
const LATE := 1.25 / 60.0
# Below this GPU time a frame, in ms, the graphics card keeps up with 60 FPS, so lower
# quality hardly helps. A few late frames then come from other work, such as shaders
# still compiling. Only slowness that lasts through the slice counts.
const GPU_FULL := 15.0
var settle := WINDOW
var ceiling := 0
var elapsed := 0.0
var samples := 0
var misses := 0
var longest := 0.0
var gpu := 0.0
var score := 0
var clean := 0
var limited := false


func reset(highest: int) -> void:
	ceiling = highest
	limited = false
	pause()


func pause() -> void:
	settle = WINDOW
	score = 0
	clean = 0
	_next_slice()


func _next_slice() -> void:
	elapsed = 0.0
	samples = 0
	misses = 0
	longest = 0.0
	gpu = 0.0


func _slow() -> bool:
	var frames := samples
	var time := elapsed
	var late := 0.05
	if samples > 1 and gpu < GPU_FULL * samples:
		frames -= 1
		time -= longest
		late = 0.2
	return frames / time < 59.5 or misses > samples * late


## Takes the time between two drawn frames, and the GPU time of one in ms, or 0 if unknown.
## Returns the tier to use from now on.
func observe(seconds: float, tier: int, gpu_ms := 0.0) -> int:
	if settle > 0.0:
		# A long freeze is still only one frame of warm-up.
		settle -= minf(seconds, SLICE)
		return tier
	elapsed += seconds
	samples += 1
	longest = maxf(longest, seconds)
	# One unknown frame makes the whole slice unknown, which counts as a full GPU.
	gpu += gpu_ms if gpu_ms > 0.0 else INF
	if seconds > LATE:
		misses += 1
	if elapsed < SLICE:
		return tier
	var slow := _slow()
	_next_slice()
	score = score + SLOW if slow else maxi(0, score - 1)
	clean = 0 if slow else clean + 1
	var next := tier
	if score >= LIMIT:
		limited = tier == 0
		ceiling = maxi(0, tier - 1)
		next = ceiling
		pause()
	elif clean * SLICE >= WINDOW:
		limited = false
		if tier < ceiling:
			next += 1
		pause()
	return next
