# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends Node3D

@export var learned_playback := false
@export_dir var policy_directory := "res://examples/runner_seeker/policies/"

var host: ScholaTrainingHost
var training := false
var active := false
var paused := false
var finished := false
var frame := 0
var smoke := false
var evaluating := false
var episode_limit := 0
var evaluation_seed := 42
var evaluation_output := "res://build/runner_seeker/evaluation"
var policies: Dictionary = {}

@onready var environment: ScholaEnvironment = $Environment
@onready var runner: CharacterBody3D = $Arena/Runner
@onready var seeker: CharacterBody3D = $Arena/Seeker


func _enter_tree() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--policy-directory="):
			policy_directory = argument.trim_prefix("--policy-directory=")


func _ready() -> void:
	training = "--train" in OS.get_cmdline_user_args()
	smoke = "--smoke-test" in OS.get_cmdline_user_args()
	learned_playback = learned_playback or "--learned" in OS.get_cmdline_user_args()
	evaluating = "--evaluate" in OS.get_cmdline_user_args()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--episodes="): episode_limit = int(argument.get_slice("=", 1))
		elif argument.begins_with("--seed="): evaluation_seed = int(argument.get_slice("=", 1))
		elif argument.begins_with("--output="): evaluation_output = argument.trim_prefix("--output=")
	if evaluating and (not learned_playback or episode_limit < 1):
		push_error("Evaluation requires --learned and --episodes=<positive count>.")
		get_tree().quit(1)
		return
	_start.call_deferred()


func _start() -> void:
	if training:
		var connector := ClassDB.instantiate("ScholaTrainingConnector") as Node
		if connector == null:
			push_error("Build both Schola extensions before training.")
			get_tree().quit(1)
			return
		connector.set("start_timeout_sec", 300.0)
		connector.set("step_timeout_sec", 300.0)
		add_child(connector)
		return
	host = ScholaTrainingHost.new()
	add_child(host)
	for operation in [host.initialize_session, host.set_autoreset_mode.bind(2), host.define]:
		if not _ok(operation.call()):
			return
	if learned_playback:
		if not _load_policies(): return
	if evaluating:
		_run_evaluation()
		return
	_reset()
	if smoke and active:
		if environment.curriculum == "full":
			_run_smoke()
		elif environment.curriculum in ["fast", "obstacles", "duel"]:
			_run_advanced_smoke()
		else:
			_run_curriculum_smoke()


func _ok(result: Dictionary) -> bool:
	if result["status"]["code"] == 0:
		return true
	push_error(str(result))
	active = false
	get_tree().quit(1)
	return false


func _reset() -> void:
	var options := {"seed": 42} if smoke else {}
	if learned_playback and environment.episode == 0: options = {"seed": evaluation_seed}
	active = _ok(host.reset({0: options}))
	finished = false


func _physics_process(_delta: float) -> void:
	$HUD.update_match(environment, training, paused, learned_playback)
	if training or smoke or evaluating or not active or paused:
		return
	frame += 1
	if frame % 2 != 0:
		return
	if finished:
		if learned_playback and episode_limit > 0 and environment.catches + environment.escapes >= episode_limit:
			get_tree().quit()
			return
		_reset()
		return
	if learned_playback:
		_policy_step()
		return
	var runner_action := _keyboard_action(KEY_D, KEY_A, KEY_S, KEY_W, KEY_E)
	var seeker_action := _keyboard_action(KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP, KEY_ENTER)
	if runner_action < 0:
		runner_action = _direction_action(runner.global_position - seeker.global_position)
	if seeker_action < 0:
		seeker_action = _direction_action(runner.global_position - seeker.global_position)
	_step(runner_action, seeker_action)


func _load_policies() -> bool:
	var bundle := preload("res://examples/runner_seeker/policy_bundle.gd")
	if bundle.read_manifest(policy_directory).is_empty(): return false
	for role in ["runner", "seeker"]:
		var policy := ScholaOnnxPolicy.new()
		policy.model_path = policy_directory.path_join(role + ".onnx")
		if policy.initialize(environment.get_node(role.capitalize())) != OK:
			push_error(policy.get_last_error())
			get_tree().quit(1)
			return false
		policies[role] = policy
	return true


