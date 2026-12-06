# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Check, train, evaluate, and export the four-agent native Schola scene."""

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time

OBSERVATIONS = 94
ACTIONS = [3, 3, 3, 5]
AGENTS = ["hider_0", "hider_1", "seeker_0", "seeker_1"]
CONTRACT = {"version": 1, "observations": OBSERVATIONS, "actions": ACTIONS}


def write_json(path, value):
    path.write_text(
        json.dumps(value, indent=2, allow_nan=False) + "\n", encoding="utf-8"
    )


def summarize_episodes(output):
    """Extract environment outcomes independently of RLlib's reward metrics."""
    records = []
    for line in (
        (output / "server_stdout.log")
        .read_text(encoding="utf-8", errors="replace")
        .splitlines()
    ):
        if line.startswith("HIDE_SEEK_EPISODE "):
            records.append(json.loads(line.removeprefix("HIDE_SEEK_EPISODE ")))
    with (output / "episodes.jsonl").open("w", encoding="utf-8") as stream:
        for record in records:
            stream.write(json.dumps(record, allow_nan=False) + "\n")
    hidden = sum(record["hidden_seconds"] for record in records)
    visible = sum(record["visible_seconds"] for record in records)
    return {
        "completed_episodes": len(records),
        "hidden_fraction": hidden / (hidden + visible) if hidden + visible else None,
        "hider_wins": sum(record["winner"] == "hiders" for record in records),
        "tool_attempts": sum(record["tool_attempts"] for record in records),
        "tool_successes": sum(record["tool_successes"] for record in records),
        "box_distance": sum(record["box_distance"] for record in records),
    }


@contextmanager
def server(args):
    repository = Path(__file__).resolve().parents[2]
    executable = shutil.which(args.godot)
    if executable is None:
        raise FileNotFoundError(f"Godot executable not found: {args.godot}")
    args.output.mkdir(parents=True, exist_ok=False)
    command = [
        executable,
        "--path",
        str(repository / "Godot"),
        "--log-file",
        str(args.output / "godot.log"),
        "res://examples/hide_and_seek/training.tscn",
        "--",
        "--train",
        f"-ScholaPort={args.port}",
        f"--prep-steps={args.prep_steps}",
        f"--play-steps={args.play_steps}",
        f"--seed={args.seed}",
    ]
    if not args.windowed:
        command[1:1] = ["--headless", "--fixed-fps", "60"]
    if args.no_tools:
        command.append("--no-tools")
    write_json(
        args.output / "run.json",
        {
            **{
                key: str(value) if isinstance(value, Path) else value
                for key, value in vars(args).items()
            },
            "contract": CONTRACT,
            "command": command,
        },
    )
    log = args.output / "server_stdout.log"
    with log.open("w", encoding="utf-8") as stream:
        process = subprocess.Popen(
            command,
            cwd=repository,
            stdout=stream,
            stderr=subprocess.STDOUT,
            creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
        )
        try:
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError(f"Godot exited; inspect {log}")
                if "waiting for Python" in log.read_text(
                    encoding="utf-8", errors="replace"
                ):
                    break
                time.sleep(0.1)
            else:
                raise TimeoutError(f"Godot startup timed out; inspect {log}")
            yield process
        finally:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=10)


def check(args):
    import numpy as np
    from schola.core.protocols.base_protocol import AutoResetType
    from schola.core.protocols.protobuf.grpc_protocol import GrpcProtocol

    protocol = GrpcProtocol("127.0.0.1", args.port, credential_mode="insecure")
    try:
        protocol.start()
        protocol.send_startup_msg(AutoResetType.DISABLED)
        ids, types, observations, actions = protocol.get_definition()
        if len(ids) != 1 or set(ids[0]) != set(AGENTS):
            raise ValueError(f"Unexpected roster: {ids}")
        for index, agent in enumerate(AGENTS):
            if observations[0][agent].shape != (OBSERVATIONS,):
                raise ValueError(f"Wrong observation shape for {agent}")
            if list(actions[0][agent].nvec) != ACTIONS:
                raise ValueError(f"Wrong actions for {agent}")
            if types[0][agent] != agent.split("_")[0]:
                raise ValueError(f"Wrong shared policy type for {agent}")
            actions[0][agent].seed(args.seed + index)
        first, _ = protocol.send_reset_msg(seeds=[args.seed])
        second, _ = protocol.send_reset_msg(seeds=[args.seed])
        for agent in AGENTS:
            np.testing.assert_allclose(first[0][agent], second[0][agent], atol=1e-6)
        episodes = 0
        steps = 0
        started = time.monotonic()
        while episodes < args.episodes:
            result = protocol.send_action_msg(
                {0: {agent: actions[0][agent].sample() for agent in AGENTS}}, actions[0]
            )
            obs, rewards, terminated, truncated, _, _, _ = result
            steps += 1
            for agent in AGENTS:
                if not observations[0][agent].contains(obs[0][agent]):
                    raise ValueError(f"Out-of-space observation for {agent}")
            if abs(sum(rewards[0].values())) > 1e-6:
                raise ValueError("Team rewards are not zero-sum")
            if any(terminated[0].values()) or any(truncated[0].values()):
                if not all(truncated[0].values()):
                    raise ValueError("Agents must truncate together at the time limit")
                episodes += 1
                protocol.send_reset_msg(seeds=[args.seed + episodes])
        return {
            "episodes": episodes,
            "steps": steps,
            "steps_per_second": steps / (time.monotonic() - started),
        }
    finally:
        protocol.close()


