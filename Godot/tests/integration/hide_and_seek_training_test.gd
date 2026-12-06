# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends GdUnitTestSuite

const TrainingScene := preload("res://examples/hide_and_seek/training.tscn")
var previous_scene: Node
var arena: Node3D
var host: ScholaTrainingHost


func before_test() -> void:
	previous_scene = get_tree().current_scene
	arena = auto_free(TrainingScene.instantiate())
	arena.auto_start = false
	get_tree().root.add_child(arena)
	get_tree().current_scene = arena
	arena.get_node("Environment").preparation_steps = 2
	arena.get_node("Environment").play_steps = 30
	host = ScholaTrainingHost.new()
	arena.add_child(host)
	assert_int(host.initialize_session().status.code).is_equal(0)
	assert_int(host.set_autoreset_mode(2).status.code).is_equal(0)
	assert_int(host.define().status.code).is_equal(0)


func after_test() -> void:
	host.close()
	get_tree().current_scene = previous_scene


func _actions() -> Dictionary:
	return {"hider_0": [1, 1, 1, 0], "hider_1": [1, 1, 1, 0], "seeker_0": [1, 1, 1, 0], "seeker_1": [1, 1, 1, 0]}


func _step(actions: Dictionary) -> Dictionary:
	var response := host.step({"actions": [actions]})
	assert_int(response.status.code).is_equal(0)
	return response.value.state[0]


func test_native_spaces_and_seeded_reset_are_reproducible_without_physics_frames() -> void:
	var first := host.reset({0: {"seed": 42}})
	var second := host.reset({0: {"seed": 42}})
	assert_int(first.status.code).is_equal(0)
	assert_int(second.status.code).is_equal(0)
	for id in first.value[0]:
		var values: PackedFloat32Array = first.value[0][id].observation
		assert_int(values.size()).is_equal(94)
		assert_bool(values == second.value[0][id].observation).is_true()
		for value in values:
			assert_bool(is_finite(value) and absf(value) <= 1.0).is_true()


func test_actions_commit_once_and_preparation_has_zero_reward() -> void:
	assert_int(host.reset({0: {"seed": 1}}).status.code).is_equal(0)
	var hider_before: Vector3 = arena.actors[0].position
	var seeker_before: Vector3 = arena.actors[2].position
	var actions := _actions()
	actions.hider_0 = [2, 1, 1, 0]
	actions.seeker_0 = [2, 1, 1, 1]
	var result := _step(actions)
	assert_int(arena.get_node("Environment").completed_steps).is_equal(1)
	assert_float(arena.actors[0].position.distance_to(hider_before)).is_greater(0.05)
	assert_bool(arena.actors[2].position == seeker_before).is_true()
	for id in result:
		assert_float(result[id].reward).is_equal(0.0)
	result = _step(_actions())
	for id in result:
		assert_float(result[id].reward).is_equal(0.0)
	result = _step(_actions())
	assert_float(absf(result.hider_0.reward)).is_equal(1.0)
	assert_float(result.hider_0.reward).is_equal(result.hider_1.reward)
	assert_float(result.hider_0.reward + result.seeker_0.reward).is_equal(0.0)


func test_hidden_entity_features_are_masked() -> void:
	assert_int(host.reset({0: {"seed": 2}}).status.code).is_equal(0)
	var environment: Node = arena.get_node("Environment")
	var actor: CharacterBody3D = arena.actors[0]
	actor.position = Vector3(0, 0.65, -7)
	actor.rotation.y = 0.0
	for other in [arena.actors[1], arena.actors[2], arena.actors[3]]:
		other.position = Vector3(0, 0.65, 5)
	var values: PackedFloat32Array = environment.observe_actor(0)
	for index in range(34, 58):
		assert_float(values[index]).is_equal(0.0)


func test_training_boxes_drag_lock_and_stop_at_walls_without_engine_ticks() -> void:
	var environment: Node = arena.get_node("Environment")
	environment.randomize_spawns = false
	assert_int(host.reset({0: {"seed": 1}}).status.code).is_equal(0)
	var actions := _actions()
	actions.hider_0 = [1, 1, 1, 1]
	_step(actions)
	var box: RigidBody3D = arena.boxes[0]
	assert_object(box.holder).is_same(arena.actors[0])
	var before := box.position
	actions.hider_0 = [1, 0, 1, 0]
	_step(actions)
	assert_float(box.position.distance_to(before)).is_greater(0.05)
	actions.hider_0 = [1, 1, 1, 3]
	_step(actions)
	assert_int(box.locked_team).is_equal(0)
	var locked := box.position
	box.training_move(Vector3(20, 0, 0), RID())
	assert_bool(box.position == locked).is_true()
	box.locked_team = -1
	box.position = Vector3(0, 0.82, -7)
	box.training_move(Vector3(100, 0, 0), RID())
	assert_float(box.position.x).is_less(10.0)


func test_every_agent_truncates_together_and_idle_world_does_not_drift() -> void:
	assert_int(host.reset({0: {"seed": 9}}).status.code).is_equal(0)
	var before: Vector3 = arena.boxes[0].position
	await get_tree().physics_frame
	await get_tree().physics_frame
	assert_bool(arena.boxes[0].position == before).is_true()
	var result := {}
	for step in 32:
		result = _step(_actions())
	for id in result:
		assert_bool(result[id].truncated).is_true()
		assert_bool(result[id].terminated).is_false()
	assert_int(arena.get_node("Environment").last_episode.steps).is_equal(32)
