# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Train a shared swarm policy with frozen-opponent self-play and resumable runs."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import signal
import subprocess
import time

from league import OpponentPool, prune_checkpoints, write_json


def policy_mapping(agent_id, *args, **kwargs):
    return "learner" if int(agent_id.rsplit("_", 1)[1]) < 4 else "opponent"


def source_hashes():
    return {
        name: hashlib.sha256((Path(__file__).parent / name).read_bytes()).hexdigest()
        for name in [
            "simulation.gd",
            "environment.gd",
            "agent.gd",
            "train.py",
            "league.py",
            "evaluate.py",
        ]
    }


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    destination = parser.add_mutually_exclusive_group(required=True)
    destination.add_argument("--output", type=Path)
    destination.add_argument(
        "--resume", type=Path, help="Resume a run directory from latest.json"
    )
    parser.add_argument(
        "--warm-start",
        type=Path,
        help="Import learner weights from an older checkpoint; start a new league",
    )
    parser.add_argument("--mode", choices=["scripted", "selfplay"])
    parser.add_argument("--seed", type=int)
    parser.add_argument(
        "--iterations",
        type=int,
        help="Additional iterations; defaults to 100 when --hours is absent",
    )
    parser.add_argument(
        "--hours",
        type=float,
        help="Additional wall-clock hours; finish the current iteration before stopping",
    )
    parser.add_argument("--port", type=int, default=8100)
    parser.add_argument("--gpu", action="store_true", default=None)
    parser.add_argument("--snapshot-every", type=int)
    parser.add_argument("--checkpoint-every", type=int)
    parser.add_argument("--eval-every", type=int, help="0 disables periodic evaluation")
    parser.add_argument("--eval-episodes", type=int)
    parser.add_argument("--pool-size", type=int)
    parser.add_argument("--keep-checkpoints", type=int)
    args = parser.parse_args()
    defaults = {
        "mode": "selfplay",
        "seed": 1,
        "gpu": False,
        "snapshot_every": 25,
        "checkpoint_every": 25,
        "eval_every": 100,
        "eval_episodes": 10,
        "pool_size": 8,
        "keep_checkpoints": 3,
    }
    if args.resume:
        if args.warm_start:
            parser.error("--warm-start starts a new run; use it with --output")
        saved = json.loads((args.resume / "config.json").read_text(encoding="utf-8"))
        for name in defaults:
            if getattr(args, name) is not None and getattr(args, name) != saved[name]:
                parser.error(f"Resuming requires the saved {name}={saved[name]!r}")
            setattr(args, name, saved[name])
        for name in ["simulation.gd", "environment.gd", "agent.gd"]:
            if saved["source_sha256"][name] != source_hashes()[name]:
                parser.error("Arena mechanics changed; use --warm-start in a new run")
    else:
        for name, value in defaults.items():
            if getattr(args, name) is None:
                setattr(args, name, value)
    if args.iterations is None and args.hours is None:
        args.iterations = 100
    if args.iterations is not None and args.iterations < 1:
        parser.error("--iterations must be positive")
    if args.hours is not None and (not math.isfinite(args.hours) or args.hours <= 0):
        parser.error("--hours must be finite and positive")
    if not 1 <= args.port <= 65534:
        parser.error("port must be in 1..65534; evaluation uses port + 1")
    for name in [
        "snapshot_every",
        "checkpoint_every",
        "eval_episodes",
        "keep_checkpoints",
    ]:
        if getattr(args, name) < 1:
            parser.error(f"{name} must be positive")
    if args.eval_every < 0 or args.pool_size < 2:
        parser.error("eval-every must be nonnegative and pool-size at least two")
    if not args.godot.is_file():
        parser.error("--godot must point to a Godot executable")
    return args