def train_or_evaluate(args):
    import ray
    import torch
    from ray.rllib.algorithms.ppo import PPOConfig
    from ray.rllib.policy.policy import PolicySpec
    from schola.rllib.connectors import schola_env_to_module_flatten_connector
    from schola.rllib.env_runner import ScholaEnvRunner
    from schola.rllib.policy_mapping import (
        ENV_CONFIG_POLICY_MAPPING_RECORD_KEY,
        make_policy_mapping_fn_from_dict,
        schola_algorithm_subclass,
    )
    from schola.scripts.common.settings import CredentialMode
    from schola.scripts.rllib.settings import RllibEnvironmentSettings
    from schola.scripts.rllib.utils import discover_env_metadata

    torch.set_num_threads(args.threads)
    if args.gpus and not torch.cuda.is_available():
        raise RuntimeError(
            "--gpus 1 requires a working CUDA-enabled PyTorch installation"
        )
    if args.resume:
        metadata = json.loads((args.resume / "hide_seek.json").read_text())
        if metadata["contract"] != CONTRACT:
            raise ValueError("Checkpoint observation/action contract differs")
        for key in ("prep_steps", "play_steps", "no_tools"):
            if metadata[key] != getattr(args, key):
                raise ValueError(f"Resume/eval must preserve --{key.replace('_', '-')}")
    settings = RllibEnvironmentSettings()
    settings.protocol_settings.port = args.port
    settings.protocol_settings.url = "127.0.0.1"
    settings.protocol_settings.credential_mode = CredentialMode.INSECURE
    ids, mapping, environment_config = discover_env_metadata(settings)
    if set(ids) != set(AGENTS) or set(mapping.values()) != {"hider", "seeker"}:
        raise ValueError(f"Unexpected policies: {mapping}")
    environment_config[ENV_CONFIG_POLICY_MAPPING_RECORD_KEY] = mapping
    ray.init(
        num_cpus=max(1, args.threads),
        num_gpus=args.gpus,
        include_dashboard=False,
        log_to_driver=False,
    )
    algorithm = None
    try:
        config = (
            PPOConfig()
            .api_stack(
                enable_rl_module_and_learner=True,
                enable_env_runner_and_connector_v2=True,
            )
            .environment(env_config=environment_config, disable_env_checking=True)
            .framework("torch")
            .env_runners(
                env_runner_cls=ScholaEnvRunner,
                num_env_runners=0,
                env_to_module_connector=schola_env_to_module_flatten_connector,
                rollout_fragment_length=128,
            )
            .multi_agent(
                policies={role: PolicySpec() for role in ("hider", "seeker")},
                policy_mapping_fn=make_policy_mapping_fn_from_dict(mapping),
            )
            .resources(num_gpus=args.gpus)
            .learners(num_learners=0, num_gpus_per_learner=args.gpus)
            .rl_module(
                model_config={"fcnet_hiddens": [128, 128], "fcnet_activation": "relu"}
            )
            .training(
                lr=0.0003,
                gamma=0.995,
                num_epochs=3,
                train_batch_size_per_learner=args.batch_size,
                minibatch_size=128,
                entropy_coeff=0.02,
            )
            .debugging(seed=args.seed, log_level="ERROR")
        )
        algorithm = schola_algorithm_subclass(config.algo_class)(config=config)
        if args.resume:
            algorithm.restore_from_path(str(args.resume))
        if args.mode == "evaluate":
            episodes = algorithm.env_runner.sample(
                num_episodes=args.episodes, explore=False
            )
            if len(episodes) < args.episodes:
                raise RuntimeError(
                    "Evaluation did not return the requested episode count"
                )
            return {"evaluated_episodes": len(episodes), "checkpoint": str(args.resume)}
        start_steps = int(metadata["lifetime_steps"]) if args.resume else 0
        sampled = start_steps
        iteration = 0
        last_checkpoint = None
        started = time.monotonic()
        with (args.output / "metrics.jsonl").open("w", encoding="utf-8") as stream:
            while sampled - start_steps < args.steps:
                result = algorithm.train()
                sampled = int(result["num_env_steps_sampled_lifetime"])
                iteration += 1
                progress = {
                    "lifetime_steps": sampled,
                    "additional_steps": sampled - start_steps,
                    "elapsed_seconds": time.monotonic() - started,
                    "losses": {
                        role: float(result["learners"][role]["total_loss"])
                        for role in ("hider", "seeker")
                    },
                }
                stream.write(json.dumps(progress, allow_nan=False) + "\n")
                stream.flush()
                print(json.dumps(progress), flush=True)
                if (
                    iteration % args.save_every == 0
                    or sampled - start_steps >= args.steps
                ):
                    last_checkpoint = args.output / f"checkpoint_{sampled:09d}"
                    algorithm.save_to_path(str(last_checkpoint))
                    write_json(
                        last_checkpoint / "hide_seek.json",
                        {
                            "contract": CONTRACT,
                            "lifetime_steps": sampled,
                            "prep_steps": args.prep_steps,
                            "play_steps": args.play_steps,
                            "no_tools": args.no_tools,
                        },
                    )
        return {
            "checkpoint": str(last_checkpoint),
            "additional_steps": sampled - start_steps,
        }
    finally:
        if algorithm is not None:
            algorithm.stop()
        ray.shutdown()


