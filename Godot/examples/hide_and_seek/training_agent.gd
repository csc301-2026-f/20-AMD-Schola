# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaAgent

const OBSERVATIONS := 94
const ACTIONS := [3, 3, 3, 5]
@export_range(0, 3) var actor_index := 0


func _define_spaces() -> ScholaSpaceDefinition:
	return ScholaSpaceDefinition.create(
		ScholaSpaces.box([OBSERVATIONS], -1.0, 1.0),
		ScholaSpaces.multi_discrete(PackedInt32Array(ACTIONS)))


func _act(action: Variant) -> void:
	get_parent().pending_actions[actor_index] = PackedInt32Array(action)


func _observe() -> Variant:
	# All four native _act calls precede the first _observe call.
	get_parent().apply_pending_actions()
	return get_parent().observe_actor(actor_index)
