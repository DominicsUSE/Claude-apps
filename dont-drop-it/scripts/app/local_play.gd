extends Node3D
## Gate 1 front end: two people on one PC, or one person with a helper. Reads devices, runs the
## simulation, shows the result.

const COURSE := preload("res://scenes/greybox_room.tscn")
const BOX := preload("res://data/box.tres")
const PLAYER := preload("res://data/player.tres")
## Playtest presets for how much the object wobbles: wrist frequency (Hz) and damping.
const WOBBLE := {
	KEY_1: ["Steady", 2.0, 0.8],
	KEY_2: ["Normal", 1.2, 0.6],
	KEY_3: ["Wobbly", 1.0, 0.3],
}

## Physical key positions, so the layout of the keyboard does not matter.
const KEYS := [
	{up = KEY_W, down = KEY_S, left = KEY_A, right = KEY_D, grab = KEY_E, lift = KEY_SPACE, lower = KEY_CTRL},
	{up = KEY_I, down = KEY_K, left = KEY_J, right = KEY_L, grab = KEY_O, lift = KEY_P, lower = KEY_SEMICOLON},
]
const HELP := "P1  WASD walk · E grab / let go · Space lift · Ctrl lower
P2  IJKL walk · O grab / let go · P lift · ; lower   (or a gamepad: stick, A, RT, LT)
Mouse / right stick: camera   F1 play alone with a helper   hold Q (or LB): turn with the helper
hold R: restart from the beginning   1 / 2 / 3 steady / normal / wobbly   F3 numbers   Esc free the mouse"
const STATE_TEXT := {
	ObjectRules.State.CARRIED: "Carrying",
	ObjectRules.State.UNSTABLE: "TIPPING!",
	ObjectRules.State.SAFE_RESTING: "Resting safely",
	ObjectRules.State.LOOSE: "Nobody is holding it",
	ObjectRules.State.FAILED: "Failed",
	ObjectRules.State.DELIVERED: "Delivered",
}

var _sim := Simulation.new()
var _view := RunView.new()
var _camera := Camera3D.new()
var _yaw := 0.0
var _pitch := -0.6
var _focus := Vector3.ZERO
var _grab_was_down := [false, false]
var _solo := false
var _restart_held := 0.0
var _message_left := 0.0
var _status := Label.new()
var _message := Label.new()
var _numbers := Label.new()


func _ready() -> void:
	add_child(_sim)
	_sim.setup(COURSE, BOX.duplicate(), PLAYER, 2)
	add_child(_view)
	_view.setup(_sim)
	_view.refresh()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_camera.fov = 60.0
	add_child(_camera)
	_focus = _sim.object.global_position
	_build_hud()
	_sim.object_failed.connect(func(reason: String) -> void: _say(reason + "\nBack to the last checkpoint.", Simulation.FAIL_PAUSE))
	_sim.checkpoint_reached.connect(func(_pad: RestPad) -> void: _say("Checkpoint!", 1.5))
	_sim.grab_refused.connect(func(player: int, reason: String) -> void: _say("P%d: %s" % [player + 1, reason], 1.2))
	_sim.delivered.connect(func() -> void: _say("Delivered in %d s with %d drop(s)!\nPress R to play again." % [_sim.elapsed, _sim.fails], INF))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_turn_camera(event.relative * 0.003)
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_F1:
				_solo = not _solo
				_say("Helper %s" % ("on: grab a handle and it takes the other side" if _solo else "off"), 2.5)
			KEY_F3:
				_numbers.visible = not _numbers.visible
			KEY_1, KEY_2, KEY_3:
				var preset: Array = WOBBLE[event.physical_keycode]
				_sim.object.definition.wrist_frequency = preset[1]
				_sim.object.definition.wrist_damping = preset[2]
				_say("%s (key %d)" % [preset[0], event.physical_keycode - KEY_0], 1.5)


func _physics_process(dt: float) -> void:
	# R is next to E, so a slip must not throw the run away: it has to be held.
	_restart_held = _restart_held + dt if Input.is_physical_key_pressed(KEY_R) else 0.0
	if _restart_held > 0.6 or (_restart_held > 0.0 and _sim.rules.state == ObjectRules.State.DELIVERED):
		_restart_held = -INF
		_message_left = 0.0
		_sim.restart()
	var inputs: Array[PlayerInput] = [_read_player(0), _read_player(1)]
	if _solo:
		inputs[1] = Helper.think(_sim.players[0], _sim.players[1], _sim.object, inputs[0], _turn_held())
	_sim.tick(inputs, dt)
	_view.refresh()
	_update_hud(dt)


