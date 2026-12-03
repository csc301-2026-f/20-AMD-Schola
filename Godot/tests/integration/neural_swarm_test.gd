# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends GdUnitTestSuite

const Simulation := preload("res://examples/neural_swarm/simulation.gd")
const ArenaEnvironment := preload("res://examples/neural_swarm/environment.gd")


func _duel() -> RefCounted:
	var simulation := Simulation.new()
	simulation.reset(7)
	for agent in simulation.agents:
		agent.alive = agent.id in [0, 4]
	simulation.agents[0].position = Vector2(400, 200)
	simulation.agents[4].position = Vector2(425, 200)
	return simulation


func test_seeded_resets_reproduce_initial_state_and_scripted_outcome() -> void:
	var first := Simulation.new()
	var second := Simulation.new()
	first.reset(42)
	second.reset(42)
	assert_array(first.agents).is_equal(second.agents)
	second.reset(43)
	assert_bool(first.agents[0].position == second.agents[0].position).is_false()
	second.reset(42)
	for index in range(250):
		first.step(first.scripted_actions())
		second.step(second.scripted_actions())
	assert_array(first.agents).is_equal(second.agents)
	assert_int(first.winner).is_equal(second.winner)
	assert_bool(first.done).is_true()


func test_lethal_attacks_are_simultaneous_even_with_reversed_storage() -> void:
	for reverse_order in [false, true]:
		var simulation := _duel()
		simulation.agents[0].health = 10.0
		simulation.agents[4].health = 10.0
		if reverse_order:
			simulation.agents.reverse()
		simulation.step({0: [0, 1, 0], 4: [0, 1, 0]})
		assert_int(simulation.living().size()).is_equal(0)
		assert_bool(simulation.done).is_true()
		assert_int(simulation.winner).is_equal(-1)


func test_mirroring_preserves_local_observations_and_forward_movement() -> void:
	var normal := Simulation.new()
	var mirrored := Simulation.new()
	normal.reset(42)
	mirrored.reset(42, true)
	for index in range(8):
		var first := normal.observe(normal.agents[index])
		var second := mirrored.observe(mirrored.agents[index])
		for feature in range(first.size()):
			assert_float(first[feature]).is_equal_approx(second[feature], 0.00001)
	normal.step({0: [1, 0, 0], 4: [1, 0, 0]})
	mirrored.step({0: [1, 0, 0], 4: [1, 0, 0]})
	assert_float(normal.agents[0].position.x).is_equal(129.0)
	assert_float(mirrored.agents[0].position.x).is_equal(751.0)
	assert_float(normal.agents[4].position.x).is_equal(751.0)
	assert_float(mirrored.agents[4].position.x).is_equal(129.0)


func test_split_conserves_injured_health_mass_damage_and_cooldown() -> void:
	var simulation := Simulation.new()
	simulation.reset(2)
	simulation.splitting_enabled = true
	simulation.agents[0].health = 61.0
	simulation.agents[0].cooldown = 4
	simulation.step({0: [0, 0, 1]})
	assert_bool(simulation.agents[0].alive).is_false()
	assert_int(simulation.living(0).size()).is_equal(5)
	assert_float(simulation.team_health(0)).is_equal(361.0)
	for id in [8, 9]:
		assert_int(simulation.agents[id].parent).is_equal(0)
		assert_float(simulation.agents[id].mass).is_equal(0.5)
		assert_float(simulation.agents[id].health).is_equal(30.5)
		assert_float(simulation.agents[id].damage).is_equal(6.0)
		assert_int(simulation.agents[id].cooldown).is_equal(3)


func test_disabled_split_and_minimum_mass_limit_population() -> void:
	var simulation := Simulation.new()
	simulation.reset(2)
	simulation.step({0: [0, 0, 1]})
	assert_int(simulation.living(0).size()).is_equal(4)
	simulation.splitting_enabled = true
	for index in range(10):
		var actions := {}
		for agent in simulation.living():
			actions[agent.id] = [0, 0, 1]
		simulation.step(actions)
	assert_int(simulation.living(0).size()).is_equal(16)
	assert_int(simulation.living(1).size()).is_equal(16)
	assert_float(simulation.team_health(0)).is_equal(400.0)
	for agent in simulation.living():
		assert_float(agent.mass).is_equal(0.25)


func test_movement_stays_inside_walls_and_cannot_cross_a_blocker() -> void:
	var simulation := _duel()
	for index in range(20):
		simulation.step({0: [1, 0, 0], 4: [1, 0, 0]})
	assert_bool(simulation.agents[0].position.x < simulation.agents[4].position.x).is_true()
	assert_float(simulation.agents[0].position.distance_to(simulation.agents[4].position)).is_equal_approx(24.0, 0.01)
	simulation.agents[0].position = Vector2(12, 12)
	simulation.step({0: [6, 0, 0]})
	assert_vector(simulation.agents[0].position).is_equal(Vector2(12, 12))


