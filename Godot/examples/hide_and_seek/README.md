# Hide & Seek — first playable scene

A Godot mechanics preview inspired by OpenAI's hide-and-seek environment:
two blue hiders, two coral seekers, four movable boxes, fixed walls, and
team-owned object locks. Open `main.tscn` and press **F6**.

Reference: [Emergent tool use from multi-agent interaction](https://openai.com/index/emergent-tool-use/).
The scene uses original Godot primitive geometry; it does not use OpenAI assets.

From the repository root in PowerShell:

```powershell
& 'D:\Godot\Godot_v4.7.2\Godot_v4.7.2-stable_win64_console.exe' --path Godot res://examples/hide_and_seek/main.tscn
```

The selected player is manually controlled. Other players use simple scripted
movement; **C** disables that movement for inspecting or arranging the scene.
This keyboard scene uses native rigid-body physics. The separate
[`training.tscn`](training.tscn) scene connects all four agents to the native
Schola training lifecycle, with a fixed-step planar collision model shared by
training and policy playback. See [the training guide](../../docs/hide_and_seek_training.md)
for lab setup, headless checks, PPO, checkpoints, evaluation and ONNX playback.

| Key | Action |
| --- | --- |
| WASD | Move relative to the selected player's facing direction |
| Q / E | Turn left / right independently of movement |
| 1–4 / Tab | Select Hider 1, Hider 2, Seeker 1, Seeker 2 |
| G | Grab the nearby box in front, or release the held box |
| L | Lock / unlock the held box or the nearby box in front |
| C | Toggle scripted movement for unselected players |
| V | Toggle visibility-cone overlays |
| B | Toggle the selected player's 24 surrounding distance rays |
| Space | Pause / resume the entire simulation, including boxes |
| R | Reset positions, velocities, grabs, locks, timers, and scores |

During the initial eight-second preparation phase, seekers cannot move, grab,
or lock. Hiders can arrange boxes. During the following 45 seconds, a team
score integrates +1 per second when both hiders are hidden and -1 when any
hider is visible. Seekers receive the opposite score. Preparation has no score.
The hiders win when hidden time is at least visible time; otherwise seekers win.
A result banner appears for four seconds before the next round.

Sight is limited to a 100-degree forward cone and 12 units. Walls and boxes
occlude sight. Characters do not occlude each other. Cone overlays project
onto the ground; scoring uses ray queries at body height. Distance rays sense
walls, boxes, and other players. A physical spring pulls grabbed boxes, and
unlocked boxes can be pushed. Locked boxes are frozen and colored by team;
only a player on that team can unlock one. Grabbing requires range, facing,
and a clear path, and each box has one holder. A stretched grab releases.

The arena, four players, and four boxes are authored as editable scene nodes.
Edit `Players` and `Boxes` transforms to change reset positions. Edit `Walls`
to change shelters and passages. Player speed, sight angle/range, grab range,
preparation duration, and round duration are Inspector properties. Collision
layers: 1 = arena, 2 = players, 3 = boxes. Keep the first-version roster at four
players so the keyboard selection and team layout remain consistent.

Run the scene's headless physics smoke check:

```powershell
& 'D:\Godot\Godot_v4.7.2\Godot_v4.7.2-stable_win64_console.exe' --headless --path Godot res://examples/hide_and_seek/main.tscn -- --smoke-test
```

It checks the roster, preparation restrictions, occlusion, frontal/rear sight,
exclusive grabs, lock ownership, unlocking, and reset. Exit code 0 indicates
success. Scripted movement is a basic preview and can stall at obstacles;
it does not plan shelters or learn strategies. Movable ramps are subsequent work.

The GdUnit4 suite at `tests/integration/hide_and_seek_test.gd` additionally
checks physical dragging, team scoring, range checks, and round transitions.
Run it using the integration-test command in the Godot development guide,
selecting that test file with `-a`.
