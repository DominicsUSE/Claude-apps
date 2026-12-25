class_name Simulation
extends Node3D
## One run: a course, the shared object and the players. It is driven only by tick(inputs) and
## knows nothing about keyboards, cameras or HUDs, so the host can run it as is from Gate 2.

signal object_failed(reason: String)
signal was_reset(reset_number: int)
signal checkpoint_reached(pad: RestPad)
signal delivered
signal grab_refused(player_index: int, reason: String)

const FAIL_PAUSE := 1.5
const FALL_LIMIT := -1.5

var players: Array[Carrier] = []
var object: CarryObject
var rules := ObjectRules.new()
var reset_number := 0
var fails := 0
var elapsed := 0.0
var respawn_pad: RestPad

var _start_pad: RestPad
var _pads: Array[RestPad] = []
var _fail_clock := 0.0


func setup(course: PackedScene, definition: ObjectDefinition, tuning: PlayerTuning, player_count: int) -> void:
	var course_root := course.instantiate()
	add_child(course_root)
	for node in course_root.find_children("*", "StaticBody3D"):
		if node is RestPad:
			_pads.append(node)
			if node.kind == RestPad.Kind.START:
				_start_pad = node
	assert(_start_pad != null, "Course %s has no start pad" % course.resource_path)
	object = CarryObject.new()
	object.setup(definition)
	add_child(object)
	for i in player_count:
		var player := Carrier.new()
		player.setup(i, tuning)
		add_child(player)
		players.append(player)
	restart()


## Start the whole course again.
func restart() -> void:
	respawn_pad = _start_pad
	fails = 0
	elapsed = 0.0
	_reset()


## Call once per physics tick with one input per player.
func tick(inputs: Array[PlayerInput], dt: float) -> void:
	# Judge the physics step that has just finished, then prepare the next one.
	_judge(dt)
	for i in players.size():
		var player := players[i]
		if inputs[i].grab and not rules.is_over():
			_toggle_grip(player)
		player.tick(inputs[i], object, dt)
		if player.global_position.y < FALL_LIMIT:
			if player.grip:
				object.release(player.grip)
			player.place(respawn_pad.player_spawn(i), respawn_pad.global_position)
	object.apply_grips(dt)


func _judge(dt: float) -> void:
	if rules.state == ObjectRules.State.FAILED:
		_fail_clock -= dt
		if _fail_clock <= 0.0:
			_reset()
		return
	if rules.state == ObjectRules.State.DELIVERED:
		return
	elapsed += dt
	rules.evaluate(object, object.global_position.y < FALL_LIMIT, dt)
	match rules.state:
		ObjectRules.State.FAILED:
			fails += 1
			_fail_clock = FAIL_PAUSE
			object.release_all()
			object_failed.emit(rules.fail_reason)
		ObjectRules.State.DELIVERED:
			object.release_all()
			delivered.emit()
		_:
			for pad in _pads:
				if pad != respawn_pad and pad.in_checkpoint_zone(object.global_position):
					respawn_pad = pad
					checkpoint_reached.emit(pad)


func _toggle_grip(player: Carrier) -> void:
	if player.grip:
		object.release(player.grip)
		return
	var grip := object.find_grip(player)
	if grip:
		object.take(grip, player)
	else:
		grab_refused.emit(player.index, "Move closer to a free handle")


func _reset() -> void:
	reset_number += 1
	rules.reset()
	object.place(respawn_pad.object_spawn())
	for i in players.size():
		players[i].place(respawn_pad.player_spawn(i), object.global_position)
	was_reset.emit(reset_number)
