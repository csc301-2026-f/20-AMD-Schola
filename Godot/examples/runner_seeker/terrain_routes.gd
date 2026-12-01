# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends RefCounted

# Static, capsule-clear terrain graph. Used by the fixed training opponent and
# reward shaping, never to choose a learned policy's actions or observations.
var graph := AStar3D.new()


func build(body: CharacterBody3D) -> void:
	var space := body.get_world_3d().direct_space_state
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.35
	capsule.height = 1.6
	for x in range(-9, 10):
		for z in range(-9, 10):
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, 6, z), Vector3(x, -1, z), 1))
			if hit.is_empty() or hit["normal"].y < 0.69: continue
			var point: Vector3 = hit["position"] + Vector3.UP * 0.86
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = capsule
			query.transform = Transform3D(Basis.IDENTITY, point)
			query.collision_mask = 1
			if not space.intersect_shape(query, 1).is_empty(): continue
			graph.add_point(_id(x, z), point)
	for x in range(-9, 10):
		for z in range(-9, 10):
			var source := _id(x, z)
			if not graph.has_point(source): continue
			for offset in [Vector2i(1, 0), Vector2i(0, 1)]:
				var other_x: int = x + offset.x
				var other_z: int = z + offset.y
				if other_x > 9 or other_z > 9: continue
				var destination := _id(other_x, other_z)
				if not graph.has_point(destination): continue
				var a := graph.get_point_position(source)
				var b := graph.get_point_position(destination)
				if absf(a.y - b.y) > 0.8: continue
				var query := PhysicsShapeQueryParameters3D.new()
				query.shape = capsule
				query.transform = Transform3D(Basis.IDENTITY, a)
				query.motion = b - a
				query.collision_mask = 1
				var fraction := space.cast_motion(query)
				if fraction[0] >= 0.99:
					graph.connect_points(source, destination)


func _id(x: int, z: int) -> int:
	return (x + 9) * 19 + z + 9


func path(from: Vector3, to: Vector3) -> PackedVector3Array:
	if graph.get_point_count() == 0: return PackedVector3Array()
	return graph.get_point_path(graph.get_closest_point(from), graph.get_closest_point(to))


func distance(from: Vector3, to: Vector3) -> float:
	var points := path(from, to)
	if points.is_empty(): return from.distance_to(to) + 20.0
	var total := from.distance_to(points[0]) + to.distance_to(points[-1])
	for index in range(1, points.size()): total += points[index - 1].distance_to(points[index])
	return total


func action(from: Vector3, to: Vector3) -> int:
	var points := path(from, to)
	var target := to
	if points.size() > 1: target = points[1]
	var direction := target - from
	if absf(direction.x) > absf(direction.z): return 1 if direction.x > 0 else 2
	return 3 if direction.z > 0 else 4


func escape_goal(from: Vector3, pursuer: Vector3, speed: float, pursuer_speed: float) -> Vector3:
	var best := from
	var best_score := -INF
	for candidate in [Vector3(-8, 0.86, -8), Vector3(0, 0.86, -8), Vector3(8, 0.86, -8), Vector3(8, 0.86, 0), Vector3(8, 0.86, 8), Vector3(0, 0.86, 8), Vector3(-8, 0.86, 8), Vector3(-8, 0.86, 0)]:
		if from.distance_to(candidate) < 2: continue
		var points := path(from, candidate)
		if points.is_empty(): continue
		var travel := from.distance_to(points[0])
		var safety := INF
		for index in range(1, points.size()):
			travel += points[index - 1].distance_to(points[index])
			var margin := distance(pursuer, points[index]) / maxf(pursuer_speed, 0.1) - travel / maxf(speed, 0.1)
			safety = minf(safety, margin)
		var score := safety + distance(pursuer, candidate) * 0.05
		if safety < 0.3: score -= 10.0
		if score > best_score:
			best_score = score
			best = candidate
	return best
