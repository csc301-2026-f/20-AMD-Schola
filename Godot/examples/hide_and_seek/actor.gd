# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends CharacterBody3D

@export_enum("Hider", "Seeker") var team: int = 0
@export var display_name := "Hider 1"
@export var speed := 3.6
@export var turn_speed := 2.4
@export_range(30, 150) var field_of_view := 100.0
@export var sight_range := 12.0
@export var grab_range := 2.4

var held_box: RigidBody3D
var spawn: Transform3D
var seen := false
var selected := false
var vision_enabled := true
var lidar_enabled := false
var cone: MeshInstance3D
var rays: MeshInstance3D
var training_world: RefCounted


func _ready() -> void:
	spawn = transform
	var color := Color("35b9e8") if team == 0 else Color("f07867")
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.5
	$Visual.material_override = material
	$Head.material_override = material
	$Name.text = display_name
	$Name.modulate = color.lightened(0.25)
	cone = MeshInstance3D.new()
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cone.top_level = true
	add_child(cone)
	rays = MeshInstance3D.new()
	rays.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rays.top_level = true
	add_child(rays)
	cone.material_override = _line_material(Color(color, 0.14), true)
	rays.material_override = _line_material(Color(color, 0.6), false)


func _line_material(color: Color, transparent: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if transparent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material


func move_actor(direction: Vector2, turn: float, delta: float) -> void:
	rotate_y(turn * turn_speed * delta)
	var world := global_basis * Vector3(direction.x, 0, -direction.y)
	velocity.x = world.x * speed
	velocity.z = world.z * speed
	velocity.y = -1.0 if is_on_floor() else velocity.y - 20.0 * delta
	move_and_slide()
	# CharacterBody3D does not automatically push rigid bodies.
	for index in get_slide_collision_count():
		var contact := get_slide_collision(index)
		var body := contact.get_collider() as RigidBody3D
		if body != null and not body.freeze:
			body.apply_central_force(-contact.get_normal() * 32.0)


func forward() -> Vector3:
	return -global_basis.z


func training_move(direction: Vector2, turn: float, delta: float) -> void:
	# Explicit swept movement; no engine physics frame is needed per decision.
	rotate_y(turn * turn_speed * delta)
	var world := global_basis * Vector3(direction.x, 0, -direction.y)
	velocity = world * speed
	var before := global_position
	training_world.move_body(self, velocity * delta, RID(), true)
	velocity = (global_position - before) / delta
	force_update_transform()


func ray_to(point: Vector3, mask: int = 5) -> Dictionary:
	if training_world != null:
		return training_world.raycast(global_position + Vector3.UP * 0.25, point, mask, get_rid())
	var query := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.25, point, mask, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query)


func can_see(target: Node3D) -> bool:
	var relative := target.global_position - global_position
	if relative.length() > sight_range or relative.length_squared() < 0.001:
		return false
	if forward().dot(relative.normalized()) < cos(deg_to_rad(field_of_view * 0.5)):
		return false
	var hit := ray_to(target.global_position + Vector3.UP * 0.25)
	return hit.is_empty() or hit.get("collider") == target


func update_sensing() -> void:
	cone.visible = vision_enabled
	rays.visible = lidar_enabled and selected
	$Selection.visible = selected
	$Name.text = display_name + ("  • SEEN" if seen else "")
	if not vision_enabled and not rays.visible:
		return
	var fan := ImmediateMesh.new()
	var lines := ImmediateMesh.new()
	var origin := Vector3(global_position.x, 0.035, global_position.z)
	if vision_enabled:
		fan.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for index in 24:
			var ends: Array[Vector3] = []
			for edge in [index, index + 1]:
				var angle := deg_to_rad(-field_of_view * 0.5 + field_of_view * edge / 24.0)
				var endpoint := global_position + forward().rotated(Vector3.UP, angle) * sight_range
				var hit := ray_to(endpoint + Vector3.UP * 0.25)
				var point: Vector3 = hit.get("position", endpoint)
				ends.append(Vector3(point.x, 0.035, point.z))
			fan.surface_add_vertex(origin)
			fan.surface_add_vertex(ends[0])
			fan.surface_add_vertex(ends[1])
		fan.surface_end()
		cone.mesh = fan
	if rays.visible:
		lines.surface_begin(Mesh.PRIMITIVE_LINES)
		for index in 24:
			var endpoint := global_position + Vector3.FORWARD.rotated(Vector3.UP, TAU * index / 24.0) * 5.0
			var hit := ray_to(endpoint + Vector3.UP * 0.25, 7)
			var point: Vector3 = hit.get("position", endpoint)
			lines.surface_add_vertex(global_position + Vector3.UP * 0.25)
			lines.surface_add_vertex(point)
		lines.surface_end()
		rays.mesh = lines


func reset_actor() -> void:
	transform = spawn
	velocity = Vector3.ZERO
	held_box = null
	seen = false
	reset_physics_interpolation()
