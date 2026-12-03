# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends RefCounted

const ARENA := Vector2(880, 400)
const DT := 0.1
const STEP_LIMIT := 600
const BASE_HEALTH := 100.0
const BASE_DAMAGE := 12.0
const ATTACK_REACH := 14.0
const COOLDOWN := 5
const MIN_MASS := 0.25
const MAX_TEAM_SIZE := 16
const SENSE_RADIUS := 220.0
const NEIGHBOUR_SLOTS := 4
const OBSERVATION_SIZE := 10 + 2 * NEIGHBOUR_SLOTS * 7
const DIRECTIONS := [
	Vector2.ZERO, Vector2.RIGHT, Vector2(0.70710678, 0.70710678), Vector2.DOWN,
	Vector2(-0.70710678, 0.70710678), Vector2.LEFT, Vector2(-0.70710678, -0.70710678),
	Vector2.UP, Vector2(0.70710678, -0.70710678),
]

var agents: Array[Dictionary] = []
var events: Array[Dictionary] = []
var step_count := 0
var done := false
var winner := -1
var splitting_enabled := false
var rewards := [0.0, 0.0]
var _next_id := 0
var mirrored := false


func reset(seed_value: int = 0, mirror: bool = false) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	agents.clear()
	events.clear()
	step_count = 0
	done = false
	winner = -1
	rewards = [0.0, 0.0]
	_next_id = 0
	mirrored = mirror
	for team in range(2):
		for index in range(4):
			var y := 65.0 + index * 90.0 + rng.randf_range(-12, 12)
			var x := 120.0 if team == 0 else ARENA.x - 120.0
			_spawn(team, Vector2(ARENA.x - x if mirrored else x, y))


func forward_sign(team: int) -> float:
	return (1.0 if team == 0 else -1.0) * (-1.0 if mirrored else 1.0)


func _spawn(team: int, position: Vector2, mass: float = 1.0,
		health: float = BASE_HEALTH, damage: float = BASE_DAMAGE,
		parent: int = -1, cooldown: int = 0) -> Dictionary:
	var agent := {
		"id": _next_id, "team": team, "parent": parent, "position": position,
		"mass": mass, "health": health, "damage": damage, "cooldown": cooldown,
		"alive": true,
	}
	_next_id += 1
	agents.append(agent)
	return agent


func radius(agent: Dictionary) -> float:
	return 12.0 * sqrt(agent.mass)


func speed(agent: Dictionary) -> float:
	return minf(180.0, 90.0 / sqrt(agent.mass))


func living(team: int = -1) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for agent in agents:
		if agent.alive and (team == -1 or agent.team == team):
			result.append(agent)
	return result


func team_health(team: int) -> float:
	var total := 0.0
	for agent in living(team):
		total += agent.health
	return total


func step(actions: Dictionary) -> void:
	if done:
		return
	events.clear()
	var before := [team_health(0), team_health(1)]
	var actors := living()
	actors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.id < b.id)
	for agent in actors:
		agent.cooldown = maxi(0, agent.cooldown - 1)
	# Substeps prevent the fastest minimum-size agents crossing through a blocker.
	for substep in range(4):
		for agent in actors:
			var action: Variant = actions.get(agent.id, [0, 0, 0])
			var direction: Vector2 = DIRECTIONS[clampi(int(action[0]), 0, 8)]
			direction.x *= forward_sign(agent.team)
			agent.position += direction * speed(agent) * DT / 4.0
		_resolve_collisions(actors)
	var damage_by_id := {}
	for agent in actors:
		var action: Variant = actions.get(agent.id, [0, 0, 0])
		if int(action[1]) == 0 or agent.cooldown > 0:
			continue
		var target := nearest_enemy(agent, true)
		if target.is_empty():
			continue
		damage_by_id[target.id] = damage_by_id.get(target.id, 0.0) + agent.damage
		agent.cooldown = COOLDOWN
		events.append({"kind": "attack", "source": agent.id, "target": target.id,
			"from": agent.position, "to": target.position, "damage": agent.damage})
	# Every attack is selected before any damage is applied.
	for agent in actors:
		agent.health = maxf(0.0, agent.health - damage_by_id.get(agent.id, 0.0))
		if agent.health <= 0.0:
			agent.alive = false
			events.append({"kind": "death", "id": agent.id})
	if splitting_enabled:
		for agent in actors:
			var action: Variant = actions.get(agent.id, [0, 0, 0])
			if agent.alive and int(action[2]) != 0:
				_try_split(agent)
	step_count += 1
	var after := [team_health(0), team_health(1)]
	var differential: float = ((before[1] - after[1]) - (before[0] - after[0])) / 400.0
	rewards = [0.1 * differential, -0.1 * differential]
	if after[0] <= 0.0 or after[1] <= 0.0:
		done = true
		winner = -1 if after[0] == after[1] else (0 if after[0] > after[1] else 1)
	elif step_count >= STEP_LIMIT:
		done = true
		winner = -1
	if done and winner != -1:
		rewards[winner] += 1.0
		rewards[1 - winner] -= 1.0


