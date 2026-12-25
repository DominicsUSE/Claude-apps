extends SceneTree
## Headless physics tests. Run everything:
##   godot --headless --fixed-fps 60 --path . -s tests/run_tests.gd
## or only some:  ... -s tests/run_tests.gd -- T1 T4
## T-numbers are the tests the build prompt demands; G-numbers are extra Gate 1 checks.

const DT := 1.0 / 60.0
const COURSE := preload("res://scenes/greybox_room.tscn")
const BOX := preload("res://data/box.tres")
const PLAYER := preload("res://data/player.tres")

var _failures := 0
var _sim: Simulation


func _initialize() -> void:
	var tests := {
		T1 = _t1_hold_level, T2 = _t2_one_lets_go, T3 = _t3_put_down_on_pad, T4 = _t4_drop_on_floor,
		T5 = _t5_hundred_resets, T6 = _t6_same_grip_same_tick,
		G1 = _g1_start_and_stop, G2 = _g2_pull_apart, G3 = _g3_uneven_lift, G4 = _g4_alone,
		G5 = _g5_walk_into_object, G6 = _g6_whole_route, G7 = _g7_helper, G8 = _g8_overstretch,
		G9 = _g9_catch, G10 = _g10_turn_on_the_spot, G11 = _g11_lift_into_beam,
		G12 = _g12_beside_a_pad, G13 = _g13_lone_drag, G14 = _g14_fallen_player, G15 = _g15_late_helper,
		G16 = _g16_helper_route,
	}
	var wanted := OS.get_cmdline_user_args()
	await physics_frame
	for test_name: String in tests:
		if wanted.is_empty() or test_name in wanted:
			_sim = Simulation.new()
			root.add_child(_sim)
			_sim.setup(COURSE, BOX, PLAYER, 2)
			await _step(30)
			await tests[test_name].call(test_name)
			_sim.free()
			await physics_frame
	print("%s: %d failed check(s)" % ["FAIL" if _failures else "PASS", _failures])
	quit(1 if _failures else 0)


func _check(test_name: String, ok: bool, what: String) -> void:
	print("%s %-4s %s" % ["ok  " if ok else "FAIL", test_name, what])
	if not ok:
		_failures += 1


# --- Driving the simulation -------------------------------------------------------------------

func _input(move := Vector2.ZERO, lift := 0, grab := false) -> PlayerInput:
	var input := PlayerInput.new()
	input.move = move
	input.lift = lift > 0
	input.lower = lift < 0
	input.grab = grab
	return input


## Run some ticks. watch is called after each tick's physics step.
func _step(ticks: int, a := _input(), b := _input(), watch := Callable()) -> void:
	for i in ticks:
		_sim.tick([a, b] as Array[PlayerInput], DT)
		a.grab = false
		b.grab = false
		await physics_frame
		if watch.is_valid():
			watch.call()


func _both_grab() -> void:
	await _step(1, _input(Vector2.ZERO, 0, true), _input(Vector2.ZERO, 0, true))


## Put the object on the floor somewhere, both players beside it on the x axis, and lift it.
func _start_at(at: Vector3, distance: float) -> void:
	_sim.object.place(Transform3D(Basis(), at + Vector3.UP * 0.01))
	for i in 2:
		_sim.players[i].place(at + Vector3((i * 2 - 1) * distance, 0.02, 0), at)
	await _both_grab()
	await _step(60, _input(Vector2.ZERO, 1), _input(Vector2.ZERO, 1))
	await _step(60)


func _hand_height() -> float:
	return _sim.players[0].hand_position.y - _sim.players[0].global_position.y


## Both players hold the object off the pad, over open floor, hands at the given height.
func _carry_over_floor(height := 0.95) -> void:
	await _both_grab()
	await _step(30, _input(Vector2.ZERO, 1), _input(Vector2.ZERO, 1))
	while _sim.object.global_position.z > -2.4:
		await _step(1, _input(Vector2(0, -0.6)), _input(Vector2(0, -0.6)))
	while absf(_hand_height() - height) > 0.012:
		var way := 1 if _hand_height() < height else -1
		await _step(1, _input(Vector2.ZERO, way), _input(Vector2.ZERO, way))
	await _step(60)


func _failed() -> bool:
	return _sim.rules.state == ObjectRules.State.FAILED


# --- Tests from the build prompt --------------------------------------------------------------