func _policy_step() -> void:
	# Observe BOTH agents before either action moves a player.
	var runner_action = policies.runner.infer(environment.runner._observe())
	var seeker_action = policies.seeker.infer(environment.seeker._observe())
	if runner_action == null or seeker_action == null:
		active = false
		push_error("Runner/seeker inference failed.")
		get_tree().quit(1)
		return
	_step(int(runner_action), int(seeker_action))


func _run_evaluation() -> void:
	var output := ProjectSettings.globalize_path(evaluation_output)
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		push_error("Cannot create evaluation directory: " + output)
		get_tree().quit(1)
		return
	var records: Array[Dictionary] = []
	for index in range(episode_limit):
		await get_tree().physics_frame
		if not _ok(host.reset({0: {"seed": evaluation_seed + index}})): return
		active = true
		finished = false
		while not finished and active:
			_policy_step()
		if not active: return
		records.append({
			"seed": evaluation_seed + index, "caught": environment.caught,
			"steps": environment.get_episode_step(), "scenario": environment.scenario,
			"runner_blocked_steps": environment.runner_blocked_steps,
			"seeker_blocked_steps": environment.seeker_blocked_steps,
			"navigation": environment.navigation.duplicate(true),
		})
	var summary := {
		"episodes": records.size(), "catches": environment.catches,
		"escapes": environment.escapes, "seed": evaluation_seed,
		"stage": environment.curriculum, "controls": {"runner": "policy", "seeker": "policy"},
		"layout": environment.layout, "manifest": preload("res://examples/runner_seeker/policy_bundle.gd").read_manifest(policy_directory),
		"records": records,
	}
	summary["navigation"] = _navigation_summary(records)
	var file := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	if file == null:
		push_error("Cannot write evaluation summary: " + output)
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(summary, "\t") + "\n")
	print("Runner/seeker evaluation: %d catches, %d escapes. %s" % [environment.catches, environment.escapes, output])
	get_tree().quit()


func _navigation_summary(records: Array[Dictionary]) -> Dictionary:
	var totals: Dictionary = {}
	for role in ["runner", "seeker"]:
		var blocked := 0
		var steps := 0
		var longest := 0
		var attempted := 0
		for record in records:
			var metrics: Dictionary = record.navigation[role]
			blocked += metrics.blocked_steps
			steps += record.steps
			attempted += metrics.attempted_steps
			longest = maxi(longest, metrics.longest_streak)
		totals[role] = {
			"blocked_steps": blocked, "blocked_seconds": blocked / 30.0,
			"mean_blocked_seconds": blocked / (30.0 * records.size()),
			"blocked_fraction": float(blocked) / maxf(steps, 1),
			"attempted_move_blocked_fraction": float(blocked) / maxf(attempted, 1),
			"longest_stall_seconds": longest / 30.0,
		}
	return totals


func _step(runner_action: int, seeker_action: int) -> Dictionary:
	var result := host.step({"actions": [{"runner": runner_action, "seeker": seeker_action}]})
	if not _ok(result):
		return {}
	var state: Dictionary = result["value"]["state"][0]
	finished = state["runner"]["terminated"] or state["runner"]["truncated"]
	return state


func _keyboard_action(right: Key, left: Key, back: Key, forward: Key, jump: Key) -> int:
	var action := -1
	if Input.is_physical_key_pressed(right): action = 1
	elif Input.is_physical_key_pressed(left): action = 2
	elif Input.is_physical_key_pressed(back): action = 3
	elif Input.is_physical_key_pressed(forward): action = 4
	if Input.is_physical_key_pressed(jump): action = maxi(action, 0) + 5
	return action


func _direction_action(direction: Vector3) -> int:
	if absf(direction.x) > absf(direction.z):
		return 1 if direction.x > 0 else 2
	return 3 if direction.z > 0 else 4


func _unhandled_key_input(event: InputEvent) -> void:
	if training or smoke or not event.is_pressed() or event.is_echo(): return
	if event.keycode == KEY_SPACE: paused = not paused
	if event.keycode == KEY_R and active: _reset()


