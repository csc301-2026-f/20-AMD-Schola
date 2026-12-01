# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Score committed native policies on repeatable seeds and obstacle layouts."""

import argparse
import json
from pathlib import Path
import subprocess


def summarize(records):
    steps = sum(record["steps"] for record in records)
    catches = sum(record["caught"] for record in records)
    result = {
        "episodes": len(records),
        "catches": catches,
        "catch_rate": catches / len(records),
        "mean_episode_steps": steps / len(records),
        "navigation": {},
    }
    for role in ("runner", "seeker"):
        metrics = [record["navigation"][role] for record in records]
        blocked = sum(metric["blocked_steps"] for metric in metrics)
        attempts = sum(metric["attempted_steps"] for metric in metrics)
        result["navigation"][role] = {
            "blocked_steps": blocked,
            "blocked_seconds": blocked / 30,
            "mean_blocked_seconds": blocked / (30 * len(records)),
            "blocked_fraction": blocked / max(steps, 1),
            "attempted_move_blocked_fraction": blocked / max(attempts, 1),
            "longest_stall_seconds": max(m["longest_streak"] for m in metrics) / 30,
        }
    return result


def benchmark(args):
    repository = Path(__file__).resolve().parents[2]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    policy_directory = (
        args.policy_directory.resolve()
        if args.policy_directory
        else repository / "Godot/examples/runner_seeker/policies"
    )
    report = {
        "episodes_per_case": args.episodes,
        "seeds": args.seeds,
        "layouts": args.layouts,
        "manifest": json.loads((policy_directory / "manifest.json").read_text()),
        "cases": [],
    }
    records = []
    for layout in args.layouts:
        for seed in args.seeds:
            case_output = output / f"{layout}_{seed}"
            command = [
                str(args.godot.resolve()),
                "--headless",
                "--fixed-fps",
                "60",
                "--path",
                str(repository / "Godot"),
                "--log-file",
                str(output / f"{layout}_{seed}.log"),
                "res://examples/runner_seeker/learned.tscn",
                "--",
                "--learned",
                "--evaluate",
                f"--episodes={args.episodes}",
                f"--seed={seed}",
                f"--layout={layout}",
                f"--output={case_output}",
                f"--policy-directory={policy_directory}",
            ]
            subprocess.run(command, check=True, timeout=180, cwd=repository)
            case = json.loads((case_output / "summary.json").read_text())
            records.extend(case["records"])
            report["cases"].append(
                {"layout": layout, "seed": seed, **summarize(case["records"])}
            )
    report.update(summarize(records))
    if args.baseline:
        baseline = json.loads(args.baseline.read_text())
        for key in ("episodes_per_case", "seeds", "layouts"):
            if report[key] != baseline[key]:
                raise ValueError(f"Baseline differs in {key}; use matching cases")
        report["comparison"] = {
            "catch_rate_delta": report["catch_rate"] - baseline["catch_rate"],
            "blocked_seconds_reduction": {
                role: baseline["navigation"][role]["blocked_seconds"]
                - report["navigation"][role]["blocked_seconds"]
                for role in ("runner", "seeker")
            },
        }
    (output / "benchmark.json").write_text(json.dumps(report, indent=2) + "\n")
    print(
        json.dumps(
            {key: report[key] for key in ("episodes", "catches", "navigation")},
            indent=2,
        )
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--episodes", type=int, default=40)
    parser.add_argument("--seeds", nargs="+", type=int, default=[314159, 161803])
    parser.add_argument(
        "--layouts",
        nargs="+",
        choices=["original", "shifted", "rotated"],
        default=["original", "shifted", "rotated"],
    )
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--policy-directory", type=Path)
    args = parser.parse_args()
    if args.episodes < 1:
        parser.error("Episodes must be positive")
    benchmark(args)