func _t1_hold_level(t: String) -> void:
	await _carry_over_floor()
	var windows: Array[float] = []
	for window in 6:
		var worst := [0.0]
		await _step(300, _input(), _input(), func() -> void: worst[0] = maxf(worst[0], _sim.object.tilt_degrees()))
		windows.append(worst[0])
	_check(t, windows.max() < 5.0, "two grips, 30 s: worst tilt %.3f deg (limit 5)" % windows.max())
	_check(t, windows[5] <= windows[0] + 0.01, "no growing oscillation: worst tilt per 5 s %s" % [windows.map(func(w: float) -> String: return "%.4f" % w)])
	_check(t, _sim.fails == 0 and _sim.object.active_grips() == 2, "still held by two, no failure")


func _t2_one_lets_go(t: String) -> void:
	for height: float in [0.6, 0.95, 1.4]:
		_sim.restart()
		await _step(30)
		await _carry_over_floor(height)
		var top := [0.0]
		var failed_after := [-1.0]
		var ticks := [0]
		await _step(36, _input(), _input(Vector2.ZERO, 0, true), func() -> void:
			ticks[0] += 1
			top[0] = maxf(top[0], _sim.object.linear_velocity.length())
			if _failed() and failed_after[0] < 0.0:
				failed_after[0] = ticks[0] * DT)
		_check(t, failed_after[0] < 0.0, "one lets go, hands at %.2f m: no failure within 0.6 s %s(tilt now %.0f deg)" % [height, "" if failed_after[0] < 0.0 else "- failed after %.2f s: %s " % [failed_after[0], _sim.rules.fail_reason], _sim.object.tilt_degrees()])
		_check(t, top[0] < 3.0, "one lets go, hands at %.2f m: top speed %.2f m/s (limit 3)" % [height, top[0]])


func _t3_put_down_on_pad(t: String) -> void:
	await _both_grab()
	await _step(20, _input(Vector2.ZERO, 1), _input(Vector2.ZERO, 1))
	await _step(20)
	await _step(15, _input(Vector2.ZERO, -1), _input(Vector2.ZERO, -1))
	var gap := _sim.object.global_position.y - 0.4
	var rested_after := [-1.0]
	var ticks := [0]
	await _step(120, _input(Vector2.ZERO, 0, true), _input(Vector2.ZERO, 0, true), func() -> void:
		ticks[0] += 1
		if rested_after[0] < 0.0 and _sim.rules.state == ObjectRules.State.SAFE_RESTING:
			rested_after[0] = ticks[0] * DT)
	_check(t, rested_after[0] >= 0.0, "all let go %.0f cm above a pad: safely resting after %.2f s (limit 2)" % [gap * 100, rested_after[0]])
	var from := _sim.object.global_position
	var always := [true]
	await _step(3600, _input(), _input(), func() -> void: always[0] = always[0] and _sim.rules.state == ObjectRules.State.SAFE_RESTING)
	_check(t, always[0] and _sim.fails == 0, "still resting after 60 s, moved %.4f m" % from.distance_to(_sim.object.global_position))


func _t4_drop_on_floor(t: String) -> void:
	for height: float in [0.5, 0.95, 1.6]:
		_sim.restart()
		await _step(30)
		await _carry_over_floor(height)
		var fails := [0]
		var resets := [0]
		var count_fail := func(_reason: String) -> void: fails[0] += 1
		var count_reset := func(_number: int) -> void: resets[0] += 1
		_sim.object_failed.connect(count_fail)
		_sim.was_reset.connect(count_reset)
		await _step(420, _input(Vector2.ZERO, 0, true), _input(Vector2.ZERO, 0, true))
		_check(t, fails[0] == 1 and resets[0] == 1, "all let go over floor, hands at %.2f m: %d failure, %d reset (%s)" % [height, fails[0], resets[0], _sim.rules.state])
		_sim.object_failed.disconnect(count_fail)
		_sim.was_reset.disconnect(count_reset)


func _t5_hundred_resets(t: String) -> void:
	var nodes := 0
	var memory := 0
	# The engine and the test itself fill their pools during the first hundred or so rounds.
	# Over 3000 rounds memory stayed flat after that, so warm up first, then measure 100.
	for i in 300:
		if i == 200:
			nodes = get_node_count()
			memory = OS.get_static_memory_usage()
		await _both_grab()
		await _step(5, _input(Vector2.RIGHT), _input(Vector2.LEFT))
		_sim.restart()
		await _step(2)
	var grown := OS.get_static_memory_usage() - memory
	var objects := root.find_children("*", "RigidBody3D", true, false).size()
	_check(t, get_node_count() == nodes, "100 resets: %d nodes before, %d after" % [nodes, get_node_count()])
	_check(t, grown < 16 * 1024, "100 resets: memory changed by %d bytes" % grown)
	_check(t, objects == 1, "%d shared object" % objects)


