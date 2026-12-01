# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends CharacterBody3D

@export var speed := 5.0
@export var jump_speed := 6.0
@export var gravity := 18.0
@export_range(1.0, 60.0) var walkable_slope_degrees := 46.0
@export_range(0.05, 0.5) var ground_snap_distance := 0.25
@export_range(1.0, 12.0) var obstacle_range := 6.0
@export var visual_smoothing := true
@export_range(1.0, 30.0) var visual_turn_response := 14.0

const STEP_SECONDS := 1.0 / 30.0
var last_action := 0
var last_horizontal_motion := 0.0
var _visual_from := Vector3.ZERO
var _visual_to := Vector3.ZERO
var _visual_elapsed := 0.0
var _visual_offset := Vector3.ZERO
var _role_offset := Vector3.ZERO
var _target_yaw := 0.0

@onready var _visual: MeshInstance3D = $Visual
@onready var _role: Label3D = $Role


func _ready() -> void:
	# Render proxies stay independent of the body that advances in RL steps.
	# Keep the existing child paths/material overrides and authored offsets.
	_visual_offset = _visual.global_position - global_position
	_role_offset = _role.global_position - global_position
	for node in [_visual, _role]:
		var pose: Transform3D = node.global_transform
		node.top_level = true
		node.global_transform = pose
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_target_yaw = _visual.global_rotation.y
	_snap_presentation()
	set_process(DisplayServer.get_name() != "headless")


func _process(delta: float) -> void:
	_visual_elapsed = minf(_visual_elapsed + delta, STEP_SECONDS)
	var weight := _visual_elapsed / STEP_SECONDS if visual_smoothing else 1.0
	var rendered_position := _visual_from.lerp(_visual_to, weight)
	_visual.global_position = rendered_position + _visual_offset
	_role.global_position = rendered_position + _role_offset
	var turn_weight := 1.0 - exp(-visual_turn_response * delta) if visual_smoothing else 1.0
	_visual.rotation.y = lerp_angle(_visual.rotation.y, _target_yaw, turn_weight)


func _snap_presentation() -> void:
	_visual_from = global_position
	_visual_to = global_position
	_visual_elapsed = STEP_SECONDS
	_visual.global_position = global_position + _visual_offset
	_role.global_position = global_position + _role_offset
	_visual.rotation.y = _target_yaw
	_visual.reset_physics_interpolation()
	_role.reset_physics_interpolation()


func grounded() -> bool:
	return floor_normal() != Vector3.ZERO


func floor_normal() -> Vector3:
	var contact := KinematicCollision3D.new()
	if test_move(global_transform, Vector3.DOWN * 0.12, contact):
		var normal := contact.get_normal()
		if normal.dot(Vector3.UP) >= cos(deg_to_rad(walkable_slope_degrees)):
			return normal
	return Vector3.ZERO


# Advance exactly once per RL action, independent of rendering/physics FPS.
# Players collide with the arena (layer 1), but ignore each other (layer 2).
func advance(action: int) -> void:
	last_action = action
	var before := global_position
	var direction := Vector3.ZERO
	match action % 5:
		1: direction = Vector3.RIGHT
		2: direction = Vector3.LEFT
		3: direction = Vector3.BACK
		4: direction = Vector3.FORWARD
	var normal := floor_normal()
	var on_floor := normal != Vector3.ZERO
	var jumping := on_floor and action >= 5
	if on_floor and not jumping:
		velocity = direction.slide(normal).normalized() * speed
	else:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	if jumping:
		velocity.y = jump_speed
	velocity.y -= gravity * STEP_SECONDS
	var motion := velocity * STEP_SECONDS
	for _slide in range(4):
		var collision := move_and_collide(motion)
		if collision == null:
			break
		var hit_normal := collision.get_normal()
		if hit_normal.y > 0.001 and hit_normal.y < cos(deg_to_rad(walkable_slope_degrees)):
			# Steep slopes behave like walls instead of lifting the player upwards.
			var wall_normal := Vector3(hit_normal.x, 0, hit_normal.z).normalized()
			motion = collision.get_remainder().slide(wall_normal)
			motion.y = minf(motion.y, 0.0)
			velocity = velocity.slide(wall_normal)
			velocity.y = minf(velocity.y, 0.0)
		else:
			motion = collision.get_remainder().slide(hit_normal)
			velocity = velocity.slide(hit_normal)
	if on_floor and not jumping:
		move_and_collide(Vector3.DOWN * ground_snap_distance)
	if direction != Vector3.ZERO:
		_target_yaw = atan2(direction.x, direction.z)
	_visual_from = _visual.global_position - _visual_offset
	_visual_to = global_position
	_visual_elapsed = 0.0
	if not visual_smoothing or not is_processing():
		_snap_presentation()
	last_horizontal_motion = Vector2(global_position.x - before.x, global_position.z - before.z).length()


# Eight world-space directions, starting at +X and rotating towards +Z.
# Two horizontal rings distinguish low ramps/boxes from body-height walls.
# Downward probes report terrain relative to the current feet, or -1 for a drop.
func sense_terrain() -> PackedFloat32Array:
	var values := PackedFloat32Array()
	for height in [-0.35, 0.45]:
		for index in range(8):
			var angle := index * TAU / 8.0
			var direction := Vector3(cos(angle), 0, sin(angle))
			var origin: Vector3 = global_position + Vector3.UP * float(height)
			var hit := _ray(origin, origin + direction * obstacle_range)
			values.append(clampf(origin.distance_to(hit["position"]) / obstacle_range, 0.0, 1.0) if not hit.is_empty() else 1.0)
	for index in range(8):
		var angle := index * TAU / 8.0
		var ahead := global_position + Vector3(cos(angle), 0, sin(angle)) * 1.25
		var hit := _ray(ahead + Vector3.UP, ahead + Vector3.DOWN * 4.0)
		values.append(clampf((hit["position"].y - (global_position.y - 0.8)) / 3.0, -1, 1) if not hit.is_empty() else -1.0)
	return values


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(
		PhysicsRayQueryParameters3D.create(from, to, 1)
	)


func place(at: Vector3) -> void:
	global_position = at
	velocity = Vector3.ZERO
	last_action = 0
	last_horizontal_motion = 0.0
	reset_physics_interpolation()
	_snap_presentation()
