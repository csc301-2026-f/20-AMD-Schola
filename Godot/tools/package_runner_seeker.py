# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
"""Export a trusted local RLlib checkpoint into a portable inference bundle."""

import argparse
import hashlib
import json
from pathlib import Path


def package(checkpoint, output):
    import gymnasium as gym
    import numpy as np
    from onnx.reference import ReferenceEvaluator
    import torch
    from ray.rllib.core.rl_module.rl_module import RLModule
    from schola.rllib.export import export_onnx_from_policy

    torch.set_num_threads(1)
    output.mkdir(parents=True, exist_ok=True)
    metadata = json.loads((checkpoint / "curriculum_metadata.json").read_text())
    if metadata.get("stage") not in ("obstacles", "duel"):
        raise ValueError(
            "Portable showcase policies require the obstacles/duel contract"
        )
    manifest = {
        "format_version": 1,
        "stage": "obstacles",
        "runner_speed": 5.0,
        "seeker_speed": 5.5,
        "max_steps": 360,
        "observations": 40,
        "actions": 10,
        "jumps": False,
        "source_checkpoint": f"{checkpoint.parent.name}/{checkpoint.name}",
        "training": {
            key: metadata.get("settings", {}).get(key)
            for key in ("seed", "steps", "train_role", "stall_penalty", "layout")
        },
        "models": {},
    }
    for role in ("runner", "seeker"):
        module = RLModule.from_checkpoint(
            str(checkpoint.resolve() / "learner_group/learner/rl_module" / role)
        )
        digest_builder = hashlib.sha256()
        # Metadata records the sampling actor, without the learner's critic.
        for key, value in sorted(module.get_state(inference_only=True).items()):
            digest_builder.update(key.encode())
            digest_builder.update(np.ascontiguousarray(value).tobytes())
        digest = digest_builder.hexdigest()
        if digest != metadata[f"{role}_weights"]:
            raise ValueError(f"{role} weights do not match checkpoint metadata")
        path = output / f"{role}.onnx"
        export_onnx_from_policy(
            module, path, gym.spaces.Box(-1, 1, (40,)), gym.spaces.Discrete(10)
        )
        # Compare exported greedy actions with RLlib before publishing the bundle.
        observations = (
            np.random.default_rng(2026).uniform(-1, 1, (256, 40)).astype("float32")
        )
        session = ReferenceEvaluator(str(path))
        with torch.no_grad():
            expected = (
                module.forward_inference({"obs": torch.from_numpy(observations)})[
                    "action_dist_inputs"
                ]
                .argmax(dim=-1)
                .numpy()
            )
        actual = np.concatenate(
            [
                session.run(None, {session.input_names[0]: observation[None]})[
                    0
                ].reshape(-1)
                for observation in observations
            ]
        )
        if not np.array_equal(expected, actual):
            raise ValueError(f"{role} ONNX actions differ from RLlib")
        manifest["models"][role] = {
            "path": path.name,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "weights_sha256": digest,
            "parity_observations": len(observations),
        }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Packaged and verified both policies in {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    parser.add_argument(
        "--output", type=Path, default=Path("Godot/examples/runner_seeker/policies")
    )
    args = parser.parse_args()
    package(args.checkpoint, args.output)