func _t6_same_grip_same_tick(t: String) -> void:
	var refused := [0]
	_sim.grab_refused.connect(func(_player: int, _reason: String) -> void: refused[0] += 1)
	# Both stand at the same grip, too far from the other three.
	_sim.players[0].place(Vector3(-1.5, 0.02, 0.2), _sim.object.global_position)
	_sim.players[1].place(Vector3(-1.5, 0.02, -0.45), _sim.object.global_position)
	await _both_grab()
	_check(t, _sim.object.active_grips() == 1 and refused[0] == 1, "two players, one grip, one tick: %d accepted, %d refused (one machine; network half is Gate 2)" % [_sim.object.active_grips(), refused[0]])


# --- Extra Gate 1 checks ----------------------------------------------------------------------

func _g1_start_and_stop(t: String) -> void:
	await _carry_over_floor()
	var worst := [0.0, 0.0]
	var watch := func() -> void:
		worst[0] = maxf(worst[0], _sim.object.tilt_degrees())
		for grip in _sim.object.grips:
			if grip.holder:
				worst[1] = maxf(worst[1], grip.stretch)
	for i in 6:
		var way := Vector2(0, -1 if i % 2 == 0 else 1)
		await _step(30, _input(way), _input(way), watch)
	_check(t, worst[0] < 35.0 and _sim.fails == 0, "slamming between full speed directions: worst tilt %.1f deg, stretch %.2f m" % worst)
	await _step(60)
	_check(t, _sim.object.angular_velocity.length() < 0.05 and _sim.object.linear_velocity.length() < 0.05, "settled 1 s after stopping: %.3f m/s, %.3f rad/s" % [_sim.object.linear_velocity.length(), _sim.object.angular_velocity.length()])


func _g2_pull_apart(t: String) -> void:
	# In the long corridor, so the walls do not stop the players.
	await _start_at(Vector3(1.5, 0, -11), 1.1)
	var start := _sim.object.global_position.y
	var ticks := [0]
	var warned_at := [-1.0]
	var lost_at := [-1.0]
	var sank := [0.0]
	await _step(180, _input(Vector2.LEFT), _input(Vector2.RIGHT), func() -> void:
		ticks[0] += 1
		if lost_at[0] >= 0.0:
			return
		if _sim.object.active_grips() < 2:
			lost_at[0] = ticks[0] * DT
			return
		sank[0] = maxf(sank[0], start - _sim.object.global_position.y)
		if warned_at[0] < 0.0 and _sim.players[0].grip.stretch > BOX.warning_distance:
			warned_at[0] = ticks[0] * DT)
	_check(t, warned_at[0] > 0.0 and lost_at[0] - warned_at[0] > 0.5, "pulling apart: warning after %.2f s, grip lost after %.2f s" % [warned_at[0], lost_at[0]])
	_check(t, sank[0] < 0.2, "pulling apart: object sinks %.2f m while both still hold on" % sank[0])


func _g3_uneven_lift(t: String) -> void:
	await _carry_over_floor()
	await _step(24, _input(Vector2.ZERO, 1), _input(Vector2.ZERO, -1))
	await _step(20)
	var tilt := _sim.object.tilt_degrees()
	_check(t, tilt > 10.0, "one lifts, one lowers for 0.4 s: tilt %.1f deg" % tilt)


func _g4_alone(t: String) -> void:
	await _step(1, _input(Vector2.ZERO, 0, true))
	await _step(60, _input(Vector2.ZERO, 1))
	var worst := [0.0]
	await _step(90, _input(), _input(), func() -> void: worst[0] = maxf(worst[0], _sim.object.tilt_degrees()))
	_check(t, worst[0] > 15.0, "one player lifting alone cannot keep it level: worst tilt %.1f deg, drops %d" % [worst[0], _sim.fails])


func _g5_walk_into_object(t: String) -> void:
	var from := _sim.object.global_position
	await _step(120, _input(Vector2.RIGHT), _input(Vector2.LEFT))
	var moved := from.distance_to(_sim.object.global_position)
	_check(t, moved < 0.05 and _sim.fails == 0, "walking into the resting object for 2 s moves it %.3f m" % moved)


