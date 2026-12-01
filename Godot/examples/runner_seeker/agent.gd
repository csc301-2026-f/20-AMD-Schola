# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaAgent

const OBSERVATION_SIZE := 40

@export_node_path("CharacterBody3D") var body_path: NodePath
@export_node_path("CharacterBody3D") var opponent_path: NodePath

@onready var body: CharacterBody3D = get_node(body_path)
@onready var opponent: CharacterBody3D = get_node(opponent_path)


func _define_spaces() -> ScholaSpaceDefinition:
	return ScholaSpaceDefinition.create(
		ScholaSpaces.box([OBSERVATION_SIZE], -1.0, 1.0), ScholaSpaces.discrete(10)
	)


func _act(action: Variant) -> void:
	if get_resolved_agent_id() == "runner" and get_parent().runner_control in ["scripted", "evader"]:
		action = get_parent().scripted_runner_action()
	elif get_resolved_agent_id() == "seeker" and get_parent().seeker_control == "scripted":
		action = get_parent().scripted_seeker_action()
	if not get_parent().jumps_enabled:
		# First learn ground pursuit. Keep the 10-action contract for later stages.
		action = int(action) % 5
	body.advance(int(action))


func _observe() -> Variant:
	var own := body.global_position
	var relative := opponent.global_position - own
	# Nearby curriculum targets previously occupied a tiny fraction of the input
	# range, and the policy collapsed to one direction. Keep full-arena scaling.
	var relative_scale := 20.0 if get_parent().curriculum == "full" else 4.0
	var observations := PackedFloat32Array([
		clampf(own.x / 10.0, -1, 1), clampf(own.y / 5.0, -1, 1), clampf(own.z / 10.0, -1, 1),
		clampf(relative.x / relative_scale, -1, 1), clampf(relative.y / 5.0, -1, 1), clampf(relative.z / relative_scale, -1, 1),
		clampf(body.velocity.x / 10.0, -1, 1), clampf(body.velocity.z / 10.0, -1, 1),
		clampf(opponent.velocity.x / 10.0, -1, 1), clampf(opponent.velocity.z / 10.0, -1, 1),
		1.0 if body.grounded() else 0.0,
		minf(float(get_parent().get_episode_step()) / get_parent().max_steps, 1.0),
	])
	var normal: Vector3 = body.floor_normal()
	observations.append_array(PackedFloat32Array([
		clampf(body.velocity.y / 10.0, -1, 1), clampf(opponent.velocity.y / 10.0, -1, 1),
		normal.x, normal.z,
	]))
	observations.append_array(body.sense_terrain())
	return observations
