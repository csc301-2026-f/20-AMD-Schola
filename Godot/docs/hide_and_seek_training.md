# Train the hide-and-seek agents

The first training task is ready for experiments: four agents, two shared
policies (`hider` and `seeker`), occluded observations, movement, turning,
grabbing, releasing, and team-owned locks. Start with this task before adding
ramps, jumping, procedural arenas, recurrent memory, or a league of opponents.
Useful learned tool use is a training objective, not an implemented behavior.

## Simulation boundary

`examples/hide_and_seek/training.tscn` uses the active native `ScholaEnvironment`,
four `ScholaAgent` nodes, and `ScholaTrainingConnector` over the shared gRPC
protocol. No custom Python wire protocol or native plugin changes are needed.

The synchronous connector collects all four actions. Before the first new
observation is read, the environment commits the batch exactly once, then
returns observations and rewards from the resulting state. One decision is
1/30 second of simulated time, regardless of rendering speed or Python latency.
All agents remain in the roster during preparation; seeker actions are ignored.

The first training simulation is **planar and kinematic**. Boxes and walls use
axis-aligned bounds; players use square capsule footprints. Swept movement on
each horizontal axis prevents tunneling and allows sliding, pushing and dragging.
Collision/interaction priority rotates between players each decision. Boxes
have no inertia or rotation in this model. Geometry and ray queries read current
scene transforms directly, so resets and observations do not depend on Godot's
physics-server synchronization. Boxes remain frozen to prevent engine physics
from advancing them while Python is computing its next action.

Both training and exported-policy playback use this model. The original
`main.tscn` keyboard preview still uses rigid-body springs; policies trained
here have **not** been validated against that different dynamics model. Keep
training walls and boxes axis-aligned, on the flat floor, and retain four
players and four boxes. Changes to dynamics or observation/action layout need
a new contract version and fresh training or an explicit migration.

## Spaces and rewards

Every agent observes `Box(-1, 1, shape=(94,), dtype=float32)`:

| Indices | Features |
| --- | --- |
| 0–9 | Own position, actual horizontal velocity, heading sine/cosine, holding flag, preparation flag and phase progress |
| 10–33 | 24 egocentric distance rays, range 5, including other players |
| 34–57 | Three other-player slots, eight values each: visible flag, local relative position, relative heading, local velocity and teammate flag |
| 58–93 | Four box slots, nine values each: visible flag, local relative position/velocity, friendly/enemy lock flags and holder flags |

Other-player and box feature slots are entirely zero when hidden behind
geometry, outside the 100-degree frontal cone, or beyond sight range. Distance
rays provide anonymous surrounding distances, including outside that cone.
The initial baseline is feedforward; it cannot remember an object after it
leaves view. Seeded resets randomize heading and jitter the four authored spawn
positions; they do not generate new arena layouts.

Actions are `MultiDiscrete([3, 3, 3, 5])`:

| Component | Values |
| --- | --- |
| Strafe | 0 left, 1 idle, 2 right |
| Forward | 0 backward, 1 idle, 2 forward |
| Turn | 0 right, 1 idle, 2 left |
| Tool | 0 none, 1 grab, 2 release, 3 lock, 4 unlock |

Commands are explicit rather than toggles. Grabbing requires an available box
within range, in front, and with a clear path. Only the owning team can unlock.
Both hiders receive +1 per seek decision if all hiders are hidden and -1 if any
is visible; seekers receive the opposite. Preparation rewards are zero. There
is no reward for touching or moving boxes. All four agents truncate together at
the time limit. Defaults: 120 preparation decisions and 900 seek decisions.

## Install and check on a lab PC