## Two scripted players carry the box from the start pad to the finish, twice, with no help.
func _g6_whole_route(t: String) -> void:
	# x, z, hand height, angle of player 1 round the object in degrees (180 = west side)
	var ramp := 0.85
	var route := [
		[0.0, 0.0, 1.05, 180.0], [0.0, -3.6, 1.3, 180.0], [0.0, -7.0, 1.3, 180.0], [0.0, -11.0, 1.0, 180.0],
		[1.0, -11.0, 1.0, 90.0], [5.0, -11.0, 1.0, 90.0], [8.0, -11.0, 1.0, 90.0], [12.5, -11.0, 0.95, 90.0],
		[16.0, -11.0, 0.95, 90.0], [18.3, -11.0, 1.0, 90.0],
	]
	for run in 2:
		var checkpoints := [0]
		var count := func(_pad: RestPad) -> void: checkpoints[0] += 1
		_sim.checkpoint_reached.connect(count)
		await _both_grab()
		var at := Vector2.ZERO
		var angle := 180.0
		var worst := 0.0
		for stop: Array in route:
			var goal := Vector2(stop[0], stop[1])
			for tick in 900:
				at = at.move_toward(goal, 1.6 * DT)
				angle = move_toward(angle, stop[3], 60.0 * DT)
				var inputs: Array[PlayerInput] = []
				var error := 0.0
				for i in 2:
					var place := at + Vector2.from_angle(deg_to_rad(angle + 180.0 * i)) * 1.1
					var player := _sim.players[i]
					var off := place - Vector2(player.global_position.x, player.global_position.z)
					var hands := player.hand_position.y - player.global_position.y
					error = maxf(error, maxf(off.length(), absf(hands - stop[2])))
					inputs.append(_input((off * 3.0).limit_length(), 0 if absf(hands - stop[2]) < 0.02 else signi(int(signf(stop[2] - hands)))))
				await _step(1, inputs[0], inputs[1])
				worst = maxf(worst, _sim.object.tilt_degrees())
				if _sim.rules.is_over() or (at == goal and angle == stop[3] and error < 0.12):
					break
			if _failed():
				print("     failed at %s: %s" % [_sim.object.global_position, _sim.rules.fail_reason])
				break
		await _step(120, _input(Vector2.ZERO, -1), _input(Vector2.ZERO, -1))
		_check(t, _sim.rules.state == ObjectRules.State.DELIVERED and _sim.fails == 0 and checkpoints[0] == 1,
			"run %d: %s in %.1f s, %d drops, %d checkpoint, worst tilt %.1f deg" % [run + 1, ObjectRules.State.keys()[_sim.rules.state], _sim.elapsed, _sim.fails, checkpoints[0], worst])
		_sim.checkpoint_reached.disconnect(count)
		_sim.restart()
		await _step(30)


func _g7_helper(t: String) -> void:
	# The helper starts on the wrong side and has to walk round to the opposite grip.
	_sim.players[1].place(Vector3(-0.2, 0.02, 1.3), _sim.object.global_position)
	var lead := _input(Vector2.ZERO, 0, true)
	var took := -1.0
	for i in 420:
		if i == 150:
			lead.lift = true
		elif i == 190:
			lead.lift = false
			lead.move = Vector2(0, -0.6)
		elif i == 300:
			lead.move = Vector2.ZERO
		var help := Helper.think(_sim.players[0], _sim.players[1], _sim.object, lead, false)
		await _step(1, lead, help)
		if took < 0.0 and _sim.object.active_grips() == 2:
			took = i * DT
	_check(t, took >= 0.0 and _sim.fails == 0 and _sim.object.active_grips() == 2 and _sim.object.global_position.z < -1.5,
		"helper took the other side after %.1f s, carried to z=%.1f, tilt %.1f deg" % [took, _sim.object.global_position.z, _sim.object.tilt_degrees()])


func _g8_overstretch(t: String) -> void:
	await _carry_over_floor()
	_sim.players[1].global_position.x += 1.3
	await _step(10)
	var early := _sim.object.active_grips()
	_sim.players[1].global_position.x += 0.6
	await _step(20)
	_check(t, early == 2 and _sim.object.active_grips() == 1, "grip stretched past 1 m: held at 0.17 s, let go by 0.5 s")


