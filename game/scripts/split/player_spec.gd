class_name PlayerSpec
extends Resource
## The car one of players 2 to 4 picked, with its paint, rims and calipers. Saved in
## RaceSettings, which holds player 1's in its own fields and copies them into one of these.

@export var car := 0
## Kept for each car, so trying another one loses nothing.
@export var paints: Dictionary[String, int] = {}
@export var rims: Dictionary[String, String] = {}
@export var calipers := "red"


func def() -> CarDefinition:
	return CarCatalog.get_car(car)


func paint() -> int:
	return clampi(paints.get(def().id, def().default_paint), 0, maxi(def().paints.size() - 1, 0))


func rim() -> String:
	var options := Car.Rims.options(def().id)
	var style: String = rims.get(def().id, "")
	return style if options.has(style) or options.is_empty() else String(options.keys()[0])


func dress(c: Car) -> void:
	var color := def().paint(paint())
	if c.body_color != color:
		c.set_paint(color)
	c.set_rims(rim())
	c.set_roadster_calipers(calipers)


## What the garage can change, as a list to notice changes by.
func choices() -> Array:
	return [car, paint(), rim(), calipers]


## Goes through the choices of `key` and round to the first again.
func step(key: String, dir: int) -> void:
	match key:
		"car":
			var slot := CarCatalog.LINEUP.find(car)
			for k in CarCatalog.LINEUP.size():
				slot = posmod(slot + dir, CarCatalog.LINEUP.size())
				if CarCatalog.available(CarCatalog.LINEUP[slot]):
					break
			pick(key, CarCatalog.LINEUP[slot])
		"paint":
			pick(key, posmod(paint() + dir, maxi(def().paints.size(), 1)))
		"rims":
			var ids := Car.Rims.options(def().id).keys()
			if not ids.is_empty():
				pick(key, posmod(ids.find(rim()) + dir, ids.size()))
		"calipers":
			pick(key, posmod(Car.Brakes.IDS.find(calipers) + dir, Car.Brakes.IDS.size()))


func pick(key: String, i: int) -> void:
	match key:
		"car":
			if i >= 0 and i < CarCatalog.count() and CarCatalog.available(i):
				car = i
		"paint":
			paints[def().id] = i
		"rims":
			rims[def().id] = Car.Rims.options(def().id).keys()[i]
		"calipers":
			calipers = Car.Brakes.IDS[i]
