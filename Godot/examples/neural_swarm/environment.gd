# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends ScholaEnvironment

const Simulation := preload("res://examples/neural_swarm/simulation.gd")
const ArenaAgent := preload("res://examples/neural_swarm/agent.gd")
var simulation := Simulation.new()
var pending_actions := {}
@export var scripted_red := false
var randomize_sides := false


func _ready() -> void:
	var arguments := OS.get_cmdline_user_args()
	if "--arena-opponent=policy" in arguments:
		scripted_red = false
	randomize_sides = "--arena-randomize-sides" in arguments
	for index in range(8):
		var agent := ArenaAgent.new()
		agent.name = "Agent%d" % index
		agent.agent_id = "agent_%d" % index
		agent.agent_type = "swarm"
		agent.body_id = index
		add_child(agent)
	simulation.reset(0)


func _reset_episode(seed_value: Variant, options: Dictionary) -> void:
	pending_actions.clear()
	if seed_value != null:
		get_rng().seed = int(seed_value)
	var layout_seed := get_rng().randi()
	var mirror := randomize_sides and get_rng().randf() < 0.5
	# Schola's reset options cross the shared wire contract as strings.
	if options.has("mirror"):
		mirror = str(options["mirror"]).to_lower() in ["true", "1"]
	simulation.reset(layout_seed, mirror)


func resolve_step() -> void:
	# Schola invokes all _act hooks before the first _observe. Reset has no actions.
	if pending_actions.size() == 8:
		if scripted_red:
			var baseline := simulation.scripted_actions()
			for body in simulation.living(1):
				pending_actions[body.id] = baseline[body.id]
		simulation.step(pending_actions)
		pending_actions.clear()


func _get_step_result(agent: ScholaAgent) -> Dictionary:
	var body: Dictionary = simulation.agents[agent.body_id]
	# Keep dead agents as absorbing states so all eight receive the team outcome.
	return {
		"reward": simulation.rewards[body.team],
		"terminated": simulation.done and simulation.winner != -1 or (
			simulation.done and simulation.living().is_empty()),
		"truncated": simulation.done and simulation.winner == -1 and not simulation.living().is_empty(),
		"info": {"alive": str(body.alive), "winner": str(simulation.winner),
			"mirrored": str(simulation.mirrored),
			"blue_health": str(simulation.team_health(0)),
			"red_health": str(simulation.team_health(1))},
	}
