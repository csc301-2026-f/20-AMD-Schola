# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends GdUnitTestSuite

const Arena := preload("res://examples/hide_and_seek/main.tscn")


func _arena() -> Node3D:
	var arena: Node3D = auto_free(Arena.instantiate())
	add_child(arena)
	arena.smoke = true # Tests drive the simulation explicitly.
	arena.automatic_players = false
	return arena


func test_preparation_and_team_visibility_rewards() -> void:
	var arena := _arena()
	assert_int(arena.actors.size()).is_equal(4)
	assert_bool(arena.can_control(arena.actors[0])).is_true()
	assert_bool(arena.can_control(arena.actors[2])).is_false()
	arena._update_visibility(1.0)
	assert_float(arena.team_return).is_equal(0.0)
	arena.elapsed = arena.preparation_seconds + 1.0
	assert_bool(arena.can_control(arena.actors[2])).is_true()
	await get_tree().physics_frame
	await get_tree().physics_frame
	# Both hiders start behind the shelter spine, outside seeker sight.
	arena._update_visibility(1.0)
	assert_float(arena.hidden_seconds).is_equal(1.0)
	assert_float(arena.team_return).is_equal(1.0)
	arena.paused = true
	assert_bool(arena.can_control(arena.actors[0])).is_false()
	assert_bool(arena.can_control(arena.actors[2])).is_false()


func test_grab_range_and_team_owned_locks() -> void:
	var arena := _arena()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var box: RigidBody3D = arena.boxes[0]
	var hider: CharacterBody3D = arena.actors[0]
	var teammate: CharacterBody3D = arena.actors[1]
	var seeker: CharacterBody3D = arena.actors[2]
	assert_object(arena.interaction_box(hider)).is_same(box)
	assert_bool(box.grab(hider)).is_true()
	assert_bool(box.grab(teammate)).is_false()
	assert_bool(box.toggle_lock(hider)).is_true()
	assert_bool(box.freeze).is_true()
	assert_object(hider.held_box).is_null()
	assert_bool(box.grab(seeker)).is_false()
	assert_bool(box.toggle_lock(seeker)).is_false()
	assert_bool(box.toggle_lock(teammate)).is_true()
	assert_bool(box.freeze).is_false()
	hider.position = Vector3(-9, 0.65, 8)
	assert_object(arena.interaction_box(hider)).is_null()


func test_grab_moves_a_physical_box_and_reset_clears_state() -> void:
	var arena := _arena()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var box: RigidBody3D = arena.boxes[0]
	var hider: CharacterBody3D = arena.actors[0]
	var before := box.global_position
	assert_bool(box.grab(hider)).is_true()
	hider.global_position.x += 0.6
	for frame in 45:
		await get_tree().physics_frame
	assert_float(box.global_position.x - before.x).is_greater(0.2)
	assert_bool(box.toggle_lock(hider)).is_true()
	arena.elapsed = 20.0
	arena.hidden_seconds = 4.0
	arena.reset_round()
	await get_tree().physics_frame
	await get_tree().physics_frame
	assert_int(box.locked_team).is_equal(-1)
	assert_object(box.holder).is_null()
	assert_object(hider.held_box).is_null()
	assert_float(box.position.distance_to(box.spawn.origin)).is_less(0.1)
	assert_float(arena.elapsed).is_equal(0.0)
	assert_float(arena.hidden_seconds).is_equal(0.0)


func test_visibility_respects_box_occlusion_facing_and_scores() -> void:
	var arena := _arena()
	var hider: CharacterBody3D = arena.actors[0]
	var seeker: CharacterBody3D = arena.actors[2]
	var box: RigidBody3D = arena.boxes[0]
	hider.position = Vector3(0, 0.65, -7)
	seeker.position = Vector3(0, 0.65, -3)
	seeker.rotation.y = 0.0
	box.freeze = true
	box.position = Vector3(0, 0.8, -5)
	await get_tree().physics_frame
	await get_tree().physics_frame
	assert_bool(seeker.can_see(hider)).is_false()
	box.position.x = 3.0
	await get_tree().physics_frame
	await get_tree().physics_frame
	assert_bool(seeker.can_see(hider)).is_true()
	arena.elapsed = arena.preparation_seconds + 1.0
	arena._update_visibility(0.5)
	assert_bool(hider.seen).is_true()
	assert_float(arena.visible_seconds).is_equal(0.5)
	assert_float(arena.team_return).is_equal(-0.5)
	seeker.rotation.y = PI
	assert_bool(seeker.can_see(hider)).is_false()


func test_pause_and_round_transition_restore_playable_state() -> void:
	var arena := _arena()
	arena.smoke = false
	# Stop automatic callbacks; call the round controller with explicit deltas.
	arena.set_physics_process(false)
	arena.paused = true
	arena._physics_process(1.0)
	assert_float(arena.elapsed).is_equal(0.0)
	arena.paused = false
	arena.elapsed = arena.preparation_seconds + arena.round_seconds
	arena._physics_process(0.01)
	assert_str(arena.result).is_not_empty()
	for box in arena.boxes:
		assert_bool(box.freeze).is_true()
	arena._physics_process(5.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	assert_str(arena.result).is_empty()
	assert_int(arena.round_number).is_equal(2)
	assert_float(arena.elapsed).is_equal(0.0)
	for box in arena.boxes:
		assert_bool(box.freeze).is_false()
