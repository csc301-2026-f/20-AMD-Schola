# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Persistent frozen opponents and atomic run metadata for the arena trainer."""

import json
from pathlib import Path
import random
import shutil

import numpy as np


def write_json(path, value):
    """Replace metadata only after the new document is completely written."""
    path = Path(path)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2), encoding="utf-8")
    temporary.replace(path)


class OpponentPool:
    """Keep an initial anchor and recent policies; sample latest or history equally."""

    def __init__(self, directory, seed, capacity=8):
        if capacity < 2:
            raise ValueError(
                "An opponent pool needs an anchor and at least one recent policy"
            )
        self.directory = Path(directory)
        self.directory.mkdir(parents=True, exist_ok=True)
        self.capacity = capacity
        self.rng = random.Random(seed)
        self.entries = []

    def add(self, iteration, weights):
        if self.entries and iteration <= self.entries[-1]["iteration"]:
            raise ValueError("Opponent snapshot iterations must increase")
        filename = f"iteration_{iteration:08d}.npz"
        path = self.directory / filename
        temporary = path.with_suffix(".tmp.npz")
        np.savez_compressed(temporary, **weights)
        temporary.replace(path)
        self.entries.append({"iteration": iteration, "file": filename})
        if len(self.entries) > self.capacity:
            removed = self.entries.pop(1)
            (self.directory / removed["file"]).unlink()

    def select(self):
        if not self.entries:
            raise ValueError("Cannot select an opponent from an empty pool")
        entry = (
            self.entries[-1]
            if self.rng.random() < 0.5
            else self.rng.choice(self.entries)
        )
        with np.load(self.directory / entry["file"], allow_pickle=False) as archive:
            weights = {name: archive[name].copy() for name in archive.files}
        return entry["iteration"], weights

    def export(self, directory):
        destination = Path(directory)
        destination.mkdir(parents=True, exist_ok=True)
        for entry in self.entries:
            shutil.copy2(self.directory / entry["file"], destination / entry["file"])
        return {
            "capacity": self.capacity,
            "entries": self.entries,
            "rng": self.rng.getstate(),
        }

    def restore(self, directory, state):
        self.capacity = state["capacity"]
        self.entries = [dict(entry) for entry in state["entries"]]
        for entry in self.entries:
            filename = entry["file"]
            if Path(filename).name != filename:
                raise ValueError("Opponent filenames must stay inside the pool")
            shutil.copy2(Path(directory) / filename, self.directory / filename)
        rng = state["rng"]
        self.rng.setstate((rng[0], tuple(rng[1]), rng[2]))


def prune_checkpoints(directory, keep, protected=()):
    """Bound storage while preserving explicitly referenced anchor/best checkpoints."""
    root = Path(directory).resolve()
    checkpoints = sorted(path for path in root.glob("checkpoint_*") if path.is_dir())
    retained = {Path(path).resolve() for path in protected}
    retained.update(path.resolve() for path in checkpoints[-keep:])
    for path in checkpoints:
        resolved = path.resolve()
        if resolved in retained:
            continue
        if path.is_symlink() or resolved.parent != root:
            raise ValueError("Checkpoint cleanup would escape the run directory")
        shutil.rmtree(resolved)
