# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Train/evaluate runner and seeker curricula using the native Godot plugin."""

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time


def load_role(algorithm, checkpoint, role):
    from ray.rllib.core.rl_module.rl_module import RLModule

    module = RLModule.from_checkpoint(
        str(checkpoint.resolve() / "learner_group/learner/rl_module" / role)
    )
    algorithm.set_weights({role: module.get_state()})


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, allow_nan=False) + "\n")


def weight_digest(module):
    import numpy as np

    digest = hashlib.sha256()
    for key, value in sorted(module.get_state().items()):
        if hasattr(value, "detach"):
            value = value.detach().cpu().numpy()
        digest.update(key.encode())
        digest.update(np.ascontiguousarray(value).tobytes())
    return digest.hexdigest()


def warm_start(algorithm, role, dataset, epochs):
    import numpy as np
    import torch

    data = np.load(dataset)
    observations = torch.as_tensor(data["observations"], dtype=torch.float32)
    actions = torch.as_tensor(data["actions"], dtype=torch.long)
    before = weight_digest(algorithm.get_module(role))
    if (
        observations.ndim != 2
        or observations.shape[1] != 40
        or len(actions) != len(observations)
    ):
        raise ValueError(
            "Demonstrations must contain aligned Box(40) observations and actions"
        )

    def fit(learner):
        module = learner.module[role]
        module.train()
        optimizer = torch.optim.Adam(module.parameters(), lr=0.001)
        for _ in range(epochs):
            order = torch.randperm(len(actions))
            for batch in order.split(256):
                logits = module.forward_train({"obs": observations[batch]})[
                    "action_dist_inputs"
                ]
                loss = torch.nn.functional.cross_entropy(logits, actions[batch])
                optimizer.zero_grad()
                loss.backward()
                torch.nn.utils.clip_grad_norm_(module.parameters(), 1.0)
                optimizer.step()
        # Actor weights have been warm-started; discard stale PPO Adam moments.
        for _, ppo_optimizer in learner.get_optimizers_for_module(role):
            ppo_optimizer.state.clear()
        return len(actions)

    algorithm.learner_group.foreach_learner(fit)
    # BC does not increment RLlib's PPO weight sequence number. The regular
    # versioned broadcast can therefore skip these weights; force local sync.
    algorithm.set_weights(algorithm.learner_group.get_weights())
    if before == weight_digest(algorithm.get_module(role)):
        raise RuntimeError("Demonstration weights did not reach the sampling policy")
    print(
        f"Demonstration warm start: {role}, {len(actions)} states, {epochs} epochs",
        flush=True,
    )


