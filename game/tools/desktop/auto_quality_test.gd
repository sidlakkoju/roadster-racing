extends SceneTree

# Recorded in a race, in tenths of a millisecond: the times Auto used to be given while
# an RTX 5080 drew a steady 60 FPS with 4 ms of GPU work. 39 of 240 are over 18 ms.
const JITTER: Array[int] = [
	188, 177, 140, 165, 166, 166, 193, 139, 179, 176, 169, 142, 173, 194, 138, 164, 171, 162, 184, 150,
	172, 161, 168, 177, 183, 164, 143, 165, 170, 167, 176, 153, 171, 168, 165, 166, 165, 166, 171, 181,
	154, 161, 189, 180, 157, 145, 165, 178, 176, 160, 174, 156, 159, 165, 185, 154, 174, 190, 127, 174,
	182, 162, 174, 141, 174, 159, 178, 168, 158, 177, 154, 169, 180, 179, 168, 158, 145, 162, 189, 148,
	171, 183, 159, 153, 170, 183, 147, 177, 167, 156, 165, 201, 156, 142, 170, 166, 163, 200, 162, 162,
	151, 165, 174, 155, 181, 151, 171, 170, 166, 175, 166, 163, 180, 148, 173, 160, 207, 124, 169, 165,
	169, 170, 176, 154, 170, 161, 172, 164, 172, 160, 196, 148, 170, 163, 184, 167, 155, 153, 162, 176,
	186, 141, 166, 165, 167, 169, 165, 165, 171, 163, 166, 184, 176, 139, 170, 166, 166, 168, 182, 167,
	151, 169, 183, 151, 163, 174, 181, 145, 164, 186, 148, 165, 181, 159, 159, 172, 163, 194, 143, 174,
	164, 181, 157, 172, 154, 169, 167, 186, 177, 134, 192, 134, 179, 173, 176, 173, 147, 161, 165, 177,
	162, 182, 151, 159, 172, 176, 151, 168, 174, 162, 165, 182, 174, 157, 159, 159, 170, 181, 164, 152,
	173, 163, 171, 188, 153, 165, 171, 153, 165, 165, 170, 183, 155, 167, 166, 177, 164, 155, 194, 141,
]
# Recorded with Ultra RT at 6400x3600, where the same graphics card needs 18 ms a frame.
const SLOW: Array[int] = [
	187, 188, 185, 178, 190, 183, 188, 187, 176, 187, 190, 188, 189, 188, 183, 183, 188, 188, 189, 180,
	190, 188, 190, 181, 189, 192, 178, 181, 193, 183, 186, 191, 186, 180, 192, 185, 190, 190, 185, 189,
	191, 186, 196, 189, 192, 189, 193, 190, 192, 191, 193, 192, 194, 192, 188, 172, 188, 194, 191, 191,
	194, 192, 194, 181, 185, 194, 194, 194, 193, 184, 175, 190, 192, 190, 192, 192, 192, 202, 193, 190,
]
# Recorded at 7040x3960 on Default with two processor threads: a graphics card with room to
# spare (12 ms) and a few late frames while shaders compiled. Lower quality froze it for 37 s.
const SPORADIC: Array[int] = [
	132, 133, 139, 176, 148, 166, 165, 166, 171, 161, 170, 166, 171, 163, 167, 164, 168, 168, 165, 165,
	166, 168, 167, 170, 166, 280, 130, 131, 130, 162, 166, 167, 169, 164, 168, 165, 192, 142, 212, 133,
	153, 167, 186, 150, 166, 166, 168, 166, 167, 198, 139, 164, 164, 223, 131, 145, 217, 133, 150, 169,
	168, 165, 217, 133, 151, 188, 145, 166, 193, 148, 159, 167, 167, 769, 139, 133, 147, 130, 131, 185,
	132, 133, 132, 134, 169, 164, 216, 135, 150, 166, 168, 166, 166, 190, 145, 167, 167, 164, 165, 188,
	148, 168, 164, 170, 164, 474, 133, 132, 132, 134, 128, 135, 188, 134, 133, 135, 143, 166, 168, 215,
	133, 155, 166, 166, 199, 133, 198, 134, 168, 167, 172, 165, 186, 163, 147, 168, 166, 167, 166, 214,
	130, 156, 166, 167, 167, 169, 207, 131, 161, 165, 167, 170, 583, 128, 129, 127, 130, 142, 180, 130,
	128, 152, 170, 167, 164, 194, 142, 253, 130, 127, 155, 200, 136, 163, 169, 169, 164, 190, 149, 161,
	170, 165, 163, 169, 242, 140, 128, 158, 164, 168, 180, 155, 166, 167, 165, 166, 195, 140, 1771, 127,
	302, 125, 129, 129, 127, 130, 124, 135, 151, 130, 128, 159, 167, 166, 180, 155, 165, 165, 167, 167,
	167, 224, 128, 147, 171, 167, 163, 166, 167, 166, 169,
]

