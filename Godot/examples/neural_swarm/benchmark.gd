# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends SceneTree

const Simulation := preload("res://examples/neural_swarm/simulation.gd")


func _initialize() -> void:
	for split in [false, true]:
		var started := Time.get_ticks_usec()
		var steps := 0
		var transitions := 0
		var wins := [0, 0]
		var draws := 0
		for seed_value in range(20):
			var simulation := Simulation.new()
			simulation.splitting_enabled = split
			simulation.reset(seed_value)
			while not simulation.done:
				transitions += simulation.living().size()
				simulation.step(simulation.scripted_actions(split))
				steps += 1
			if simulation.winner == -1:
				draws += 1
			else:
				wins[simulation.winner] += 1
		var seconds := float(Time.get_ticks_usec() - started) / 1000000.0
		print(JSON.stringify({"kind": "mechanics_only_no_transport_or_learning",
			"split": split, "matches": 20, "seconds": seconds, "arena_steps": steps,
			"living_agent_transitions": transitions, "arena_steps_per_second": steps / seconds,
			"blue_wins": wins[0], "red_wins": wins[1], "draws": draws}))
	quit()
