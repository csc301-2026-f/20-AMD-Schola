# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Regression checks for metrics and owned training-process cleanup."""

import argparse
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import train_hide_and_seek as training


class HideSeekTrainingTests(unittest.TestCase):
    def test_empty_episode_metrics_do_not_claim_a_win_rate(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            (output / "server_stdout.log").write_text("Godot starting\n")
            result = training.summarize_episodes(output)
            self.assertEqual(result["completed_episodes"], 0)
            self.assertIsNone(result["hidden_fraction"])

    def test_episode_metrics_weight_hidden_time_and_preserve_records(self):
        records = [
            {
                "hidden_seconds": 3,
                "visible_seconds": 1,
                "winner": "hiders",
                "tool_attempts": 5,
                "tool_successes": 2,
                "box_distance": 4.5,
            },
            {
                "hidden_seconds": 0,
                "visible_seconds": 6,
                "winner": "seekers",
                "tool_attempts": 3,
                "tool_successes": 1,
                "box_distance": 1.5,
            },
        ]
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            (output / "server_stdout.log").write_text(
                "Unrelated diagnostic\n"
                + "\n".join(
                    "HIDE_SEEK_EPISODE " + json.dumps(record) for record in records
                )
            )
            result = training.summarize_episodes(output)
            self.assertEqual(result["hidden_fraction"], 0.3)
            self.assertEqual(result["hider_wins"], 1)
            self.assertEqual(result["tool_attempts"], 8)
            self.assertEqual(result["tool_successes"], 3)
            self.assertEqual(result["box_distance"], 6.0)
            saved = [
                json.loads(line)
                for line in (output / "episodes.jsonl").read_text().splitlines()
            ]
            self.assertEqual(saved, records)

    def test_owned_server_is_stopped_if_training_fails(self):
        with tempfile.TemporaryDirectory() as temporary:
            args = argparse.Namespace(
                godot="godot",
                output=Path(temporary) / "run",
                port=8101,
                prep_steps=2,
                play_steps=30,
                seed=7,
                windowed=False,
                no_tools=False,
            )
            process = Mock()
            process.poll.return_value = None

            def launch(_command, **kwargs):
                kwargs["stdout"].write("Schola: waiting for Python\n")
                kwargs["stdout"].flush()
                return process

            with patch.object(
                training.shutil, "which", return_value="godot"
            ), patch.object(training.subprocess, "Popen", side_effect=launch):
                with self.assertRaisesRegex(RuntimeError, "learner failed"):
                    with training.server(args):
                        raise RuntimeError("learner failed")
            process.terminate.assert_called_once()
            process.wait.assert_called_once_with(timeout=10)
            process.kill.assert_not_called()


if __name__ == "__main__":
    unittest.main()
