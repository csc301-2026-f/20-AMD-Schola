# Neural Swarm arena

Working mechanics baseline for the Neural Swarm experiment. This is an early
implementation: fixed-population PPO, frozen-opponent self-play, timed resumable
runs and checkpoint evaluation work. Learned splitting and ONNX playback remain
pending.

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

## Training and self-play

Use Python 3.12 and install the repository's existing RLlib extras in an isolated
environment. On the RTX 4080 machines, first install the appropriate CUDA build
of PyTorch using the [official selector](https://pytorch.org/get-started/locally/),
then install Schola. Do not replace an existing working environment blindly.

```powershell
& 'C:\path\to\Python312\python.exe' -m venv .venv
& .\.venv\Scripts\python.exe -m pip install -e './Resources/python[rllib]'
& .\.venv\Scripts\python.exe Godot/examples/neural_swarm/train.py --godot 'C:\path\to\Godot_console.exe' --gpu --mode selfplay --seed 1 --hours 6 --output Godot/logs/neural_swarm/seed_1
```

The scripts use absolute executable paths and do not require Python or Godot on
`PATH`. On Linux, use `.venv/bin/python` and the Linux Godot executable. Build
the native extensions for the target OS before running.

The trainer launches one headless arena on localhost (port 8100 by default),
with evaluation on the next port. Blue agents share the trainable `learner`
policy. In the default `--mode selfplay`, red uses a frozen `opponent` policy.
The opponent pool retains the initial policy and up to seven recent snapshots.
Half of matchmaking selections use the latest snapshot; the other half sample
uniformly from the pool. A snapshot is added every 25 iterations by default.
PPO collects complete episodes, so switching opponents between training
iterations cannot change a policy during a battle. Only the learner is updated.

Use `--mode scripted` for the earlier fixed pursuit baseline. Both training modes
randomize which physical side the blue team starts on, with movement and local
observations expressed relative to its forward direction.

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

Each new run requires a new output directory and records configuration, source
hashes, dependency versions, Godot logs, per-iteration metrics and RLlib logs.
All run artifacts stay inside that directory. `--hours` selects an additional
wall-clock budget including startup, and `--iterations` selects an additional
iteration budget; when both are supplied the first reached stops training.
Without either, the default is 100 iterations. Time limits are soft: a current
iteration, evaluation or checkpoint finishes before shutdown.

By default, checkpoints are written every 25 iterations, and every 100 iterations
the policy is evaluated on ten fixed seeds with alternating sides against both
the scripted opponent and the frozen initial anchor. `--eval-every 0` disables
periodic evaluation. The best checkpoint is selected by scripted win rate plus
half the draw rate, with mean remaining-health difference as the tie-breaker.
This criterion can favour stalling draws; inspect episode lengths and health
alongside the score. `best.json` and `latest.json` identify the checkpoints.

Storage retains the three newest checkpoints plus the anchor and best checkpoint
when those are older. Pool weights and their matchmaking RNG are included in
every checkpoint. SIGINT/SIGTERM request a stop after the current iteration and
save a final checkpoint. An unexpected process crash falls back to the last
completed checkpoint; unfinished checkpoint directories are not referenced by
`latest.json`.

Resume the same run directory with an additional budget:

```bash
python Godot/examples/neural_swarm/train.py --godot /path/to/godot --resume /path/to/run --hours 6
```

Resume restores optimizer state, sampled-step counters, pool snapshots,
matchmaking RNG, iteration counters and best-checkpoint metadata. A battle starts
fresh; this is not bit-for-bit continuation of the simulation or every random
generator. Training mode, seed and schedule are inherited from `config.json`.
Changed arena mechanics require a new run. A `run.lock` prevents concurrent
writers. After a crash, inspect its PID and remove that file only after confirming
the old trainer has exited.

To reuse a pilot or older baseline checkpoint, pass `--warm-start /path/to/checkpoint_final`
with a new `--output`. This imports learner weights and starts a new optimizer,
opponent pool and set of counters. Existing pilot weights remain compatible.

### Detached lab runs on `/virtual`

The lab setup uses one local checkout and environment on each PC. The shared NFS
home directory is not used for training artifacts. Source the existing environment
file and pull the branch in the local checkout; no native rebuild is needed for
these script changes. The launcher assigns seeds 1/2/3 to pc12/pc17/pc18.

```bash
source "/virtual/$USER/neural-swarm/env.sh"
cd "$ARENA_ROOT/repo"
git pull --ff-only
bash Godot/examples/neural_swarm/launch_lab.sh start 6
```

Replace `6` with your chosen hours. The launcher reuses the newest matching
`pilot-seedN-*/checkpoint_final` automatically when present, and prints which
checkpoint it selected. Otherwise it starts a new policy. Append an explicit
`--warm-start /path/to/checkpoint` to choose a different starting policy.
The launcher prints the PID, run directory and
console log, then returns immediately. `nohup` permits SSH disconnection. Read the
printed console log to confirm startup; launching a process alone does not establish
that training started. Stop with `kill -TERM PID`. Resume a cleanly stopped run with:

```bash
bash Godot/examples/neural_swarm/launch_lab.sh resume 6 /virtual/USER/neural-swarm/runs/RUN
```

The runtime has passed on the lab machines despite an unresolved headless-editor
import crash. Normal training launches the runtime directly and does not repeat
editor import. Source `env.sh` after reconnecting so the matching local NVIDIA
libraries and all cache/temp paths remain active.

## Evaluate a saved policy

Evaluation loads the learner module and uses deterministic actions against the
scripted red opponent by default. Pass `--opponent-checkpoint` to evaluate against
a frozen learner from another algorithm checkpoint. It does not need a Ray
cluster. Match seeds default to 10000 onward with alternating physical sides;
reuse the same seeds when comparing checkpoints. These seeds are used for model
selection during training; reserve a different range via `--first-seed` for final
reporting to avoid evaluating only on selection seeds.

```powershell
& .\.venv\Scripts\python.exe Godot/examples/neural_swarm/evaluate.py --godot 'C:\path\to\Godot_console.exe' --checkpoint 'PATH_FROM_latest.json' --episodes 20 --output Godot/logs/neural_swarm/eval_seed_1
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

Initial mechanics checks: nine integration tests passed. Eight temporary injected
faults were detected, covering seed handling, sequential damage, split health,
minimum mass, wall bounds, sensing, timeout and Schola step resolution. A CPU
PPO iteration and two checkpoint-evaluation episodes completed successfully.
These checks establish functionality, not learned coordination or training quality.

Self-play checks also cover mirrored observations, string-valued reset options,
immutable opponents, pool retention and matchmaking persistence. Run the Python
checks from the repository root with the existing test dependencies installed:

```bash
python -m pytest Test/rllib/test_neural_swarm_league.py --import-mode=importlib
SCHOLA_TEST_GODOT=/path/to/godot python -m pytest Test/rllib/test_neural_swarm_training.py --import-mode=importlib
```

The optional end-to-end test trains, checks exact frozen-opponent weights,
evaluates both sides, then resumes and verifies continuing learner counters and
matchmaking. It requires both built Schola libraries and can take several minutes.
