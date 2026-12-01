# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaEnvironment

@export_range(30, 10000) var max_steps := 600
@export_range(0.7, 2.0) var catch_distance := 1.0
@export_range(0.0, 1.0) var distance_reward_scale := 0.05
@export_enum("full", "stationary", "slow", "open", "fast", "obstacles", "duel") var curriculum := "full"

var episode_log: FileAccess
var runner_direction := 1
var runner_control := "auto"
var seeker_control := "policy"
var jumps_enabled := false
var runner_speed_override := -1.0
var seeker_speed_override := -1.0
var scenario := "open"
var runner_peak_height := 0.0
var seeker_peak_height := 0.0
var routes: RefCounted
var route_distance := 0.0
var previous_route_distance := 0.0
var escape_goal := Vector3.ZERO
var escape_replan := -1
var runner_motion_total := 0.0
var seeker_motion_total := 0.0
var runner_blocked_steps := 0
var seeker_blocked_steps := 0
var layout := "original"
var stall_penalty := 0.05
var navigation: Dictionary = {}

var episode := 0
var catches := 0
var escapes := 0
var previous_distance := 0.0
var step_distance := 0.0
var caught := false
var evaluated_step := -1

@onready var runner: ScholaAgent = $Runner
@onready var seeker: ScholaAgent = $Seeker


func _ready() -> void:
	if get_parent().learned_playback or "--learned" in OS.get_cmdline_user_args():
		var selection := preload("res://examples/runner_seeker/policy_bundle.gd").read_manifest(get_parent().policy_directory)
		if selection.is_empty():
			get_tree().quit(1)
			return
		curriculum = selection.stage
		runner_control = "policy"
		seeker_control = "policy"
		runner_speed_override = selection.runner_speed
		seeker_speed_override = selection.seeker_speed
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--curriculum="):
			curriculum = argument.get_slice("=", 1)
		elif argument.begins_with("--stage-seed="):
			get_rng().seed = int(argument.get_slice("=", 1))
		elif argument.begins_with("--runner-control="):
			runner_control = argument.get_slice("=", 1)
		elif argument.begins_with("--seeker-control="):
			seeker_control = argument.get_slice("=", 1)
		elif argument.begins_with("--runner-speed="):
			runner_speed_override = float(argument.get_slice("=", 1))
		elif argument.begins_with("--seeker-speed="):
			seeker_speed_override = float(argument.get_slice("=", 1))
		elif argument.begins_with("--layout="):
			layout = argument.get_slice("=", 1)
		elif argument.begins_with("--stall-penalty="):
			stall_penalty = float(argument.get_slice("=", 1))
		elif argument == "--enable-jumps":
			jumps_enabled = true
		elif argument.begins_with("--episode-log="):
			episode_log = FileAccess.open(argument.trim_prefix("--episode-log="), FileAccess.WRITE)
			if episode_log == null:
				push_error("Cannot open curriculum episode log: " + argument)
				get_tree().quit(1)
	if curriculum not in ["full", "stationary", "slow", "open", "fast", "obstacles", "duel"]:
		push_error("Unknown runner/seeker curriculum: " + curriculum)
		get_tree().quit(1)
	if layout not in ["original", "shifted", "rotated"] or stall_penalty < 0.0 or not is_finite(stall_penalty):
		push_error("Invalid runner/seeker layout or stall penalty.")
		get_tree().quit(1)
		return
	var terrain := get_node("../Arena/Obstacles") as Node3D
	if layout == "shifted": terrain.position.x = -2.0
	elif layout == "rotated": terrain.rotation.y = PI / 2.0
	if curriculum != "full":
		max_steps = 180 if curriculum == "stationary" else 240
		if curriculum in ["fast", "obstacles", "duel"]: max_steps = 360
		# Early sparse catches were insufficient: emphasize immediate pursuit.
		distance_reward_scale = 1.0
		var obstacles := get_node("../Arena/Obstacles") as Node3D
		if curriculum not in ["obstacles", "duel"]:
			obstacles.visible = false
			for obstacle in obstacles.get_children():
				if obstacle is CollisionObject3D:
					obstacle.collision_layer = 0
		# Slow stages keep a predictable opponent; its network is not trained.
		runner.body.speed = 0.0 if curriculum == "stationary" else 1.0
		if curriculum == "fast": runner.body.speed = 3.0
		if curriculum in ["obstacles", "duel"]: runner.body.speed = 5.0
	if runner_control == "auto":
		runner_control = "policy" if curriculum in ["full", "obstacles", "duel"] else "scripted"
	if curriculum == "full": jumps_enabled = true
	if runner_speed_override >= 0: runner.body.speed = runner_speed_override
	if seeker_speed_override >= 0: seeker.body.speed = seeker_speed_override


