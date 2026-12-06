# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.

# Walkers start in the middle of a short line, with a pit at 0 and a goal at 6.
# A walker that falls, reaches the goal or runs out of time leaves the episode,
# and its ID stays retired until reset. New walkers join with the next declared
# ID, walker_2, walker_3 and so on, up to `capacity`:
#
# - Waves (default): a new walker joins every `spawn_interval` steps.
# - `respawn_on_finish`: a walker joins in the same step another one finishes.
#
# This is a dynamic training population. _get_possible_agents() declares every
# ID the episode can use, and the episode ends once every walker that took part
# has finished. All walkers share the "walker" agent type, so RLlib trains one
# policy for all of them. See README.md for the RLlib limitation that affects
# `respawn_on_finish`.
extends ScholaEnvironment

const Walker := preload("res://examples/respawn/walker.gd")
const GOAL_REWARD := 1.0
const FALL_REWARD := -1.0
const STEP_COST := 0.01

@export var capacity := 6
@export var initial_walkers := 1
## Steps between new walkers. 0 turns waves off.
@export var spawn_interval := 2
## Replace each walker that finishes in the same step.
@export var respawn_on_finish := false
@export var max_age := 20

# Counted since the scene started, for checks and debugging.
var births := 0
var falls := 0
var goals := 0
var timeouts := 0

var _templates: Array[ScholaAgent] = []
var _next_walker := 1
var _last_wave_step := -1
var _observation_space := ScholaDiscreteSpace.new()
var _action_space := ScholaDiscreteSpace.new()


func _init() -> void:
	_observation_space.n = Walker.LAST + 1
	_action_space.n = 3


func _ready() -> void:
	# Definition templates for every possible ID. They stay outside the tree,
	# so they never take part in an episode.
	for index in range(1, capacity + 1):
		_templates.append(_make_walker(index))


func _exit_tree() -> void:
	for template in _templates:
		template.free()
	_templates.clear()


func _get_possible_agents() -> Array[ScholaAgent]:
	return _templates


func _reset_episode(_seed: Variant, _options: Dictionary) -> void:
	for walker in get_agents():
		remove_child(walker)
		walker.queue_free()
	_next_walker = 1
	_last_wave_step = -1
	for i in range(initial_walkers):
		_spawn()


func _get_step_result(agent: ScholaAgent) -> Dictionary:
	_spawn_wave()
	var walker := agent as Walker
	var fell := walker.fell()
	var reached_goal := walker.reached_goal()
	var timed_out := not fell and not reached_goal and walker.age >= max_age
	var reward := (walker.position - walker.previous_position) * 0.1 - STEP_COST
	if reached_goal:
		reward += GOAL_REWARD
		goals += 1
	elif fell:
		reward += FALL_REWARD
		falls += 1
	elif timed_out:
		timeouts += 1
	if fell or reached_goal or timed_out:
		# The result is already collected, so removing the node keeps it.
		walker.queue_free()
		if respawn_on_finish:
			_spawn()
	return {
		"reward": reward,
		"terminated": fell or reached_goal,
		"truncated": timed_out,
		"info": {"agent": walker.agent_id, "position": str(walker.position)},
	}


# Called for every agent's result; spawns at most once per step.
func _spawn_wave() -> void:
	var step := get_episode_step()
	if spawn_interval <= 0 or step == _last_wave_step or (step + 1) % spawn_interval != 0:
		return
	_last_wave_step = step
	_spawn()


# Adds the walker with the next unused declared ID. A finished ID stays retired
# until reset, so a new walker always takes a new one.
func _spawn() -> void:
	if _next_walker > capacity:
		return
	var walker := _make_walker(_next_walker)
	_next_walker += 1
	births += 1
	add_child(walker)


func _make_walker(index: int) -> ScholaAgent:
	var walker := Walker.new()
	walker.name = "Walker%d" % index
	walker.agent_id = "walker_%d" % index
	walker.agent_type = "walker"
	walker.observation_space = _observation_space
	walker.action_space = _action_space
	return walker
