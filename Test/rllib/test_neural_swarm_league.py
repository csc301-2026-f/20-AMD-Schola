# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Persistence and storage invariants of the Godot arena opponent league."""

import importlib.util
import json
from pathlib import Path

import numpy as np
import pytest

MODULE_PATH = (
    Path(__file__).resolve().parents[2] / "Godot/examples/neural_swarm/league.py"
)
SPEC = importlib.util.spec_from_file_location("neural_swarm_league", MODULE_PATH)
league = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(league)


def test_snapshots_are_immutable_after_live_weights_and_selected_weights_change(
    tmp_path,
):
    pool = league.OpponentPool(tmp_path / "pool", seed=42)
    weights = {"policy": np.array([1.0, 2.0], dtype=np.float32)}
    pool.add(0, weights)
    weights["policy"][:] = 99
    _, selected = pool.select()
    np.testing.assert_array_equal(selected["policy"], [1, 2])
    selected["policy"][:] = -1
    _, selected_again = pool.select()
    np.testing.assert_array_equal(selected_again["policy"], [1, 2])


def test_pool_keeps_anchor_and_recent_opponents_and_samples_history(tmp_path):
    pool = league.OpponentPool(tmp_path / "pool", seed=42, capacity=3)
    for iteration in range(6):
        pool.add(iteration, {"policy": np.array([iteration], dtype=np.float32)})
    assert [entry["iteration"] for entry in pool.entries] == [0, 4, 5]
    assert len(list(pool.directory.glob("*.npz"))) == 3
    assert {pool.select()[0] for _ in range(100)} == {0, 4, 5}


def test_resume_restores_matchmaking_rng_and_weights_without_original_pool(tmp_path):
    pool = league.OpponentPool(tmp_path / "original", seed=42)
    for iteration in range(4):
        pool.add(iteration, {"policy": np.array([iteration], dtype=np.float32)})
    for _ in range(5):
        pool.select()
    saved = json.loads(json.dumps(pool.export(tmp_path / "checkpoint")))
    expected = [pool.select()[0] for _ in range(30)]
    for path in pool.directory.iterdir():
        path.unlink()
    restored = league.OpponentPool(tmp_path / "restored", seed=999)
    restored.restore(tmp_path / "checkpoint", saved)
    actual = []
    for _ in range(30):
        iteration, weights = restored.select()
        actual.append(iteration)
        np.testing.assert_array_equal(weights["policy"], [iteration])
    assert actual == expected


def test_retention_preserves_anchor_best_and_latest_and_leaves_unrelated_files(
    tmp_path,
):
    root = tmp_path / "checkpoints"
    root.mkdir()
    for index in range(7):
        (root / f"checkpoint_{index:06d}").mkdir()
    (root / "README.txt").write_text("keep me", encoding="utf-8")
    league.prune_checkpoints(
        root, keep=2, protected=[root / "checkpoint_000000", root / "checkpoint_000002"]
    )
    assert sorted(path.name for path in root.iterdir()) == [
        "README.txt",
        "checkpoint_000000",
        "checkpoint_000002",
        "checkpoint_000005",
        "checkpoint_000006",
    ]


def test_metadata_replacement_always_leaves_valid_latest_document(tmp_path):
    path = tmp_path / "latest.json"
    league.write_json(path, {"iteration": 1})
    league.write_json(
        path, {"iteration": 2, "checkpoint": "checkpoints/checkpoint_000002"}
    )
    assert json.loads(path.read_text()) == {
        "iteration": 2,
        "checkpoint": "checkpoints/checkpoint_000002",
    }
    assert not path.with_suffix(".json.tmp").exists()


def test_pool_rejects_empty_selection_and_nonincreasing_snapshot_iterations(tmp_path):
    pool = league.OpponentPool(tmp_path / "pool", seed=1)
    with pytest.raises(ValueError, match="empty"):
        pool.select()
    pool.add(0, {"policy": np.zeros(1)})
    with pytest.raises(ValueError, match="increase"):
        pool.add(0, {"policy": np.zeros(1)})