func _process(dt: float) -> void:
	for pad in Input.get_connected_joypads():
		var stick := Vector2(Input.get_joy_axis(pad, JOY_AXIS_RIGHT_X), Input.get_joy_axis(pad, JOY_AXIS_RIGHT_Y))
		if stick.length() > 0.15:
			_turn_camera(stick * 2.5 * dt)
	var target := _sim.object.get_global_transform_interpolated().origin
	for player in _sim.players:
		target += player.get_global_transform_interpolated().origin
	target /= _sim.players.size() + 1.0
	_focus = _focus.lerp(target + Vector3.UP * 0.6, 1.0 - exp(-8.0 * dt))
	_camera.global_basis = Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	_camera.global_position = _focus + _camera.global_basis.z * 6.5


func _turn_camera(amount: Vector2) -> void:
	_yaw = wrapf(_yaw - amount.x, -PI, PI)
	_pitch = clampf(_pitch - amount.y, -1.4, -0.2)


## With one gamepad it belongs to player 2, so player 1 keeps the keyboard. A second is player 1.
## Playing alone, the first gamepad is the leader's.
func _read_player(index: int) -> PlayerInput:
	var keys: Dictionary = KEYS[index]
	var down := func(action: String) -> bool: return Input.is_physical_key_pressed(keys[action])
	var walk := Vector2(float(down.call("right")) - float(down.call("left")), float(down.call("down")) - float(down.call("up")))
	var grab: bool = down.call("grab")
	var input := PlayerInput.new()
	input.lift = down.call("lift")
	input.lower = down.call("lower")
	var pads := Input.get_connected_joypads()
	var slot := 0 if _solo else 1 - index
	if slot < pads.size():
		var stick := Vector2(Input.get_joy_axis(pads[slot], JOY_AXIS_LEFT_X), Input.get_joy_axis(pads[slot], JOY_AXIS_LEFT_Y))
		if stick.length() > 0.2:
			walk += stick
		grab = grab or Input.is_joy_button_pressed(pads[slot], JOY_BUTTON_A)
		input.lift = input.lift or Input.get_joy_axis(pads[slot], JOY_AXIS_TRIGGER_RIGHT) > 0.3
		input.lower = input.lower or Input.get_joy_axis(pads[slot], JOY_AXIS_TRIGGER_LEFT) > 0.3
	input.move = walk.limit_length().rotated(-_yaw)
	input.grab = grab and not _grab_was_down[index]
	_grab_was_down[index] = grab
	return input


func _turn_held() -> bool:
	var pads := Input.get_connected_joypads()
	return Input.is_physical_key_pressed(KEY_Q) or (not pads.is_empty() and Input.is_joy_button_pressed(pads[0], JOY_BUTTON_LEFT_SHOULDER))


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var help := Label.new()
	help.text = HELP
	for label: Label in [_status, _message, _numbers, help]:
		label.add_theme_constant_override("outline_size", 6)
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
		layer.add_child(label)
	_status.position = Vector2(20, 14)
	_status.add_theme_font_size_override("font_size", 24)
	_numbers.position = Vector2(20, 90)
	_numbers.visible = false
	help.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 16)
	_message.add_theme_font_size_override("font_size", 34)
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.position.y = 110


func _say(text: String, seconds: float) -> void:
	_message.text = text
	_message_left = seconds


func _update_hud(dt: float) -> void:
	_message_left -= dt
	if _message_left <= 0.0:
		_message.text = ""
	var object := _sim.object
	var holders: Array[String] = []
	for player in _sim.players:
		var strained := player.grip and player.grip.stretch > object.definition.warning_distance
		holders.append("P%d %s" % [player.index + 1, ("LOSING GRIP" if strained else "holding") if player.grip else "free"])
	_status.text = "%s\n%s" % [STATE_TEXT[_sim.rules.state], "   ".join(holders)]
	_status.modulate = Color(1, 0.45, 0.35) if _sim.rules.state in [ObjectRules.State.UNSTABLE, ObjectRules.State.FAILED] else Color.WHITE
	if _numbers.visible:
		var lines := ["tilt %.1f deg   speed %.2f m/s   spin %.2f rad/s" % [object.tilt_degrees(), object.linear_velocity.length(), object.angular_velocity.length()]]
		for grip in object.grips:
			if grip.holder:
				lines.append("P%d stretch %.2f m   hands %.2f m up" % [grip.holder.index + 1, grip.stretch, grip.holder.hand_position.y - grip.holder.global_position.y])
		lines.append("time %.0f s   drops %d   reset number %d" % [_sim.elapsed, _sim.fails, _sim.reset_number])
		_numbers.text = "\n".join(lines)