func test_minimum_mass_cannot_split_even_when_population_has_room() -> void:
	var simulation := Simulation.new()
	simulation.reset(2)
	simulation.splitting_enabled = true
	simulation.agents[0].mass = 0.25
	simulation.agents[0].health = 25.0
	simulation.agents[0].damage = 3.0
	simulation.step({0: [0, 0, 1]})
	assert_bool(simulation.agents[0].alive).is_true()
	assert_int(simulation.living(0).size()).is_equal(4)


func test_local_observation_masks_unseen_enemies_and_dead_agents() -> void:
	var simulation := Simulation.new()
	simulation.reset(2)
	var observation := simulation.observe(simulation.agents[0])
	assert_int(observation.size()).is_equal(66)
	assert_float(observation[38]).is_equal(0.0)
	simulation.agents[4].position = simulation.agents[0].position + Vector2(50, 0)
	observation = simulation.observe(simulation.agents[0])
	assert_float(observation[38]).is_equal(1.0)
	assert_float(observation[39]).is_equal_approx(50.0 / 220.0, 0.0001)
	simulation.agents[0].alive = false
	var empty := PackedFloat32Array()
	empty.resize(66)
	assert_array(simulation.observe(simulation.agents[0])).is_equal(empty)


func test_idle_timeout_is_draw_and_finished_simulation_does_not_advance() -> void:
	var simulation := Simulation.new()
	simulation.reset(2)
	for index in range(Simulation.STEP_LIMIT):
		simulation.step({})
	assert_bool(simulation.done).is_true()
	assert_int(simulation.winner).is_equal(-1)
	simulation.step({})
	assert_int(simulation.step_count).is_equal(600)
	assert_float(simulation.team_health(0)).is_equal(400.0)


func test_schola_host_advances_once_and_keeps_dead_agents_until_team_outcome() -> void:
	var previous_scene := get_tree().current_scene
	var root := auto_free(Node.new()) as Node
	get_tree().root.add_child(root)
	get_tree().current_scene = root
	var environment := ArenaEnvironment.new()
	root.add_child(environment)
	var host := ScholaTrainingHost.new()
	root.add_child(host)
	assert_int(host.initialize_session().status.code).is_equal(0)
	assert_int(host.set_autoreset_mode(2).status.code).is_equal(0)
	assert_int(host.define().status.code).is_equal(0)
	assert_int(host.reset({0: {"seed": 42, "options": {"mirror": "True"}}}).status.code).is_equal(0)
	assert_bool(environment.simulation.mirrored).is_true()
	assert_float(environment.simulation.agents[0].position.x).is_equal(760.0)
	assert_int(host.reset({0: {"seed": 42, "options": {"mirror": "False"}}}).status.code).is_equal(0)
	assert_bool(environment.simulation.mirrored).is_false()
	assert_int(host.reset({0: {"seed": 42}}).status.code).is_equal(0)
	assert_int(environment.simulation.step_count).is_equal(0)
	var actions := {}
	for index in range(8):
		actions["agent_%d" % index] = PackedInt32Array([0, 0, 0])
	var result := host.step({"actions": [actions]})
	assert_int(result.status.code).is_equal(0)
	assert_int(environment.simulation.step_count).is_equal(1)
	var red_x: float = environment.simulation.agents[4].position.x
	environment.scripted_red = true
	result = host.step({"actions": [actions]})
	assert_int(result.status.code).is_equal(0)
	assert_bool(environment.simulation.agents[4].position.x < red_x).is_true()
	environment.scripted_red = false
	environment.simulation.agents[0].alive = false
	environment.simulation.agents[0].health = 0.0
	result = host.step({"actions": [actions]})
	assert_int(result.status.code).is_equal(0)
	assert_bool(result.value.state[0].agent_0.terminated).is_false()
	assert_float(result.value.state[0].agent_0.observation[0]).is_equal(0.0)
	for agent in environment.simulation.agents:
		if agent.team == 0:
			agent.alive = false
			agent.health = 0.0
	environment.simulation.step_count = 599
	result = host.step({"actions": [actions]})
	assert_int(result.status.code).is_equal(0)
	assert_bool(result.value.state[0].agent_0.terminated).is_true()
	assert_float(result.value.state[0].agent_0.reward).is_equal(-1.0)
	assert_float(result.value.state[0].agent_4.reward).is_equal(1.0)
	assert_bool(result.value.state[0].agent_0.truncated).is_false()
	assert_int(host.reset({0: {"seed": 42}}).status.code).is_equal(0)
	environment.simulation.step_count = 599
	result = host.step({"actions": [actions]})
	assert_int(result.status.code).is_equal(0)
	assert_bool(result.value.state[0].agent_0.terminated).is_false()
	assert_bool(result.value.state[0].agent_0.truncated).is_true()
	host.close()
	get_tree().current_scene = previous_scene
