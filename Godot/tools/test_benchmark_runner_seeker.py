# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Check that benchmark rates weight simulation steps rather than episodes."""

import unittest

from benchmark_runner_seeker import summarize


class NavigationSummaryTest(unittest.TestCase):
    def test_unequal_episode_lengths_use_total_steps(self):
        records = []
        for steps, caught, blocked, longest in ((10, True, 3, 2), (90, False, 7, 7)):
            records.append(
                {
                    "steps": steps,
                    "caught": caught,
                    "navigation": {
                        role: {
                            "attempted_steps": steps - 1,
                            "blocked_steps": blocked,
                            "longest_streak": longest,
                        }
                        for role in ("runner", "seeker")
                    },
                }
            )
        summary = summarize(records)
        self.assertEqual(summary["catches"], 1)
        self.assertEqual(summary["catch_rate"], 0.5)
        self.assertEqual(summary["mean_episode_steps"], 50)
        for role in ("runner", "seeker"):
            navigation = summary["navigation"][role]
            self.assertEqual(navigation["blocked_steps"], 10)
            self.assertAlmostEqual(navigation["blocked_fraction"], 0.1)
            self.assertAlmostEqual(
                navigation["attempted_move_blocked_fraction"], 10 / 98
            )
            self.assertAlmostEqual(navigation["mean_blocked_seconds"], 10 / 60)
            self.assertAlmostEqual(navigation["longest_stall_seconds"], 7 / 30)


if __name__ == "__main__":
    unittest.main()
