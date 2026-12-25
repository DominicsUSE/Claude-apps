class_name ObjectRules
extends RefCounted
## The only place that decides what state the shared object is in.

enum State { CARRIED, UNSTABLE, SAFE_RESTING, LOOSE, FAILED, DELIVERED }

var state := State.LOOSE
var fail_reason := ""
## The pad the object is safely resting on, if any.
var resting_on: RestPad

var _tilted_for := 0.0
var _loose_for := 0.0
var _still_for := 0.0


func reset() -> void:
	state = State.LOOSE
	fail_reason = ""
	resting_on = null
	_tilted_for = 0.0
	_loose_for = 0.0
	_still_for = 0.0


func is_over() -> bool:
	return state == State.FAILED or state == State.DELIVERED


func evaluate(object: CarryObject, out_of_bounds: bool, dt: float) -> void:
	if is_over():
		return
	var def := object.definition
	var tilt := object.tilt_degrees()
	var held := object.active_grips() > 0

	var still := object.linear_velocity.length() < def.rest_speed and object.angular_velocity.length() < def.rest_spin
	_still_for = _still_for + dt if object.touched_pad and still and tilt < def.rest_tilt else 0.0
	_tilted_for = _tilted_for + dt if tilt > def.max_tilt else 0.0
	# Settling on a pad is not a drop, so the clock only runs away from one.
	_loose_for = _loose_for + dt if not held and object.touched_pad == null else 0.0

	if out_of_bounds:
		_fail("It fell out of the room.")
	elif object.floor_impact_speed > def.max_floor_impact:
		_fail("It hit the floor too hard.")
	elif object.impact_speed > def.max_impact:
		_fail("It was bumped too hard.")
	elif _tilted_for >= def.tilt_time:
		_fail("It tipped over too far.")
	elif _loose_for >= def.loose_time:
		_fail("It was dropped: nobody was holding it.")
	if state == State.FAILED:
		return

	resting_on = object.touched_pad if _still_for >= def.rest_time else null
	if resting_on and resting_on.kind == RestPad.Kind.FINISH:
		state = State.DELIVERED
	elif resting_on:
		state = State.SAFE_RESTING
	elif not held:
		state = State.LOOSE
	elif tilt > def.max_tilt * def.warning_share:
		state = State.UNSTABLE
	else:
		state = State.CARRIED


func _fail(reason: String) -> void:
	state = State.FAILED
	fail_reason = reason
	resting_on = null
