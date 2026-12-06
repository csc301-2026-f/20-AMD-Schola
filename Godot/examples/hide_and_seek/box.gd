# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends RigidBody3D

var locked_team := -1
var holder: CharacterBody3D
var spawn: Transform3D
var training_mode := false
var training_velocity := Vector3.ZERO
var training_world: RefCounted


func _ready() -> void:
	spawn = transform
	update_appearance()


func _physics_process(_delta: float) -> void:
	if training_mode:
		return
	if not is_instance_valid(holder):
		holder = null
		return
	var target: Vector3 = holder.global_position + holder.forward() * 1.7
	target.y = global_position.y
	var displacement := target - global_position
	# A spring moves a physical box; it cannot teleport through a wall.
	apply_central_force((displacement * 95.0 - linear_velocity * 22.0).limit_length(180.0))
	if displacement.length() > 3.2:
		release()


func grab(actor: CharacterBody3D) -> bool:
	if locked_team >= 0 or is_instance_valid(holder):
		return false
	holder = actor
	actor.held_box = self
	sleeping = false
	update_appearance()
	return true


func release() -> void:
	if is_instance_valid(holder):
		holder.held_box = null
	holder = null
	update_appearance()


func toggle_lock(actor: CharacterBody3D) -> bool:
	if locked_team >= 0:
		if locked_team != actor.team:
			return false
		locked_team = -1
		freeze = training_mode
		sleeping = false
	else:
		if is_instance_valid(holder) and holder != actor:
			return false
		release()
		locked_team = actor.team
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		freeze = true
	update_appearance()
	return true


func update_appearance() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("edbf40") if locked_team < 0 else (Color("35b9e8") if locked_team == 0 else Color("f07867"))
	material.roughness = 0.65
	$Mesh.material_override = material
	$Status.text = ("HIDERS · LOCKED" if locked_team == 0 else "SEEKERS · LOCKED") if locked_team >= 0 else ("GRABBED" if is_instance_valid(holder) else "")


func reset_box() -> void:
	release()
	locked_team = -1
	freeze = true
	transform = spawn
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	# Godot synchronizes this transform with the physics server before unfreezing.
	if not training_mode:
		set_deferred("freeze", false)
	training_velocity = Vector3.ZERO
	reset_physics_interpolation()
	update_appearance()


func training_move(motion: Vector3, exclude: RID) -> void:
	if locked_team >= 0:
		return
	if training_world != null:
		training_world.move_body(self, motion, exclude)
		return
	var parameters := PhysicsTestMotionParameters3D.new()
	parameters.from = global_transform
	parameters.motion = Vector3(motion.x, 0, motion.z)
	parameters.exclude_bodies = [exclude]
	var result := PhysicsTestMotionResult3D.new()
	var collided := PhysicsServer3D.body_test_motion(get_rid(), parameters, result)
	global_position += result.get_travel() if collided else parameters.motion
	force_update_transform()


func training_drag(delta: float) -> void:
	training_velocity = Vector3.ZERO
	if not is_instance_valid(holder):
		return
	var target: Vector3 = holder.global_position + holder.forward() * 1.7
	var displacement := Vector3(target.x - global_position.x, 0, target.z - global_position.z)
	if displacement.length() > 3.2:
		release()
		return
	var before := global_position
	training_move(displacement.limit_length(5.0 * delta), holder.get_rid())
	training_velocity = (global_position - before) / delta