def main():
    args = parse_args()
    import ray
    import torch
    from ray.rllib.algorithms.ppo import PPOConfig
    from ray.tune.logger import UnifiedLogger
    from schola.core.protocols.protobuf.grpc_protocol import GrpcProtocol
    from schola.core.simulators.external_simulator import ExternalSimulator
    from schola.rllib.env_runner import ScholaEnvRunner
    from evaluate import evaluate_run, load_policy

    if args.gpu and not torch.cuda.is_available():
        raise RuntimeError(
            "CUDA unavailable; source the lab environment before running"
        )
    output = (args.resume or args.output).resolve()
    if args.resume is None:
        output.mkdir(parents=True, exist_ok=False)
    lock = output / "run.lock"
    with lock.open("x", encoding="utf-8") as handle:
        json.dump({"pid": os.getpid(), "host": os.environ.get("HOSTNAME", "")}, handle)
    started = time.monotonic()
    stop_requested = False

    def request_stop(_signum, _frame):
        nonlocal stop_requested
        stop_requested = True

    previous_signals = {
        sig: signal.signal(sig, request_stop) for sig in [signal.SIGINT, signal.SIGTERM]
    }
    algorithm = None
    process = None
    iteration = 0
    previous_wall = 0.0
    sequence = 0
    best = None
    anchor = None
    pool = OpponentPool(output / "opponents", args.seed, args.pool_size)
    torch.set_num_threads(2)

    def create_logger(config):
        logdir = output / "rllib_logs"
        logdir.mkdir(exist_ok=True)
        return UnifiedLogger(config, logdir=str(logdir), loggers=None)

    def state(checkpoint):
        return {
            "version": 1,
            "iteration": iteration,
            "sequence": sequence,
            "wall_seconds": previous_wall + time.monotonic() - started,
            "anchor": anchor,
            "best": best,
            "pool": pool.export(checkpoint / "opponents"),
        }

    def save_checkpoint():
        nonlocal sequence, anchor
        checkpoint = output / "checkpoints" / f"checkpoint_{sequence:06d}"
        sequence += 1
        algorithm.save_to_path(str(checkpoint))
        if anchor is None:
            anchor = str(checkpoint.relative_to(output))
        write_json(checkpoint / "arena_state.json", state(checkpoint))
        write_json(
            output / "latest.json",
            {"checkpoint": str(checkpoint.relative_to(output)), "iteration": iteration},
        )
        protected = [output / anchor, checkpoint]
        if best is not None:
            protected.append(output / best["checkpoint"])
        prune_checkpoints(output / "checkpoints", args.keep_checkpoints, protected)
        return checkpoint

    try:
        if args.resume is None:
            metadata = {
                name: str(value) if isinstance(value, Path) else value
                for name, value in vars(args).items()
            }
            metadata.update(
                {
                    "torch": torch.__version__,
                    "ray": ray.__version__,
                    "source_sha256": source_hashes(),
                    "splitting": False,
                    "population": "4v4; dead agents retained as absorbing states",
                }
            )
            write_json(output / "config.json", metadata)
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
                batch_mode="complete_episodes",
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
        command = [
            str(args.godot.resolve()),
            "--headless",
            "--fixed-fps",
            "1000",
            "--path",
            str(Path(__file__).resolve().parents[2]),
            "res://examples/neural_swarm/train.tscn",
            "--",
            f"-ScholaPort={args.port}",
            "--arena-randomize-sides",
        ]
        if args.mode == "selfplay":
            command.append("--arena-opponent=policy")
        with (output / "godot.log").open("a", encoding="utf-8") as log:
            process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
            algorithm = config.build_algo(logger_creator=create_logger)
            if args.resume:
                latest = json.loads(
                    (output / "latest.json").read_text(encoding="utf-8")
                )
                checkpoint = output / latest["checkpoint"]
                saved = json.loads(
                    (checkpoint / "arena_state.json").read_text(encoding="utf-8")
                )
                algorithm.restore_from_path(str(checkpoint))
                iteration, sequence, previous_wall = (
                    saved["iteration"],
                    saved["sequence"],
                    saved["wall_seconds"],
                )
                anchor, best = saved["anchor"], saved["best"]
                pool.restore(checkpoint / "opponents", saved["pool"])
            else:
                if args.warm_start:
                    algorithm.set_weights(
                        {"learner": load_policy(args.warm_start).get_state()}
                    )
                pool.add(0, algorithm.get_weights(["learner"])["learner"])
                save_checkpoint()
            initial_iteration = iteration
            with (output / "metrics.jsonl").open("a", encoding="utf-8") as metrics:
                while not stop_requested:
                    if (
                        args.iterations is not None
                        and iteration - initial_iteration >= args.iterations
                    ):
                        break
                    if (
                        args.hours is not None
                        and time.monotonic() - started >= args.hours * 3600
                    ):
                        break
                    opponent_iteration = None
                    if args.mode == "selfplay":
                        opponent_iteration, weights = pool.select()
                        algorithm.set_weights({"opponent": weights})
                    result = algorithm.train()
                    iteration += 1
                    record = {
                        "iteration": iteration,
                        "opponent_iteration": opponent_iteration,
                        "wall_seconds": previous_wall + time.monotonic() - started,
                        "env_runners": result.get("env_runners", {}),
                        "learners": result.get("learners", {}),
                    }
                    metrics.write(
                        json.dumps(
                            record,
                            default=lambda value: (
                                value.tolist()
                                if hasattr(value, "tolist")
                                else str(value)
                            ),
                        )
                        + "\n"
                    )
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
                        f"iteration={iteration} arena_steps={sampled} blue_team_return={blue_return} opponent={opponent_iteration} wall_seconds={record['wall_seconds']:.1f}",
                        flush=True,
                    )
                    if iteration % args.snapshot_every == 0:
                        pool.add(
                            iteration, algorithm.get_weights(["learner"])["learner"]
                        )
                    evaluate_now = (
                        args.eval_every > 0
                        and iteration % args.eval_every == 0
                        and not stop_requested
                        and (
                            args.hours is None
                            or time.monotonic() - started < args.hours * 3600
                        )
                    )
                    if evaluate_now or iteration % args.checkpoint_every == 0:
                        checkpoint = save_checkpoint()
                        if evaluate_now:
                            evaluations = {}
                            with torch.random.fork_rng(devices=[]):
                                for name, reference in [
                                    ("scripted", None),
                                    ("anchor", output / anchor),
                                ]:
                                    evaluations[name] = evaluate_run(
                                        args.godot,
                                        checkpoint,
                                        output
                                        / "evaluations"
                                        / f"iteration_{iteration:08d}"
                                        / name,
                                        opponent_checkpoint=reference,
                                        episodes=args.eval_episodes,
                                        port=args.port + 1,
                                    )
                            scripted = evaluations["scripted"]
                            score = [
                                scripted["blue_win_rate"] + 0.5 * scripted["draw_rate"],
                                scripted["mean_health_difference"],
                            ]
                            if best is None or score > best["score"]:
                                best = {
                                    "score": score,
                                    "iteration": iteration,
                                    "checkpoint": str(checkpoint.relative_to(output)),
                                }
                                write_json(output / "best.json", best)
                            write_json(
                                checkpoint / "arena_state.json", state(checkpoint)
                            )
                            print(
                                f"evaluation iteration={iteration} scripted_win_rate={scripted['blue_win_rate']:.3f} anchor_win_rate={evaluations['anchor']['blue_win_rate']:.3f}",
                                flush=True,
                            )
            checkpoint = save_checkpoint()
            write_json(
                output / "status.json",
                {
                    "status": "stopped" if stop_requested else "complete",
                    "iteration": iteration,
                    "checkpoint": str(checkpoint.relative_to(output)),
                },
            )
            print(f"Saved latest checkpoint: {checkpoint}", flush=True)
    except BaseException as error:
        write_json(
            output / "status.json",
            {"status": "failed", "iteration": iteration, "error": repr(error)},
        )
        raise
    finally:
        try:
            if algorithm is not None:
                algorithm.stop()
        finally:
            try:
                if process is not None and process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
                ray.shutdown()
            finally:
                for sig, handler in previous_signals.items():
                    signal.signal(sig, handler)
                lock.unlink()


if __name__ == "__main__":
    main()
