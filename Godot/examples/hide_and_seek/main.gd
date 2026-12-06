# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends Node3D

@export_range(0, 60) var preparation_seconds := 8.0
@export_range(1, 180) var round_seconds := 45.0
@export var automatic_players := true

var actors: Array = []
var boxes: Array = []
var selected := 0
var round_number := 0
var elapsed := 0.0
var hidden_seconds := 0.0
var visible_seconds := 0.0
var team_return := 0.0
var result := ""
var result_remaining := 0.0
var paused := false
var vision_enabled := true
var lidar_enabled := false
var message := "Build a shelter. Keep both blue players out of sight."
var message_remaining := 5.0
var smoke := false
var training_mode := false

@onready var hud: CanvasLayer = $HUD


func _ready() -> void:
	actors = $Players.get_children()
	boxes = $Boxes.get_children()
	$Camera.look_at(Vector3.ZERO)
	reset_round()
	if "--smoke-test" in OS.get_cmdline_user_args():
		smoke = true
		_run_smoke.call_deferred()


func reset_round() -> void:
	for box in boxes:
		box.reset_box()
	for actor in actors:
		actor.reset_actor()
	round_number += 1
	elapsed = 0.0
	hidden_seconds = 0.0
	visible_seconds = 0.0
	team_return = 0.0
	result = ""
	result_remaining = 0.0
	_notice("Preparation: seekers wait while hiders arrange the arena.")


func is_preparing() -> bool:
	return elapsed < preparation_seconds


func can_control(actor: CharacterBody3D) -> bool:
	return result.is_empty() and not paused and (actor.team == 0 or not is_preparing())


func interaction_box(actor: CharacterBody3D) -> RigidBody3D:
	var best: RigidBody3D
	var distance: float = actor.grab_range
	for box in boxes:
		var offset: Vector3 = box.global_position - actor.global_position
		offset.y = 0.0
		if offset.length() > distance or offset.length_squared() < 0.001:
			continue
		if actor.forward().dot(offset.normalized()) < 0.35:
			continue
		var hit: Dictionary = actor.ray_to(box.global_position, 7)
		if hit.get("collider") != box:
			continue
		best = box
		distance = offset.length()
	return best


func grab_selected() -> void:
	var actor: CharacterBody3D = actors[selected]
	if not can_control(actor):
		_notice("Seekers cannot move or use objects during preparation.")
		return
	if is_instance_valid(actor.held_box):
		actor.held_box.release()
		_notice("Box released.")
		return
	var box := interaction_box(actor)
	if box == null:
		_notice("Face a nearby box to grab it.")
	elif box.grab(actor):
		_notice("Holding box. Walk to move it; G releases, L locks.")
	else:
		_notice("That box is locked or already held.")


func lock_selected() -> void:
	var actor: CharacterBody3D = actors[selected]
	if not can_control(actor):
		_notice("Seekers cannot use objects during preparation.")
		return
	var box: RigidBody3D = actor.held_box if is_instance_valid(actor.held_box) else interaction_box(actor)
	if box == null:
		_notice("Face a nearby box to lock or unlock it.")
	elif box.toggle_lock(actor):
		_notice("Box locked for your team." if box.locked_team >= 0 else "Box unlocked.")
	else:
		_notice("Only the owning team can unlock this box; held boxes belong to their holder.")


func _unhandled_key_input(event: InputEvent) -> void:
	if training_mode:
		return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	match event.physical_keycode:
		KEY_TAB:
			selected = (selected + 1) % actors.size()
		KEY_1, KEY_2, KEY_3, KEY_4:
			selected = event.physical_keycode - KEY_1
		KEY_G:
			grab_selected()
		KEY_L:
			lock_selected()
		KEY_C:
			automatic_players = not automatic_players
			_notice("Scripted preview enabled." if automatic_players else "Other players idle; select each player to position them.")
		KEY_V:
			vision_enabled = not vision_enabled
		KEY_B:
			lidar_enabled = not lidar_enabled
		KEY_SPACE:
			paused = not paused
			get_tree().paused = paused
		KEY_R:
			paused = false
			get_tree().paused = false
			reset_round()


