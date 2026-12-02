# Code-defined spaces (US15)

Open `main.tscn` and press **F6**. The scene runs two episodes of three steps,
prints the results, and stays open for inspection. It uses `ScholaTrainingHost`
locally and needs only the runtime extension.

Build and command-line run instructions are in the [Godot guide](../../README.md#code-defined-spaces-example).

## Scene and scripts

```text
CodeDefinedSpaces (Node)              main.gd: runs the local session
├── Environment (ScholaEnvironment)   robot_environment.gd: resets and rewards
│   └── Robot (ScholaAgent)           robot_agent.gd: definitions and values
├── TrainingHost (ScholaTrainingHost)
└── Status (Label)
```

The agent defines both spaces in its script, so its Inspector space fields stay
empty. `_define_observation_space()` and `_define_action_space()` each return a
`ScholaSpace` resource:

```text
observation: Dict
├── camera: Box [480, 640, 3], uint8, bounds 0–255
└── limbs: Dict
    └── limb_0 … limb_1: Dict
        └── joint_0 … joint_2: Dict
            ├── angle: Box [1], bounds -PI–PI
            └── contact: MultiBinary(1)

action: Dict
├── movement: Box [3], bounds -1–1
└── limbs: Dict
    └── limb_0 … limb_1: Dict
        ├── joints: Dict
        │   └── joint_0 … joint_2: Discrete(3)
        └── gripper: MultiBinary(1)
```

Helpers and loops build these spaces from the camera, limb, and joint settings
in the Inspector. One Box describes the whole RGB image; each value uses the same
0–255 bounds. Dict keys are sorted by name.

## Declaration versus sensor data

The space hooks describe the data's structure, dimensions, type, and bounds.
`_observe()` supplies the actual values: a synthetic orange image and changing
joint readings. The image is a flat `PackedFloat32Array` in height/width/channel
order (R, G, B for each pixel). The native Box format uses float32 storage even
for a uint8 space; these pixel values are whole numbers within 0–255.

This example does not capture a `Camera3D`, render a robot, run physics, or train
a model. `_act()` records validated actions and advances the synthetic sample.

## Configuration and lifetime

Select Robot to see the **Spaces defined in code** notice. Each space hook
overrides its corresponding Inspector field without changing the saved value.
Inspector warnings do not run the hooks; invalid results fail at startup.

Stop the scene, edit camera dimensions or limb/joint counts in the Inspector,
then press F6 again. Spaces stay fixed while the scene runs. The example checks
that each hook runs only once across both episodes.

You can also implement just one space hook. The other space then comes from
components or the Inspector. See [Define spaces in code](../../README.md#define-spaces-in-code)
for the constructors, space selection rules, and a smaller script example.

To try a validation failure, change the movement returned by `sample_action()`
from `[0.5, 0, -0.5]` to `[2, 0, 0]` and rerun. The step should fail before
`_act()` receives that action. Restore the valid value afterward.