# Exercise the real host/adapter path, geometry, terminal flags and resets.
func _run_smoke() -> void:
	var initial := runner.global_position
	_reset()
	if not _check(runner.global_position.is_equal_approx(initial), "seeded reset"): return
	# Presentation moves between steps without changing what the policy observes.
	var was_processing := runner.is_processing()
	runner.set_process(true)
	runner.place(Vector3(-7, 0.81, -7))
	var visual := runner.get_node("Visual") as MeshInstance3D
	var role := runner.get_node("Role") as Label3D
	var rendered_before := visual.global_position
	_step(1, 0)
	var physical_position := runner.global_position
	var observation: PackedFloat32Array = environment.runner._observe()
	if not _check(visual.global_position.is_equal_approx(rendered_before), "visual does not jump with simulation body"): return
	var turn_before := absf(angle_difference(visual.rotation.y, PI / 2.0))
	runner._process(1.0 / 60.0)
	var halfway := rendered_before.lerp(physical_position, 0.5)
	if not _check(visual.global_position.is_equal_approx(halfway) and role.global_position.is_equal_approx(halfway + Vector3.UP * 1.3), "mesh and role interpolate together"): return
	var turn_after := absf(angle_difference(visual.rotation.y, PI / 2.0))
	if not _check(turn_after > 0.0 and turn_after < turn_before, "facing eases toward movement direction"): return
	if not _check(runner.global_position == physical_position and environment.runner._observe() == observation, "render smoothing preserves collision and observation state"): return
	runner.place(Vector3(7, 0.81, -7))
	if not _check(visual.global_position.is_equal_approx(runner.global_position), "teleport snaps presentation"): return
	runner._process(1.0 / 60.0)
	if not _check(visual.global_position.is_equal_approx(runner.global_position), "teleport clears old interpolation history"): return
	runner.set_process(was_processing)
	_reset()
	runner.place(Vector3(-7, 0.81, -7))
	initial = runner.global_position
	for _i in range(100):
		if _step(2, 0).is_empty(): return
	if not _check(runner.global_position.x >= -9.66 and runner.global_position.y > 0.7, "wall/floor collisions"): return
	if not _check(runner.global_position.x < initial.x - 0.5, "movement action"): return
	if not _check(environment.navigation.runner.attempted_steps == 100 and environment.runner_blocked_steps > 50 and environment.navigation.runner.longest_streak > 50, "wall stalls count attempted blocked movement"): return
	_reset()
	_step(0, 0)
	if not _check(environment.runner_blocked_steps == 0 and environment.seeker_blocked_steps == 0, "idle actions do not count as wall stalls"): return
	var before_y := runner.global_position.y
	_step(5, 0)
	# The initial spawn is slightly above the floor: settle before testing jump.
	for _i in range(30): _step(0, 0)
	_step(5, 0)
	if not _check(runner.global_position.y > before_y, "jump action"): return
	runner.place(Vector3(-4, 0.81, -7))
	seeker.place(Vector3(-3.2, 0.81, -7))
	var caught_state := _step(0, 0)
	if not _check(caught_state["runner"]["terminated"] and caught_state["seeker"]["terminated"], "both terminate on capture"): return
	if not _check(caught_state["runner"]["reward"] < 0 and caught_state["seeker"]["reward"] > 0, "opposing capture rewards"): return
	if not _check(is_zero_approx(caught_state["runner"]["reward"] + caught_state["seeker"]["reward"]), "zero-sum rewards"): return
	_reset()
	# A wall must block a catch even when centers are inside catch_distance.
	runner.place(Vector3(0, 0.81, -9.7))
	seeker.place(Vector3(0, 0.81, -10.6))
	var blocked := _step(0, 0)
	if not _check(not blocked["runner"]["terminated"], "wall blocks capture"): return
	_reset()
	runner.place(Vector3(-2, 0.81, -2.5))
	seeker.place(Vector3(8, 0.81, -7))
	var sensed: PackedFloat32Array = runner.sense_terrain()
	if not _check(sensed.size() == 24 and sensed[0] < 0.4 and sensed[8] < 0.4, "low/high obstacle sensing"): return
	var observed: PackedFloat32Array = environment.runner._observe()
	if not _check(observed.size() == 40, "terrain observation contract"): return
	for value in observed:
		if not _check(is_finite(value) and value >= -1.0 and value <= 1.0, "observation bounds"): return
	for _i in range(20): _step(1, 0)
	if not _check(runner.global_position.x < -0.6, "barrier blocks direct route"): return
	for _i in range(24): _step(4, 0)
	for _i in range(24): _step(1, 0)
	if not _check(runner.global_position.x > 2.0, "route around barrier"): return
	_reset()
	runner.place(Vector3(0, 0.81, 1))
	seeker.place(Vector3(8, 0.81, -7))
	sensed = runner.sense_terrain()
	if not _check(sensed[18] > 0.03, "terrain probe sees ramp rise"): return
	for _i in range(40): _step(3, 0)
	if not _check(runner.global_position.y > 2.7 and runner.global_position.z > 6.5 and runner.grounded(), "walk up ramp onto platform"): return
	for _i in range(40): _step(4, 0)
	if not _check(runner.global_position.y < 1.0 and runner.global_position.z < 1.5 and runner.grounded(), "walk down ramp"): return
	environment.max_steps = 2
	_reset()
	_step(0, 0)
	var timeout_state := _step(0, 0)
	if not _check(timeout_state["runner"]["truncated"] and timeout_state["seeker"]["truncated"], "both truncate on timeout"): return
	print("PASSED runner/seeker: reset, movement, jump, capture, timeout, terrain sensing, obstacle detour, ramp ascent/descent.")
	get_tree().quit(0)


