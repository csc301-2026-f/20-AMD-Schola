# Runner/seeker navigation evaluation

The current example lives in `Godot/examples/runner_seeker/`, outside the frozen
course demos. Native evaluation runs both ONNX actors through the runtime
extension and the same synchronous host/controller used for preview and training.
There are no scripted navigation overrides in learned matchups.

## Reproduce a benchmark

Build the native extensions as described in [the development guide](../README.md#build-and-run).
Native playback and individual evaluations need no Python or Ray:

```powershell
./Godot/tools/run_runner_seeker.ps1 -Mode Watch -Godot godot
./Godot/tools/run_runner_seeker.ps1 -Mode Evaluate -Godot godot -Episodes 40 -Seed 314159 -Layout shifted
```

The multi-case benchmark uses only Python's standard library:

```powershell
python Godot/tools/benchmark_runner_seeker.py --godot <godot-executable> --output Godot/build/runner_seeker/my_benchmark
```

Defaults are 40 consecutive episode seeds starting at each of 314159 and 161803,
in each of three layouts (240 matches total). Use `--seeds 90000 100000` for a
second set. Each case gets its own Godot log and `summary.json` with raw episode
records; `benchmark.json` contains the aggregate and each case's statistics.
The report embeds the policy manifest and hashes so results identify the models
actually evaluated. An existing output directory is rejected.

`--policy-directory` selects another portable bundle without changing the
committed default. The retained original pair is in
`Godot/examples/runner_seeker/policies/baseline/`. Pass `--baseline <benchmark.json>`
to report changes against a run with the same seeds, layouts, and episode count.
For example, run the baseline bundle first, then the current default with its
report as `--baseline`. The PowerShell launcher also accepts `-PolicyDirectory`.

## Layouts and match rules

| Layout | Geometry and starting positions |
| --- | --- |
| `original` | Shipped barrier, ramp, and platform |
| `shifted` | Obstacle assembly and starting positions translated 2 units toward -X; outer walls stay fixed |
| `rotated` | Obstacle assembly and starting positions rotated 90 degrees about Y; outer walls stay fixed |

Every layout retains the same wide, barrier, and platform starting scenarios.
All matches use runner speed 5, seeker speed 5.5, ground-only actions,
Box(40)/Discrete(10), and a 360-step timeout. Captures terminate both agents;
timeouts count as runner escapes. Each seed is supplied explicitly to the
environment reset. The old RLlib sampler used a different seed sequence, so
historical aggregate scores are not a direct comparison.

## What counts as blocked

A blocked step is an attempted horizontal movement action that travels less
than 0.02 units horizontally. Idle actions do not count. A decision advances
1/30 simulated seconds, regardless of rendering or benchmark wall-clock time.

- **Blocked seconds:** blocked steps divided by 30.
- **Mean blocked seconds:** blocked seconds divided by completed matches.
- **Blocked fraction:** total blocked steps divided by total simulation steps;
  this weights longer matches appropriately.
- **Attempted-move blocked fraction:** blocked steps divided by attempted moves.
- **Longest stall:** the longest uninterrupted blocked streak, divided by 30.

Both roles are measured independently. Catch rate alone can reward a stronger
hunter while hiding worse navigation. Total blocked seconds alone can fall
merely because matches finish sooner, so compare blocked fractions as well.
Longest stalls expose rare failures that averages hide. Training episode logs
and summaries include these same measurements.

The original pair's 240-match screening baseline produced 120 catches, with
the seeker blocked on 12.84% of steps (1.069 blocked seconds per match) and a
10.3-second longest stall. The runner was blocked on 0.73% of steps.

## Selected refinement (November 30, 2026)

The default keeps the original runner unchanged and refines the seeker for
25,600 additional PPO steps on the original layout. The blocked-movement penalty
increases from 0.05 to 0.25; training seed is 8675309. Speed, observations, actions,
episode length, and catch rules are unchanged. Both roles still act from learned
policies; no scripted recovery or route planner chooses their actions.

The selected training checkpoint is `stall_refine_01/checkpoint_000339968`.
The portable manifest records both actor hashes and the training parameters.
Regeneration from the trusted local original checkpoint uses:

```powershell
python Godot/tools/train_runner_seeker.py train --godot <godot-executable> --stage obstacles --resume Godot/build/runner_seeker/seeker_showcase_01/checkpoint_000314368 --train-role seeker --steps 25600 --stall-penalty 0.25 --seed 8675309 --save-every 5120 --output Godot/build/runner_seeker/my_refinement
python Godot/tools/package_runner_seeker.py Godot/build/runner_seeker/my_refinement/checkpoint_000339968 --output Godot/build/runner_seeker/my_bundle
```

Full optimizer checkpoints remain local training outputs. Teammates only need
the committed inference bundle to reproduce playback and the benchmark.

Three 240-match suites compare the same starting seeds and layouts for both
bundles. Each uses 40 seeds per case and all three layouts:

| Suite | First seeds | Original catches | Refined catches | Original seeker blocked steps | Refined seeker blocked steps |
| --- | --- | --- | --- | --- | --- |
| Screening | 314159, 161803 | 120/240 | 208/240 | 12.84% | 6.38% |
| Additional regression set | 90000, 100000 | 101/240 | 188/240 | 11.77% | 8.68% |
| Final fresh seeds | 170000, 190000 | 113/240 | 202/240 | 13.08% | 9.56% |

The final set was run after selecting the seeker-only refinement. Its detailed
navigation results are:

| Metric | Original pair | Selected pair |
| --- | --- | --- |
| Seeker mean blocked seconds per match | 1.147 | 0.604 |
| Seeker blocked-step fraction | 13.08% | 9.56% |
| Seeker longest uninterrupted stall | 10.37 s | 11.40 s |
| Runner mean blocked seconds per match | 0.081 | 0.099 |
| Runner blocked-step fraction | 0.93% | 1.57% |
| Runner longest uninterrupted stall | 1.77 s | 1.20 s |

Average seeker blocked time falls by 47.4%, and its blocked-step fraction falls
by 26.9%. Rare long stalls remain and the worst seeker streak is slightly worse;
this is an average navigation improvement, not a guarantee against getting stuck.
The unchanged runner also encounters different trajectories against the stronger
seeker, with a modest increase in its blocked time. The refined matchup is more
seeker-favored (84.2% catches on the final set), so retain `policies/baseline/`
when a roughly balanced presentation matters more than hunter strength.

A 15,360-step runner refinement against the improved frozen seeker was rejected:
screening catches returned to 62.5%, but blocked-step fractions rose to 3.17%
for the runner and 16.90% for the seeker. The shipped runner therefore retains
its original weights.

[Committed aggregate reports](runner_seeker_navigation_results.json) contain
all seven benchmark runs (1,680 matches), their policy manifests/hashes, and
per-layout/per-seed statistics, including the rejected runner candidate. Raw
episode records and training logs remain under ignored `Godot/build/`.

To reproduce the final comparison, run the benchmark with
`--seeds 170000 190000` first against `--policy-directory Godot/examples/runner_seeker/policies/baseline`,
then against the default bundle with the first report supplied as `--baseline`.

## Checks

```powershell
python -m unittest discover -s Godot/tools -p test_benchmark_runner_seeker.py -v
./Godot/tools/run_runner_seeker.ps1 -Mode Check -Godot godot
```

The metric test checks unequal episode lengths, attempted-move denominators,
and simulated-time conversion. Gameplay checks cover collision, jumping,
capture/timeout, sensor bounds, barrier detours, ramp ascent/descent, real wall
stall counting, and excluding idle actions. A deliberately corrupted model was
also rejected with a checksum diagnostic and exit code 1.

Portable playback was also checked in a separate clean Git worktree at
`6135cf29`, with built native libraries supplied as prerequisites. Twelve seeds
starting at 314159 produced the same six catches/six escapes as the working
checkout, including a run with the training add-on disabled. No virtual
environment, training checkpoints, or local selection manifest were copied.
