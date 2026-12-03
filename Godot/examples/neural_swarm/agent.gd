# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaAgent

const Simulation := preload("res://examples/neural_swarm/simulation.gd")
var body_id := 0


func _define_observation_space() -> ScholaSpace:
	return ScholaSpaces.box([Simulation.OBSERVATION_SIZE], -1.0, 1.0)


func _define_action_space() -> ScholaSpace:
	var space := ScholaMultiDiscreteSpace.new()
	space.nvec = PackedInt32Array([9, 2, 2])
	return space


func _observe() -> Variant:
	get_parent().resolve_step()
	return get_parent().simulation.observe(get_parent().simulation.agents[body_id])


func _act(action: Variant) -> void:
	get_parent().pending_actions[body_id] = action