func _clamp_position(position: Vector2, body_radius: float) -> Vector2:
	return position.clamp(Vector2.ONE * body_radius, ARENA - Vector2.ONE * body_radius)


func _resolve_collisions(actors: Array[Dictionary]) -> void:
	for iteration in range(4):
		for agent in actors:
			agent.position = _clamp_position(agent.position, radius(agent))
		for i in range(actors.size()):
			for j in range(i + 1, actors.size()):
				var a := actors[i]
				var b := actors[j]
				var offset: Vector2 = b.position - a.position
				var overlap := radius(a) + radius(b) - offset.length()
				if overlap <= 0.0:
					continue
				var normal := offset.normalized() if offset.length() > 0.0001 else Vector2.RIGHT
				a.position -= normal * overlap * b.mass / (a.mass + b.mass)
				b.position += normal * overlap * a.mass / (a.mass + b.mass)
	for agent in actors:
		agent.position = _clamp_position(agent.position, radius(agent))


func nearest_enemy(agent: Dictionary, in_attack_range: bool = false) -> Dictionary:
	var best: Dictionary = {}
	var distance := INF
	for candidate in living(1 - agent.team):
		var gap: float = agent.position.distance_to(candidate.position) - radius(agent) - radius(candidate)
		if in_attack_range and gap > ATTACK_REACH:
			continue
		if gap < distance or (is_equal_approx(gap, distance) and candidate.id < best.get("id", 2147483647)):
			best = candidate
			distance = gap
	return best


func _try_split(agent: Dictionary) -> bool:
	if agent.mass / 2.0 < MIN_MASS or living(agent.team).size() >= MAX_TEAM_SIZE:
		return false
	var child_radius := 12.0 * sqrt(agent.mass / 2.0)
	for direction in [Vector2.UP, Vector2.RIGHT, Vector2(1, 1).normalized(), Vector2(1, -1).normalized()]:
		var positions := [agent.position + direction * (child_radius + 0.5),
			agent.position - direction * (child_radius + 0.5)]
		var clear := true
		for position: Vector2 in positions:
			if not position.is_equal_approx(_clamp_position(position, child_radius)):
				clear = false
			for other in living():
				if other.id != agent.id and position.distance_to(other.position) < child_radius + radius(other):
					clear = false
		if not clear:
			continue
		agent.alive = false
		var children: Array[int] = []
		for position: Vector2 in positions:
			var child := _spawn(agent.team, position, agent.mass / 2.0,
				agent.health / 2.0, agent.damage / 2.0, agent.id, agent.cooldown)
			children.append(child.id)
		events.append({"kind": "split", "parent": agent.id, "children": children})
		return true
	return false


func scripted_actions(split: bool = false) -> Dictionary:
	var actions := {}
	for agent in living():
		var target := nearest_enemy(agent)
		var movement := 0
		if not target.is_empty():
			var offset: Vector2 = target.position - agent.position
			offset.x *= forward_sign(agent.team)
			var alignment := -INF
			for index in range(1, DIRECTIONS.size()):
				var score: float = DIRECTIONS[index].dot(offset.normalized())
				if score > alignment:
					alignment = score
					movement = index
		actions[agent.id] = [movement, 1, int(split)]
	return actions


func observe(agent: Dictionary) -> PackedFloat32Array:
	var output := PackedFloat32Array()
	output.resize(OBSERVATION_SIZE)
	if not agent.alive:
		return output
	var facing := forward_sign(agent.team)
	var position: Vector2 = agent.position
	var forward_wall: float = ARENA.x - position.x if facing > 0 else position.x
	var rear_wall: float = position.x if facing > 0 else ARENA.x - position.x
	var own := [1.0, agent.health / (BASE_HEALTH * agent.mass), agent.mass,
		agent.damage / BASE_DAMAGE, float(agent.cooldown) / COOLDOWN,
		forward_wall / ARENA.x, rear_wall / ARENA.x,
		position.y / ARENA.y, (ARENA.y - position.y) / ARENA.y,
		float(step_count) / STEP_LIMIT]
	for index in range(own.size()):
		output[index] = own[index]
	for category in range(2):
		var neighbours: Array[Dictionary] = []
		for other in living(agent.team if category == 0 else 1 - agent.team):
			if other.id != agent.id and position.distance_to(other.position) <= SENSE_RADIUS:
				neighbours.append(other)
		neighbours.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var da := position.distance_squared_to(a.position)
			var db := position.distance_squared_to(b.position)
			return a.id < b.id if is_equal_approx(da, db) else da < db)
		for slot in range(mini(NEIGHBOUR_SLOTS, neighbours.size())):
			var other := neighbours[slot]
			var offset: Vector2 = other.position - position
			var values := [1.0, facing * offset.x / SENSE_RADIUS, offset.y / SENSE_RADIUS,
				other.health / (BASE_HEALTH * other.mass), other.mass,
				other.damage / BASE_DAMAGE, radius(other) / 12.0]
			for feature in range(7):
				output[10 + category * NEIGHBOUR_SLOTS * 7 + slot * 7 + feature] = values[feature]
	return output