def run(args):
    repository = Path(__file__).resolve().parents[2]
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    (repository / "Godot/build/.gdignore").touch(exist_ok=True)
    sources = output / "sources"
    sources.mkdir()
    for source in (repository / "Godot/examples/runner_seeker").iterdir():
        if source.suffix in {".gd", ".tscn"}:
            shutil.copy2(source, sources / source.name)
    shutil.copy2(__file__, sources / Path(__file__).name)
    command = [
        str(args.godot.resolve()),
        "--path",
        str(repository / "Godot"),
        "--log-file",
        str(output / "godot.log"),
        "res://examples/runner_seeker/main.tscn",
        "--",
        "--train",
        f"-ScholaPort={args.port}",
        f"--curriculum={args.stage}",
        f"--stage-seed={args.seed}",
        f"--episode-log={output / 'episodes.jsonl'}",
        f"--runner-control={args.runner_control}",
        f"--seeker-control={args.seeker_control}",
        f"--stall-penalty={args.stall_penalty}",
        f"--layout={args.layout}",
    ]
    for role in ["runner", "seeker"]:
        speed = getattr(args, f"{role}_speed")
        if speed is not None:
            command.append(f"--{role}-speed={speed}")
    if args.jumps:
        command.append("--enable-jumps")
    if not args.windowed:
        command[1:1] = ["--headless", "--fixed-fps", "60"]
    write_json(
        output / "run.json",
        {
            **{
                key: str(value) if isinstance(value, Path) else value
                for key, value in vars(args).items()
            },
            "godot": str(args.godot),
            "output": str(output),
            "resume": str(args.resume) if args.resume else None,
            "command": command,
        },
    )
    algorithm = None
    server = None
    ray = None
    started = time.monotonic()
    try:
        with (output / "server_stdout.log").open("w") as server_output:
            server = subprocess.Popen(
                command,
                cwd=repository,
                stdout=server_output,
                stderr=subprocess.STDOUT,
                creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
            )
        for _ in range(300):
            if server.poll() is not None:
                raise RuntimeError("Godot exited; inspect server_stdout.log")
            if "waiting for Python" in (output / "server_stdout.log").read_text(
                errors="replace"
            ):
                break
            time.sleep(0.1)
        else:
            raise TimeoutError("Godot did not start within 30 seconds")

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
        from schola.scripts.rllib.settings import RllibEnvironmentSettings
        from schola.scripts.rllib.utils import discover_env_metadata

        torch.set_num_threads(1)
        settings = RllibEnvironmentSettings()
        settings.protocol_settings.port = args.port
        ids, mapping, environment_config = discover_env_metadata(settings)
        if set(ids) != {"runner", "seeker"}:
            raise ValueError(f"Unexpected agent IDs: {ids}")
        environment_config[ENV_CONFIG_POLICY_MAPPING_RECORD_KEY] = mapping
        ray.init(num_cpus=1, num_gpus=0, include_dashboard=False, log_to_driver=False)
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
                rollout_fragment_length=256,
            )
            .multi_agent(
                policies={policy: PolicySpec() for policy in mapping.values()},
                policy_mapping_fn=make_policy_mapping_fn_from_dict(mapping),
                policies_to_train=(
                    ["runner", "seeker"]
                    if args.train_role == "both"
                    else [args.train_role]
                ),
            )
            .resources(num_gpus=0)
            .learners(num_learners=0, num_gpus_per_learner=0)
            .rl_module(
                model_config={"fcnet_hiddens": [64, 64], "fcnet_activation": "relu"}
            )
            .training(
                lr=0.0003,
                gamma=args.gamma,
                num_epochs=5,
                train_batch_size_per_learner=1024,
                minibatch_size=128,
                entropy_coeff=0.01,
            )
            .debugging(seed=args.seed, log_level="ERROR")
        )
        algorithm = schola_algorithm_subclass(config.algo_class)(config=config)
        restored_steps = 0
        if args.resume:
            algorithm.restore_from_path(str(args.resume.resolve()))
            metadata = json.loads(
                (args.resume / "curriculum_metadata.json").read_text()
            )
            if (
                weight_digest(algorithm.get_module("seeker"))
                != metadata["seeker_weights"]
            ):
                raise RuntimeError(
                    "Restored seeker weights do not match the checkpoint"
                )
            restored_steps = metadata["lifetime_steps"]
        for role in ["runner", "seeker"]:
            override = getattr(args, f"{role}_checkpoint")
            if override:
                from ray.rllib.core.rl_module.rl_module import RLModule

                module = RLModule.from_checkpoint(
                    str(override.resolve() / "learner_group/learner/rl_module" / role)
                )
                algorithm.set_weights({role: module.get_state()})
        weights_before = {
            role: weight_digest(algorithm.get_module(role))
            for role in ["runner", "seeker"]
        }
        trained_roles = (
            ["runner", "seeker"] if args.train_role == "both" else [args.train_role]
        )
        # Learner checkpoints restore their old trainable-role selection as well
        # as weights/optimizers. Reapply this stage's selection after restoring.
        algorithm.set_state(
            {"learner_group": {"learner": {"should_module_be_updated": trained_roles}}}
        )
        if args.blend_checkpoint:
            if args.mode != "train" or args.train_role == "both":
                raise ValueError("Checkpoint averaging requires training one role")
            import numpy as np
            from ray.rllib.core.rl_module.rl_module import RLModule

            role = args.train_role
            current = algorithm.learner_group.get_weights()[role]
            other = RLModule.from_checkpoint(
                str(
                    args.blend_checkpoint.resolve()
                    / "learner_group/learner/rl_module"
                    / role
                )
            ).get_state()
            blended = {
                key: np.asarray(
                    (1 - args.blend_alpha) * value + args.blend_alpha * other[key],
                    dtype=np.asarray(value).dtype,
                )
                for key, value in current.items()
            }
            algorithm.set_weights({role: blended})

            def clear_moments(learner):
                for _, optimizer in learner.get_optimizers_for_module(role):
                    optimizer.state.clear()

            algorithm.learner_group.foreach_learner(clear_moments)
        if args.demonstrations:
            if args.mode != "train" or args.train_role == "both":
                raise ValueError("Demonstration warm start requires training one role")
            warm_start(
                algorithm, args.train_role, args.demonstrations, args.clone_epochs
            )
            warm_checkpoint = output / "warm_start_checkpoint"
            algorithm.save_to_path(str(warm_checkpoint))
            write_json(
                warm_checkpoint / "curriculum_metadata.json",
                {
                    "stage": args.stage,
                    "lifetime_steps": restored_steps,
                    "trained_roles": trained_roles,
                    "runner_weights": weight_digest(algorithm.get_module("runner")),
                    "seeker_weights": weight_digest(algorithm.get_module("seeker")),
                    "demonstrations": str(args.demonstrations),
                },
            )

        if args.mode == "train":
            sampled = restored_steps
            last_save = restored_steps
            with (output / "metrics.jsonl").open("w") as metrics_output:
                iteration = 0
                while sampled < restored_steps + args.steps:
                    if args.opponent_pool and iteration % 5 == 0:
                        opponent = "seeker" if args.train_role == "runner" else "runner"
                        # Validate the preceding frozen segment before switching.
                        if weights_before[opponent] != weight_digest(
                            algorithm.get_module(opponent)
                        ):
                            raise RuntimeError(
                                "Opponent changed within a frozen pool segment"
                            )
                        selected = args.opponent_pool[
                            (iteration // 5) % len(args.opponent_pool)
                        ]
                        load_role(algorithm, Path(selected), opponent)
                        weights_before[opponent] = weight_digest(
                            algorithm.get_module(opponent)
                        )
                        print(f"Frozen opponent pool: {selected}", flush=True)
                    result = algorithm.train()
                    iteration += 1
                    sampled = int(result["num_env_steps_sampled_lifetime"])
                    progress = {
                        "lifetime_steps": sampled,
                        "additional_steps": sampled - restored_steps,
                        "losses": {
                            role: float(result["learners"][role]["total_loss"])
                            for role in trained_roles
                        },
                        "elapsed_seconds": time.monotonic() - started,
                    }
                    metrics_output.write(json.dumps(progress, allow_nan=False) + "\n")
                    metrics_output.flush()
                    print(json.dumps(progress), flush=True)
                    if (
                        sampled - last_save >= args.save_every
                        or sampled >= restored_steps + args.steps
                    ):
                        for role in weights_before:
                            if role not in trained_roles and weights_before[
                                role
                            ] != weight_digest(algorithm.get_module(role)):
                                raise RuntimeError(
                                    f"Frozen {role} weights changed before checkpoint"
                                )
                        checkpoint = output / f"checkpoint_{sampled:09d}"
                        algorithm.save_to_path(str(checkpoint))
                        metadata = {
                            "stage": args.stage,
                            "lifetime_steps": sampled,
                            "seeker_weights": weight_digest(
                                algorithm.get_module("seeker")
                            ),
                            "runner_weights": weight_digest(
                                algorithm.get_module("runner")
                            ),
                            "trained_roles": trained_roles,
                            "settings": {
                                key: value
                                for key, value in json.loads(
                                    (output / "run.json").read_text()
                                ).items()
                                if key not in ["command", "godot", "output"]
                            },
                        }
                        write_json(checkpoint / "curriculum_metadata.json", metadata)
                        last_save = sampled
            summary = {
                "checkpoint": str(checkpoint),
                "lifetime_steps": sampled,
                "additional_steps": sampled - restored_steps,
                "weights_unchanged": {
                    role: weights_before[role]
                    == weight_digest(algorithm.get_module(role))
                    for role in weights_before
                },
                "trained_roles": trained_roles,
                "resumed_from": str(args.resume) if args.resume else None,
            }
            for role in weights_before:
                if role not in trained_roles and not summary["weights_unchanged"][role]:
                    raise RuntimeError(f"Frozen {role} weights changed during training")
        else:
            if not args.resume:
                raise ValueError("Evaluation requires --resume")
            completed = algorithm.env_runner.sample(
                num_episodes=args.episodes, explore=False
            )
            if len(completed) < args.episodes:
                raise RuntimeError(
                    "Evaluation returned fewer completed episodes than requested"
                )
            summary = {
                "evaluated_episodes": len(completed),
                "checkpoint": str(args.resume),
            }
            actions = Counter()
            for episode in completed:
                actions.update(
                    int(action)
                    for action in episode.agent_episodes["seeker"].get_actions()
                )
            summary["seeker_action_counts"] = dict(sorted(actions.items()))
            runner_actions = Counter(
                int(action)
                for episode in completed
                for action in episode.agent_episodes["runner"].get_actions()
            )
            summary["runner_action_counts"] = dict(sorted(runner_actions.items()))
            if args.mode == "collect":
                import numpy as np

                observation_batches = []
                action_batches = []
                for episode in completed:
                    trajectory = episode.agent_episodes[args.train_role]
                    if (
                        args.train_role == "runner"
                        and str(
                            trajectory.get_infos()[-1].get("caught", "true")
                        ).lower()
                        == "true"
                    ):
                        continue
                    observation_batches.append(
                        np.asarray(trajectory.get_observations(), dtype=np.float32)[:-1]
                    )
                    action_batches.append(
                        np.asarray(
                            [
                                int(info["executed_action"])
                                for info in trajectory.get_infos()[1:]
                            ],
                            dtype=np.int64,
                        )
                    )
                if not observation_batches:
                    raise RuntimeError("No successful demonstration trajectories")
                observations = np.concatenate(observation_batches)
                actions = np.concatenate(action_batches)
                if len(observations) != len(actions):
                    raise RuntimeError("Demonstration alignment failed")
                np.savez_compressed(
                    output / "demonstrations.npz",
                    observations=observations,
                    actions=actions,
                )
                summary["demonstration_states"] = len(actions)

        episodes = [
            json.loads(line)
            for line in (output / "episodes.jsonl").read_text().splitlines()
        ]
        catches = sum(episode["caught"] for episode in episodes)
        if episodes and all("navigation" in episode for episode in episodes):
            from benchmark_runner_seeker import summarize

            summary["navigation"] = summarize(episodes)["navigation"]
        summary.update(
            {
                "stage": args.stage,
                "episodes": len(episodes),
                "catches": catches,
                "catch_rate": catches / len(episodes) if episodes else None,
                "escape_rate": 1 - catches / len(episodes) if episodes else None,
                "controls": {
                    role: sorted(
                        {
                            episode.get(f"{role}_control", "unknown")
                            for episode in episodes
                        }
                    )
                    for role in ["runner", "seeker"]
                },
                "mean_episode_steps": (
                    sum(e["steps"] for e in episodes) / len(episodes)
                    if episodes
                    else None
                ),
                "elapsed_seconds": time.monotonic() - started,
            }
        )
        summary["scenarios"] = {}
        for scenario in sorted(
            {episode.get("scenario", "open") for episode in episodes}
        ):
            subset = [
                episode
                for episode in episodes
                if episode.get("scenario", "open") == scenario
            ]
            summary["scenarios"][scenario] = {
                "episodes": len(subset),
                "catches": sum(episode["caught"] for episode in subset),
                "mean_steps": sum(episode["steps"] for episode in subset) / len(subset),
                "seeker_reached_platform_height": sum(
                    episode.get("seeker_peak_height", 0) > 2.5 for episode in subset
                ),
            }
        write_json(output / "summary.json", summary)
        print("SUMMARY " + json.dumps(summary), flush=True)
    finally:
        try:
            if algorithm is not None:
                algorithm.stop()
        finally:
            if server is not None:
                server.terminate()
                try:
                    server.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()
            if ray is not None:
                ray.shutdown()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["train", "eval", "collect"])
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument(
        "--stage",
        choices=["stationary", "slow", "open", "fast", "obstacles", "duel"],
        required=True,
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--resume", type=Path)
    parser.add_argument(
        "--steps", type=int, default=25000, help="Additional steps, including on resume"
    )
    parser.add_argument("--episodes", type=int, default=30)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--port", type=int, default=18001)
    parser.add_argument("--save-every", type=int, default=5000)
    parser.add_argument(
        "--train-role", choices=["seeker", "runner", "both"], default="seeker"
    )
    parser.add_argument(
        "--runner-control",
        choices=["auto", "scripted", "policy", "evader"],
        default="auto",
    )
    parser.add_argument(
        "--seeker-control", choices=["scripted", "policy"], default="policy"
    )
    parser.add_argument("--runner-speed", type=float)
    parser.add_argument("--seeker-speed", type=float)
    parser.add_argument("--runner-checkpoint", type=Path)
    parser.add_argument("--seeker-checkpoint", type=Path)
    parser.add_argument("--jumps", action="store_true")
    parser.add_argument("--stall-penalty", type=float, default=0.05)
    parser.add_argument(
        "--layout", choices=["original", "shifted", "rotated"], default="original"
    )
    parser.add_argument("--gamma", type=float, default=0.99)
    parser.add_argument("--demonstrations", type=Path)
    parser.add_argument("--clone-epochs", type=int, default=40)
    parser.add_argument(
        "--blend-checkpoint",
        type=Path,
        help="Average this role with a compatible retained checkpoint before PPO refinement",
    )
    parser.add_argument("--blend-alpha", type=float, default=0.5)
    parser.add_argument(
        "--opponent-pool",
        nargs="+",
        help="Cycle fixed opponent snapshots every five PPO batches; repeat paths to weight them",
    )
    parser.add_argument(
        "--windowed",
        action="store_true",
        help="Show evaluation at real-time engine pacing",
    )
    arguments = parser.parse_args()
    if arguments.opponent_pool and (
        arguments.mode != "train" or arguments.train_role == "both"
    ):
        parser.error("Opponent pools require training one role")
    if min(arguments.steps, arguments.episodes, arguments.save_every) < 1:
        parser.error("Steps, episodes and save-every must be positive")
    if not 1 <= arguments.port <= 65535:
        parser.error("Port must be between 1 and 65535")
    if not 0 < arguments.gamma <= 1:
        parser.error("Gamma must be in (0, 1]")
    if not 0 <= arguments.blend_alpha <= 1:
        parser.error("Blend alpha must be in [0, 1]")
    if not 0 <= arguments.stall_penalty <= 10:
        parser.error("Stall penalty must be between 0 and 10")
    if arguments.windowed and arguments.mode != "eval":
        parser.error(
            "--windowed is for evaluation; training uses accelerated headless Godot"
        )
    if arguments.mode == "train":
        if arguments.train_role in ["runner", "both"] and (
            arguments.runner_control in ["scripted", "evader"]
            or (
                arguments.runner_control == "auto"
                and arguments.stage not in ["obstacles", "duel"]
            )
        ):
            parser.error("Runner training requires policy control")
        if (
            arguments.train_role in ["seeker", "both"]
            and arguments.seeker_control != "policy"
        ):
            parser.error("Seeker training requires policy control")
    elif not arguments.resume:
        parser.error("Evaluation and collection require --resume")
    run(arguments)
