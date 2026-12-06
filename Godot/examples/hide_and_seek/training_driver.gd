# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends "res://examples/hide_and_seek/main.gd"

@export var auto_start := true
var host: ScholaTrainingHost
var policies: Dictionary = {}
var policy_states: Dictionary = {}
var seed_value := 42
var decision_frame := 0
var server_mode := false
var policy_directory := ""
var random_source := RandomNumberGenerator.new()
var episode_finished := false


func _ready() -> void:
	training_mode = true
	automatic_players = false
	for box in $Boxes.get_children():
		box.training_mode = true
		box.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		box.freeze = true
	super._ready()
	var world := preload("res://examples/hide_and_seek/training_world.gd").new(self)
	for actor in actors:
		actor.training_world = world
	for box in boxes:
		box.training_world = world
	server_mode = "--train" in OS.get_cmdline_user_args()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--seed="):
			seed_value = int(argument.get_slice("=", 1))
		elif argument.begins_with("--prep-steps="):
			$Environment.preparation_steps = clampi(int(argument.get_slice("=", 1)), 0, 600)
		elif argument.begins_with("--play-steps="):
			$Environment.play_steps = clampi(int(argument.get_slice("=", 1)), 30, 6000)
		elif argument.begins_with("--policy-directory="):
			policy_directory = argument.trim_prefix("--policy-directory=")
	$Environment.tools_enabled = "--no-tools" not in OS.get_cmdline_user_args()
	$Environment.randomize_spawns = "--fixed-spawns" not in OS.get_cmdline_user_args()
	$Environment.get_rng().seed = seed_value
	vision_enabled = DisplayServer.get_name() != "headless"
	for actor in actors:
		actor.vision_enabled = vision_enabled
		actor.cone.visible = false
		actor.rays.visible = false
	if auto_start:
		_start_training.call_deferred()


func _start_training() -> void:
	if server_mode:
		var connector := ClassDB.instantiate("ScholaTrainingConnector") as Node
		if connector == null:
			push_error("Training requires both native Schola extensions.")
			get_tree().quit(1)
			return
		connector.set("start_timeout_sec", 300.0)
		connector.set("step_timeout_sec", 300.0)
		connector.connect("training_finished", _training_finished)
		add_child(connector)
		return
	host = ScholaTrainingHost.new()
	add_child(host)
	for operation in [host.initialize_session, host.set_autoreset_mode.bind(2), host.define]:
		if not _ok(operation.call()):
			return
	if not policy_directory.is_empty() and not _load_policies():
		get_tree().quit(1)
		return
	_reset_training()
	_notice("Random-action baseline; no learned policies loaded." if policies.is_empty() else "Learned hider / seeker policies · fixed-step playback")


func _reset_training() -> void:
	if not _ok(host.reset({0: {"seed": seed_value}})):
		return
	seed_value += 1
	random_source.seed = seed_value
	for state in policy_states.values():
		state.reset()
	episode_finished = false


func _physics_process(_delta: float) -> void:
	if host == null or server_mode or smoke:
		return
	decision_frame += 1
	if decision_frame % 2 != 0:
		return
	if episode_finished:
		_reset_training()
		return
	var actions := {}
	for agent in $Environment.get_agents():
		var id: String = agent.get_resolved_agent_id()
		if policies.is_empty():
			actions[id] = [random_source.randi_range(0, 2), random_source.randi_range(0, 2), random_source.randi_range(0, 2), random_source.randi_range(0, 4)]
		else:
			var action: Variant = policies[agent.get_agent_type()].infer(agent._observe(), policy_states[id])
			if action == null:
				push_error("Hide-and-seek policy inference failed for " + id)
				get_tree().quit(1)
				return
			actions[id] = action
	if not _ok(host.step({"actions": [actions]})):
		return
	episode_finished = $Environment.completed_steps >= $Environment.preparation_steps + $Environment.play_steps
	if vision_enabled:
		for actor in actors:
			actor.update_sensing()


func _load_policies() -> bool:
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(policy_directory.path_join("manifest.json")))
	# Godot's JSON parser represents all numbers as floats, including array entries.
	if not manifest is Dictionary or manifest.get("version") != 1 or manifest.get("observations") != 94 or manifest.get("actions") != [3.0, 3.0, 3.0, 5.0]:
		push_error("Policy manifest does not match the hide-and-seek observation/action contract.")
		return false
	var prep: int = int(manifest.get("prep_steps", -1))
	var play: int = int(manifest.get("play_steps", -1))
	if prep < 0 or prep > 600 or play < 30 or play > 6000:
		push_error("Policy manifest has unsupported episode lengths.")
		return false
	$Environment.preparation_steps = prep
	$Environment.play_steps = play
	$Environment.tools_enabled = not manifest.get("no_tools", false)
	for role in ["hider", "seeker"]:
		var path := policy_directory.path_join(role + ".onnx")
		if FileAccess.get_sha256(path) != manifest.get("models", {}).get(role, {}).get("sha256", ""):
			push_error("Policy checksum mismatch for " + role)
			return false
		var policy := ScholaOnnxPolicy.new()
		policy.model_path = path
		var representative: ScholaAgent = $Environment.get_agents()[0 if role == "hider" else 2]
		if policy.initialize(representative) != OK:
			return false
		policies[role] = policy
	for agent in $Environment.get_agents():
		policy_states[agent.get_resolved_agent_id()] = policies[agent.get_agent_type()].create_state()
	return true


func _training_finished(error: String) -> void:
	if not error.is_empty():
		push_error(error)
	get_tree().quit(0 if error.is_empty() else 1)


func _ok(response: Dictionary) -> bool:
	if response.status.code == 0:
		return true
	push_error(str(response.status))
	get_tree().quit(1)
	return false
