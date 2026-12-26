extends RefCounted
## How far the loading bar is (0 to 1), from the parts the client waits for. The weights follow the time each part
## takes, not their number: the local ground takes most of it. The bar never goes back, glides over jumps and keeps
## creeping a little ahead while a part reports nothing, so it does not look frozen.

const WEIGHTS := {
	"strip": 0.10, "environment": 0.05, "city": 0.15, "character": 0.05, "patches": 0.15, "ground": 0.50,
}
## The fastest the bar moves, in lengths a second.
const MAX_RATE := 0.35
## While nothing advances: the share of the remaining lead taken a second, and how far ahead of the parts it may get.
const CREEP_RATE := 0.08
const CREEP_LEAD := 0.06
## The bar is full only when the wait is over.
const LIMIT := 0.99

var value := 0.0
var _ground := 0.0
## What an earlier computation of the ground had reached when it was started over.
var _carried := 0.0
var _generation := -1

func reset() -> void:
	value = 0.0
	_ground = 0.0
	_carried = 0.0
	_generation = -1

## `parts` maps the names of WEIGHTS to fractions; `generation` changes when the ground is computed anew, and the new
## computation then fills what is left of the ground's share. The patches count only once the city is here, and the
## ground only once the patches are: what is computed before is thrown away.
func advance(parts: Dictionary, generation: int, delta: float) -> float:
	if generation != _generation:
		_generation = generation
		_carried = minf(_ground, 0.8)
	var city_here := float(parts.get("city", 0.0)) >= 1.0
	var patches_here := city_here and float(parts.get("patches", 0.0)) >= 1.0
	var ground := clampf(float(parts.get("ground", 0.0)), 0.0, 1.0) if patches_here else 0.0
	if patches_here:
		_ground = maxf(_ground, _carried + (1.0 - _carried) * ground)
	var reached := 0.0
	for key: String in WEIGHTS:
		var fraction := _ground if key == "ground" else clampf(float(parts.get(key, 0.0)), 0.0, 1.0)
		if key == "patches" and not city_here:
			fraction = 0.0
		reached += float(WEIGHTS[key]) * fraction
	reached = minf(reached, LIMIT)
	if reached > value:
		value = minf(reached, value + MAX_RATE * delta)
	else:
		value += maxf(minf(reached + CREEP_LEAD, LIMIT) - value, 0.0) * minf(CREEP_RATE * delta, 1.0)
	return value
