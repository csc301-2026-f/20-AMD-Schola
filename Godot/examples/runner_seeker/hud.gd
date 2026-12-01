# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends CanvasLayer

const INK := Color("edf3fa")
const MUTED := Color("9cacc1")
const RUNNER := Color("47c8ff")
const SEEKER := Color("ff9270")
const PANEL := Color(0.035, 0.055, 0.085, 0.94)

var episode_label: Label
var mode_label: Label
var timer_label: Label
var runner_score: Label
var seeker_score: Label
var controls_label: Label
var result_label: Label
var progress: ProgressBar
var previous_catches := 0
var previous_escapes := 0
var result_seconds := 0.0


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(margin)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 12)
	margin.add_child(layout)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 18)
	layout.add_child(header)
	var identity := VBoxContainer.new()
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(identity)
	identity.add_child(_label("SCHOLA  /  MULTI-AGENT ARENA", 12, MUTED))
	identity.add_child(_label("Runner & Seeker", 28, INK))
	mode_label = _label("SCRIPTED PREVIEW", 12, RUNNER)
	identity.add_child(mode_label)

	var score_panel := _panel()
	header.add_child(score_panel)
	var scores := HBoxContainer.new()
	scores.add_theme_constant_override("separation", 24)
	score_panel.add_child(scores)
	runner_score = _score(scores, "RUNNER", "Escapes", RUNNER)
	var match_column := VBoxContainer.new()
	match_column.custom_minimum_size.x = 112
	scores.add_child(match_column)
	episode_label = _label("ROUND 01", 12, MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	match_column.add_child(episode_label)
	timer_label = _label("00:20", 30, INK, HORIZONTAL_ALIGNMENT_CENTER)
	match_column.add_child(timer_label)
	match_column.add_child(_label("TIME REMAINING", 10, MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	progress = ProgressBar.new()
	progress.custom_minimum_size.y = 3
	progress.show_percentage = false
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.add_theme_stylebox_override("background", _style(Color("273448"), 2))
	progress.add_theme_stylebox_override("fill", _style(RUNNER, 2))
	match_column.add_child(progress)
	seeker_score = _score(scores, "SEEKER", "Catches", SEEKER)

	var space := Control.new()
	space.size_flags_vertical = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(space)
	result_label = _label("", 22, INK, HORIZONTAL_ALIGNMENT_CENTER)
	layout.add_child(result_label)
	var footer := _panel()
	layout.add_child(footer)
	var footer_row := HBoxContainer.new()
	footer_row.add_theme_constant_override("separation", 24)
	footer.add_child(footer_row)
	var objective := VBoxContainer.new()
	objective.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer_row.add_child(objective)
	objective.add_child(_label("THE PURSUIT", 11, MUTED))
	objective.add_child(_label("Runner survives. Seeker closes the gap.", 15, INK))
	controls_label = _label("", 13, MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	controls_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	footer_row.add_child(controls_label)
	# Decorative containers must not swallow clicks intended for the game.
	_ignore_mouse(root)


func update_match(environment: ScholaEnvironment, training: bool, paused: bool, learned := false) -> void:
	var remaining := maxf(0.0, (environment.max_steps - environment.get_episode_step()) / 30.0)
	var seconds := int(ceilf(remaining))
	timer_label.text = "%02d:%02d" % [seconds / 60, seconds % 60]
	timer_label.modulate = SEEKER if remaining <= 3.0 else Color.WHITE
	episode_label.text = "ROUND %02d" % maxi(environment.episode, 1)
	runner_score.text = str(environment.escapes)
	seeker_score.text = str(environment.catches)
	progress.value = remaining * 30.0 / environment.max_steps * 100.0
	if learned:
		mode_label.text = "PAUSED" if paused else "LEARNED MATCH  /  ONNX POLICIES"
		controls_label.text = "Blue / Runner     Orange / Seeker\nSpace / Pause     R / New round"
	elif training:
		var learned_pair: bool = environment.runner_control == "policy" and environment.seeker_control == "policy"
		mode_label.text = "POLICY SESSION" if learned_pair else "CURRICULUM SESSION"
		controls_label.text = "Python controls the agents\nBlue / Runner     Orange / Seeker"
	else:
		mode_label.text = "PAUSED" if paused else "SCRIPTED PREVIEW  /  TAKE CONTROL ANYTIME"
		controls_label.text = "WASD + E / Runner     Arrows + Enter / Seeker\nSpace / Pause     R / New round"
	if environment.catches > previous_catches:
		result_label.text = "CAUGHT  /  Seeker wins"
		result_label.modulate = SEEKER
		result_seconds = 2.0
	elif environment.escapes > previous_escapes:
		result_label.text = "ESCAPED  /  Runner wins"
		result_label.modulate = RUNNER
		result_seconds = 2.0
	previous_catches = environment.catches
	previous_escapes = environment.escapes
	result_label.visible = result_seconds > 0.0


func _process(delta: float) -> void:
	result_seconds = maxf(0.0, result_seconds - delta)


func _score(parent: HBoxContainer, role: String, caption: String, color: Color) -> Label:
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 90
	parent.add_child(column)
	column.add_child(_label(role, 12, color, HORIZONTAL_ALIGNMENT_CENTER))
	var value := _label("0", 30, INK, HORIZONTAL_ALIGNMENT_CENTER)
	column.add_child(value)
	column.add_child(_label(caption.to_upper(), 10, MUTED, HORIZONTAL_ALIGNMENT_CENTER))
	return value


func _label(value: String, font_size: int, color: Color, alignment := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.horizontal_alignment = alignment
	return label


func _style(color: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	return style


func _panel() -> PanelContainer:
	var panel := PanelContainer.new()
	var style := _style(PANEL, 12)
	style.border_color = Color("2b3b50")
	style.set_border_width_all(1)
	style.content_margin_left = 20
	style.content_margin_right = 20
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _ignore_mouse(node: Node) -> void:
	if node is Control:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_ignore_mouse(child)
