# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Evaluate on fixed seeds and alternating sides against a script or frozen policy."""

import argparse
import json
from pathlib import Path
import subprocess


def load_policy(checkpoint):
    from ray.rllib.core.rl_module.rl_module import RLModule

    module = RLModule.from_checkpoint(
        Path(checkpoint).resolve() / "learner_group/learner/rl_module/learner"
    )
    module.eval()
    return module


def policy_actions(module, observations, agent_ids):
    import numpy as np
    import torch
    from ray.rllib.core.columns import Columns

    with torch.no_grad():
        prediction = module.forward_inference(
            {
                Columns.OBS: torch.as_tensor(
                    np.stack([observations[agent] for agent in agent_ids]),
                    dtype=torch.float32,
                )
            }
        )
        distribution = module.get_inference_action_dist_cls().from_logits(
            prediction[Columns.ACTION_DIST_INPUTS]
        )
        actions = distribution.to_deterministic().sample().cpu().numpy()
    return dict(zip(agent_ids, actions))


def evaluate_run(
    godot,
    checkpoint,
    output,
    *,
    opponent_checkpoint=None,
    episodes=20,
    first_seed=10000,
    port=8101,
):
    """Run CPU policy inference in a separate arena; return per-team metrics."""
    import numpy as np
    import torch
    from schola.core.protocols.protobuf.grpc_protocol import GrpcProtocol
    from schola.core.simulators.external_simulator import ExternalSimulator
    from schola.rllib.env import RayEnv

    if episodes < 1:
        raise ValueError("Evaluation needs at least one episode")
    torch.set_num_threads(2)
    module = load_policy(checkpoint) if checkpoint else None
    opponent = load_policy(opponent_checkpoint) if opponent_checkpoint else None
    output = Path(output).resolve()
    output.mkdir(parents=True, exist_ok=False)
    project = Path(__file__).resolve().parents[2]
    environment = None
    command = [
        str(Path(godot).resolve()),
        "--headless",
        "--fixed-fps",
        "1000",
        "--path",
        str(project),
        "res://examples/neural_swarm/train.tscn",
        "--",
        f"-ScholaPort={port}",
    ]
    if opponent is not None:
        command.append("--arena-opponent=policy")
    with (output / "godot.log").open("w", encoding="utf-8") as log:
        process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
        try:
            environment = RayEnv(
                GrpcProtocol("127.0.0.1", port, credential_mode="insecure"),
                ExternalSimulator(),
            )
            records = []
            for seed in range(first_seed, first_seed + episodes):
                mirrored = bool((seed - first_seed) % 2)
                observations, _ = environment.reset(
                    seed=seed, options={"mirror": mirrored}
                )

                if len(observations) != 8 or any(
                    not np.allclose(observation[:2], [1.0, 1.0])
                    for observation in observations.values()
                ):
                    raise RuntimeError(
                        "Evaluation reset did not restore eight healthy agents"
                    )
                rng = np.random.default_rng(seed)
                team_return = 0.0
                for step in range(1, 602):
                    actions = {
                        agent: np.zeros(3, dtype=np.int32) for agent in observations
                    }
                    blue = sorted(
                        agent
                        for agent in observations
                        if int(agent.rsplit("_", 1)[1]) < 4
                    )
                    red = sorted(set(observations) - set(blue))
                    if module is None:
                        actions.update(
                            {
                                agent: np.array(
                                    [rng.integers(9), rng.integers(2), 0],
                                    dtype=np.int32,
                                )
                                for agent in blue
                            }
                        )
                    else:
                        actions.update(policy_actions(module, observations, blue))
                    if opponent is not None:
                        actions.update(policy_actions(opponent, observations, red))
                    observations, rewards, terminated, truncated, infos = (
                        environment.step(actions)
                    )
                    team_return += rewards["agent_0"]
                    if terminated["__all__"] or truncated["__all__"]:
                        info = infos["agent_0"]
                        if (info["mirrored"].lower() == "true") != mirrored:
                            raise RuntimeError(
                                "Evaluation side selection was not applied"
                            )
                        records.append(
                            {
                                "seed": seed,
                                "mirrored": mirrored,
                                "steps": step,
                                "winner": int(info["winner"]),
                                "blue_return": team_return,
                                "blue_health": float(info["blue_health"]),
                                "red_health": float(info["red_health"]),
                            }
                        )
                        break
                else:
                    raise RuntimeError("Arena exceeded its 600-step episode limit")
            summary = {
                "policy": str(Path(checkpoint).resolve()) if checkpoint else "random",
                "opponent": (
                    str(Path(opponent_checkpoint).resolve())
                    if opponent_checkpoint
                    else "scripted_nearest_enemy"
                ),
                "splitting": False,
                "episodes": records,
                "blue_win_rate": sum(row["winner"] == 0 for row in records)
                / len(records),
                "draw_rate": sum(row["winner"] == -1 for row in records) / len(records),
                "mean_health_difference": sum(
                    row["blue_health"] - row["red_health"] for row in records
                )
                / len(records),
            }
            (output / "evaluation.json").write_text(
                json.dumps(summary, indent=2), encoding="utf-8"
            )
            return summary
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--checkpoint", type=Path)
    parser.add_argument("--opponent-checkpoint", type=Path)
    parser.add_argument("--episodes", type=int, default=20)
    parser.add_argument("--first-seed", type=int, default=10000)
    parser.add_argument("--port", type=int, default=8101)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.episodes < 1 or not 1 <= args.port <= 65535:
        parser.error("episodes must be positive and port must be in 1..65535")
    if not args.godot.is_file():
        parser.error("--godot must point to a Godot executable")
    summary = evaluate_run(**vars(args))
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