func _g9_catch(t: String) -> void:
	await _carry_over_floor(0.6)
	await _step(1, _input(Vector2.ZERO, 0, true), _input(Vector2.ZERO, 0, true))
	await _step(17)
	await _both_grab()
	await _step(120)
	_check(t, _sim.fails == 0 and _sim.object.active_grips() == 2, "both let go and grab again 0.3 s later: %d drops, %d holding" % [_sim.fails, _sim.object.active_grips()])


func _g10_turn_on_the_spot(t: String) -> void:
	await _carry_over_floor()
	var from := _sim.object.global_basis.x
	var player_from := _sim.players[0].global_position - _sim.object.global_position
	var worst := 0.0
	for i in 60:
		var inputs: Array[PlayerInput] = []
		for player in _sim.players:
			var out := player.global_position - _sim.object.global_position
			inputs.append(_input(Vector2(out.x, out.z).normalized().orthogonal() * 0.6))
		await _step(1, inputs[0], inputs[1])
		worst = maxf(worst, _sim.object.tilt_degrees())
	await _step(60)
	var turned := rad_to_deg(from.angle_to(_sim.object.global_basis.x))
	var walked := rad_to_deg(player_from.angle_to(_sim.players[0].global_position - _sim.object.global_position))
	_check(t, _sim.fails == 0 and _sim.object.active_grips() == 2 and walked > 45.0 and absf(turned - walked) < 10.0, "players walk %.0f deg round it, it turns %.0f deg, worst tilt %.1f deg" % [walked, turned, worst])


func _g11_lift_into_beam(t: String) -> void:
	# Under the beam at x = 14.5, whose underside is 1.5 m above the platform.
	await _start_at(Vector3(14.5, 0.8502, -11), 1.1)
	var top := [0.0]
	await _step(180, _input(Vector2.ZERO, 1), _input(Vector2.ZERO, 1), func() -> void: top[0] = maxf(top[0], _sim.object.to_global(Vector3.UP * 0.5).y - 0.8502))
	_check(t, top[0] < 1.55 and _sim.object.linear_velocity.length() < 0.2, "lifting into a 1.5 m beam for 3 s: top reaches %.2f m, speed %.2f m/s, tilt %.1f deg, %d drops" % [top[0], _sim.object.linear_velocity.length(), _sim.object.tilt_degrees(), _sim.fails])


func _g12_beside_a_pad(t: String) -> void:
	# On the floor against the side of the start pad.
	_sim.object.place(Transform3D(Basis(), Vector3(1.001, 0.01, 0)))
	_sim.players[1].place(Vector3(0, 0.02, 2.5), Vector3.ZERO)
	await _step(60)
	_check(t, _failed(), "on the floor touching a pad's side counts as dropped: %s" % _sim.rules.fail_reason)
	# Held low against the side of the finish pad.
	_sim.restart()
	await _start_at(Vector3(16.6, 0.8502, -11), 1.1)
	_sim.players[1].place(Vector3(16.6, 0.8702, -9.9), Vector3(16.6, 0, -11))
	_sim.players[0].place(Vector3(16.6, 0.8702, -12.1), Vector3(16.6, 0, -11))
	_sim.object.place(Transform3D(Basis(), Vector3(16.6, 0.8602, -11)))
	await _both_grab()
	await _step(60, _input(Vector2(0.25, 0)), _input(Vector2(0.25, 0)))
	await _step(90)
	_check(t, _sim.rules.state != ObjectRules.State.DELIVERED and _sim.object.global_position.x > 17.2, "held against the finish pad's side (x %.2f) is not delivered: %s" % [_sim.object.global_position.x, ObjectRules.State.keys()[_sim.rules.state]])
	# Half off the edge of a pad: must end one way or the other, never hang undecided.
	var undecided := 0
	for i in 20:
		_sim.restart()
		_sim.object.place(Transform3D(Basis(), Vector3(0, 0.5, -0.5 - i * 0.03)))
		await _step(80)
		if not (_failed() or _sim.fails > 0 or _sim.rules.state == ObjectRules.State.SAFE_RESTING):
			undecided += 1
	_check(t, undecided == 0, "let go at 20 places across a pad's edge: %d left undecided" % undecided)


