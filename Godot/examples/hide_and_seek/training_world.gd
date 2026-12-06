# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends RefCounted

# The first training task is planar. Axis-aligned wall/box bounds and square
# player footprints are evaluated from scene transforms, without waiting for
# Godot's broadphase to synchronize. Learned playback uses this exact model.
const MARGIN := 0.003
var arena: Node3D


func _init(scene: Node3D) -> void:
	arena = scene


func bounds(body: Node3D) -> AABB:
	var collision: CollisionShape3D = body.get_node("Collision")
	var shape := collision.shape
	var size: Vector3
	if shape is BoxShape3D:
		size = shape.size * collision.global_basis.get_scale()
	else:
		size = Vector3(shape.radius * 2.0, shape.height, shape.radius * 2.0)
	return AABB(collision.global_position - size * 0.5, size)


func bodies(mask: int) -> Array:
	var result: Array = []
	if mask & 1:
		result.append_array(arena.get_node("Arena/Walls").get_children())
	if mask & 2:
		result.append_array(arena.actors)
	if mask & 4:
		result.append_array(arena.boxes)
	return result


func raycast(start: Vector3, end: Vector3, mask: int, exclude: RID) -> Dictionary:
	var nearest := start.distance_to(end) + 0.001
	var result := {}
	for body in bodies(mask):
		if body.get_rid() == exclude:
			continue
		var hit: Variant = bounds(body).intersects_segment(start, end)
		if hit is Vector3:
			var distance := start.distance_to(hit)
			if distance < nearest:
				nearest = distance
				result = {"position": hit, "collider": body}
	return result


func move_body(body: Node3D, motion: Vector3, exclude := RID(), push := false) -> void:
	var half := bounds(body).size * 0.5
	for axis in [0, 2]:
		var other_axis: int = 2 if axis == 0 else 0
		var travel: float = motion[axis]
		if absf(travel) < 0.000001:
			continue
		for obstacle in bodies(7):
			if obstacle == body or obstacle.get_rid() == exclude:
				continue
			var rect := bounds(obstacle)
			if body.global_position[other_axis] + half[other_axis] <= rect.position[other_axis] + MARGIN or body.global_position[other_axis] - half[other_axis] >= rect.end[other_axis] - MARGIN:
				continue
			var gap: float = rect.position[axis] - half[axis] - body.global_position[axis] if travel > 0 else body.global_position[axis] - half[axis] - rect.end[axis]
			if gap < -MARGIN or absf(travel) <= gap - MARGIN:
				continue
			if push and obstacle is RigidBody3D and obstacle.locked_team < 0:
				var movement := Vector3.ZERO
				movement[axis] = travel
				move_body(obstacle, movement, body.get_rid())
				rect = bounds(obstacle)
				gap = rect.position[axis] - half[axis] - body.global_position[axis] if travel > 0 else body.global_position[axis] - half[axis] - rect.end[axis]
			travel = signf(travel) * minf(absf(travel), maxf(0.0, gap - MARGIN))
		var position_value := body.global_position
		position_value[axis] += travel
		body.global_position = position_value
	body.force_update_transform()