var guard := preload("auto_quality.gd").new()
var failures := 0


func sample(tier: int, fps: float) -> int:
	for i in int(5 * fps):
		var next := guard.observe(1.0 / fps, tier)
		if next != tier:
			return next
	return tier


## Plays recorded frame times over and over, following Auto's choices, and returns the last tier.
func play(trace: Array, tier: int, seconds: float, gpu := 0.0) -> int:
	var t := 0.0
	var i := 0
	while t < seconds:
		var frame: float = trace[i % trace.size()] / 10000.0
		tier = guard.observe(frame, tier, gpu)
		t += frame
		i += 1
	return tier


func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failures += 1


func _initialize() -> void:
	guard.reset(5)
	check(sample(3, 100) == 4, "headroom raises quality")
	check(sample(4, 30) == 3, "persistent misses lower quality")
	check(sample(3, 100) == 3, "no oscillation into rejected tier")
	guard.reset(5)
	check(sample(3, 59.94) == 4, "a 59.94 Hz display can raise quality")
	guard.reset(5)
	check(sample(3, 90) == 4, "a new resolution retries higher quality")
	check(sample(0, 40) == 0 and guard.limited, "minimum tier signals a resolution limit")
	check(sample(0, 60) == 0 and not guard.limited, "recovery clears the warning")
	guard.reset(3)
	check(play(JITTER, 3, 60) == 3, "jitter at a steady 60 FPS holds quality")
	guard.reset(5)
	check(play(JITTER, 3, 60) == 5, "jitter at a steady 60 FPS can raise quality")
	for freeze: int in [500, 1500, 4900, 49000]:
		guard.reset(3)
		var trace := JITTER + JITTER + JITTER
		trace[300] = freeze
		check(play(trace, 3, 60) == 3, "one %d ms freeze every 12 s holds quality" % (freeze / 10))
	guard.reset(3)
	check(play(SLOW, 3, 6) == 2, "a recorded slow race lowers quality")
	guard.reset(3)
	check(play([167, 333], 3, 5) == 2, "alternating 16.7 and 33 ms frames lower quality")
	guard.reset(3)
	check(play([10000], 3, 9) == 2, "a machine at 1 FPS lowers quality")
	guard.reset(3)
	check(play([83, 250], 3, 5) == 2, "alternating 8 and 25 ms frames lower quality")
	guard.reset(3)
	var second: Array[int] = [333]
	for i in 58:
		second.append(167)
	check(play(second, 3, 10) == 2, "a dropped frame every second lowers quality")
	check(play(JITTER, 2, 60) == 2, "a rejected tier isn't tried again")
	guard.reset(2)
	check(play(SPORADIC, 2, 120, 12.1) == 2, "a recorded race with GPU time to spare and a few late frames holds quality")
	guard.reset(2)
	check(play(SPORADIC, 2, 5, 17.0) == 1, "the same frames lower quality when the GPU is full")
	guard.reset(2)
	check(play(SPORADIC, 2, 5) == 1, "the same frames lower quality when GPU time is unknown")
	guard.reset(2)
	var tier := 2
	for i in SPORADIC.size():
		tier = guard.observe(SPORADIC[i] / 10000.0, tier, 12.1 if i % 20 else 0.0)
	check(tier == 1, "the same frames lower quality when some GPU times are missing")
	guard.reset(3)
	check(play(second, 3, 60, 12.0) == 3, "a dropped frame every second holds quality with GPU time to spare")
	guard.reset(3)
	check(play(second, 3, 10, 17.0) == 2, "a dropped frame every second lowers quality when the GPU is full")
	for trace: Array in [SLOW, [173], [83, 250], [333, 167, 167, 167, 167, 167, 167, 167, 167, 167, 167, 167]]:
		guard.reset(3)
		check(play(trace, 3, 5, 8.0) == 2, "slowness that lasts lowers quality with GPU time to spare (%.1f ms)" % (trace[0] / 10.0))
	guard.reset(3)
	check(play([10000], 3, 9, 8.0) == 2, "a machine at 1 FPS lowers quality with GPU time to spare")
	quit(int(failures > 0))
