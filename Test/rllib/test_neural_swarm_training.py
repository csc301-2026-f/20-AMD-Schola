# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Optional end-to-end arena self-play and resume check with built Godot libraries."""

import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys

import numpy as np
import pytest


@pytest.mark.timeout(300)
def test_selfplay_freezes_opponent_evaluates_both_sides_and_resumes(tmp_path):
    godot = os.environ.get("SCHOLA_TEST_GODOT")
    if not godot:
        pytest.skip("Set SCHOLA_TEST_GODOT to exercise the arena trainer")
    root = Path(__file__).resolve().parents[2]
    example = root / "Godot/examples/neural_swarm"
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    if port == 65535:
        pytest.skip("Ephemeral port cannot reserve the following evaluation port")
    output = tmp_path / "run"
    base = [
        sys.executable,
        str(example / "train.py"),
        "--godot",
        godot,
        "--port",
        str(port),
    ]

    def run(arguments, filename):
        with (tmp_path / filename).open("w", encoding="utf-8") as log:
            result = subprocess.run(
                base + arguments,
                stdout=log,
                stderr=subprocess.STDOUT,
                cwd=root,
                timeout=180,
            )
        assert result.returncode == 0, (tmp_path / filename).read_text(encoding="utf-8")

    run(
        [
            "--output",
            str(output),
            "--mode",
            "selfplay",
            "--iterations",
            "2",
            "--snapshot-every",
            "1",
            "--checkpoint-every",
            "1",
            "--eval-every",
            "2",
            "--eval-episodes",
            "2",
            "--pool-size",
            "3",
            "--keep-checkpoints",
            "1",
        ],
        "train.log",
    )
    records = [
        json.loads(line) for line in (output / "metrics.jsonl").read_text().splitlines()
    ]
    assert [record["iteration"] for record in records] == [1, 2]
    latest = json.loads((output / "latest.json").read_text())
    checkpoint = output / latest["checkpoint"]
    state = json.loads((checkpoint / "arena_state.json").read_text())
    assert [entry["iteration"] for entry in state["pool"]["entries"]] == [0, 1, 2]

    from ray.rllib.core.rl_module.rl_module import RLModule

    opponent = RLModule.from_checkpoint(
        checkpoint / "learner_group/learner/rl_module/opponent"
    )
    snapshot = (
        checkpoint
        / "opponents"
        / f"iteration_{records[-1]['opponent_iteration']:08d}.npz"
    )
    with np.load(snapshot, allow_pickle=False) as frozen:
        actual = opponent.get_state()
        assert set(actual) == set(frozen.files)
        for name in actual:
            np.testing.assert_array_equal(actual[name], frozen[name])
    for reference in ["scripted", "anchor"]:
        evaluation = json.loads(
            (
                output
                / "evaluations/iteration_00000002"
                / reference
                / "evaluation.json"
            ).read_text()
        )
        assert [row["mirrored"] for row in evaluation["episodes"]] == [False, True]
        assert all(row["steps"] > 1 for row in evaluation["episodes"])

    spec = importlib.util.spec_from_file_location("resume_pool", example / "league.py")
    league = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(league)
    restored_pool = league.OpponentPool(tmp_path / "pool", seed=999)
    restored_pool.restore(checkpoint / "opponents", state["pool"])
    expected_next_opponent = restored_pool.select()[0]

    run(["--resume", str(output), "--iterations", "1"], "resume.log")
    resumed = [
        json.loads(line) for line in (output / "metrics.jsonl").read_text().splitlines()
    ]
    assert [record["iteration"] for record in resumed] == [1, 2, 3]
    assert resumed[-1]["opponent_iteration"] == expected_next_opponent
    assert (
        resumed[-1]["env_runners"]["num_env_steps_sampled_lifetime"]
        > resumed[-2]["env_runners"]["num_env_steps_sampled_lifetime"]
    )
    assert (
        resumed[-1]["learners"]["learner"]["num_module_steps_trained_lifetime"]
        > resumed[-2]["learners"]["learner"]["num_module_steps_trained_lifetime"]
    )
    assert json.loads((output / "status.json").read_text())["iteration"] == 3
    assert not (output / "run.lock").exists()
    assert (output / "rllib_logs/result.json").exists()