## A5 lets one player drag the object, but the course must still need two.
func _g13_lone_drag(t: String) -> void:
	var furthest := [0.0]
	for side: float in [-1.35, -1.0, 0.0, 1.0, 1.35]:
		for pushing: bool in [false, true]:
			for lift: int in [-1, 0, 1]:
				_sim.restart()
				_sim.object.place(Transform3D(Basis(), Vector3(side, 0.01, -2.5)))
				_sim.players[0].place(Vector3(side, 0.02, -1.4 if pushing else -3.6), Vector3(side, 0, -2.5))
				_sim.players[1].place(Vector3(0, 0.02, 2.5), Vector3.ZERO)
				await _step(1, _input(Vector2.ZERO, 0, true))
				for i in 420:
					await _step(1, _input(Vector2(0, -0.7), lift))
					furthest[0] = minf(furthest[0], _sim.object.global_position.z)
	_check(t, furthest[0] > -5.0, "one player dragging in 30 ways gets no further than the lift-over block (z %.2f, block at -5)" % furthest[0])


func _g14_fallen_player(t: String) -> void:
	_sim.players[1].place(Vector3(-6, 0, -5), Vector3.ZERO)
	await _step(90)
	_check(t, _sim.players[1].global_position.y > -0.1 and _sim.fails == 0, "a player outside the room is brought back (y %.2f), run goes on" % _sim.players[1].global_position.y)
	# Walk into the load beside a wall, lose the grip, keep walking.
	_sim.restart()
	await _start_at(Vector3(1.2, 0, -12.3), 1.1)
	await _step(60, _input(Vector2.ZERO, -1), _input(Vector2.ZERO, -1))
	var top := [0.0]
	await _step(300, _input(), _input(Vector2(-1, -0.4)), func() -> void: top[0] = maxf(top[0], _sim.players[1].global_position.y))
	_check(t, top[0] < 0.2, "walking into the load near a wall does not throw the player up (highest %.2f m)" % top[0])


func _g15_late_helper(t: String) -> void:
	_sim.players[1].place(Vector3(-0.2, 0.02, 1.3), _sim.object.global_position)
	var lead := _input(Vector2.ZERO, 0, true)
	for i in 240:
		lead.lift = i < 45
		await _step(1, lead, Helper.think(_sim.players[0], _sim.players[1], _sim.object, lead, false))
	_check(t, _sim.fails == 0 and _sim.object.tilt_degrees() < 5.0, "leader lifts before the helper has a grip: levelled to %.1f deg" % _sim.object.tilt_degrees())


## One person plus the F1 helper: the whole route, turning with Q at the corner.
func _g16_helper_route(t: String) -> void:
	await _step(1, _input(Vector2.ZERO, 0, true))
	var stops := [[0.0, 0.0, 1.05, 180.0], [0.0, -3.6, 1.3, 180.0], [0.0, -11.0, 1.3, 180.0], [0.0, -11.0, 1.0, 90.0], [12.5, -11.0, 0.95, 90.0], [18.3, -11.0, 1.0, 90.0]]
	for stop: Array in stops:
		for tick in 900:
			var me := _sim.players[0]
			var center := _sim.object.global_position
			var out := Vector2(me.global_position.x - center.x, me.global_position.z - center.z)
			var turn := angle_difference(out.angle(), deg_to_rad(stop[3]))
			var turning := absf(turn) > 0.06
			var way := Vector2(stop[0] - center.x, stop[1] - center.z)
			var hands := _hand_height()
			var lead := _input()
			lead.move = out.normalized().orthogonal() * -clampf(turn * 2.0, -0.5, 0.5) if turning else (way * 3.0).limit_length(0.7)
			lead.lift = stop[2] - hands > 0.02
			lead.lower = hands - stop[2] > 0.02
			await _step(1, lead, Helper.think(me, _sim.players[1], _sim.object, lead, turning))
			if _sim.rules.is_over() or (not turning and way.length() < 0.05 and absf(hands - stop[2]) < 0.03):
				break
		if _failed():
			print("     failed at %s: %s" % [_sim.object.global_position, _sim.rules.fail_reason])
			break
	for i in 120:
		var lead := _input(Vector2.ZERO, -1)
		await _step(1, lead, Helper.think(_sim.players[0], _sim.players[1], _sim.object, lead, false))
	_check(t, _sim.rules.state == ObjectRules.State.DELIVERED and _sim.fails == 0, "one person and the helper: %s in %.1f s at %s" % [ObjectRules.State.keys()[_sim.rules.state], _sim.elapsed, _sim.object.global_position])
