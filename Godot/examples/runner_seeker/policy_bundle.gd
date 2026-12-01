# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
extends RefCounted

const DIRECTORY := "res://examples/runner_seeker/policies/"


static func read_manifest(directory := DIRECTORY) -> Dictionary:
	var data = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("manifest.json")))
	if not data is Dictionary or data.get("format_version") != 1 or data.get("stage") != "obstacles" or data.get("observations") != 40 or data.get("actions") != 10 or data.get("max_steps") != 360 or data.get("jumps") != false:
		push_error("Runner/seeker policy manifest is missing or incompatible. Restore the committed policies directory.")
		return {}
	for role in ["runner", "seeker"]:
		var model: Dictionary = data.get("models", {}).get(role, {})
		if model.get("path") != role + ".onnx" or FileAccess.get_sha256(directory.path_join(role + ".onnx")) != model.get("sha256", "missing"):
			push_error("Runner/seeker model is missing or has a checksum mismatch: " + role)
			return {}
	return data