func _reset_episode(seed: Variant, _options: Dictionary) -> void:
	if seed != null:
		get_rng().seed = int(seed)
	episode += 1
	escape_replan = -1
	runner_motion_total = 0.0
	seeker_motion_total = 0.0
	runner_blocked_steps = 0
	seeker_blocked_steps = 0
	for role in ["runner", "seeker"]:
		navigation[role] = {"attempted_steps": 0, "blocked_steps": 0, "streak": 0, "longest_streak": 0}
	if curriculum in ["full", "obstacles", "duel"]:
		var offset := get_rng().randf_range(-3.0, 3.0)
		var flip := -1.0 if get_rng().randf() < 0.5 else 1.0
		runner.body.place(Vector3(-5.0 * flip, 0.9, offset))
		seeker.body.place(Vector3(5.0 * flip, 0.9, -offset))
		scenario = "wide"
		if curriculum != "full":
			var layout := get_rng().randf()
			if layout < 0.25:
				scenario = "platform"
				runner.body.place(Vector3(get_rng().randf_range(-0.7, 0.7), 2.85, 7.5))
				seeker.body.place(Vector3(get_rng().randf_range(-0.7, 0.7), 0.9, 0.5))
			elif layout < 0.6:
				scenario = "barrier"
				runner.body.place(Vector3(-3.0 * flip, 0.9, -2.5 + offset * 0.4))
				seeker.body.place(Vector3(3.0 * flip, 0.9, -2.5 - offset * 0.4))
	else:
		var center := Vector3(get_rng().randf_range(-2, 2), 0.9, get_rng().randf_range(-2, 2))
		var angle := get_rng().randf_range(0, TAU)
		var distance := get_rng().randf_range(1.5, 3.0) if curriculum == "stationary" else get_rng().randf_range(2.0, 4.0)
		if curriculum == "open": distance = get_rng().randf_range(3.0, 6.0)
		if curriculum == "fast": distance = get_rng().randf_range(4.0, 7.0)
		runner.body.place(center)
		seeker.body.place(center + Vector3(cos(angle), 0, sin(angle)) * distance)
		runner_direction = get_rng().randi_range(1, 4)
	if curriculum in ["obstacles", "duel"] and layout != "original":
		var terrain := get_node("../Arena/Obstacles") as Node3D
		for agent in [runner, seeker]:
			agent.body.place(terrain.to_global(agent.body.global_position))
	previous_distance = runner.body.global_position.distance_to(seeker.body.global_position)
	if curriculum in ["obstacles", "duel"]:
		if routes == null:
			routes = preload("res://examples/runner_seeker/terrain_routes.gd").new()
			routes.build(seeker.body)
		route_distance = routes.distance(seeker.body.global_position, runner.body.global_position)
		previous_route_distance = route_distance
	step_distance = previous_distance
	runner_peak_height = runner.body.global_position.y
	seeker_peak_height = seeker.body.global_position.y
	caught = false
	evaluated_step = -1


