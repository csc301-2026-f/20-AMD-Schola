# Schola for Godot

Schola for Godot brings AMD's reinforcement-learning toolkit to Godot 4.7. Built for game developers, machine learning researchers, and simulation developers, it allows AI agents to train through trial and error in Godot's 3D physics worlds and then run natively inside the game, without Python. CSC301 Team 20 develops this C++ GDExtension (native Godot plugin) port in partnership with AMD.

**The problem:** to train an agent in a game engine with reinforcement learning (RL), developers must connect the game to Python training libraries, keep both sides in sync at every step, and then find a way to run the trained model in the finished game, where Python is not available.

**Contents:** [Partner](#partner) · [Key features](#key-features) · <!-- [Demo video](#demo-video) · -->[Access and installation](#access-and-installation) · [Where to start](#where-to-start) · [Core workflows](#core-workflows) · [Project overview](#project-overview) · [Non-Functional Requirements](#non-functional-requirements) · [Automated testing and distribution](#automated-testing-and-distribution) · [Maintaining and integrating the codebase](#maintaining-and-integrating-the-codebase) · [Project resources](#project-resources) · [License](#license)

## Partner

[AMD Schola](https://github.com/GPUOpen-LibrariesAndSDKs/Schola) is AMD's open-source plugin that connects Unreal Engine games to Python RL trainers and runs trained models inside the game. It had no version for Godot, a free and open-source game engine, so the Schola team partnered with us to build one.

- **Contact:** Alexander Cann, Member of Technical Staff, [alexander.cann@amd.com](mailto:alexander.cann@amd.com)
- **Secondary contact:** TianYue "Michael" Liu, Senior Software Engineer, [tianyliu@amd.com](mailto:tianyliu@amd.com)

## Key features

- **Built from Godot nodes:** create agents and environments with `ScholaEnvironment` and `ScholaAgent`, and set them up in the Inspector or in code.
- **Ready-made sensors and actuators:** ray, camera, path and velocity sensors; movement, rotation, teleport and vehicle actuators.
- **Training with Python:** connect Stable-Baselines3 or RLlib (Python RL libraries) to Godot over gRPC, a local connection between the two, with one agent or many.
- **No Python in your game:** export the trained model as an ONNX file (a standard model format) and run it directly in Godot.
- **Editor tools:** Inspector warnings and a Schola dock catch setup problems early, and an episode monitor shows rewards and episode endings.

<!--
## Demo video

[Watch the D5 demo](<VIDEO_LINK>)

Permission: Athena sample
- Partner: Alexander Cann, <DATE>, by email reply.
- "I agree", <FULL_NAME>, <DATE>.
-->

## Access and installation

### Use the plugin in your Godot project

**Requires:** Godot 4.7.2.

1. Download `Schola-Godot-<platform>-<arch>.zip` from the [latest release](https://github.com/csc301-2026-f/20-AMD-Schola/releases/latest). Packages exist for Windows x86_64, Linux x86_64 and macOS arm64, and each contains the runtime and editor tools.
2. Extract it and copy `addons/schola/` into your project's `addons/` folder.
3. Enable **AMD Schola** under **Project Settings > Plugins**.

**For training** (supported on Windows x86_64, Linux x86_64, and macOS arm64, Python 3.12), use a package that also contains `addons/schola_training/` and the Schola Python wheel, or [build from source](#work-on-schola-itself). Releases after D4 and dev builds include both on every platform. A dev build is the `schola-plugin-<platform>-<arch>` artifact of a successful `main` run of [Godot CI](https://github.com/csc301-2026-f/20-AMD-Schola/actions/workflows/godot.yml). See [Train from a package](Godot/docs/distribution.md#train-from-a-package). On macOS, also clear the download quarantine as described in [macOS: Gatekeeper and quarantine](Godot/docs/distribution.md#macos-gatekeeper-and-quarantine).

### Work on Schola itself

**Requires:** Godot 4.7.2, Python 3.12 with pip, Git LFS, and a C++17 compiler (GCC on Linux, MSVC on Windows, or Apple Clang on macOS).

1. Clone the repository and enter it:

   ```sh
   git clone --recurse-submodules https://github.com/csc301-2026-f/20-AMD-Schola.git
   cd 20-AMD-Schola
   ```

2. Fetch the Git LFS files and create a Python 3.12 virtual environment:

   ```sh
   git lfs pull --include="Godot/vendor/onnxruntime/*.tar.gz,Godot/vendor/grpc/*.zip,Godot/examples/race_track/policies/*.onnx" --exclude=""
   python -m venv .venv
   ```

   Activate it with `source .venv/bin/activate` on Linux/macOS or `.venv\Scripts\Activate.ps1` in Windows PowerShell. Use `python3.12` instead of `python` above if that is how Python 3.12 is installed on your system. Run the remaining commands from the repository root with this environment active.

3. Install SCons: `pip install --require-hashes -r Godot/requirements.txt`
4. Install ONNX Runtime from the committed package: `python Godot/tools/setup_onnxruntime.py`. For training, also run `python Godot/tools/setup_grpc.py`.
5. Build with SCons ([commands per platform](Godot/README.md#build-and-run)) and open the `Godot/` project. On macOS, add `arch=arm64`: `scons -C Godot platform=macos arch=arm64 target=template_debug`.

**For training** (Windows, Linux, or macOS arm64): from the repo root, run `pip install -e "Resources/python[sb3]"` (or `rllib`), then see [Train with Python](Godot/README.md#train-with-python).

## Where to start

The [RaceTrack example](Godot/examples/race_track/README.md) covers the full loop: train a car with Stable-Baselines3 PPO, export it to ONNX, and watch the committed policy (the trained model saved in the repo) drive without Python. Its evaluation compares trained and untrained policies on laps, collisions, obstacles, and random layouts. [Watch the video](https://youtu.be/s9P6hWiZxb4).

![The committed RaceTrack policy steering around an obstacle](Godot/examples/race_track/media/avoiding_obstacles.png)

For image observations, see the [camera example](Godot/examples/camera_target/README.md). Camera capture needs a display; for training without a window, use non-visual sensors or the deterministic fake camera.

## Core workflows

1. **Describe the task.** Add a `ScholaEnvironment` with child `ScholaAgent` nodes. Define observation and action spaces in the Inspector or in code, and implement `_reset_episode(seed, options)` and `_get_step_result(agent)` for rewards and episode endings. See [code-defined spaces](Godot/examples/code_defined_spaces/README.md).
2. **Add sensors and actuators.** Use the built-in sensors (ray, camera, path, velocity) and actuators (movement, rotation, teleport, vehicle), or write your own observation and action hooks. See the [component guide](Godot/README.md#reusable-sensors-and-actuators) and the [interactive component example](Godot/examples/us8_components/README.md).
3. **Check your setup.** Inspector warnings and the Schola dock flag missing or mismatched setup, and the episode monitor shows rewards and episode endings while the scene runs. The [manual environment example](Godot/examples/manual_environment/README.md) tests reset, actions, and results without Python.
4. **Train with Python.** Install the training add-on and Python client from a [dev build](Godot/docs/distribution.md#train-from-a-package), or from source on Windows, Linux, or macOS arm64. Add a `ScholaTrainingConnector` to the training scene, start Godot, and connect the trainer over localhost gRPC. Keep the connector in training scenes only; see the [training guide](Godot/README.md#train-with-python) for timeouts and reconnecting.
5. **Train several agents.** One environment can hold agents with different spaces, each ending its episode independently. Use RLlib for mixed agents; see the [two-agent example](Godot/examples/multi_agent/README.md). Our Windows RLlib run completed 4,096 steps and 300 episodes ([US12](Godot/docs/user_stories/US12.md)).
6. **Run the policy in your game.** Export to ONNX, assign it to `ScholaOnnxPolicy`, and list the agents in `ScholaInferenceStepper`. No Python needed. See [policy setup and observation stacking](Godot/README.md#running-a-trained-policy).

## Project overview

### Scope

We rebuilt Schola's features natively for Godot instead of porting the Unreal code line by line, and kept the same workflow: set up a task, train it, play the result.

- `Godot/`: our plugin, examples, tests, and docs. See the [directory structure](Godot/README.md#directory-structure) for what each folder does.
- `Source/`: the original Unreal plugin, unchanged.
- `Resources/python/`: Schola's Python trainers, shared by both engines. We made two small changes there: RLlib support for agents joining and leaving, and sequence-length metadata in the ONNX exporter.

The [user stories](Godot/docs/user_stories/README.md) define the agreed scope and link each feature to its code and tests. Demos under `Godot/demo/` are historical snapshots, not the current plugin.

### Architecture

```mermaid
flowchart LR
    Python[Shared Schola Python trainers] <-->|Shared Proto contract / gRPC| Training[Training extension]
    Training --> Host[Runtime environment and lifecycle]
    Host --> Agents[Godot agents / sensors / actuators]
    Model[Exported ONNX policy] --> Inference[Runtime inference stepper]
    Inference --> Agents
    Editor[Inspector / dock / monitor] --> Host
```

- `Godot/src/core` holds the logic that does not depend on Godot, so it can be tested on its own.
- Godot bindings, gRPC transport, and ONNX inference each convert data at their own boundary.
- Runtime and training are separate extensions, so an exported game can leave out the networking and Python tooling.

We use C++ GDExtensions for native libraries and editor-free testing, and GDScript for scenes and components where it is simpler. See [module boundaries](Godot/README.md#module-boundaries) and the [development contract](Godot/docs/development_contract.md).

### Design decisions

Made with AMD's feedback:

- One step-result callback replaces separate reward and end-of-episode callbacks.
- Each environment decides when to cut an episode short (truncation).
- Training uses a simple blocking request-and-response loop; see the [training protocol](Godot/docs/protocol.md).
- A policy checks the agent's spaces when it starts.
- Environments cannot be nested inside each other; see the [nesting decision](Godot/docs/decisions/environment-nesting.md).

The training connector uses the same gRPC protocol and Python wrappers as Unreal Schola.

## Non-Functional Requirements

| Requirement | What it means | Evidence |
| --- | --- | --- |
| Validated inputs | Spaces reject invalid definitions and values. Inspector warnings point out missing or mismatched agent and component setup. | [Space unit tests](Godot/tests/unit/spaces_test.cpp), [space integration tests](Godot/tests/integration/spaces_test.gd), and [component tests](Godot/tests/integration/components_parity_test.gd) |
| Reliable episode lifecycle | Reset, step, per-agent results, episode completion, invalid actions, and session failures each have clear, defined behavior. | [Training-host integration tests](Godot/tests/integration/training_host_test.gd) and [multi-agent tests](Godot/tests/integration/multi_agent_training_test.gd) |
| Bounded communication and recovery | The connector has start and step timeouts and can reconnect after a normal session. It tells apart waiting, a closed session, and a failure. | [Connector integration tests](Godot/tests/integration/training_connector_test.gd), native transport tests under `Godot/tests/transport/`, and [reconnection guidance](Godot/README.md#train-with-python) |
| Local inference and portable distribution | Trained ONNX policies run without Python, and game exports can leave out the training add-on. | Native inference tests under `Godot/tests/inference/` and [packaging CI](.github/workflows/godot-packages.yml), which loads the package in a clean project |
| Maintainability | The core code does not include engine or third-party library headers, and each module converts its own data. Pinned dependencies, clang-format, code review, and automated tests protect every change. | [Development contract](Godot/docs/development_contract.md), [dependency lock](Godot/dependencies.lock.json), and [CI](.github/workflows/godot.yml) |
| Useful Godot diagnostics | Inspector warnings, named errors, the Schola dock, and a text episode monitor help with setup and debugging. We do not claim screen-reader support or a full accessibility audit. | [UI guide](Godot/README.md#inspect-the-schola-ui) |
| Communication boundary | By default, training listens only on your own machine (loopback). We have not documented a setup with authentication or TLS for untrusted networks, so train only on trusted local machines. | [Connector configuration](Godot/README.md#train-with-python) |

The [verification record](Godot/docs/verification.md) lists all CI, local, and trainer evidence. RaceTrack demonstrates learning; the protocol and inference tests cover compatibility.

## Automated testing and distribution

[Godot CI](.github/workflows/godot.yml) runs on every PR, merge queue, and push to `main`, and checks the parts that changed:

- C++ formatting
- dependency integrity and installers
- native unit, inference, and transport tests
- headless Godot integration tests

It also builds each platform package and loads it in a clean project.

Distribution channels:

- **Dev:** Actions artifacts from each successful `main` build, tied to that commit.
- **Release (prod):** versioned GitHub release assets.

Both use the same packaging workflow. Maintainers publish a release by running the [release workflow](.github/workflows/release.yml) on `main`. See the [distribution guide](Godot/docs/distribution.md) for installing, updating, rolling back, exporting, and [publishing a release](Godot/docs/distribution.md#publish-a-release).

**Contributing:** keep PRs focused, get a teammate review, and pass all checks. Follow the course GitHub Actions Resource Policy: set job timeouts, avoid needless reruns, and don't rebuild dependencies from source. See [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow and local test commands.

## Maintaining and integrating the codebase

Start with the [AMD codebase map](Godot/docs/maintenance.md): where the code, shared protocol and Python interfaces, build inputs, tests, and docs live, and how to extend the plugin.

- **User docs:** [installation guide](Godot/docs/distribution.md), [RaceTrack guide](Godot/examples/race_track/README.md), [inference guide](Godot/docs/inference.md)
- **Developer docs:** [developer README](Godot/README.md) (toolchains, setup, builds, tests), [development contract](Godot/docs/development_contract.md), [training protocol](Godot/docs/protocol.md), [CONTRIBUTING.md](CONTRIBUTING.md), [verification record](Godot/docs/verification.md)

The handoff includes:

- the source repository
- the [latest versioned release](https://github.com/csc301-2026-f/20-AMD-Schola/releases/latest) and its platform packages
- the examples and the trained RaceTrack policy
- the automated tests
- these user and developer guides
- a record of [what is complete and what remains](Godot/docs/user_stories/remaining.md)

When extending either engine, keep the shared protocol and Python interfaces compatible.

## Project resources

- [Current user stories](Godot/docs/user_stories/README.md) and [maintenance and future opportunities](Godot/docs/user_stories/remaining.md).
- [Team meeting records](deliverables/team/minutes/) and [Trello board](https://trello.com/b/Ry0Qkx2R).
- Historical [D3 report](deliverables/D3/product-evolution.md), [D3 demo/video](https://youtu.be/JGB_9ZzR93k), [D2 release](https://github.com/csc301-2026-f/20-AMD-Schola/releases/tag/D2), and [D1 prototype](https://github.com/csc301-2026-f/20-AMD-Schola/tree/deliverable-1/Godot/demo).
- [Upstream Schola README](README-upstream.md).

## License

[MIT License](LICENSE.txt), matching AMD Schola. Distributed third-party components retain their own notices.
