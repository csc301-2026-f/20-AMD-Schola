# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Train the fixed-population blue swarm against Godot's scripted red baseline."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time


def policy_mapping(agent_id, *args, **kwargs):
    """Map teammates to one shared policy; only blue is updated in this baseline."""
    return "learner" if int(agent_id.rsplit("_", 1)[1]) < 4 else "opponent"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--iterations", type=int, default=100)
    parser.add_argument("--port", type=int, default=8100)
    parser.add_argument("--gpu", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.iterations < 1 or not 1 <= args.port <= 65535:
        parser.error("iterations must be positive and port must be in 1..65535")
    if not args.godot.is_file():
        parser.error("--godot must point to a Godot executable")

    import ray
    import torch
    from ray.rllib.algorithms.ppo import PPOConfig
    from ray.tune.logger import UnifiedLogger
    from schola.core.protocols.protobuf.grpc_protocol import GrpcProtocol
    from schola.core.simulators.external_simulator import ExternalSimulator
    from schola.rllib.env_runner import ScholaEnvRunner

    if args.gpu and not torch.cuda.is_available():
        parser.error("CUDA is unavailable; install the matching PyTorch CUDA build")
    project = Path(__file__).resolve().parents[2]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)

    def create_logger(config):
        logdir = output / "rllib_logs"
        logdir.mkdir(exist_ok=True)
        return UnifiedLogger(config, logdir=str(logdir), loggers=None)

    metadata = {
        **vars(args),
        "godot": str(args.godot.resolve()),
        "output": str(output),
        "torch": torch.__version__,
        "ray": ray.__version__,
        "source_sha256": {
            name: hashlib.sha256(
                (Path(__file__).parent / name).read_bytes()
            ).hexdigest()
            for name in ["simulation.gd", "environment.gd", "agent.gd", "train.py"]
        },
        "opponent": "scripted_nearest_enemy",
        "splitting": False,
        "population": "4v4; dead agents retained as absorbing states",
        "stop": "fixed PPO iteration count; checkpoint every 5 iterations and at exit",
    }
    (output / "config.json").write_text(
        json.dumps(metadata, indent=2), encoding="utf-8"
    )
    torch.set_num_threads(2)
    algorithm = None
    process = None
    try:
        ray.init(num_cpus=4, num_gpus=int(args.gpu), include_dashboard=False)
        config = (
            PPOConfig()
            .environment(
                env_config={
                    "protocol": GrpcProtocol,
                    "protocol_args": {
                        "url": "127.0.0.1",
                        "port": args.port,
                        "credential_mode": "insecure",
                        "environment_start_timeout": 120,
                    },
                    "simulator": ExternalSimulator,
                },
                disable_env_checking=True,
            )
            .env_runners(
                env_runner_cls=ScholaEnvRunner,
                num_env_runners=0,
                rollout_fragment_length=128,
            )
            .multi_agent(
                policies={"learner", "opponent"},
                policy_mapping_fn=policy_mapping,
                policies_to_train=["learner"],
                count_steps_by="env_steps",
            )
            .learners(num_learners=0, num_gpus_per_learner=int(args.gpu))
            .rl_module(model_config={"fcnet_hiddens": [64, 64]})
            .training(
                train_batch_size_per_learner=1024,
                minibatch_size=128,
                num_epochs=5,
                lr=0.0003,
                gamma=0.995,
            )
            .debugging(seed=args.seed)
        )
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
            algorithm = config.build_algo(logger_creator=create_logger)
            started = time.perf_counter()
            with (output / "metrics.jsonl").open("w", encoding="utf-8") as metrics:
                for iteration in range(1, args.iterations + 1):
                    result = algorithm.train()
                    record = {
                        "iteration": iteration,
                        "wall_seconds": time.perf_counter() - started,
                        "env_runners": result.get("env_runners", {}),
                        "learners": result.get("learners", {}),
                    }
                    line = json.dumps(record, default=str)
                    metrics.write(line + "\n")
                    metrics.flush()
                    sampled = record["env_runners"].get(
                        "num_env_steps_sampled_lifetime"
                    )
                    blue_return = (
                        record["env_runners"]
                        .get("agent_episode_returns_mean", {})
                        .get("agent_0")
                    )
                    print(
                        f"iteration={iteration} arena_steps={sampled} blue_team_return={blue_return} wall_seconds={record['wall_seconds']:.1f}",
                        flush=True,
                    )
                    if iteration % 5 == 0:
                        algorithm.save_to_path(
                            str(output / f"checkpoint_{iteration:05d}")
                        )
    finally:
        try:
            if algorithm is not None:
                try:
                    algorithm.save_to_path(str(output / "checkpoint_final"))
                finally:
                    algorithm.stop()
        finally:
            if process is not None and process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            ray.shutdown()


if __name__ == "__main__":
    main()
