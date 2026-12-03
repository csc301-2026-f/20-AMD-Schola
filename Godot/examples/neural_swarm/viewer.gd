# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends Node2D

const Simulation := preload("res://examples/neural_swarm/simulation.gd")
const ORIGIN := Vector2(40, 100)
const TEAM_COLORS := [Color("48b5ff"), Color("ff727c")]
var simulation := Simulation.new()
var seed_value := 1
var paused := false
var split_baseline := false
var playback_speed := 1.0
var selected_id := -1
var _accumulator := 0.0
var _status: Label
var _details: Label


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color("101923"))
	var title := Label.new()
	title.position = Vector2(40, 14)
	title.text = "NEURAL SWARM  /  SCRIPTED MECHANICS BASELINE"
	title.add_theme_font_size_override("font_size", 22)
	add_child(title)
	_status = Label.new()
	_status.position = Vector2(40, 46)
	add_child(_status)
	_details = Label.new()
	_details.position = Vector2(40, 72)
	add_child(_details)
	var controls := Label.new()
	controls.position = Vector2(40, 508)
	controls.add_theme_font_size_override("font_size", 14)
	controls.text = "Space pause  |  N step  |  R repeat seed  |  Enter next seed  |  S split baseline  |  F speed  |  Click inspect"
	add_child(controls)
	_restart()
	if "--arena-smoke-test" in OS.get_cmdline_user_args():
		for index in range(Simulation.STEP_LIMIT):
			simulation.step(simulation.scripted_actions())
		print("Arena smoke: steps=%d winner=%d" % [simulation.step_count, simulation.winner])
		get_tree().quit(0 if simulation.done else 1)


func _restart() -> void:
	simulation.splitting_enabled = split_baseline
	simulation.reset(seed_value)
	_accumulator = 0.0
	selected_id = -1
	_refresh()


func _process(delta: float) -> void:
	if not paused and not simulation.done:
		_accumulator += minf(delta, 0.25) * playback_speed
		while _accumulator >= Simulation.DT and not simulation.done:
			simulation.step(simulation.scripted_actions(split_baseline))
			_accumulator -= Simulation.DT
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		selected_id = -1
		for agent in simulation.living():
			if (event.position - ORIGIN).distance_to(agent.position) <= simulation.radius(agent) + 4:
				selected_id = agent.id
	if event is not InputEventKey or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_SPACE: paused = not paused
		KEY_N:
			paused = true
			simulation.step(simulation.scripted_actions(split_baseline))
		KEY_R: _restart()
		KEY_ENTER:
			seed_value += 1
			_restart()
		KEY_S:
			split_baseline = not split_baseline
			_restart()
		KEY_F: playback_speed = 1.0 if playback_speed == 4.0 else 4.0


func _refresh() -> void:
	var outcome := ""
	if simulation.done:
		outcome = "DRAW" if simulation.winner == -1 else ("BLUE WINS" if simulation.winner == 0 else "RED WINS")
	_status.text = "Seed %d   %.1fs   Blue %d / %.0f HP   Red %d / %.0f HP   %sx   %s %s" % [
		seed_value, simulation.step_count * Simulation.DT, simulation.living(0).size(),
		simulation.team_health(0), simulation.living(1).size(), simulation.team_health(1),
		playback_speed, "PAUSED" if paused else "", outcome]
	_details.text = "Policy: nearest-enemy pursuit; split %s. No learned policy loaded." % ("ON" if split_baseline else "OFF")
	for agent in simulation.living():
		if agent.id == selected_id:
			_details.text = "Agent %d | parent %d | mass %.2f | HP %.1f | damage %.1f | cooldown %d" % [
				agent.id, agent.parent, agent.mass, agent.health, agent.damage, agent.cooldown]
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(ORIGIN, Simulation.ARENA), Color("162532"))
	draw_rect(Rect2(ORIGIN, Simulation.ARENA), Color("496074"), false, 2)
	for agent in simulation.living():
		var center: Vector2 = ORIGIN + agent.position
		var body_radius := simulation.radius(agent)
		var color: Color = TEAM_COLORS[agent.team]
		if agent.id == selected_id:
			draw_arc(center, Simulation.SENSE_RADIUS, 0, TAU, 64, Color(color, 0.2), 1)
			draw_arc(center, body_radius + 4, 0, TAU, 24, Color.WHITE, 2)
		draw_circle(center, body_radius, color)
		var health_fraction: float = agent.health / (Simulation.BASE_HEALTH * agent.mass)
		draw_line(center + Vector2(-body_radius, -body_radius - 5),
			center + Vector2(body_radius, -body_radius - 5), Color("32404c"), 3)
		draw_line(center + Vector2(-body_radius, -body_radius - 5),
			center + Vector2(-body_radius + 2 * body_radius * health_fraction, -body_radius - 5), Color("b4f0c3"), 3)
	for event in simulation.events:
		if event.kind == "attack":
			draw_line(ORIGIN + event.from, ORIGIN + event.to, Color("ffe0a3"), 2)
