# Respawn example

Walkers start in the middle of a line from 0 to 6, with a pit at 0 and a goal at 6. New walkers join the episode while others leave, so the set of training agents changes during the episode. This is a [dynamic training population](../../README.md#dynamic-training-populations).

| | |
|---|---|
| Observation | `Discrete(7)`: the walker's position |
| Action | `Discrete(3)`: back, stay, forward |
| Reward | 0.1 per step forward, -0.1 per step back, -0.01 per step, +1 at the goal, -1 for falling |
| Ends | `terminated` at the goal or in the pit; `truncated` after `max_age` actions (20) |

`_get_possible_agents()` declares `walker_1` to `walker_6`. The episode starts with `walker_1`, and every 2 steps the next ID joins (`spawn_interval`), up to `capacity`. A walker that finishes is removed with `queue_free()`; its ID stays retired until reset, so later walkers always take new IDs. The episode ends once every walker that took part has finished. All walkers share the agent type `walker`, so RLlib trains one policy for all of them.

Set `respawn_on_finish` to replace each walker in the same step it finishes. With RLlib, this can stop training; see [the limitation](#rllib-and-same-step-respawns) below.

## Train

Run from the repository root with the training extension built and `pip install -e "Resources/python[rllib]"` done. Start the scene, then train within 45 seconds:

```powershell
godot --headless --path Godot res://examples/respawn/main.tscn
schola rllib train ppo --timesteps 4000 editor --port 8000
```

`godot` stands for your Godot 4.7.2 executable. SB3 needs a fixed population and cannot train this scene.

## RLlib and same-step respawns

RLlib's `MultiAgentEpisode` (Ray 2.54, the newest version Schola supports) ends its episode when every agent it already knows has finished, before it registers agents that appear for the first time in that step. If every live walker finishes in the step a replacement is born, RLlib starts a new episode while Godot's continues. On the next step, RLlib sends no action for the newborn, and Godot stops the session with `missing action for unfinished agent walker_N`.

Godot reports these steps correctly, and the problem is in shared Python code, so Unreal Schola's dynamic populations are affected the same way. Until it is fixed in Schola's RLlib adapter or in RLlib:

- Make sure at least one agent RLlib already knows stays live in any step where a new agent is born. Waves do this here: a walker needs 3 actions to finish, and the next wave arrives after 2.
- If finishing and respawning must happen together, start a new episode after the last agent finishes instead of respawning it.

[`check_trainers.py respawn-limitation`](../../tools/verification/check_trainers.py) reproduces the failure and fails once it is fixed.

## Tests

[`respawn_example_test.gd`](../../tests/integration/respawn_example_test.gd) covers the definition, waves, falls, goals, timeouts, same-step respawns, capacity, and ID reuse after reset. [`check_trainers.py respawn`](../../tools/verification/check_trainers.py) trains the scene with RLlib.
