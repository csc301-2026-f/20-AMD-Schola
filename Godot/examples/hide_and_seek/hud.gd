# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends CanvasLayer

var phase: Label
var timer: Label
var score: Label
var selected: Label
var notice: Label
var progress: ProgressBar
var controls: Label
var shortcuts: Label


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 22)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)
	_label(column, "SCHOLA  /  HIDE & SEEK LAB", 12, Color("b8d7e6"))
	_label(column, "Hide & Seek", 32)
	phase = _label(column, "", 18, Color("f4ce69"))
	timer = _label(column, "", 17)
	progress = ProgressBar.new()
	progress.custom_minimum_size = Vector2(270, 7)
	progress.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	progress.show_percentage = false
	column.add_child(progress)
	score = _label(column, "", 15)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)
	notice = _label(column, "", 17, Color("f4ce69"))
	selected = _label(column, "", 16, Color("b8d7e6"))
	controls = _label(column, "WASD move  ·  Q / E turn  ·  G grab / release  ·  L lock / unlock", 15)
	shortcuts = _label(column, "1–4 / Tab select  ·  C scripted players  ·  V vision  ·  B lidar  ·  Space pause  ·  R restart", 14)


func _label(parent: Node, text: String, size: int, color := Color.WHITE) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0.02, 0.04, 0.07, 0.95))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 2)
	parent.add_child(label)
	return label


func update_match(arena: Node3D) -> void:
	if phase == null:
		return
	var preparing: bool = arena.is_preparing()
	var remaining: float = maxf(0.0, arena.preparation_seconds - arena.elapsed) if preparing else maxf(0.0, arena.round_seconds - (arena.elapsed - arena.preparation_seconds))
	phase.text = "ROUND %02d  /  %s" % [arena.round_number, "PREPARATION · SEEKERS FROZEN" if preparing else "SEEK · KEEP BOTH HIDERS HIDDEN"]
	if not arena.result.is_empty():
		phase.text = arena.result + "  /  NEXT ROUND IN %d" % ceili(arena.result_remaining)
	if arena.paused:
		phase.text = "PAUSED  /  SPACE TO CONTINUE"
	timer.text = "%02d:%02d remaining" % [int(remaining) / 60, int(remaining) % 60]
	progress.max_value = arena.preparation_seconds if preparing else arena.round_seconds
	progress.value = remaining
	score.text = "All hidden  %.1fs   /   Spotted  %.1fs   /   Hider return  %+.1f" % [arena.hidden_seconds, arena.visible_seconds, arena.team_return]
	var actor: CharacterBody3D = arena.actors[arena.selected]
	selected.text = "CONTROLLING %s  /  others %s" % [actor.display_name.to_upper(), "scripted" if arena.automatic_players else "idle"]
	notice.text = arena.message if arena.message_remaining > 0.0 else "Yellow boxes are movable. Blue / coral boxes are locked by that team."
	if arena.training_mode:
		selected.text = "NATIVE SCHOLA TRAINING  /  FOUR AGENTS · TWO SHARED POLICIES" if arena.server_mode else ("RANDOM-ACTION BASELINE" if arena.policies.is_empty() else "LEARNED POLICY PLAYBACK")
		notice.text = "Seekers wait; hiders may arrange boxes." if preparing else "Team objective: keep both hiders out of sight."
		controls.text = "Fixed-step planar simulation · 30 decisions / second of simulated time"
		shortcuts.text = "Python controls actions and resets." if arena.server_mode else "Close this window to end playback."
