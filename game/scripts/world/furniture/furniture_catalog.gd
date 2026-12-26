class_name FurnitureCatalog
extends RefCounted

const HD_DIR := "res://env/hd"
const LODS := 3

const BOXES := {
	"armco": [[Vector3(0.0, 0.0, -0.31), Vector3(4.0, 0.81, 0.31)]],
	"armco_start": [[Vector3(1.4, 0.0, -0.4), Vector3(1.6, 0.6, 0.4)]],
	"armco_end": [[Vector3(0.0, 0.0, -0.4), Vector3(1.6, 0.6, 0.4)]],
	"tyre_wall": [[Vector3(0.0, 0.0, -1.363), Vector3(4.0, 1.05, 1.363)]],
	"concrete_barrier": [[Vector3(0.0, 0.0, -0.6), Vector3(4.0, 1.0, 0.6)]],
	"concrete_fence": [[Vector3(0.0, 0.0, -0.6), Vector3(4.0, 1.0, 0.6)]],
	"pit_wall": [[Vector3(0.0, 0.0, -0.3), Vector3(126.0, 1.0, 0.3)]],
	"pit_building": [[Vector3(0.0, 0.0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(0.0, 0.0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(5.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(5.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(11.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(11.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(17.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(17.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(23.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(23.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(29.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(29.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(35.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(35.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(41.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(41.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(47.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(47.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(53.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(53.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(59.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(59.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(65.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(65.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(71.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(71.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(77.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(77.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(83.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(83.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(89.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(89.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(95.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(95.85, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(101.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(101.8, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(107.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(107.8, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(113.5, 0.0, -0.3), Vector3(1.0, 4.6, 0.3)], [Vector3(113.8, 0.0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(119.5, 0.0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(119.8, 0.0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(0.0, 0.0, -12.5), Vector3(120.0, 4.6, 3.9)], [Vector3(120.0, 0.0, -12.5), Vector3(10.0, 19.8, 12.5)]],
	"grandstand": [[Vector3(0.0, 0.0, -18.0), Vector3(40.0, 3.0, 18.0)], [Vector3(0.0, 0.0, -18.0), Vector3(40.0, 4.5, 14.2)], [Vector3(0.0, 0.0, -18.0), Vector3(40.0, 6.2, 11.0)], [Vector3(0.0, 0.0, -18.6), Vector3(40.0, 12.4, 8.4)]],
	"floodlight": [[Vector3(-1.3, 0.0, -1.3), Vector3(2.6, 0.12, 2.6)], [Vector3(-0.56, 0.12, -0.56), Vector3(1.12, 29.88, 1.12)], [Vector3(2.2, 0.0, -0.3), Vector3(1.3, 2.0, 0.9)]],
	"start_gantry": [[Vector3(-0.75, 0.0, 10.15), Vector3(1.5, 7.4, 1.5)], [Vector3(-0.75, 0.0, -11.65), Vector3(1.5, 7.4, 1.5)]],
	"marshal_post": [[Vector3(-0.5, 0.0, -0.25), Vector3(4.7, 0.8, 0.25)], [Vector3(0.0, 0.0, -2.5), Vector3(2.6, 3.7, 1.8)], [Vector3(2.6, 0.0, -2.0), Vector3(1.1, 1.1, 1.0)], [Vector3(3.7, 0.0, -2.0), Vector3(1.1, 0.5, 1.0)]],
	"paddock": [[Vector3(12, 0, -35), Vector3(39, 7.2, 14.25)], [Vector3(73, 0, -35), Vector3(42, 7.2, 14.25)], [Vector3(8, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(30, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(70, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(92, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(50, 0, -45.75), Vector3(16.2, 4, 2.55)], [Vector3(1.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(19.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(37.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(55.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(73.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(91.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(109.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(5.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(35.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(65.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(95.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(-12.98, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(-12.74, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(142.4, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(142.6, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(-12.68, 0, -47.26), Vector3(155.4, 2.5, 0.12)]],
	"flag_pole": [[Vector3(-0.35, 0.0, -0.35), Vector3(0.7, 0.15, 0.7)], [Vector3(-0.06, 0.15, -0.06), Vector3(0.12, 7.85, 0.12)]],
	"pit_building_m": [[Vector3(0, 0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(0, 0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(5.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(5.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(11.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(11.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(17.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(17.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(23.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(23.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(29.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(29.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(35.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(35.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(41.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(41.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(47.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(47.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(53.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(53.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(59.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(59.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(65.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(65.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(71.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(71.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(77.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(77.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(83.5, 0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(83.85, 0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(0, 0, -12.5), Vector3(84, 4.6, 3.9)], [Vector3(84, 0, -12.5), Vector3(10, 12.2, 12.5)]],
	"pit_building_s": [[Vector3(0, 0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(0, 0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(5.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(5.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(11.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(11.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(17.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(17.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(23.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(23.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(29.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(29.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(35.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(35.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(41.5, 0, -0.3), Vector3(1, 4.6, 0.3)], [Vector3(41.85, 0, -8.6), Vector3(0.3, 4.6, 8.3)], [Vector3(47.5, 0, -0.3), Vector3(0.5, 4.6, 0.3)], [Vector3(47.85, 0, -8.6), Vector3(0.15, 4.6, 8.3)], [Vector3(0, 0, -12.5), Vector3(48, 4.6, 3.9)], [Vector3(48, 0, -12.5), Vector3(10, 7.8, 12.5)]],
	"pit_wall_m": [[Vector3(0, 0, -0.3), Vector3(90, 1, 0.3)]],
	"pit_wall_s": [[Vector3(0, 0, -0.3), Vector3(54, 1, 0.3)]],
	"paddock_m": [[Vector3(10, 0, -35), Vector3(30, 7.2, 14.25)], [Vector3(54, 0, -35), Vector3(30, 7.2, 14.25)], [Vector3(6, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(28, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(66, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(46, 0, -45.75), Vector3(16.2, 4, 2.55)], [Vector3(1.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(19.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(37.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(55.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(73.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(5.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(35.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(65.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(-12.98, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(-12.74, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(106.4, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(106.6, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(-12.68, 0, -47.26), Vector3(119.4, 2.5, 0.12)]],
	"paddock_s": [[Vector3(11, 0, -35), Vector3(36, 7.2, 14.25)], [Vector3(5, 0, -42.05), Vector3(16.2, 4, 2.55)], [Vector3(33, 0, -45.75), Vector3(16.2, 4, 2.55)], [Vector3(1.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(19.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(37.9, 0, -3.1), Vector3(0.2, 6, 0.2)], [Vector3(5.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(35.9, 0, -36.3), Vector3(0.2, 6, 0.2)], [Vector3(-12.98, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(-12.74, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(70.38, 0, -13), Vector3(0.6, 2.5, 24.75)], [Vector3(70.62, 0, -47.2), Vector3(0.12, 2.5, 34.2)], [Vector3(-12.68, 0, -47.26), Vector3(83.36, 2.5, 0.12)]],
	"grandstand_small": [[Vector3(0, 0, -18), Vector3(24, 3, 18)], [Vector3(0, 0, -18), Vector3(24, 4.5, 14.2)], [Vector3(0, 0, -18), Vector3(24, 6.2, 11)], [Vector3(0, 0, -18.6), Vector3(24, 11.6, 8.4)]],
	"grandstand_large": [[Vector3(0, 0, -18), Vector3(64, 3, 18)], [Vector3(0, 0, -18), Vector3(64, 4.5, 14.2)], [Vector3(0, 0, -18), Vector3(64, 6.2, 11)], [Vector3(0, 0, -18.6), Vector3(64, 15.8, 8.4)]],
}

const GARAGE := {
	"pitch": 6.0,
	"door_from": 0.5,
	"door_to": 5.5,
	"door_height": 3.6,
	"front": 0.3,
	"depth": 9.3,
	"inner_half_width": 2.85,
}

const VENUES := {
	"S": {
		"pit_building": "pit_building_s", "building_length": 58.0, "garages": 8,
		"pit_wall": "pit_wall_s", "pit_wall_length": 54.0,
		"paddock": "paddock_s",
		"grandstand": "grandstand_small", "grandstand_length": 24.0, "grandstands": 1,
	},
	"M": {
		"pit_building": "pit_building_m", "building_length": 94.0, "garages": 14,
		"pit_wall": "pit_wall_m", "pit_wall_length": 90.0,
		"paddock": "paddock_m",
		"grandstand": "grandstand_small", "grandstand_length": 24.0, "grandstands": 2,
	},
	"L": {
		"pit_building": "pit_building", "building_length": 130.0, "garages": 20,
		"pit_wall": "pit_wall", "pit_wall_length": 126.0,
		"paddock": "paddock",
		"grandstand": "grandstand", "grandstand_length": 40.0, "grandstands": 2,
	},
}

const PIT_DEPTH := 12.5
const PADDOCK_DEPTH := 47.4
const STAND_DEPTH := 18.6
const PIT_WALL_PITCH := 14.0

const KIND := {
	"pit_building_m": "pit_building",
	"pit_building_s": "pit_building",
	"pit_wall_m": "pit_wall",
	"pit_wall_s": "pit_wall",
	"paddock_m": "paddock",
	"paddock_s": "paddock",
	"grandstand_small": "grandstand",
	"grandstand_large": "grandstand",
}

const STANDS := {
	"grandstand_small": {"length": 24.0, "roof": 11.0, "lights": [6.0, 18.0]},
	"grandstand": {"length": 40.0, "roof": 13.0, "lights": [6.0, 20.0, 34.0]},
	"grandstand_large": {"length": 64.0, "roof": 17.0, "lights": [6.4, 19.2, 32.0, 44.8, 57.6]},
}

const PIT_ROOF := {
	"pit_building": 13.0,
	"pit_building_m": 9.0,
	"pit_building_s": 7.6,
}

const TILE := {
	"armco": 4.0,
	"armco_start": 3.0,
	"armco_end": 3.0,
	"tyre_wall": 4.0,
	"tyre_wall_painted": 4.0,
	"concrete_barrier": 4.0,
	"concrete_fence": 4.0,
}

const DEPTH := {
	"armco": 0.31,
	"armco_start": 0.4,
	"armco_end": 0.4,
	"tyre_wall": 1.37,
	"tyre_wall_painted": 1.37,
	"concrete_barrier": 0.6,
	"concrete_fence": 1.42,
}

const VARIANTS := {
	"armco": ["armco", "armco_b", "armco_c"],
	"tyre_wall": ["tyre_wall", "tyre_wall_b", "tyre_wall_c"],
	"tyre_wall_painted": ["tyre_wall_painted", "tyre_wall_painted_b"],
	"concrete_barrier": ["concrete_barrier", "concrete_barrier_b", "concrete_barrier_c"],
	"concrete_fence": ["concrete_fence", "concrete_fence_b", "concrete_fence_c"],
}

const COLLISION_FAMILY := {
	"tyre_wall_painted": "tyre_wall",
}

const STAND_IN := {
	"armco": Color(0.62, 0.63, 0.64),
	"armco_start": Color(0.62, 0.63, 0.64),
	"armco_end": Color(0.62, 0.63, 0.64),
	"tyre_wall": Color(0.07, 0.07, 0.075),
	"concrete_barrier": Color(0.66, 0.65, 0.62),
	"concrete_fence": Color(0.66, 0.65, 0.62),
	"pit_wall": Color(0.7, 0.7, 0.68),
	"pit_building": Color(0.78, 0.78, 0.76),
	"grandstand": Color(0.55, 0.57, 0.6),
	"paddock": Color(0.8, 0.8, 0.8),
	"floodlight": Color(0.5, 0.52, 0.55),
	"start_gantry": Color(0.2, 0.22, 0.26),
	"marshal_post": Color(0.8, 0.8, 0.78),
	"flag_pole": Color(0.85, 0.85, 0.85),
}

# Solid boxes, [corner, size] in the model's frame, that cast a model's sun
# shadow in place of its own mesh on the web (Graphics.WEB_SHADOWS). The start
# gantry's truss diagonals, walkway grating and handrail are a few centimetres
# wide, about a texel of the web's sun shadow 30 m away, so their shadow was a
# blocky grid that crawled as the camera moved. These keep its outline: the
# legs, the four chords, the floor plate and side cladding of the beam, the
# light panel and the screen (art/env/scripts/build_buildings.py start_gantry).
const SHADOW_BOXES := {
	"start_gantry": [
		[Vector3(-0.75, 0.0, 10.15), Vector3(1.5, 0.3, 1.5)],
		[Vector3(-0.75, 0.0, -11.65), Vector3(1.5, 0.3, 1.5)],
		[Vector3(-0.3, 0.3, 10.65), Vector3(0.6, 7.1, 0.5)],
		[Vector3(-0.3, 0.3, -11.15), Vector3(0.6, 7.1, 0.5)],
		[Vector3(-0.555, 5.945, -10.65), Vector3(0.11, 0.11, 21.3)],
		[Vector3(0.445, 5.945, -10.65), Vector3(0.11, 0.11, 21.3)],
		[Vector3(-0.555, 7.295, -10.65), Vector3(0.11, 0.11, 21.3)],
		[Vector3(0.445, 7.295, -10.65), Vector3(0.11, 0.11, 21.3)],
		[Vector3(-0.42, 6.01, -10.65), Vector3(0.84, 0.04, 21.3)],
		[Vector3(-0.56, 6.7, -10.05), Vector3(0.04, 0.68, 20.1)],
		[Vector3(0.52, 6.7, -10.05), Vector3(0.04, 0.68, 20.1)],
		[Vector3(0.3, 7.42, -10.65), Vector3(0.2, 0.08, 21.3)],
		[Vector3(-0.68, 5.15, -2.75), Vector3(0.12, 1.6, 5.5)],
		[Vector3(-0.42, 7.45, -2.3), Vector3(0.22, 1.79, 4.6)],
	],
}

static var _cache := {}
static var _shadow_meshes := {}


static func has_hd() -> bool:
	return ResourceLoader.exists(HD_DIR + "/armco.glb")


static func kind(name: String) -> String:
	return KIND.get(name, name)


static func venue_of(name: String) -> String:
	for size: String in VENUES:
		var v: Dictionary = VENUES[size]
		if name in [v["pit_building"], v["pit_wall"], v["paddock"]]:
			return size
	return ""


static func garage_count(pit_building: String) -> int:
	return VENUES[venue_of(pit_building)]["garages"]


static func pit_wall_length(pit_wall: String) -> float:
	return VENUES[venue_of(pit_wall)]["pit_wall_length"]


static func stand_in(family: String) -> Color:
	var fam: String = COLLISION_FAMILY.get(family, family)
	return STAND_IN.get(fam, STAND_IN.get(kind(fam), Color(0.6, 0.6, 0.6)))


static func boxes(family: String) -> Array:
	return BOXES.get(COLLISION_FAMILY.get(family, family), [])


## The model files of the assets `names` (and of their kinds), for WebContent.
static func paths_of(names: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for name: String in names:
		for n: String in [name, kind(name)]:
			var path := "%s/%s.glb" % [HD_DIR, n]
			if not out.has(path):
				out.append(path)
	return out


## The files of the models `names` whose meshes we don't already hold.
static func missing_models(names: Array) -> PackedStringArray:
	var missing := PackedStringArray()
	for path in paths_of(names):
		if not _cache.has(path.get_file().get_basename()) and ResourceLoader.exists(path):
			missing.append(path)
	return missing


static func asset(name: String) -> Dictionary:
	if _cache.has(name):
		return _cache[name]
	var out := {}
	var path := "%s/%s.glb" % [HD_DIR, name]
	if not WebContent.has(path):
		# Still downloading on the web: builds wait for it (RaceTrack.fetch), so this is
		# a model one forgot. Try again next time.
		push_warning("FurnitureCatalog: %s isn't loaded yet" % path)
		return out
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene != null:
			var root := scene.instantiate()
			for child in root.get_children():
				var mi := child as MeshInstance3D
				if mi == null or mi.mesh == null:
					continue
				var key := String(mi.name)
				if key.begins_with(name + "_"):
					key = key.substr(name.length() + 1)
				out[key] = mi.mesh
			root.free()
	_cache[name] = out
	return out


## The mesh of a model's SHADOW_BOXES, or null if it has none. It wears the
## model's own first material, whose shadow shader is already compiled.
static func shadow_mesh(name: String) -> Mesh:
	var k := kind(name)
	if not SHADOW_BOXES.has(k):
		return null
	if _shadow_meshes.has(k):
		return _shadow_meshes[k]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for box: Array in SHADOW_BOXES[k]:
		var o: Vector3 = box[0]
		var d: Vector3 = box[1]
		for axis in 3:
			for side in 2:
				var n := Vector3.ZERO
				n[axis] = 1.0 if side == 1 else -1.0
				var u := Vector3.ZERO
				u[(axis + 1) % 3] = d[(axis + 1) % 3]
				var v := Vector3.ZERO
				v[(axis + 2) % 3] = d[(axis + 2) % 3]
				var c := o
				c[axis] += d[axis] * side
				var quad := [c, c + u, c + u + v, c + v]
				if side == 1:
					quad = [c, c + v, c + u + v, c + u]
				st.set_normal(n)
				for t in [0, 1, 2, 0, 2, 3]:
					st.add_vertex(quad[t])
	var mesh := st.commit()
	var src := lod(name, 0)
	if src != null and src.get_surface_count() > 0:
		mesh.surface_set_material(0, src.surface_get_material(0))
	_shadow_meshes[k] = mesh
	return mesh


static func lod(name: String, level: int) -> Mesh:
	var a := asset(name)
	for l in range(level, -1, -1):
		if a.has("lod%d" % l):
			return a["lod%d" % l]
	return null
