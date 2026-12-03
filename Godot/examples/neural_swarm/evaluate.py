# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Evaluate a fixed-population checkpoint or random baseline on held-out seeds."""

import argparse
import json
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--checkpoint", type=Path)
    parser.add_argument("--episodes", type=int, default=20)
    parser.add_argument("--first-seed", type=int, default=10000)
    parser.add_argument("--port", type=int, default=8100)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.episodes < 1 or not 1 <= args.port <= 65535:
        parser.error("episodes must be positive and port must be in 1..65535")
    if not args.godot.is_file():
        parser.error("--godot must point to a Godot executable")

    import numpy as np
    import torch
    from ray.rllib.core.columns import Columns
    from ray.rllib.core.rl_module.rl_module import RLModule
    from schola.core.protocols.protobuf.grpc_protocol import GrpcProtocol
    from schola.core.simulators.external_simulator import ExternalSimulator
    from schola.rllib.env import RayEnv

    torch.set_num_threads(2)
    module = None
    if args.checkpoint:
        module_path = (
            args.checkpoint.resolve() / "learner_group/learner/rl_module/learner"
        )
        module = RLModule.from_checkpoint(module_path)
        module.eval()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    project = Path(__file__).resolve().parents[2]
    environment = None
    with (output / "godot.log").open("w", encoding="utf-8") as log:
        process = subprocess.Popen(
            [
                str(args.godot.resolve()),
                "--headless",
                "--fixed-fps",
                "1000",
                "--path",
                str(project),
                "res://examples/neural_swarm/train.tscn",
                "--",
                f"-ScholaPort={args.port}",
            ],
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        try:
            environment = RayEnv(
                GrpcProtocol("127.0.0.1", args.port, credential_mode="insecure"),
                ExternalSimulator(),
            )
            records = []
            for seed in range(args.first_seed, args.first_seed + args.episodes):
                observations, _ = environment.reset(seed=seed)
                rng = np.random.default_rng(seed)
                steps = 0
                team_return = 0.0
                while True:
                    actions = {
                        agent: np.zeros(3, dtype=np.int32) for agent in observations
                    }
                    blue = sorted(
                        agent
                        for agent in observations
                        if int(agent.rsplit("_", 1)[1]) < 4
                    )
                    if module is None:
                        for agent in blue:
                            actions[agent] = np.array(
                                [rng.integers(9), rng.integers(2), 0], dtype=np.int32
                            )
                    else:
                        with torch.no_grad():
                            batch = {
                                Columns.OBS: torch.as_tensor(
                                    np.stack([observations[agent] for agent in blue]),
                                    dtype=torch.float32,
                                )
                            }
                            prediction = module.forward_inference(batch)
                            distribution = (
                                module.get_inference_action_dist_cls().from_logits(
                                    prediction[Columns.ACTION_DIST_INPUTS]
                                )
                            )
                            chosen = (
                                distribution.to_deterministic().sample().cpu().numpy()
                            )
                        actions.update(zip(blue, chosen))
                    observations, rewards, terminated, truncated, infos = (
                        environment.step(actions)
                    )
                    steps += 1
                    team_return += rewards["agent_0"]
                    if terminated["__all__"] or truncated["__all__"]:
                        info = infos["agent_0"]
                        records.append(
                            {
                                "seed": seed,
                                "steps": steps,
                                "winner": int(info["winner"]),
                                "blue_return": team_return,
                                "blue_health": float(info["blue_health"]),
                                "red_health": float(info["red_health"]),
                            }
                        )
                        break
            summary = {
                "policy": (
                    str(args.checkpoint.resolve()) if args.checkpoint else "random"
                ),
                "opponent": "scripted_nearest_enemy",
                "splitting": False,
                "episodes": records,
                "blue_win_rate": sum(row["winner"] == 0 for row in records)
                / len(records),
                "draw_rate": sum(row["winner"] == -1 for row in records) / len(records),
            }
            (output / "evaluation.json").write_text(
                json.dumps(summary, indent=2), encoding="utf-8"
            )
            print(json.dumps(summary, indent=2))
        finally:
            try:
                if environment is not None:
                    environment.close()
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()


if __name__ == "__main__":
    main()