def export(args):
    import gymnasium as gym
    import numpy as np
    from onnx.reference import ReferenceEvaluator
    import torch
    from ray.rllib.core.rl_module.rl_module import RLModule
    from schola.rllib.export import export_onnx_from_policy

    metadata = json.loads((args.resume / "hide_seek.json").read_text())
    if metadata["contract"] != CONTRACT:
        raise ValueError("Checkpoint contract differs")
    args.output.mkdir(parents=True, exist_ok=False)
    manifest = {
        **CONTRACT,
        **{key: metadata[key] for key in ("prep_steps", "play_steps", "no_tools")},
        "models": {},
    }
    observations = (
        np.random.default_rng(42).uniform(-1, 1, (32, OBSERVATIONS)).astype(np.float32)
    )
    for role in ("hider", "seeker"):
        module = RLModule.from_checkpoint(
            str(args.resume / "learner_group/learner/rl_module" / role)
        )
        path = args.output / f"{role}.onnx"
        export_onnx_from_policy(
            module,
            path,
            gym.spaces.Box(-1, 1, (OBSERVATIONS,), dtype=np.float32),
            gym.spaces.MultiDiscrete(ACTIONS),
        )
        session = ReferenceEvaluator(str(path))
        with torch.no_grad():
            logits = module.forward_inference({"obs": torch.from_numpy(observations)})[
                "action_dist_inputs"
            ]
            expected = (
                torch.stack(
                    [part.argmax(-1) for part in logits.split(ACTIONS, dim=-1)], dim=-1
                )
                .cpu()
                .numpy()
            )
        actual = np.vstack(
            [
                session.run(None, {session.input_names[0]: value[None]})[0].reshape(
                    1, -1
                )
                for value in observations
            ]
        )
        np.testing.assert_array_equal(actual, expected)
        manifest["models"][role] = {
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "parity_samples": len(observations),
        }
    write_json(args.output / "manifest.json", manifest)
    return {"policy_directory": str(args.output), "parity": "passed"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("check", "train", "evaluate", "export"))
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--port", type=int, default=8100)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--resume", type=Path)
    parser.add_argument("--steps", type=int, default=100000)
    parser.add_argument("--episodes", type=int, default=3)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--prep-steps", type=int, default=120)
    parser.add_argument("--play-steps", type=int, default=900)
    parser.add_argument("--batch-size", type=int, default=1024)
    parser.add_argument(
        "--save-every",
        type=int,
        default=10,
        help="Checkpoint interval in PPO iterations",
    )
    parser.add_argument("--threads", type=int, default=1)
    parser.add_argument("--gpus", type=int, choices=(0, 1), default=0)
    parser.add_argument("--no-tools", action="store_true")
    parser.add_argument("--windowed", action="store_true")
    args = parser.parse_args()
    if (
        not 1 <= args.port <= 65535
        or not 0 <= args.prep_steps <= 600
        or not 30 <= args.play_steps <= 6000
    ):
        parser.error("Port or episode lengths are outside scene limits")
    if (
        min(args.steps, args.episodes, args.save_every, args.threads) < 1
        or args.batch_size < 128
        or args.batch_size % 128
    ):
        parser.error("Counts must be positive; batch size must be a multiple of 128")
    if args.mode in ("evaluate", "export") and args.resume is None:
        parser.error("Evaluation/export requires --resume <checkpoint>")
    args.output = args.output.resolve()
    if args.resume:
        args.resume = args.resume.resolve()
    if args.mode == "export":
        summary = export(args)
    else:
        with server(args):
            summary = check(args) if args.mode == "check" else train_or_evaluate(args)
        summary["environment"] = summarize_episodes(args.output)
    write_json(args.output / "summary.json", summary)
    print(json.dumps(summary), flush=True)


if __name__ == "__main__":
    main()