func _physics_process(delta: float) -> void:
	if paused or smoke or training_mode:
		return
	if not result.is_empty():
		result_remaining -= delta
		if result_remaining <= 0.0:
			reset_round()
		return
	elapsed += delta
	message_remaining = maxf(0.0, message_remaining - delta)
	for index in actors.size():
		var actor: CharacterBody3D = actors[index]
		if not can_control(actor):
			actor.velocity = Vector3.ZERO
			continue
		if index == selected:
			var direction := Vector2(
				float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
				float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S)))
			var turn := float(Input.is_physical_key_pressed(KEY_Q)) - float(Input.is_physical_key_pressed(KEY_E))
			actor.move_actor(direction.limit_length(), turn, delta)
		elif automatic_players:
			_scripted_move(actor, index, delta)
		else:
			actor.move_actor(Vector2.ZERO, 0.0, delta)
	_update_visibility(delta)
	if elapsed >= preparation_seconds + round_seconds:
		result = "HIDERS WIN" if hidden_seconds >= visible_seconds else "SEEKERS WIN"
		result_remaining = 4.0
		for box in boxes:
			box.release()
			box.linear_velocity = Vector3.ZERO
			box.angular_velocity = Vector3.ZERO
			box.freeze = true
	for index in actors.size():
		actors[index].selected = index == selected
		actors[index].vision_enabled = vision_enabled
		actors[index].lidar_enabled = lidar_enabled
		actors[index].update_sensing()


func _scripted_move(actor: CharacterBody3D, index: int, delta: float) -> void:
	# Preview behavior only: seekers pursue visible hiders, otherwise patrol.
	# Hiders use authored shelter points. No trained policy or tool-use claim.
	var target := Vector3(-6.0, 0.65, -4.5 if index == 0 else 4.5)
	if actor.team == 1:
		var angle := elapsed * 0.24 + float(index) * PI
		target = Vector3(cos(angle) * 5.0, 0.65, sin(angle) * 5.0)
		for hider in actors:
			if hider.team == 0 and actor.can_see(hider):
				target = hider.global_position
				break
	var offset := target - actor.global_position
	offset.y = 0.0
	if offset.length() < 0.5:
		actor.move_actor(Vector2.ZERO, 0.0, delta)
		return
	var desired := atan2(-offset.x, -offset.z)
	var difference := angle_difference(actor.rotation.y, desired)
	var turn := clampf(difference / 0.5, -1.0, 1.0)
	var blocked: bool = not actor.ray_to(actor.global_position + actor.forward() * 1.2 + Vector3.UP * 0.25).is_empty()
	actor.move_actor(Vector2(0, 0.8 if absf(difference) < 0.8 and not blocked else 0.0), turn + (0.7 if blocked else 0.0), delta)


func _update_visibility(delta: float) -> void:
	var any_seen := false
	for hider in actors:
		if hider.team != 0:
			continue
		hider.seen = false
		if not is_preparing():
			for seeker in actors:
				if seeker.team == 1 and seeker.can_see(hider):
					hider.seen = true
		any_seen = any_seen or hider.seen
	if not is_preparing():
		if any_seen:
			visible_seconds += delta
			team_return -= delta
		else:
			hidden_seconds += delta
			team_return += delta


func _process(_delta: float) -> void:
	hud.update_match(self)


func _notice(text: String) -> void:
	message = text
	message_remaining = 4.0


func _run_smoke() -> void:
	# Scene-level physics checks use actual ray queries and rigid-body frames.
	automatic_players = false
	await get_tree().physics_frame
	await get_tree().physics_frame
	var hider: CharacterBody3D = actors[0]
	var seeker: CharacterBody3D = actors[2]
	var box: RigidBody3D = boxes[0]
	if not _check(actors.size() == 4 and boxes.size() == 4, "four players and boxes"):
		return
	if not _check(not can_control(seeker) and can_control(hider), "preparation freezes seekers"):
		return
	hider.global_position = Vector3(0, 0.65, -7)
	seeker.global_position = Vector3(0, 0.65, -3)
	seeker.rotation.y = 0.0
	box.freeze = true
	box.global_position = Vector3(0, 0.8, -5)
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not _check(not seeker.can_see(hider), "box occludes vision"):
		return
	box.global_position = Vector3(3, 0.8, -5)
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not _check(seeker.can_see(hider), "unobstructed frontal sight"):
		return
	seeker.rotation.y = PI
	if not _check(not seeker.can_see(hider), "rear targets are hidden"):
		return
	box.freeze = false
	if not _check(box.grab(hider) and not box.grab(seeker), "exclusive grabbing"):
		return
	if not _check(box.toggle_lock(hider) and box.freeze and hider.held_box == null, "locking releases and freezes box"):
		return
	if not _check(not box.toggle_lock(seeker) and box.locked_team == 0, "opponents cannot unlock"):
		return
	if not _check(box.toggle_lock(hider) and not box.freeze, "own team unlocks"):
		return
	elapsed = preparation_seconds + 1.0
	if not _check(can_control(seeker), "seekers activate after preparation"):
		return
	reset_round()
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not _check(box.locked_team == -1 and box.holder == null and box.position.distance_to(box.spawn.origin) < 0.1, "reset restores boxes and ownership"):
		return
	print("Hide-and-seek scene smoke passed.")
	get_tree().quit(0)


func _check(condition: bool, description: String) -> bool:
	if not condition:
		push_error("Hide-and-seek smoke failed: " + description)
		get_tree().quit(1)
	return condition