func _check(condition: bool, description: String) -> bool:
	if not condition or not active:
		push_error("Runner/seeker smoke failed: " + description)
		get_tree().quit(1)
	return condition


func _run_curriculum_smoke() -> void:
	var start := runner.global_position
	for _i in range(6): _step(9, 0)
	var displacement := Vector2(runner.global_position.x - start.x, runner.global_position.z - start.z).length()
	if environment.curriculum == "stationary":
		if not _check(displacement < 0.001, "stationary runner ignores policy actions"): return
	else:
		if not _check(displacement > 0.1 and displacement < 0.3, "scripted slow runner"): return
	if not _check($Arena/Obstacles/Barrier.collision_layer == 0, "curriculum disables obstacles"): return
	if not _check(environment.runner._observe().size() == 40, "unchanged curriculum spaces"): return
	for seed in range(8):
		if not _ok(host.reset({0: {"seed": seed}})): return
		finished = false
		for _step_index in range(80):
			var direction := runner.global_position - seeker.global_position
			_step(0, _direction_action(direction))
			if finished: break
		if not _check(environment.caught, "direct pursuit catches fixed opponent across seeds"): return
	_reset()
	runner.place(Vector3(0, 0.81, 0))
	seeker.place(Vector3(0.8, 0.81, 0))
	var result := _step(9, 0)
	if not _check(result["seeker"]["terminated"] and result["runner"]["terminated"], "curriculum capture"): return
	environment.max_steps = 2
	_reset()
	_step(0, 0)
	result = _step(0, 0)
	if not _check(result["seeker"]["truncated"], "curriculum timeout"): return
	print("PASSED runner/seeker curriculum: " + environment.curriculum)
	get_tree().quit(0)


func _run_advanced_smoke() -> void:
	for seed in range(20):
		if not _ok(host.reset({0: {"seed": seed}})): return
		if not _check(runner.global_position.distance_to(seeker.global_position) > 3.9, "advanced spawn separation"): return
		for agent in [environment.runner, environment.seeker]:
			var observation: PackedFloat32Array = agent._observe()
			if not _check(observation.size() == 40, "stable advanced observations"): return
			for value in observation:
				if not _check(is_finite(value) and absf(value) <= 1.0, "advanced observation bounds"): return
	if environment.curriculum in ["obstacles", "duel"]:
		if not _check($Arena/Obstacles/Barrier.collision_layer == 1, "advanced obstacles remain active"): return
		runner.place(Vector3(-7, 0.81, -7))
		seeker.place(Vector3(7, 0.81, -7))
		var initial := runner.global_position
		_step(1, 0)
		if not _check(runner.global_position.x > initial.x, "learned runner action reaches body"): return
		if "--route-test" in OS.get_cmdline_user_args():
			for layout in [
				[Vector3(-3, 0.9, -2.5), Vector3(3, 0.9, -2.5)],
				[Vector3(0, 2.85, 7.5), Vector3(0, 0.9, 0.5)],
			]:
				_reset()
				runner.speed = 0.0
				runner.place(layout[0])
				seeker.place(layout[1])
				for _index in range(320):
					_step(0, environment.scripted_seeker_action())
					if finished: break
				if not _check(environment.caught, "fixed pursuer routes around barrier/up ramp"): return
	_reset()
	environment.max_steps = 2
	_step(0, 0)
	var result := _step(0, 0)
	if not _check(result["runner"]["truncated"] and result["seeker"]["truncated"], "advanced timeout"): return
	print("PASSED advanced runner/seeker curriculum: " + environment.curriculum)
	get_tree().quit(0)
