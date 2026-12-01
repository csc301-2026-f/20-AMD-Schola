# 3D runner / seeker showcase

An editable Godot arena with two independent Schola agents. The blue runner
evades the orange seeker. A catch ends the match for both agents. The starter
scene includes boundary walls, an internal barrier, a ramp leading to a raised
platform, capsule players, an angled perspective camera, lighting, and a match HUD.
It lives outside the frozen course demos.

The HUD shows the round, remaining simulated time, runner escapes (blue), and
seeker catches (orange). A brief result announcement marks catches and escapes.
The footer shows keyboard controls in preview and a session indicator during
Python-controlled playback/training. The camera frames the arena diagonally
to make the barrier, ramp, and platform heights visible.

## Open and play

### Reproducible learned playback

After building the runtime extension using [the development guide](../../README.md#build-and-run),
open `res://examples/runner_seeker/learned.tscn` and press **F6**. The committed
`policies/runner.onnx`, `seeker.onnx`, and `manifest.json` contain the selected
learned pair. No Python, Ray, training extension, or local checkpoint is required.
Model paths are relative to this example and their SHA-256 hashes are checked
before playback. Space pauses and R starts a new round.

The current default retains the original runner and uses a seeker refined with
a larger penalty for blocked movement. The original balanced pair remains in
`policies/baseline/`; use `-PolicyDirectory Godot/examples/runner_seeker/policies/baseline`
to watch it instead. See [current navigation measurements](../../docs/runner_seeker_evaluation.md)
for the comparison, seed/layout coverage, and remaining stalls. The refined
seeker is stronger, so the default has more catches than the original balanced
showcase. Both roles still use learned actions without navigation overrides.

From PowerShell at the repository root:

```powershell
.\Godot\tools\run_runner_seeker.ps1 -Mode Watch -Godot godot -Episodes 10
.\Godot\tools\run_runner_seeker.ps1 -Mode Evaluate -Godot godot -Episodes 80 -Seed 314159
```

Replace `godot` with your executable path if it is not on PATH. Evaluation runs
headlessly and writes `summary.json`, including each episode's seed and outcome,
under a new `Godot/build/runner_seeker/eval_*` directory. Use `-Output` to choose
another directory. Seeds are consecutive starting at `-Seed`; this differs from
the older RLlib sampler's seed sequence, so historical aggregate scores need not
match exactly. Playback uses the manifest's obstacle stage, ground-only actions,
5/5.5 movement speeds, and 360-step episodes. Both actions are inferred before
either player moves, then applied together through `ScholaTrainingHost`.

`-Layout original`, `shifted`, and `rotated` select reproducible obstacle-layout
variants. Reports include both roles' blocked seconds, fraction of blocked
steps, and longest continuous stall. The multi-layout benchmark and metric
definitions are documented in the navigation guide linked above.

The two small models are stored directly in Git. They do not require Git LFS.
To regenerate them from a **trusted local** training checkpoint, install the
repository's Python `rllib` extra and run:

```powershell
python Godot/tools/package_runner_seeker.py <checkpoint-directory>
```

The exporter checks both actor weight hashes against the checkpoint metadata
and compares 256 greedy ONNX actions per role against RLlib. Its output manifest
records the source checkpoint name, actor hashes, and model file hashes without
machine-specific paths. This is an inference package; keep full checkpoints
locally for optimizer-state resume.

### Scripted preview

Use the same Godot 4.7.2 build and native extensions as the successful
[two-agent smoke run](../multi_agent/README.md). These additions are GDScript
and scenes; they do not require rebuilding C++ if those extensions are current.

1. Open `Godot/project.godot` in Godot.
2. Open `res://examples/runner_seeker/main.tscn` and press **F6** (run current
   scene). F5 still runs the project's existing main scene.
3. Both players use simple scripted chase/evade behavior in preview. Hold WASD
   to override the runner and E to jump. Arrow keys override the seeker and
   Enter jumps. Releasing the keys restores the scripted behavior.
4. Space pauses the preview, and R resets the episode. A catch or timeout
   starts the next episode automatically. This preview does not load learned
   weights.

The preview's automatic opponents still use direct chase/evade rules; they do
not perform path planning and can get stuck behind obstacles. Keyboard control
lets you try the ramp and obstacle routes immediately. Learned navigation is
trained through Python using the terrain observations described below.

You can also preview from PowerShell at the repository root:

```powershell
$godot = 'D:\Godot\Godot_v4.7.2\Godot_v4.7.2-stable_win64_console.exe'
.\Godot\tools\run_runner_seeker.ps1 -Mode Preview -Godot $godot
```

## Editing the scene and players

The scene is already assembled. No manual node creation is required to start.

```text
RunnerSeeker (Node3D, main.gd)
  Arena (Node3D)
    Floor, North, South, East, West (StaticBody3D + mesh + collision)
    Runner (player.tscn: CharacterBody3D, blue)
    Seeker (player.tscn: CharacterBody3D, orange)
    Obstacles (Node3D)
      Barrier, Ramp, Platform (StaticBody3D + mesh + collision)
  Environment (ScholaEnvironment, environment.gd)
    Runner (ScholaAgent, agent.gd)
    Seeker (ScholaAgent, agent.gd)
  Camera3D, Sun, WorldEnvironment, HUD
```

- **Player appearance:** edit `player.tscn` to change the shared mesh and
  collision shape. Keep the `Visual` child used by the controller. The seeker
  overrides its material and role label in `main.tscn`. Keep the body origin at
  its center, approximately 0.8 units above the floor for the default capsule.
- **Movement:** select `Arena/Runner` or `Arena/Seeker` and adjust exported
  speed, jump speed, and gravity in the Inspector. Defaults are 5 and 5.5
  units/second respectively; the slightly faster seeker avoids an unwinnable
  equal-speed pursuit on the empty floor.
  `walkable_slope_degrees` defaults to 46 degrees; steeper surfaces block
  movement. Ground snapping keeps players attached while descending ramps.
  `obstacle_range` controls the horizontal sensors (default 6 units).
- **Visual smoothing:** enabled by default on each player. The capsule mesh and
  role label interpolate toward each new simulation position over one decision
  interval (1/30 second), and the mesh eases its facing direction. Adjust
  `visual_turn_response` for faster/slower turning, or disable `visual_smoothing`
  to view the raw simulation steps. Collision bodies, sensors, actions, rewards,
  and learned policies keep their original timing and positions. Resets snap
  the visuals immediately to the new spawn; headless runs skip render smoothing.
- **Match rules:** select `Environment`. Default `max_steps` is 600 (20 seconds
  of simulated motion at 30 decisions/second). `catch_distance` is 1 unit
  between body centers; a world-collision ray must also be clear. Timeout
  counts as an escape and truncates both trajectories.
- **Arena:** edit the existing floor/walls or add `StaticBody3D` obstacles with
  meshes and `CollisionShape3D` children under `Arena`. World geometry belongs
  on collision layer 1. Players use layer 2 and mask 1; their physical bodies
  ignore each other so action order cannot make them push each other.
- **Spawns:** `_reset_episode()` in `environment.gd` places the players at
  opposite sides with seeded variation. Moving them in the editor only
  changes the view before the first reset. Change this callback to author
  different starting areas. Keep spawns clear when adding obstacles.
- **Agent wiring:** each `ScholaAgent` has body/opponent NodePaths to its
  physical player. Keep IDs and types distinct (`runner`, `seeker`) for two
  policies. Their `_define_spaces()` hooks create matching observation/action
  spaces; the Inspector space fields intentionally remain empty.

## Terrain sensing and ramps

Both agents now observe `Box(40)` and act with `Discrete(10)`:

| Indices | Observation |
| --- | --- |
| 0–11 | Original own/relative position, horizontal velocities, grounded flag, episode progress |
| 12–15 | Own/opponent vertical velocity and own floor normal X/Z |
| 16–23 | Eight low horizontal obstacle distances, normalized to 0–1 |
| 24–31 | Eight upper horizontal obstacle distances, normalized to 0–1 |
| 32–39 | Eight nearby terrain elevations relative to the feet, divided by 3 and clamped to -1–1 |

Directions start at +X and rotate in 45-degree increments towards +Z. Horizontal
rays originate 0.35 units below and 0.45 above the player's center. A distance
of 1 means no obstacle within range. Ground probes look 1.25 units ahead in
those directions, casting from center +1 down to center -4. Missing ground is
reported as -1. All queries use world collision layer 1 and ignore the players.
They sample the current geometry on each observation, so new static walls and
ramps are detected without authoring a navigation mesh.

The controller projects movement onto walkable slopes and snaps down after
grounded movement. Jumping bypasses the snap. Actions 0–4 mean idle, +X, -X,
+Z, -Z; 5–9 mean those same movements with jump. The example ramp is about
22 degrees and leads to a 2-unit-high platform. Keep new ramp entries flush
with the floor and connect the top to its landing without a vertical lip.
Match visible and collision geometry and keep spawns clear. Fixed ramps and
boxes should be `StaticBody3D` nodes on layer 1.

These local observations give policies information to learn detours, height
changes, and jumping. They do not supply a global route planner, map memory, or
guarantee navigation through arbitrary mazes. Start with simple layouts and
evaluate trained behavior before adding complexity. If enlarging the arena,
update position normalization in `agent.gd` (currently a 20x20 floor).

**Start fresh training after this change.** Older `Box(12)` checkpoints are
incompatible with the new `Box(40)` observations. They remain saved, but cannot
be resumed or evaluated against this scene. Appearance-only edits do not
change the observation contract; new obstacle layouts still need evaluation
and may need retraining.

## Train both roles

For initial seeker training, use the fixed-opponent curriculum below. The
commands in this section train both roles simultaneously on the full arena.

Stop the preview before starting a training server. In **terminal 1**:

```powershell
$godot = 'D:\Godot\Godot_v4.7.2\Godot_v4.7.2-stable_win64_console.exe'
.\Godot\tools\run_runner_seeker.ps1 -Mode Server -Godot $godot -Windowed
```

The window shows the live Python-controlled players once training starts.
Omit `-Windowed` for a headless server. In **terminal 2**:

```powershell
# First verify the new scene's full training path.
.\Godot\tools\run_runner_seeker.ps1 -Mode Train -Timesteps 4096

# Then start a fresh, longer baseline run against the same server.
.\Godot\tools\run_runner_seeker.ps1 -Mode Train -Timesteps 100000
```

The launcher defaults to `.venv/Scripts/schola.exe`, matching the environment
used for the earlier smoke run. Override `-Schola` if needed. Set the same
`-Port` on both commands if using another port. Each invocation starts fresh;
the second command does not resume the first checkpoint. Baseline settings
are CPU only, two 64-unit hidden layers, batch 256, minibatch 64, and two PPO
epochs. The default training threshold is 100,000 environment steps; RLlib
may overshoot it at batch boundaries. Training duration depends on the machine.

Checkpoints and metrics go to timestamped directories under
`Godot/build/runner_seeker/`, ignored by Git. A final checkpoint should contain
both `runner` and `seeker` modules. Stop the server with Ctrl+C after use.

Rewards are zero-sum: seeker gets distance-reduction shaping and a small step
cost, +10 for a catch, and -10 on timeout; runner gets the opposite. Both
policies train simultaneously against a changing opponent. This is a baseline,
not a league/opponent-pool system. Step count alone does not prove useful
behavior; inspect capture frequency and episode duration over multiple starts.
The summed episode return can be near zero by construction, so it is not an
overall skill metric.

## Fixed-opponent seeker curriculum

`Godot/tools/train_runner_seeker.py` starts its own headless Godot server,
trains or evaluates, and stops that server on completion. Run it with the
project Python environment. Headless runs use `--fixed-fps 60`, which disables
real-time synchronization; each character action still advances exactly 1/30
second of simulated motion. Standard server launches also accept `-Fast` to
enable this flag. Omit `-Fast` for normal-speed visual playback.
The Python tool's optional `eval --windowed` mode also uses real-time engine
pacing so the learned behavior can be watched.

The scene's `Environment.curriculum` Inspector property defaults to `full`.
The Python tool selects a simpler stage through `--curriculum`:

| Stage | Runner | Starting separation | Limit | Internal obstacles |
| --- | --- | --- | --- | --- |
| `stationary` | Stationary | 1.5–3 units, random bearing | 180 steps | Disabled |
| `slow` | Scripted straight-line motion at 1 unit/sec, bouncing at boundaries | 2–4 units | 240 steps | Disabled |
| `open` | Same scripted runner | 3–6 units | 240 steps | Disabled |
| `fast` | Scripted runner at 3 units/sec | 4–7 units | 360 steps | Disabled |
| `obstacles`, `duel` | Learned runner at 5 units/sec | Mixed wide, barrier and platform starts | 360 steps | Enabled |
| `full` | Learned runner, original speed | Original opposing-side starts | 600 steps | Enabled |

Keep internal geometry under `Arena/Obstacles` so the easy stages can disable
it together. The floor and boundary walls remain active in every stage.

The Python tool defaults to seeker training. `--train-role runner` trains only
the runner, and `--train-role both` trains both. Frozen opponent weights are
verified at checkpoints and on completion. The early stages ignore the runner
network's actions in favor of the fixed scripted opponent. Obstacle stages use
both learned policies by default. `--runner-control` and `--seeker-control`
can select fixed training references; evaluation must use `policy` controls
when assessing learned behavior.
Both agents retain the same 40-value observations and 10 actions. The full
arena and both-policy launcher remain available separately.

Advanced-stage options:

- `--runner-speed` / `--seeker-speed`: adjust curriculum difficulty without
  changing the model shape. `--gamma 0.997` gives runner training a longer
  reward horizon; the earlier seeker runs use 0.99.
- `--runner-checkpoint` / `--seeker-checkpoint`: load an individual frozen
  opponent's weights from another checkpoint. These transfer weights, not its
  optimizer history. Continue a role's training from its own checkpoint and
  override the opponent when alternating updates.
- `--opponent-pool pathA pathB ...`: cycle fixed opponent snapshots every five
  PPO batches. Repeat a path to weight the curriculum towards it. Frozen-weight
  checks apply within each segment; opponent changes are deliberate, logged
  curriculum events.
- `--blend-checkpoint` / `--blend-alpha`: average compatible retained weights
  for the trained role, clear stale optimizer moments, then refine with PPO.
  This is used for graded showcase checkpoints, which are evaluated separately
  from the strongest hunter.
- `--jumps`: enable jump variants; without it, advanced curricula teach ground
  pursuit/evasion and ramp walking. The original `full` stage retains jumps.
- `--seeker-control scripted`: use the fixed terrain-routing pursuer. Its
  capsule-clear static graph is built from the current scene, and it can route
  around the barrier and up the ramp. `--runner-control evader` selects a
  fixed route-planning evasion reference used for demonstrations.

The obstacle reset mixture includes 25% platform starts, 35% starts on opposite
sides of the barrier, and 40% wide starts. Both policies keep opponent position
information. There is no hiding/visibility restriction.

Obstacle reward shaping uses reduction in terrain-route distance (scale 0.5)
so a necessary detour is rewarded. A requested grounded movement that advances
less than 0.02 units incurs an additional 0.05 penalty for that agent. This
penalty makes advanced rewards non-zero-sum. Catch/timeout bonuses remain 10.
The route graph shapes rewards and controls fixed references; learned actors
still choose actions only from their 40-value observations.

### Demonstration warm starts

Pure PPO improved ramp pursuit but initially struggled with barrier detours
and runner boundary avoidance. The tool can collect verified reference actions
using `collect`, then use `--demonstrations path/to/demonstrations.npz` on a
training run. It performs supervised action training on the existing neural
policy, clears stale optimizer moments for that role, verifies the new weights
reach the sampling policy, saves a warm-start checkpoint, and continues PPO.
This is imitation initialization followed by reinforcement learning, not a
pure-PPO result. Final learned-policy evaluations disable reference controls.

Collection stores aligned observations and **executed** reference actions,
not the network actions that were overridden. Runner data retains successful
escape trajectories. `--clone-epochs` controls supervised passes (default 40).

The easy stages map seeker actions 5–9 to ground movements 0–4, postponing
jumping until full gameplay. They use distance-reduction reward scale 1.0 and
a 0.01 step cost, keeping the +10 catch/-10 timeout outcomes. The full stage
retains jump actions, distance scale 0.05, and step cost 0.002. These easy-stage
changes followed a first checkpoint that caught only 3/40 stationary targets
in deterministic evaluation despite 44/165 catches during exploration.
Easy-stage relative X/Z positions are divided by 4 rather than 20 to make
nearby targets occupy more of the input range. Full-arena normalization remains
unchanged. This was added after evaluation showed a nearly constant steering
direction despite randomized target bearings. The model shape is still 40/10;
switching between stage normalizations may require further adaptation.

```powershell
$godot = 'D:\Godot\Godot_v4.7.2\Godot_v4.7.2-stable_win64_console.exe'
.\.venv\Scripts\python.exe Godot/tools/train_runner_seeker.py train --godot $godot --stage stationary --steps 25000 --output Godot/build/runner_seeker/my_stationary_run
```

Each output directory must be new. The tool saves intermediate checkpoints
approximately every 5,000 steps and a final checkpoint, plus `metrics.jsonl`,
`episodes.jsonl`, configuration, and `summary.json`. Steps may overshoot to
the next 1,024-step batch boundary. The summary records the final checkpoint.
New runs also save the GDScript and training-tool sources used for the run.

Evaluate with a different seed and deterministic actions (`explore=False`):

```powershell
$checkpoint = 'D:\path\to\checkpoint_000025600'
.\.venv\Scripts\python.exe Godot/tools/train_runner_seeker.py eval --godot $godot --stage stationary --resume $checkpoint --episodes 40 --seed 2026 --output Godot/build/runner_seeker/my_stationary_eval
```

Continue training the same weights and optimizer state against a harder stage:

```powershell
.\.venv\Scripts\python.exe Godot/tools/train_runner_seeker.py train --godot $godot --stage slow --resume $checkpoint --steps 25000 --output Godot/build/runner_seeker/my_slow_run
```

`--steps` means **additional** steps when resuming. A weight hash verifies the
restored seeker matches its checkpoint before training continues. Use
`--port` if the default curriculum port 18001 is occupied. These curriculum
checkpoints include the same saved role mapping as the main RLlib path, plus
`curriculum_metadata.json` for resume validation. Keep that file with the
checkpoint. Training catch rate uses exploratory actions; deterministic
evaluation is the measure used to decide whether to increase difficulty.

To watch curriculum weights, start a matching **windowed** stage server:

```powershell
.\Godot\tools\run_runner_seeker.ps1 -Mode Server -Curriculum stationary -Godot $godot -Windowed
.\.venv\Scripts\schola.exe rllib eval --checkpoint $checkpoint --n-eval-episodes 10 editor --port 8000
```

Run those two commands in separate terminals. Use `-Curriculum slow` for the
moving-runner stage. F6 by itself still uses preview opponents and does not
load weights. The Python training tool owns a separate server on port 18001
by default and does not need this manual server.

### Local curriculum experiments (November 24, 2026)

All evaluations below use deterministic actions and seed 2026, separate from
the training seed 42. These are successive curriculum revisions, including
changes to jump availability and rewards, rather than identical-task trials.

| Checkpoint / revision | Evaluation task | Catches | Mean steps |
| --- | --- | --- | --- |
| First 25,600 steps: original easy rewards, jumps enabled | Stationary target | 3/40 | 167.1 |
| 75,776 lifetime steps: stronger progress reward, ground movement | Stationary target | 9/40 | 141.2 |
| 111,616 lifetime steps: stronger close-range position inputs | Stationary target | 40/40 | 17.5 |
| Final stationary-stage checkpoint at 125,952 steps | Slow moving target, before slow-stage training | 38/40 | 28.5 |
| After 25,600 additional slow-stage steps (151,552 lifetime) | Slow moving target, same 40 starts | 40/40 | 15.9 |
| Same final checkpoint, additional seed 73073 | Slow moving target, 80 new starts | 80/80 | 14.4 |

Checkpoint resumes were verified by matching seeker weight hashes; the runner
network remained frozen. Detailed JSON summaries and per-episode logs live
under `Godot/build/runner_seeker/curriculum_*`. These easy-stage results do not
establish performance against a learned runner or in the full obstacle arena.

Subsequent training introduced 3-unit/sec moving targets at 4–7 unit separation
(80/80 catches in its held-out evaluation), then independent runner/seeker
training with barriers, ramp and platform starts. Successful reference
trajectories were used for imitation warm starts followed by PPO. Both learned
actors are evaluated with `runner_control=policy` and `seeker_control=policy`;
the fixed route planners are disabled during these matchups.

Checkpoint selection retains earlier policies when later training regresses.
The intended showcase is a competent, roughly balanced matchup, rather than
automatically pairing the strongest hunter with the latest runner. The stronger
hunter and harder-speed benchmark remain saved as separate references. Exact
selected results and source checkpoints are recorded in the manifest below.

The original local checkpoint selection was recorded in
`Godot/build/runner_seeker/latest_curriculum.json`. Portable playback now uses
the committed [`policies/manifest.json`](policies/manifest.json). The historical
balanced pair described below is retained in `policies/baseline/`; its results
do not describe the newer default seeker.

### Retained original balanced showcase pair

The selected runner is the retained `runner_pair_01/checkpoint_000404480`
policy. The selected seeker averages compatible retained seeker weights
(75% `seeker_warm_01`, 25% `seeker_pair_01`) and receives a further 1,024 PPO
steps. Both are stored together in
`seeker_showcase_01/checkpoint_000314368`. Later checkpoints that regressed were
not substituted merely because they were newer.

| Evaluation | Seeker catches | Runner escapes |
| --- | --- | --- |
| Checkpoint-selection validation, seed 73073 | 32/80 | 48/80 |
| Independent final test, seed 271828 | 41/80 | 39/80 |
| Stationary terrain targets, seed 2026 | 40/40 | Not applicable |

The stationary check includes 11 platform starts, all reached by the learned
seeker. Competitive matches use learned control for **both** agents, runner
speed 5, seeker speed 5.5, a 360-step cutoff, and the barrier/ramp/platform
scene. There are no scripted action overrides in these learned matchups.
These results support a balanced starter demo on this arena; occasional wall
stalling remains, and new obstacle layouts require evaluation/retraining.

The stronger retained hunter is recorded in the manifest's
`stronger_seeker_checkpoint`; it caught 70/80 matches against the same runner
on seed 73073. It is intentionally not the balanced showcase default.

To watch this original balanced pair through native ONNX inference:

The shortest playback command loads the committed **pair**:

```powershell
.\Godot\tools\run_runner_seeker.ps1 -Mode Watch -Godot $godot -Episodes 10 -PolicyDirectory Godot/examples/runner_seeker/policies/baseline
```

For historical local experiments using direct Python control (requires the
original local manifest and checkpoints):

```powershell
$selection = Get-Content Godot/build/runner_seeker/latest_curriculum.json | ConvertFrom-Json
$checkpoint = $selection.checkpoint
$watchOutput = 'Godot/build/runner_seeker/watch_' + (Get-Date -Format 'yyyyMMdd-HHmmss')
.\.venv\Scripts\python.exe Godot/tools/train_runner_seeker.py eval --godot $godot --stage $selection.stage --resume $checkpoint --episodes 10 --windowed --output $watchOutput
```

The manifest describes the selected stage, both policy sources, controls and
evaluation results. Use the recorded stage rather than switching to `full`,
whose legacy normalization and jump settings differ. F6 on `main.tscn` remains
a scripted preview; F6 on `learned.tscn` runs the committed learned pair natively.
Advanced checkpoints use ground movement and ramp walking. Jumping and
movable-object interactions are not learned capabilities of these checkpoints.

With 600-step episodes and 256-step batches, a batch can contain no finished
episodes; its episode mean metrics may then be `nan`. Check
`env_runners/num_episodes_lifetime` in the trial's `result.json` for completed
episodes across the whole run, and use evaluation for full-episode statistics.

## Watch a saved policy pair

Start the windowed server as above. In another terminal, use the actual
`checkpoint_000...` directory printed at the end of training:

```powershell
.\.venv\Scripts\schola.exe rllib eval --checkpoint 'D:\path\to\checkpoint_000000' --n-eval-episodes 10 editor --port 8000
```

This uses the existing RLlib evaluation path and saved role mappings. It is
different from the F6 preview on `main.tscn`, which uses scripted opponents.
Use `learned.tscn` or `-Mode Watch` for portable playback without Python.

## Validate gameplay

```powershell
.\Godot\tools\run_runner_seeker.ps1 -Mode Check -Godot $godot
```

This drives the actual `ScholaTrainingHost` and checks seeded resets, movement,
wall/floor collisions, jumping, capture termination for both agents, opposite
rewards, wall occlusion, timeout truncation, both sensor heights and observation
bounds, a commanded detour around the barrier, and walking up/down the ramp
onto/off the platform. A successful check prints
`PASSED runner/seeker` and exits with code 0. Training mode additionally requires
the training extension; preview/check use the runtime host.

The gameplay check expects the shipped barrier/ramp/platform layout. Keep a
copy of this scene before changing those fixtures if you want to retain the
same reproducible checks. The detour/ramp checks supply explicit actions; they
verify controller and sensor behavior, not a trained policy's navigation skill.

The terrain version passed that gameplay check on Godot 4.7.2/Windows and
completed a 4,096-step RLlib PPO run (Ray 2.54.1) with six finished episodes,
finite losses for both policies, and a saved two-policy checkpoint. This
checks the expanded observation/training path; it does not establish learned
obstacle navigation or ramp use.

## Later: movable boxes and ramps

The `CharacterBody3D` controller and Schola agent are separate so interaction
can be added without replacing the arena. Grabbing, carrying, releasing, and
movable props are not implemented yet. Add them as explicit simulation-step
operations, expand the action space, and expose object state in observations.
Changed spaces require compatible new policies or retraining.

Movement currently advances synchronously in `_act()` using fixed-duration
`move_and_collide()` calls, with gravity and sliding handled by `player.gd`.
No player motion runs independently in `_physics_process()`. This ensures both
players move before observations and catch results are collected, matching the
current plugin's timing. Freely simulated `RigidBody3D` props would introduce
physics-frame timing again; verify that boundary before training interactions.
