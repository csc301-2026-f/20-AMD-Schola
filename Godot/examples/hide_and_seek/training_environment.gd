# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaEnvironment

const STEP_SECONDS := 1.0 / 30.0
const IDLE := [1, 1, 1, 0]
@export_range(0, 600) var preparation_steps := 120
@export_range(30, 6000) var play_steps := 900
@export var randomize_spawns := true
@export var tools_enabled := true

var pending_actions: Dictionary = {}
var completed_steps := 0
var last_reward := 0.0
var tool_attempts := 0
var tool_successes := 0
var box_distance := 0.0
var last_episode: Dictionary = {}
var reset_serial := 0
@onready var arena: Node3D = get_parent()


func _reset_episode(_seed: Variant, _options: Dictionary) -> void:
	arena.reset_round()
	pending_actions.clear()
	completed_steps = 0
	last_reward = 0.0
	tool_attempts = 0
	tool_successes = 0
	box_distance = 0.0
	last_episode = {}
	reset_serial += 1
	arena.preparation_seconds = preparation_steps * STEP_SECONDS
	arena.round_seconds = play_steps * STEP_SECONDS
	for actor in arena.actors:
		if randomize_spawns:
			actor.position += Vector3(get_rng().randf_range(-0.2, 0.2), 0, get_rng().randf_range(-0.2, 0.2))
			actor.rotation.y = get_rng().randf_range(-PI, PI)
		actor.force_update_transform()
	for box in arena.boxes:
		box.force_update_transform()


func apply_pending_actions() -> void:
	if pending_actions.size() != 4:
		return
	var preparing := completed_steps < preparation_steps
	var before: Array[Vector3] = []
	for box in arena.boxes:
		before.append(box.position)
	# Rotate collision/interaction priority to avoid a permanent tie winner.
	for offset in 4:
		var index := (offset + completed_steps) % 4
		var actor: CharacterBody3D = arena.actors[index]
		var action: PackedInt32Array = pending_actions[index]
		if preparing and actor.team == 1:
			actor.velocity = Vector3.ZERO
			continue
		if tools_enabled and action[3] > 0:
			tool_attempts += 1
			tool_successes += int(_interact(actor, action[3]))
		actor.training_move(Vector2(action[0] - 1, action[1] - 1).limit_length(), action[2] - 1, STEP_SECONDS)
	for index in arena.boxes.size():
		arena.boxes[index].training_drag(STEP_SECONDS)
		box_distance += arena.boxes[index].position.distance_to(before[index])
	pending_actions.clear()
	completed_steps += 1
	# The last preparation action still receives zero reward.
	if preparing:
		last_reward = 0.0
	else:
		var previous: float = arena.team_return
		arena.elapsed = completed_steps * STEP_SECONDS
		arena._update_visibility(STEP_SECONDS)
		last_reward = (arena.team_return - previous) / STEP_SECONDS
	arena.elapsed = completed_steps * STEP_SECONDS
	if completed_steps >= preparation_steps + play_steps:
		arena.result = "HIDERS WIN" if arena.hidden_seconds >= arena.visible_seconds else "SEEKERS WIN"
		last_episode = {
			"round": arena.round_number, "steps": completed_steps,
			"hidden_seconds": arena.hidden_seconds, "visible_seconds": arena.visible_seconds,
			"hider_return_seconds": arena.team_return, "tool_attempts": tool_attempts,
			"tool_successes": tool_successes, "box_distance": box_distance,
			"winner": "hiders" if arena.hidden_seconds >= arena.visible_seconds else "seekers",
		}
		print("HIDE_SEEK_EPISODE " + JSON.stringify(last_episode))


func _interact(actor: CharacterBody3D, operation: int) -> bool:
	var held: RigidBody3D = actor.held_box
	if operation == 2:
		if is_instance_valid(held):
			held.release()
			return true
		return false
	var box: RigidBody3D = held if is_instance_valid(held) else arena.interaction_box(actor)
	if box == null:
		return false
	match operation:
		1:
			return not is_instance_valid(held) and box.grab(actor)
		3:
			return box.locked_team < 0 and box.toggle_lock(actor)
		4:
			return box.locked_team == actor.team and box.toggle_lock(actor)
	return false


func observe_actor(index: int) -> PackedFloat32Array:
	var actor: CharacterBody3D = arena.actors[index]
	var values := PackedFloat32Array([
		actor.position.x / 11.0, actor.position.z / 10.0,
		actor.velocity.x / actor.speed, actor.velocity.z / actor.speed,
		sin(actor.rotation.y), cos(actor.rotation.y),
		float(is_instance_valid(actor.held_box)), float(completed_steps < preparation_steps),
		minf(float(completed_steps) / maxi(preparation_steps, 1), 1.0),
		float(maxi(0, completed_steps - preparation_steps)) / play_steps,
	])
	for ray in 24:
		var direction: Vector3 = actor.forward().rotated(Vector3.UP, TAU * ray / 24.0)
		var endpoint: Vector3 = actor.global_position + direction * 5.0 + Vector3.UP * 0.25
		var hit: Dictionary = actor.ray_to(endpoint, 7)
		values.append(actor.global_position.distance_to(hit.position - Vector3.UP * 0.25) / 5.0 if not hit.is_empty() else 1.0)
	for other_index in 4:
		if other_index == index:
			continue
		var other: CharacterBody3D = arena.actors[other_index]
		if not actor.can_see(other):
			values.append_array(PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0]))
			continue
		var relative: Vector3 = actor.global_basis.inverse() * (other.global_position - actor.global_position)
		var velocity: Vector3 = actor.global_basis.inverse() * other.velocity
		values.append_array(PackedFloat32Array([
			1, relative.x / actor.sight_range, relative.z / actor.sight_range,
			sin(other.rotation.y - actor.rotation.y), cos(other.rotation.y - actor.rotation.y),
			velocity.x / other.speed, velocity.z / other.speed, float(other.team == actor.team)]))
	for box in arena.boxes:
		if not actor.can_see(box):
			values.append_array(PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0]))
			continue
		var relative: Vector3 = actor.global_basis.inverse() * (box.global_position - actor.global_position)
		var velocity: Vector3 = actor.global_basis.inverse() * box.training_velocity
		values.append_array(PackedFloat32Array([
			1, relative.x / actor.sight_range, relative.z / actor.sight_range,
			velocity.x / 5.0, velocity.z / 5.0,
			float(box.locked_team == actor.team), float(box.locked_team >= 0 and box.locked_team != actor.team),
			float(box.holder == actor), float(is_instance_valid(box.holder) and box.holder != actor)]))
	for value in values.size():
		values[value] = clampf(values[value], -1.0, 1.0)
	return values


func _get_step_result(agent: ScholaAgent) -> Dictionary:
	return {
		"reward": last_reward if arena.actors[agent.actor_index].team == 0 else -last_reward,
		"terminated": false,
		"truncated": completed_steps >= preparation_steps + play_steps,
		"info": {"phase": "prepare" if completed_steps <= preparation_steps else "seek",
			"tool_successes": str(tool_successes), "box_distance": str(box_distance)},
	}