Follow [the Godot development guide](../README.md#build-and-run) to install
Godot 4.7.2, initialize submodules/LFS, install dependencies, and build both
native extensions for the lab PC's OS. Use Python 3.12. Install the shared
Python client and RLlib extra in a virtual environment:

```sh
python -m pip install -e './Resources/python[rllib]'
```

The launcher works on Windows and Linux. Run commands from the repository root,
with the virtual environment activated and `godot` on PATH, or pass its full
path using `--godot`. It owns the Godot child process and stops it on completion
or failure. No graphical desktop is needed. Each output directory must be new.

First validate complete episodes over the native gRPC connection:

```sh
python Godot/tools/train_hide_and_seek.py check --godot godot --prep-steps 2 --play-steps 30 --episodes 3 --output Godot/build/hide_seek/check
```

Then verify one small PPO batch and checkpoint:

```sh
python Godot/tools/train_hide_and_seek.py train --godot godot --prep-steps 2 --play-steps 30 --steps 128 --batch-size 128 --output Godot/build/hide_seek/ppo_check
```

The short episodes above test the pipeline. Use the default episode lengths
for the actual baseline:

```sh
python Godot/tools/train_hide_and_seek.py train --godot godot --steps 1000000 --output Godot/build/hide_seek/baseline
```

CPU is the default. `--gpus 1` enables one CUDA GPU for the learner and checks
that the installed PyTorch can access CUDA. Install the appropriate PyTorch
build for the lab's NVIDIA driver separately. `--threads 4` controls PyTorch
threads and Ray CPU allocation. The initial launcher samples one Godot process;
a large GPU alone may not increase throughput. Benchmark before scaling.
Independent runs can use different `--port` values and output directories.
Distributed sampling across machines is subsequent work.

For an SSH session on Linux, start the job inside `tmux new -s hide-seek`;
detach with Ctrl+B then D and reconnect with `tmux attach -t hide-seek`.
Follow the lab's allocation and job-duration policies.

## Checkpoints, evaluation and playback

Each run writes `run.json`, `server_stdout.log`, `godot.log`, `metrics.jsonl`
for training, `episodes.jsonl`, and `summary.json`. Environment summaries include
hidden-time fraction, team wins, tool attempts/successes, and box travel.
Neither summed zero-sum rewards nor box movement alone proves improved strategy.
Use several held-out `--seed` values and inspect visual playback.

Checkpoints are saved every ten PPO iterations by default (`--save-every`),
and at the requested final step count. Training may overshoot at batch boundaries.
To resume, pass `--resume <checkpoint-directory>` to `train`; `--steps` then
means additional environment steps. Preserve the original `--prep-steps`,
`--play-steps`, and `--no-tools` settings; incompatible settings are rejected.
`--no-tools` disables grab/release/lock/unlock for a separate navigation baseline;
boxes remain pushable. It does not establish that a policy has learned tool use.

Evaluate a checkpoint without updating weights:

```sh
python Godot/tools/train_hide_and_seek.py evaluate --godot godot --resume Godot/build/hide_seek/baseline/checkpoint_000001024 --episodes 20 --seed 314159 --output Godot/build/hide_seek/evaluation
```

Replace the example checkpoint name with an existing one. For short smoke
checkpoints, repeat `--prep-steps 2 --play-steps 30` in evaluation/resume commands.

Export a trusted local checkpoint to portable ONNX policies:

```sh
python Godot/tools/train_hide_and_seek.py export --resume Godot/build/hide_seek/baseline/checkpoint_000001024 --output Godot/build/hide_seek/policies
```

Export checks 32 greedy action vectors per role against RLlib. The manifest
records model checksums, spaces and episode settings. Copy this policy directory
back from the lab PC and watch it locally:

```sh
godot --path Godot res://examples/hide_and_seek/training.tscn -- --policy-directory=res://build/hide_seek/policies
```

Playback verifies checksums and restores the manifest's episode/tool settings.
Each player gets independent policy state, while teammates share policy weights.
Without `--policy-directory` or `--train`, the training scene shows a clearly
labelled random-action baseline. Training-owned scenes disable keyboard actions
and manual resets. The original keyboard preview remains in `main.tscn`.

## Verification

The GdUnit4 suite `tests/integration/hide_and_seek_training_test.gd` checks native
bindings, reproducible resets without physics frames, complete action batches,
preparation rewards, hidden-feature masking, dragging, locks, wall collisions,
idle-world stability and simultaneous truncation. The preview's existing suite
remains applicable to `main.tscn`.

Local Windows validation includes a native gRPC rollout, a small CPU PPO update,
checkpoint restore/evaluation, ONNX action parity and Godot policy playback.
GPU training and Linux lab execution must be verified on the target hardware.
No trained strategic behavior is claimed by those smoke checks.
