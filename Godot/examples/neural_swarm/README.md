# Neural Swarm arena

Working mechanics baseline for the Neural Swarm experiment. This is an early
implementation: fixed-population PPO training and checkpoint evaluation work;
learned splitting and competitive self-play are not implemented yet.

## Watch and inspect

Use the supported Godot version and built Schola extensions from the
[Godot guide](../../README.md). Open `res://examples/neural_swarm/main.tscn`
and press F6, or run from the repository root:

```powershell
& 'C:\path\to\Godot_console.exe' --path Godot res://examples/neural_swarm/main.tscn
```

Both swarms in this scene use a scripted nearest-enemy pursuit baseline.
No neural policy is loaded. The baseline can see all enemies; it is a mechanics
reference and a training opponent, not an example of decentralized learned behaviour.

| Control | Action |
| --- | --- |
| Space | Pause/resume |
| N | Pause and advance one decision |
| R | Repeat the current seed |
| Enter | Reset with the next seed |
| S | Toggle the scripted splitting baseline and reset |
| F | Toggle 1x/4x playback |
| Click agent | Inspect state and sensing radius |

## Mechanics

- Four agents per team, each initially 100 HP, 12 damage and one mass unit.
- Ten decision steps per simulated second; simulation timing is independent of rendering.
- Movement actions are stay or eight normalized directions in team-relative coordinates.
- Single-target attacks choose the nearest enemy within 14 units of body-edge distance.
- Attacks resolve simultaneously after movement, every five steps at most.
- Circular bodies block each other. Movement uses four substeps and iterative overlap
  correction; dense contacts are an approximation, not a rigid-body solver.
- Radius is `12 * sqrt(mass)`; speed is `min(180, 90 / sqrt(mass))`.
- Splitting happens after combat; children first act on the next decision step.
  It halves mass, maximum HP, remaining HP and damage, and inherits cooldown.
  A dead parent cannot split. Blocked placement is rejected.
- Minimum child mass is 0.25, with at most sixteen living agents per team.
- Elimination ends the battle; simultaneous elimination is a draw. A 600-step
  timeout is a draw even when one team has more remaining health.

The simulation lives in `simulation.gd`. The viewer and Schola adapter use the
same rules. Split lineage uses monotonically increasing episode-local IDs.
The training adapter currently uses eight fixed IDs and disables splitting.

## Training baseline

Use Python 3.12 and install the repository's existing RLlib extras in an isolated
environment. On the RTX 4080 machines, first install the appropriate CUDA build
of PyTorch using the [official selector](https://pytorch.org/get-started/locally/),
then install Schola. Do not replace an existing working environment blindly.

```powershell
& 'C:\path\to\Python312\python.exe' -m venv .venv
& .\.venv\Scripts\python.exe -m pip install -e './Resources/python[rllib]'
& .\.venv\Scripts\python.exe Godot/examples/neural_swarm/train.py --godot 'C:\path\to\Godot_console.exe' --gpu --seed 1 --iterations 100 --output Godot/logs/neural_swarm/seed_1
```

The scripts use absolute executable paths and do not require Python or Godot on
`PATH`. On Linux, use `.venv/bin/python` and the Linux Godot executable. Build
the native extensions for the target OS before running.

The trainer launches one headless arena on localhost (port 8100 by default).
Blue agents share the trainable `learner` policy. Red actions are replaced inside
Godot by the fixed pursuit baseline; the `opponent` module is not trained.
Dead agents remain as absorbing zero-observation states, ignore actions and
receive team rewards until the battle ends. This keeps trajectory count fixed
for the first baseline; it does not solve dynamic-population credit assignment.

Observations have 66 floats: ten own-state/wall/time values, then four nearby
ally slots and four nearby enemy slots with seven features each. Presence masks
distinguish empty slots. Sensing is limited to 220 units, and sorting uses
distance then identity for ties. Actions are MultiDiscrete `[9, 2, 2]` for
movement, attack and split; the split action is ignored during this stage.

Team reward is a normalized damage differential scaled by 0.1, plus +1/-1 for
winning/losing. All teammates receive the same value. Inspect learner-specific
returns: the sum over both opposing teams is zero by construction.

Each run requires a new output directory and records configuration, dependency
versions, Godot logs, per-iteration metrics, checkpoints every five iterations
and a final checkpoint on normal exit or interruption. Iterations are a smoke-run
budget. RLlib logs are stored inside the run directory under `rllib_logs`,
instead of the default `~/ray_results`. Iterations are not a claim of equivalent
experience across future population settings.
No resume, ONNX playback or opponent-pool self-play is provided yet.

For the three UTM machines, start with seeds 1, 2 and 3 using the same settings.
First benchmark one machine and verify CUDA before scheduling long runs.

## Evaluate a saved policy

Evaluation loads only the learner module and uses deterministic actions against
the same scripted red opponent. It does not need a Ray cluster. Match seeds
default to 10000 onward; reuse the same seeds when comparing checkpoints.

```powershell
& .\.venv\Scripts\python.exe Godot/examples/neural_swarm/evaluate.py --godot 'C:\path\to\Godot_console.exe' --checkpoint Godot/logs/neural_swarm/seed_1/checkpoint_final --episodes 20 --output Godot/logs/neural_swarm/eval_seed_1
```

Omit `--checkpoint` to evaluate a seeded random-action blue baseline instead.
Results include per-match winner, duration, team return and remaining health.
Runs create `evaluation.json` and a Godot log under the requested new output
directory. Load checkpoints from trusted training runs only.

## Verify and benchmark

```powershell
& 'C:\path\to\Godot_console.exe' --headless --path Godot res://examples/neural_swarm/main.tscn -- --arena-smoke-test
& 'C:\path\to\Godot_console.exe' --headless --path Godot -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd --ignoreHeadlessMode -a res://tests/integration/neural_swarm_test.gd
& 'C:\path\to\Godot_console.exe' --headless --path Godot -s res://examples/neural_swarm/benchmark.gd
```

The benchmark runs twenty seeded scripted matches with splitting off, then on.
It reports arena steps, living-agent transitions, elapsed time and outcomes.
It excludes observations, transport and PPO; do not use it as training throughput.

Initial local checks: nine integration tests passed. Eight temporary injected
faults were detected, covering seed handling, sequential damage, split health,
minimum mass, wall bounds, sensing, timeout and Schola step resolution. A CPU
PPO iteration and two checkpoint-evaluation episodes completed successfully.
These checks establish functionality, not learned coordination or training quality.