func _get_step_result(agent: ScholaAgent) -> Dictionary:
	# Compute the shared outcome once after BOTH actions have moved their bodies.
	if evaluated_step != get_episode_step():
		previous_distance = step_distance
		step_distance = runner.body.global_position.distance_to(seeker.body.global_position)
		if routes != null:
			previous_route_distance = route_distance
			route_distance = routes.distance(seeker.body.global_position, runner.body.global_position)
		runner_peak_height = maxf(runner_peak_height, runner.body.global_position.y)
		seeker_peak_height = maxf(seeker_peak_height, seeker.body.global_position.y)
		runner_motion_total += runner.body.last_horizontal_motion
		seeker_motion_total += seeker.body.last_horizontal_motion
		for role in ["runner", "seeker"]:
			var body: CharacterBody3D = get(role).body
			var attempted: bool = body.last_action % 5 != 0
			var blocked: bool = attempted and body.last_horizontal_motion < 0.02
			var metrics: Dictionary = navigation[role]
			metrics.attempted_steps += int(attempted)
			metrics.blocked_steps += int(blocked)
			metrics.streak = metrics.streak + 1 if blocked else 0
			metrics.longest_streak = maxi(metrics.longest_streak, metrics.streak)
		runner_blocked_steps = navigation.runner.blocked_steps
		seeker_blocked_steps = navigation.seeker.blocked_steps
		caught = step_distance <= catch_distance and _clear_path()
		evaluated_step = get_episode_step()
		if caught:
			catches += 1
		elif get_episode_step() + 1 >= max_steps:
			escapes += 1
		if episode_log != null and (caught or get_episode_step() + 1 >= max_steps):
			episode_log.store_line(JSON.stringify({
				"episode": episode, "stage": curriculum, "caught": caught,
				"steps": get_episode_step() + 1, "distance": step_distance,
				"runner_speed": runner.body.speed, "seeker_speed": seeker.body.speed,
				"runner_control": runner_control, "seeker_control": seeker_control,
				"jumps": jumps_enabled,
				"scenario": scenario, "runner_peak_height": runner_peak_height,
				"seeker_peak_height": seeker_peak_height,
				"runner_motion": runner_motion_total, "seeker_motion": seeker_motion_total,
				"runner_blocked_steps": runner_blocked_steps, "seeker_blocked_steps": seeker_blocked_steps,
				"layout": layout, "navigation": navigation.duplicate(true),
			}))
			episode_log.flush()
	var timeout := not caught and get_episode_step() + 1 >= max_steps
	var step_cost := 0.002 if curriculum == "full" else 0.01
	var seeker_reward := (previous_distance - step_distance) * distance_reward_scale - step_cost
	if routes != null:
		seeker_reward = (previous_route_distance - route_distance) * 0.5 - step_cost
	if caught:
		seeker_reward += 10.0
	elif timeout:
		seeker_reward -= 10.0
	var reward := seeker_reward if agent == seeker else -seeker_reward
	if curriculum in ["obstacles", "duel"]:
		# Discourage a requested move that repeatedly pushes into geometry.
		if agent.body.last_action % 5 != 0 and agent.body.last_horizontal_motion < 0.02 and agent.body.grounded():
			reward -= stall_penalty
	return {
		"reward": reward,
		"terminated": caught,
		"truncated": timeout,
		"info": {"role": agent.get_resolved_agent_id(), "caught": str(caught), "episode": str(episode), "stage": curriculum, "executed_action": str(agent.body.last_action)},
	}


func scripted_runner_action() -> int:
	if runner_control == "evader": return _evader_action()
	if curriculum == "stationary": return 0
	# Fixed straight-line opponent, bouncing at the boundary. No learned actions.
	var position: Vector3 = runner.body.global_position
	if runner_direction == 1 and position.x >= 8.5: runner_direction = 2
	elif runner_direction == 2 and position.x <= -8.5: runner_direction = 1
	elif runner_direction == 3 and position.z >= 8.5: runner_direction = 4
	elif runner_direction == 4 and position.z <= -8.5: runner_direction = 3
	return runner_direction


func _evader_action() -> int:
	# On raised terrain, escape away from the pursuer instead of routing back
	# down the ramp towards it. Walking off the platform is physically allowed.
	if runner.body.global_position.y > 1.5:
		return 3 if runner.body.global_position.z >= seeker.body.global_position.z else 4
	if routes != null:
		if get_episode_step() >= escape_replan or runner.body.global_position.distance_to(escape_goal) < 1.0:
			escape_goal = routes.escape_goal(runner.body.global_position, seeker.body.global_position, runner.body.speed, seeker.body.speed)
			escape_replan = get_episode_step() + 15
		return routes.action(runner.body.global_position, escape_goal)
	var away: Vector3 = (runner.body.global_position - seeker.body.global_position).normalized()
	var distances: PackedFloat32Array = runner.body.sense_terrain()
	var directions := [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]
	var ray_indices := [0, 4, 2, 6]
	var best_action := 1
	var best_score := -INF
	for index in range(4):
		var direction: Vector3 = directions[index]
		var clearance: float = minf(distances[ray_indices[index]], distances[8 + ray_indices[index]]) * runner.body.obstacle_range
		var score := away.dot(direction) + minf(clearance, 2.0) * 0.1
		if runner.body.last_action % 5 == index + 1: score += 0.15
		if clearance < 0.6: score -= 10.0
		if score > best_score:
			best_score = score
			best_action = index + 1
	return best_action


func scripted_seeker_action() -> int:
	if routes != null:
		return routes.action(seeker.body.global_position, runner.body.global_position)
	var direction: Vector3 = runner.body.global_position - seeker.body.global_position
	if absf(direction.x) > absf(direction.z): return 1 if direction.x > 0 else 2
	return 3 if direction.z > 0 else 4


func _clear_path() -> bool:
	var query := PhysicsRayQueryParameters3D.create(
		runner.body.global_position, seeker.body.global_position, 1
	)
	return runner.body.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
