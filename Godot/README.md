# Schola for Godot

This directory contains the Godot port of AMD Schola. The design keeps reusable reinforcement-learning logic independent from Godot, gRPC, and ONNX so that each part can be developed and tested separately.

Repository workflow and contribution requirements are defined in [`CONTRIBUTING.md`](../CONTRIBUTING.md). Binding engineering rules are defined in the [`Godot development contract`](docs/development_contract.md). This guide contains the supported toolchain and executable development commands.

## Current plugin and automation

The [root README](../README.md) introduces current user workflows. Use [the distribution guide](docs/distribution.md) to install runtime/editor packages and [the AMD codebase map](docs/maintenance.md) to locate implementation, tests, and shared interfaces.

[Godot CI](../.github/workflows/godot.yml) runs formatting, dependency checks, native unit/inference/transport suites, and headless Godot integration tests. [Plugin packaging](../.github/workflows/godot-packages.yml) builds debug/release runtime libraries for Windows x86_64, Linux x86_64, and macOS arm64. Windows and Linux packages also include debug/release training libraries and the matching Schola Python wheel. CI checks the extracted native addons in a clean project. Successful main runs distribute dev artifacts, and the [D4 publisher](../.github/workflows/d4-release.yml) publishes versioned release assets using the same packaging workflow. CI no longer trains or exports historical course demos.

Runner jobs have explicit timeouts. SCons caches reduce repeated native compilation; the optional 90-minute gRPC source rebuild is separate from normal checks. Continue following the course GitHub Actions Resource Policy, review workflow, and required checks. Check Actions results before describing a platform or revision as verified.

## Supported toolchain

| Component | Initial baseline |
| --- | --- |
| Godot | 4.7.2 |
| `godot-cpp` | `10.0.0-stable` (`507ed9d840c01a3c5b2a39af8bb4000bfac30bf5`) |
| C++ | C++17, matching `godot-cpp` |
| Python | 3.12 in CI; 3.7 or newer for SCons 4.10.1 |
| SCons | 4.10.1 |
| Primary CI | Ubuntu 22.04, x86-64, GCC |
| Local development | Linux/GCC, Windows/MSVC, and macOS/Apple Clang |

Dependency decisions are centralized in [`dependencies.lock.json`](dependencies.lock.json). `godot-cpp` and Catch2 are pinned Git submodules, and CI verifies that their checked-out commits match the lock. ONNX Runtime 1.30.0 (CPU, C API) is pinned for Windows x86_64, Linux x86_64, and macOS arm64. Prebuilt packages repacked from the signature-verified Microsoft NuGet distribution are committed with Git LFS under [`vendor/onnxruntime/`](vendor/onnxruntime/README.md). Fetch them with `git lfs pull --include="Godot/vendor/onnxruntime/*.tar.gz" --exclude=""`, then run `python Godot/tools/setup_onnxruntime.py` to checksum-verify and install the host package into the git-ignored `thirdparty/onnxruntime/`. Installation requires no upstream download. Run the script before building. Only the runtime extension links ONNX Runtime, and the build installs its library next to `schola` so exported games include it. ONNX Runtime has no universal macOS package, so macOS builds use `arch=arm64`.

gRPC 1.80.0 and the Protocol Buffers 31.1 release it bundles are pinned to the same versions as Unreal Schola, pending AMD confirmation. Godot-specific Windows/Linux x86_64 prebuilt packages are committed under [`vendor/grpc/`](vendor/grpc/), including headers, static libraries, matching generators, licenses, and build provenance. Run `uv run --no-project --python 3.12 python Godot/tools/setup_grpc.py` locally to verify and unpack the host package into the git-ignored `thirdparty/grpc/`; normal installation never compiles or downloads gRPC. CI uses the same installer with its existing Python setup. Missing or incompatible packages fail clearly. See the [package and rebuild guide](vendor/grpc/README.md) for explicit source builds and other platforms. SCons generates GymService bindings from the shared `Proto/` directory into `generated/proto/`. Only the training extension links gRPC and protobuf; Unreal's binaries are not reused.

For an explicit source rebuild on Windows, install the Visual Studio C++ Build Tools and Windows SDK, then run setup from an **x64 Native Tools Command Prompt for VS 2022** or an x64 Visual Studio Developer PowerShell. For Ninja builds, select MSVC explicitly before running setup:

```powershell
$env:CMAKE_GENERATOR = "Ninja"
$env:CC = "cl"
$env:CXX = "cl"
Get-Command cl,ninja,cmake
uv run --no-project --python 3.12 python Godot/tools/setup_grpc.py --from-source --force --work-dir C:\grpc
```

Ninja must be installed and available on `PATH`. Setup selects the static MSVC runtime for gRPC, c-ares, protobuf, and Abseil to match `godot-cpp`. An explicit `--work-dir` is deleted and recreated on each build attempt, including read-only Git pack files; use a directory dedicated to this build. Setup regression tests run locally with `uv run --no-project --python 3.12 python -m unittest discover -s Godot/tools -p test_setup_grpc.py -v`.

Engine-independent C++ unit tests use the pinned Catch2 submodule and live under `tests/unit/`. Build and run them from the repository root with:

```sh
scons -C Godot unit_tests platform=linux target=template_debug -j"$(nproc)"
./Godot/build/tests/schola_core_tests
```

Use the matching platform value on macOS or Windows. ONNX Runtime tests live under `tests/inference/` and build as a separate target, so the core unit tests do not need ONNX Runtime:

```sh
scons -C Godot inference_tests platform=linux target=template_debug -j"$(nproc)"
./Godot/build/tests/schola_inference_tests
```

Tests for the gRPC transport and its Protocol Buffer conversions live under `tests/transport/` and build as a separate target that links gRPC:

```sh
scons -C Godot transport_tests platform=linux target=template_debug -j"$(nproc)"
./Godot/build/tests/schola_transport_tests
```

Godot scene and extension integration tests use pinned GdUnit4 and live under `tests/integration/`. Install and run the integration tests from the repository root:

```sh
python Godot/tools/setup_test_dependencies.py
godot --headless --path Godot --import
godot --headless --path Godot \
  -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -a res://tests/integration
```

Run only the training-host lifecycle suite with:

```sh
godot --headless --path Godot \
  -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -a res://tests/integration/training_host_test.gd
```

The focused suite runs against the native Godot environment adapter and covers
multiple environments, episode completion, all three autoreset modes, session
failure handling, and reset-request validation. Build both extensions before
running the suite.

CI runs the same suite headlessly against the supported Godot version.

Use the [manual environment example](examples/manual_environment/README.md)
to check actions, rewards, and episode endings before starting Python. You can
step through the scene one action at a time, reset it with a seed, and inspect
the results. These controls call the runtime's `ScholaTrainingHost` directly,
so they exercise the same episode lifecycle used during training.

Godot has an [upstream race](https://github.com/godotengine/godot/issues/98062) that can abort a completed headless import while editor add-ons are shutting down. If the import reaches completion and exits with status 134, rerun the import command. CI retries this step at most 3 times and still fails persistent import errors.

## Build and run

Install Git, Git LFS, and the supported toolchain above. Clone the source, then run the following from the repository root. The LFS files include native dependency packages and the RaceTrack policies used for playback.

```sh
git clone --recurse-submodules https://github.com/csc301-2026-f/20-AMD-Schola.git
cd 20-AMD-Schola
git lfs install
```

On Linux:

```sh
git submodule update --init --recursive
git lfs pull --include="Godot/vendor/onnxruntime/*.tar.gz,Godot/vendor/grpc/*.zip,Godot/examples/race_track/policies/*.onnx" --exclude=""
python3 -m venv .venv
. .venv/bin/activate
python -m pip install --require-hashes -r Godot/requirements.txt
python Godot/tools/setup_onnxruntime.py
python Godot/tools/setup_grpc.py
scons -C Godot platform=linux target=template_debug -j"$(nproc)"
godot --editor --path Godot
```

On Windows, use an x64 Visual Studio developer shell:

```powershell
git submodule update --init --recursive
git lfs pull --include="Godot/vendor/onnxruntime/*.tar.gz,Godot/vendor/grpc/*.zip,Godot/examples/race_track/policies/*.onnx" --exclude=""
python -m venv .venv
.venv\Scripts\Activate.ps1
python -m pip install --require-hashes -r Godot/requirements.txt
python Godot/tools/setup_onnxruntime.py
python Godot/tools/setup_grpc.py
scons -C Godot platform=windows target=template_debug
godot --editor --path Godot
```

Use Python 3.12 for the virtual environment. `godot` denotes the Godot 4.7.2 executable on PATH; on Windows the console executable is useful for logs. For a runtime-only macOS build, use the Linux setup sequence but skip gRPC setup, add the `schola` target, use `platform=macos arch=arm64`, and replace `$(nproc)` with `$(sysctl -n hw.logicalcpu)`. The committed gRPC training packages support Windows/Linux x86_64. Windows unit tests run from `Godot\build\tests\schola_core_tests.exe`. Build products are copied into the matching `Godot/addons/*/bin/<platform>/` directory and are not committed.

After building, open `examples/race_track/scenes/race_track_inference.tscn` and press F6 to watch the committed policy. Follow the [RaceTrack guide](examples/race_track/README.md) to install the Python training extras, train, export, and evaluate your own policy. The project's default scene is a small extension-loading probe.

The `schola` target contains the runtime extension. The `schola_training` target is a separate training extension and may depend on runtime and core code while implementing the merged transport contracts. The example project loads `examples/basic_environment/main.tscn`, which instantiates `ScholaRuntimeProbe`. The runtime and training probe nodes exist only to verify extension registration and loading; they are not production APIs for any user story.

Use `scons -C Godot schola platform=linux target=template_debug` for a runtime-only build. The `schola`, `unit_tests`, and `inference_tests` targets do not require gRPC or generate protocol bindings. The default build, `schola_training`, and `transport_tests` require the installed gRPC package.

The extension entry points are stable composition roots. Runtime bindings and inference register through their own `register_types` files, and training-only bindings register through `src/training/bindings/register_types`. Feature branches add registrations only to the hook owned by their module; they do not add production classes directly to the runtime or training composition roots.

## Code-defined spaces example

The current [US15 example](examples/code_defined_spaces/README.md) defines
spaces
in code: a 640×480 RGB observation, plus nested observations and actions for
repeated limbs and joints. It runs two short episodes locally through
`ScholaTrainingHost`, using made-up pixels and joint values. It needs the
runtime
extension, but no gRPC, Python training, ONNX model, or test-only bindings.

To run the example, first build the runtime extension. This command is for
Windows; use the platform that matches your machine:

```powershell
scons -C Godot schola platform=windows target=template_debug
```

Open `Godot/examples/code_defined_spaces/main.tscn` in the editor and press F6.
Both Inspector space fields on Robot stay empty because `_define_observation_space()`
and `_define_action_space()` each return a `ScholaSpace` resource. Adjust its exported dimensions and joint counts before starting the scene.
The example does not change the project's configured main scene.

To check the example without opening a window, run this command. It exits with
code 0 on success and 1 on failure:

```sh
godot --headless --path Godot res://examples/code_defined_spaces/main.tscn -- --us15-smoke-test
```

Expected output ends with `Passed: two episodes, 6 actions, each space-definition
hook called once.` for the default settings. The scene also shows a status summary when
run in a window. See [Define spaces in code](#define-spaces-in-code)
for constructors, validation, and snapshot lifetime.

## Inspect the Schola UI

Check agent IDs, space settings, and configuration warnings in the Inspector.

### Agent identity

Set `ScholaAgent.agent_id` in the Inspector to give an agent a fixed ID.
Leave it empty to use the node's name; renaming the node then changes the ID.

`get_agent_id()` returns the saved Inspector value, which may be empty.
`get_resolved_agent_id()` returns the ID to use: the saved value if set, or the
node's name otherwise. It does not change the saved value. Native adapters
should
use `get_resolved_agent_id()` when registering an agent.

When copying an environment, keep the same agent IDs. The fallback uses only the
local node name, rather than a full scene path, UUID, or instance ID. Copying
the
whole environment keeps its child agents' IDs if their names stay the same.

Each agent in an environment must have a different resolved ID. Separate
environments can intentionally use matching IDs. Godot prevents duplicate names
under the same parent, but allows them in different branches. The ID resolver
alone does not check for duplicates across an environment.

`ScholaAgent.agent_type` is an optional label for policy sharing.
`get_agent_type()` returns the saved label. `get_resolved_agent_type()` uses
that
label if set. Otherwise, it uses the resolved agent ID, which falls back to the
node's name. Neither resolver changes the saved properties.

The integrated US1 adapter uses the resolved type for
`InteractionDefinition::agent_type`. Resolving the type does not itself
implement
policy sharing.

### Space resources and configuration warnings

For direct agent hooks, assign `ScholaSpace` resources to `observation_space`
and `action_space`. Both start unassigned. Each optional `_define_observation_space()` or `_define_action_space()` hook
overrides the corresponding Inspector assignment. Otherwise, when descendant sensors or actuators
supply a side instead, its explicit property may remain unassigned. The saved
properties return only explicit configuration; `get_effective_observation_space()`
and `get_effective_action_space()` report explicit or component-composed resources
without executing the space hooks or exposing their saved results. The Inspector
offers Box, Discrete, MultiDiscrete, MultiBinary, and Dict resource types supplied
by US2, with inline help for their settings. Discrete and MultiBinary sizes start
at zero and require a positive value; their Inspector fields show that unset zero
until you enter a size. Box dtype defaults to float32, and omitted bounds are unbounded.

Inherited space hooks also take precedence for their respective sides. Invalid callback
results fail at startup without falling back to Inspector assignments. Inspector
warnings inspect metadata without executing the callback, including for `@tool`
scripts. Unused Inspector fields may remain empty or invalid; callback results do
not overwrite saved resources. Behavior hooks are still required unless components
provide that side. See [Define spaces in code](#define-spaces-in-code).

### Define spaces in code

Instead of Inspector resources, a script can implement `_define_observation_space()`, `_define_action_space()`, or both. Each returns a `ScholaSpace` and overrides only its own side. Build spaces with the static `ScholaSpaces` constructors: `box()`, `box_bounds()`, `discrete()`, `multi_discrete()`, `multi_binary()` and `dict()`. Loops and helper functions are fine.

```gdscript
extends ScholaAgent

func _define_observation_space() -> ScholaSpace:
    return ScholaSpaces.dict({
        "image": ScholaSpaces.box([3, 30, 32], 0, 255, ScholaSpaces.UINT8),
        "velocity": ScholaSpaces.box_bounds([3]), # Unbounded float32.
    })

func _define_action_space() -> ScholaSpace:
    return ScholaSpaces.discrete(5)
```

- Spaces are resolved once, at the first successful `define()`, and that copy is used for the rest of the session. To change them, recreate the scene and initialize again.
- A null or invalid result fails with an error naming the agent and hook, for example `Agent 'robot': _define_action_space() returned null; return a ScholaSpace`. Nothing is saved, so a corrected retry works.
- Build spaces from configuration available before the session starts, not from episode or gameplay state.
- These hooks replace `_define_spaces()` and `ScholaSpaceDefinition`: move each former expression into its own hook and return the resource directly.

Resources can be embedded in a scene or saved as separate `.tres` files. Shared
resources share configuration. To give an assignment its own copy, use Godot's
Make Unique operation. The US5 owner has manually checked that the editor saves
and restores resource settings.

Agent warning icons flag missing or invalid spaces and missing `_observe` or
`_act` hooks. The environment shows at most one summary for each agent with
warnings. To see the details, select that agent node. The environment also
reports
missing agents, a missing `_get_step_result` hook, and duplicate resolved agent
IDs with the conflicting node paths. `_reset_episode` is optional.

Do not put one `ScholaEnvironment` inside another, even with grouping nodes
between them. The Inspector warns about this, and training rejects it. Separate,
non-nested environments may reuse agent IDs.
See [the nesting decision](docs/decisions/environment-nesting.md).

Warnings refresh when resources (including nested Dict entries) or scripts change,
and when agents are added, removed, renamed, or reparented. Script-hook diagnostics
inspect inherited script metadata; gameplay scripts do not need `@tool`.
`get_configuration_errors()` checks Inspector resources on sides without
a space hook and checks scene configuration; the editor
adds missing-hook warnings. Runtime adapter calls still validate required hooks
before invoking them.

At startup, the runtime checks scene structure separately and gets spaces from
the agent's validated snapshot (a saved copy of its space definitions). Editing
or clearing Inspector resources afterward does not invalidate the running
definition. The editor still reports problems in those fields. To apply new
spaces, recreate the scene.

### Episode endings

Schola does not impose a built-in episode step limit. The environment supplies
termination and truncation results. Implement any desired time or step limit in
your environment's `_get_step_result(agent)` hook by returning `truncated: true`.

The native adapter calls `_act` for all acting agents, then `_observe` and
`_get_step_result` for each agent in scene-tree order. The result hook returns a
Dictionary with these fields:

| Field | Type | Default |
| --- | --- | --- |
| `reward` | Finite int or float within float32 range | Required |
| `terminated` | bool: natural episode ending | `false` |
| `truncated` | bool: user-defined external cutoff | `false` |
| `info` | Dictionary of String/StringName keys and values | `{}` |

Both flags may be true. Unknown fields, incorrect types, missing rewards, and
nonfinite or overflowing rewards produce an error naming the agent. Values are
not silently coerced. A missing hook is detected before any action runs. An
invalid returned result is detected after actions have run, so the caller must
end the training session; no partial result batch is published.

```gdscript
extends ScholaEnvironment

@export var episode_length: int = 200 # A setting owned by this environment.

func _reset_episode(_seed: Variant, _options: Dictionary) -> void:
    # Restore your gameplay state here. The adapter resets its step counter.
    pass

func _get_step_result(agent: ScholaAgent) -> Dictionary:
    return {
        "reward": calculate_reward(agent), # Your gameplay reward function.
        "terminated": reached_goal(agent), # Your gameplay ending condition.
        "truncated": get_episode_step() + 1 >= episode_length,
    }
```

`get_episode_step()` counts completed successful steps; add one when deciding
whether the current step reaches your limit. Reset remains a separate optional
`_reset_episode(seed, options)` hook: it returns no step result and awards no reward.
Initial reset observations have empty `info`. The old `_get_reward`,
`_is_terminated`, `_is_truncated`, and `_get_info` hooks are replaced by
`_get_step_result`; they are no longer called.

To exercise the C++ adapter through GdUnit4, build with the test-only driver enabled:

```sh
scons -C Godot platform=windows target=template_debug integration_tests=yes
godot --headless --path Godot --import
godot --headless --path Godot -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -a res://tests/integration/environment_step_result_test.gd \
  -a res://tests/integration/environment_adapter_test.gd
```

`environment_step_result_test.gd` covers result parsing and callback order.
`environment_adapter_test.gd` covers the rest of the adapter contract:
initialization, seeded resets, action checks before any agent moves, staggered
episode endings, freed agents, and `get_agents()` order.

Use the platform appropriate to your machine. Normal builds omit the driver;
the adapter suites are skipped when it is unavailable.

The driver is a test-only bridge, not a production training host. Running an
ordinary scene does not automatically initialize, reset, or step its environments.
The current `examples/basic_environment/` scene is a registration probe. A gameplay
example is outside US5's scope. `ScholaTrainingHost` supplies the production host;
its integration-test environment uses `_get_step_result` for reward and completion.

CI builds with `integration_tests=yes` so the adapter suite is exercised. Builds
intended for distribution should omit that option to exclude the test driver.

### Editor and runtime monitor

The **AMD Schola** editor plugin uses GDScript and works in standard Godot without .NET. It is enabled in this project. Reopen the project after updating, or enable it in **Project → Project Settings → Plugins**.

- Open the **Schola** dock beside the Inspector to see which native Schola classes are actually available. Refresh after changing the scene tree. Select a listed node to configure its existing properties in the Inspector.
- Use **Add monitor to current scene** to insert a `CanvasLayer` and `ScholaMonitor`, with editor undo/redo support. You can also search for **ScholaMonitor** in Add Node. Its title and history limit are editable in the Inspector.
- Use **Open interactive UI preview**, then **F6**, to inspect the runtime panel. The button appears in this repository's project, where the preview scene lives. Alternatively open `res://examples/ui_preview/main.tscn` directly. Next step, auto play/pause, new episode, terminate, and truncate operate on explicitly synthetic telemetry. This preview does not run a trainer or implement an RL environment.

The runtime monitor displays episode and step counts, cumulative reward history, per-agent rewards and returns, and termination/truncation state. Feed it real data from the component that owns the lifecycle, on the Godot main thread:

```gdscript
@onready var monitor: ScholaMonitor = $ScholaHUD/ScholaMonitor

func start_display_episode() -> void:
    monitor.begin_episode(1, PackedStringArray(["player"]), 500)

func display_step(reward: float) -> void:
    monitor.record_step({"player": reward}) # Incremental reward, once per step.

func display_episode_end(truncated: bool) -> void:
    monitor.end_episode(truncated)
```

Each `record_step` call represents one environment step. Only IDs declared at the start of that episode are accepted; invalid reward batches are rejected together. Calls after episode end are ignored until the next `begin_episode`. The monitor does not control the environment or automatically end an episode at the displayed limit. The lifecycle owner supplies the actual end event. Missing native capabilities remain labeled unavailable in the editor dock.

After installing the test dependencies described above, run the UI checks with:

```sh
godot --headless --path Godot \
  -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd \
  --ignoreHeadlessMode -a res://tests/integration/ui_test.gd
```

## Reusable sensors and actuators

`ScholaSensor` and `ScholaActuator` are nodes you place under a `ScholaAgent`. Extend either in GDScript, assign its `space` and an optional `component_id` (blank uses the node name), and implement `_observe() -> Variant` or `_act(action: Variant) -> void`. An optional `_get_component_errors() -> PackedStringArray` reports setup problems in the Inspector and at runtime.

- **Composition.** The agent collects its sensors and actuators in depth-first scene-tree order, stopping at nested agents, and combines them into Dict spaces with keys `00000000:<id>`, `00000001:<id>`, and so on. Read the keys from `agent.get_effective_observation_space().spaces` and `get_effective_action_space().spaces`. IDs must be unique per kind on an agent.
- **Direct hooks win.** If the agent implements `_observe()` or `_act()` itself, that side uses its own assigned space instead of the components.
- **Fixed layout.** Changing components, IDs, order or spaces after initialization requires recreating the environment or session. The whole action is validated before any actuator runs; actions are not rolled back if a later actuator fails.
- **Unreal mapping.** `ScholaSensor` and `ScholaActuator` play the role of Unreal Schola's sensor and actuator components. Movement sets `CharacterBody3D` velocity instead of accumulating pawn input, teleport adds world-axis offsets as Unreal does, ray queries run on the main thread instead of optional worker tracing, a single generated ray points straight ahead, and cameras read Godot `SubViewport`s instead of SceneCapture.

| Component | What it does |
|---|---|
| `ScholaRayCastSensor3D` | Each ray reports `[tag flags..., hit, normalized distance]` in `[0, 1]`. Use a list of `RayCast3D` paths, or `use_generated_rays` with `origin_path`, `num_rays`, `ray_degrees` and `ray_length` for a fan around local -Z. `tracked_tags` names Godot groups; `draw_debug` draws the rays. |
| `ScholaMovementActuator3D` | Box input sets the enabled local velocity axes of a `CharacterBody3D`. Your body loop still calls `move_and_slide()`. |
| `ScholaRotationActuator3D` | Box input rotates a `Node3D` by a local Euler increment in degrees. |
| `ScholaTeleportActuator3D` | MultiDiscrete input moves a node by a world-space offset per axis; `sweep=true` stops at obstacles. |
| `ScholaCameraSensor` | Reads rendered `SubViewport` frames as float32 `[channels, height, width]` in `[0, 1]`, in Color, Depth or ColorDepth mode. |
| `ScholaFakeCameraSensor` | Produces the same image layout without rendering, for headless tests. |

Camera notes:

- The source viewport must match the configured size (at least 2×2), must not use HDR 2D, and must read back as uncompressed RGB8 or RGBA8. Other formats fail with an error naming the format.
- Use `SubViewport.UPDATE_ALWAYS`. Disabled is rejected; When Visible works only while something displays the viewport, and shows an Inspector warning.
- Observations use the latest completed frame, which can be older than the current action, and several steps can read the same frame. Await `RenderingServer.frame_post_draw` before the first reset.
- A headless display has no rendering, so use the fake camera there. For depth, apply the supplied `linear_depth.gdshader` in a separate depth viewport.

Run `components_test.gd`, `components_parity_test.gd` and `camera_sensor_test.gd` with the other integration tests, using a runtime built with `integration_tests=yes`. The rendered camera suites, `camera_render_test.gd` and `camera_capture_test.gd`, need a display: run them with `--rendering-method gl_compatibility` or `mobile` instead of `--headless`.

Open [the interactive US8 example](examples/us8_components/README.md) to try
keyboard movement, automatic control, and live ray observations with F6.
The [camera target example](examples/camera_target/README.md) runs an exported
policy that turns an agent toward a ball it sees through `ScholaCameraSensor`.

## Train with Python

Add one `ScholaTrainingConnector` node to the scene you want to train, as with Unreal Schola's `AGymConnectorManager`. It trains every `ScholaEnvironment` in the current scene and creates its own `ScholaTrainingHost` as an internal child. On Windows and Linux x86_64, you can [install the training extension and Python client from the ZIP](docs/distribution.md#train-from-the-windows-or-linux-package) and continue with running the scene below. To build from source, install the committed gRPC package and build both extensions:

```sh
python Godot/tools/setup_grpc.py
scons -C Godot platform=linux target=template_debug -j"$(nproc)"
```

Use the platform options from [Build and run](#build-and-run) on other systems. The default build includes the training extension; `schola_training` builds only that one. The runtime-only `schola` target does not include the connector.

Install Schola's shared Python package into your active Python 3.12 environment from the repository root. Choose the framework you will use:

```sh
python -m pip install -e "Resources/python[sb3]"
# For heterogeneous multi-agent training instead:
python -m pip install -e "Resources/python[rllib]"
```

The Python CLI workflow is documented for Windows/Linux; macOS runtime inference support does not establish Python CLI support. Follow the [multi-agent example](examples/multi_agent/README.md) for its full two-shell setup and command.

Start the scene first. On its first physics frame, after every node's `_ready()`, the connector listens on `127.0.0.1:<port>` and waits for Python. Then start Python within `start_timeout_sec`. For the [two-agent number-line scene](examples/multi_agent/README.md), the following RLlib PPO command trains both policies. Windows verification completed 4,096 environment steps; the [verification record](docs/verification.md) includes the current run and the earlier 300-episode review. `editor` is the alias of the `external` simulator, which connects to an already running game instead of launching one:

```sh
schola rllib train ppo --timesteps 4000 editor --port 8000
```

For Stable-Baselines3 training and ONNX export, follow the [RaceTrack example](examples/race_track/README.md). It uses the existing Schola SB3 wrapper and handles its dictionary actions. Choose the trainer and policy for the scene's spaces; heterogeneous agents require RLlib.

Once connected, each physics frame waits for Python's next reset or step and runs it, so an action and its reward land on the same frame. The game does not respond while it waits; that is expected during training.

When Python closes a session normally, the connector keeps the port and waits for Python's next session, as Unreal Schola does. `schola rllib train` relies on this: it connects once to read the agents and their spaces, closes, and connects again to train. Each session gets a fresh internal `ScholaTrainingHost`, with the same agent IDs and spaces. Training ends when a session fails, or when Python does not start another session within `start_timeout_sec` of closing one.

- `port` defaults to 8000. `-ScholaPort=<n>` on the command line overrides it, as in Unreal Schola, and is also accepted after `--` as a user argument.
- `start_timeout_sec` (default 45 s) matches the Python client's `environment_start_timeout`. `step_timeout_sec` defaults to 60 s. Set either to 0 to wait forever.
- `is_training()` is true while a session is running. `session_closed()` is emitted each time Python closes a session normally. `training_finished(error: String)` is emitted once, when training ends: with an empty string when Python finished normally, otherwise with the reason, which is also pushed as an error.

The connector does nothing in the editor. Keep it in a training-only scene: exported games normally exclude `addons/schola_training/`.

### Multiple agents

Every `ScholaAgent` under a `ScholaEnvironment` is trained in the same episode, as in Unreal Schola. The [two-agent example](examples/multi_agent/README.md) shows the pattern.

- **Identity.** Python identifies agents by their resolved agent ID (`agent_id`, or the node name), and lists them sorted by ID, not in scene order. IDs and spaces are fixed when the session starts and stay the same for every episode, and for every session if Python reconnects. Two agents with the same ID in one environment stop the session from starting.
- **Spaces.** Each agent declares its own observation and action spaces, which may differ. Agents with the same `agent_type` share a policy in RLlib.
- **Steps.** Python sends one action per unfinished agent. All of them act, in scene-tree order, before any agent is observed, so every observation sees the same world. `_get_step_result(agent)` then runs once per agent, so each agent can get its own reward, or the environment can give every agent a shared team reward.
- **Episode endings.** Each agent ends its own part of the episode by returning `terminated` or `truncated`. A finished agent no longer acts, and Python receives its final result unchanged on each later step. The episode ends when every agent has finished.
- **Protocol errors.** A step that leaves out an unfinished agent's action, or acts for a finished or unknown agent, is rejected before any agent moves, and it ends the training session.

Train agents with different spaces using RLlib (`schola rllib train`), which gives each agent its own policy and handles agents finishing on different steps. Schola's SB3 wrapper requires every agent to share one observation and action space, and every agent in an environment to finish on the same step.

## Running a trained policy

A policy exported to ONNX runs inside Godot without Python. Add a `ScholaOnnxPolicy` resource whose `model_path` points to the `.onnx` file, and a `ScholaInferenceStepper` node whose `policy` is that resource and whose `agents` lists the `ScholaAgent` nodes to drive. The stepper loads the model, checks it against the agents' spaces, and runs observe, infer, and act every physics frame. For a custom loop, call `ScholaOnnxPolicy.initialize(agent)` and then `infer(observation, state)` with an observation in the agent's final, adapted space.

Add a `ScholaStacker` Resource to the agent's `observation_adapters` array to give the policy recent observations. Keep the agent's `observation_space` and `_observe()` output in the original format. The agent applies Resources in array order and reports the final space to the trainer or policy. Set the output kind to Box for axis-based stacking or Dict for slot-suffixed keys. Slot zero is newest. An unset `default_point` uses the input space's default. Agents can share a stacker Resource and each agent keeps its own history. Training resets history automatically at episode start. With local inference, call the stepper's `reset_state(agent)` or `reset_states()` when starting an episode.

Exported games need two export preset filters: add `*.onnx` to the non-resource files to export, and exclude `addons/schola_training/*`. The ONNX Runtime library is exported automatically with the runtime add-on. Release exports also need the extension built with `target=template_release`. See [inference guide](docs/inference.md) for the full guide, recurrent models, the model contract, and error handling.

## Dynamic training populations

Training definitions declare all **possible agent IDs** and their spaces once.
The active population may then change during an episode or between resets.
By default, the initial `ScholaAgent` descendants supply those definitions.
For future spawns, override `ScholaEnvironment._get_possible_agents()` to return
an `Array[ScholaAgent]` of definition templates for all possible IDs. Templates
may be outside the environment; the game owns their lifetime. Only actual
`ScholaAgent` descendants participate in the episode.

For example, keep definition-template nodes in a sibling container and assign
references through an exported array on your environment script:

```gdscript
@export var agent_templates: Array[ScholaAgent] = []

func _get_possible_agents() -> Array[ScholaAgent]:
    return agent_templates
```

The array must include every possible ID, including agents present initially.
Each spawned copy gets a unique unused ID from this declared roster.

Spawn a descendant with a declared ID, matching spaces, and matching `agent_type`.
Set `agent_id` explicitly so a node name collision cannot silently change its
identity. Schola returns a new agent's first observation with zero reward, and
Python supplies its first action on the following step.

In environments that override `_get_possible_agents()`, removing a live agent
finishes its trajectory. If `_get_step_result()` already ran, the departure keeps
the collected observation, reward, and info. Return `truncated: true` from that
hook for an external cutoff such as despawning at a level boundary. If the node
leaves before the hook runs, Schola sends the last observation with zero reward
and marks it terminated. Use `queue_free()` for removal from a gameplay callback.
An agent whose action was skipped due to detachment still finishes if reattached
later in the same step. Fixed-population environments report a freed or removed
agent as a training error.

Keep a published agent's resolved ID stable until reset. Renaming it between
requests or during dispatch closes the session before the stale action runs. An ID that terminates or truncates
is retired until reset. A node spawned with a retired ID is ignored for the rest
of that episode. Replacing a still-active node with another using the same ID
closes the session. To train a respawn in the same episode, use a new declared ID
such as `player_spawn_2` after `player_spawn_1` dies.

At reset, IDs may be reused with entirely new nodes. The initial roster reflects
the live population after reset and observation callbacks. Unused possible IDs
never need actions or delay completion. An episode completes when all observed
agents finish. An empty initial roster accepts an empty action map to discover
births.

This preserves the existing Python/protobuf possible-agent contract. It supports
a varying population within a declared capacity, rather than adding new space
definitions during training. Use a client supporting dynamic multi-agent rosters
(such as RLlib); SB3's fixed-size vector interface still requires fixed populations.

### Pause and resume training agents

Set `agent.training_paused = true` to suspend a live agent without terminating
its trajectory. Set it back to `false` to resume the same ID and node within the
episode. This affects training participation only; Godot processing and physics
continue normally.

```gdscript
waiting_unit.training_paused = true
# Later, when this unit can participate again:
waiting_unit.training_paused = false
```

Actions always match the last published roster. If a pause is requested after
an observation was published, Schola still runs the action requested for that
observation and collects its result. The pause takes effect at the step
boundary: the response omits the agent, and the client stops sending actions
for it. On resumption, a fresh observation and the held reward and info
complete that action. The next action is requested for the fresh observation.
Agents paused before their first published observation have no pending action
and join with zero reward when ready.

Observed paused agents keep the episode open, including when all agents are
paused. Continue stepping with empty action maps while Godot gameplay schedules
resumption. Initially paused agents are omitted from reset and participate only
after their first observation; unused IDs do not hold an episode open. Reset
preserves the property unless your `_reset_episode` changes it. Removing a paused
node still produces a terminal transition with any held reward. An ID that has
finished stays retired until reset. Pause state does not permit same-episode node replacement.

Use the updated Schola RLlib adapters for this scheduling behavior; they track
agents ready for actions separately from all episode participants. SB3 still
requires fixed populations and does not support pausing training agents.

To run the end-to-end RLlib sampler regression, build and import the Godot
project as above, install the Python test dependencies and the `rllib` extra,
then run from the repository root:

```sh
SCHOLA_TEST_GODOT=/path/to/godot python -m pytest Test/rllib/test_godot_dynamic_population.py -n 0
```

## Directory structure

```text
Godot/
├── src/
│   ├── core/
│   │   ├── common/               Shared IDs and status values
│   │   ├── adapters/             Observation transforms and stacking
│   │   ├── connector/            Engine-independent connector loop
│   │   ├── environment/          Environment and agent contracts
│   │   ├── spaces/               Observation/action spaces and point values
│   │   ├── lifecycle/            Step, reset, and auto-reset coordination
│   │   ├── policy/               Engine-independent policy and policy state contracts
│   │   └── stepper/              Engine-independent observe, think, and act loop
│   ├── bindings/
│   │   ├── environment/          Godot environment and agent nodes
│   │   ├── inference/            Godot-facing policy and inference APIs
│   │   └── spaces/               Inspector space resources
│   ├── inference/                ONNX Runtime policy module
│   ├── interop/                  Godot Variant and core value conversion
│   ├── runtime/                  Runtime extension composition root
│   ├── training/
│   │   └── bindings/             Training-only Godot integration
│   └── transport/grpc/           gRPC and Protocol Buffer integration
├── addons/
│   ├── schola/                   Runtime add-on packaging
│   └── schola_training/          Training-only add-on packaging
├── examples/
│   ├── basic_environment/       Extension registration probe
│   ├── race_track/              Production training, evaluation, and ONNX playback
│   ├── camera_target/           Rendered image training/export and inference
│   ├── multi_agent/             Heterogeneous two-agent training
│   ├── manual_environment/      Debugging through the production host
│   └── code_defined_spaces/     Programmatic observation/action spaces
└── tests/
    ├── unit/                    Engine-independent Catch2 tests
    ├── inference/               ONNX compatibility and policy fixtures
    ├── transport/               gRPC sessions and protocol conversion
    └── integration/             Godot scene, binding, lifecycle, and UI tests
```

## Module boundaries

### `src/core`

Contains shared status and identifier values, engine-independent environment interfaces, space and point types, agent state, lifecycle coordination, the connector loop, and the policy and stepper contracts. It must not reference Godot, gRPC, Protocol Buffer, or ONNX Runtime libraries.

`src/core/spaces/` defines `schola::Space` (Box, Discrete, MultiDiscrete, MultiBinary, and Dict definitions) and `schola::Point` (values in those spaces). Spaces report malformed definitions (`INVALID_DATA`) and invalid points (`INVALID_ARGUMENT`) through the shared `schola::Status` in `src/core/common/`. Dict entries are ordered, and that order fixes the flattened layout exchanged with Python.

`src/core/adapters/` defines `schola::ObservationAdapter`, which transforms an agent's observations and reports the resulting space before training or inference. The Godot agent binding owns and applies the adapters in configuration order. `schola::BoxStacker` and `schola::DictStacker` keep a fixed-size observation history with the ordering and stacked-space rules of Unreal Schola's stackers. Index 0 is the newest observation. Adapter instances hold per-agent episode state and reset at the beginning of each episode.

### `src/bindings`

Adapts the core abstractions to user-facing Godot nodes, resources, the Inspector, and the engine lifecycle. User-facing Godot APIs belong here. The `src/runtime` and `src/training` composition roots may use the minimal Godot registration APIs needed to assemble and initialize their extensions; they must not define user-story APIs.

### `src/transport/grpc`

Contains the gRPC adapter boundary for Schola's existing Protocol Buffer contract. `GrpcConnector` is the server Python's trainer connects to. It receives calls on gRPC threads and hands each one to the Godot main thread. Keeping the adapter separate prevents networking dependencies from leaking into the core or inference-only builds.

### `src/inference`

Contains ONNX Runtime policy integration for local inference without a running Python process or training connection. It is the only module that includes ONNX Runtime headers; the policy and stepper contracts it implements live in `src/core/policy/` and `src/core/stepper/`. The Godot-facing classes live in `src/bindings/inference/` and register through `src/inference/register_types`. Inference remains independent from the training extension so exported games can exclude training dependencies.

The inference API follows the policy state design of Unreal Schola. A policy holds no per-agent data. Each agent's memory, such as the hidden tensors of a recurrent model, is a `schola::PolicyState` created by `Policy::create_initial_state()` and owned by the caller, so one loaded model can serve many agents. Policies without memory use `EmptyPolicyState` (Unreal: `UStatelessPolicyState`), so a state is never null. `SimpleStepper` owns one state per entry, and keeps entries in add order like an array. Differences from Unreal follow the project contract and Godot conventions: core functions return `schola::Status` instead of logging, `add_agent()` reports its index through an output parameter and rejects an agent that is already in the stepper, where Unreal would add a second entry that acts on the agent again each step, and the Godot-facing `ScholaInferenceStepper` takes agent nodes instead of indices and returns `Error`.

### `src/interop`

Converts between Godot `Variant` values and engine-independent core values. This directory is compiled into both extensions so the training extension can communicate through bound Godot methods without linking directly to runtime-extension C++ classes.

### `src/runtime` and `src/training`

These directories are the composition roots for the runtime and training extensions. User-story APIs live in their owned modules; the composition roots register and assemble those modules.

`src/training/bindings/` holds US3's `ScholaTrainingConnector` node and `HostTrainingBackend`. The backend calls the runtime's `ScholaTrainingHost` by method name, so the training extension never links runtime-extension C++ classes. Spaces cross as Dictionaries and points as Variants, converted with `src/interop`.

### Godot add-ons

- `addons/schola/` contains runtime functionality required by both development projects and exported games.
- `addons/schola_training/` contains training and communication integration. Exported games must be able to exclude this add-on while retaining runtime inference.

## Dependency direction

```text
bindings ──→ core ←── inference
               ↑
        training transport

training ──→ interop ──→ core
```

Dependencies must point toward `core`. Both extensions compile `src/interop`, which depends only on core and `godot-cpp`. The core must never depend on Godot bindings, gRPC, Protocol Buffers, or ONNX Runtime. The training add-on may depend on the runtime add-on, but the runtime add-on must not depend on training code.

## User-story mapping

Use this table to find the main code for each user story.

| User story | Primary location |
| --- | --- |
| US1: Define an environment | `src/core/environment/` |
| US2: Declare spaces | `src/core/spaces/` |
| US3: Connect Python training tools | `src/core/connector/`, `src/transport/grpc/`, `src/training/bindings/`, and `addons/schola_training/` |
| US4: Execute the episode lifecycle | `src/core/lifecycle/` and the Godot-facing training host |
| US5: Configure through Godot | `src/bindings/` and `examples/basic_environment/` |
| US7: Run and ship an ONNX policy | `src/core/policy/`, `src/core/stepper/`, `src/inference/`, `src/bindings/inference/`, and `addons/schola/` |
| US10: Stack recent observations | `src/core/adapters/` |
| US12: Train multiple agents | `examples/multi_agent/` and `tests/integration/multi_agent_training_test.gd`, using the US1, US3, and US4 code above |

For detailed acceptance criteria and the D1 planning scope, see
[`deliverables/D1/planning.md`](../deliverables/D1/planning.md). For engineering
tasks, dependencies, assignees, and progress, see the team's [Trello
board](https://trello.com/b/Ry0Qkx2R).

The merged header files in each listed location define that story's current
interfaces. If an interface is shared across stories, changes need review from
both the contributors who provide it and those who use it.

## Format C++ code

Use clang-format 17 with [`Godot/.clang-format`](.clang-format). The [`Godot/.editorconfig`](.editorconfig) file configures compatible whitespace and line-ending defaults for supported editors. Coding conventions that are not enforced mechanically belong in the [development contract](docs/development_contract.md#c-conventions).

Install the pinned formatter package on Linux, macOS, or Windows:

```sh
python -m pip install --require-hashes -r Godot/requirements-format.txt
```

From the repository root, format all tracked Godot C++ files with:

```sh
git ls-files ':(glob)Godot/**/*.cpp' ':(glob)Godot/**/*.h' | xargs clang-format -i
```

Check formatting without modifying files with:

```sh
git ls-files ':(glob)Godot/**/*.cpp' ':(glob)Godot/**/*.h' | xargs clang-format --dry-run --Werror
```

Run the check before opening a pull request. Format only team-owned source files. Repository workflow, testing expectations, generated-file rules, and review requirements are defined in [`CONTRIBUTING.md`](../CONTRIBUTING.md).

## Deliverable 1 demo

The original C#/.NET prototype and the D2-D3 milestone demos are archived in their [tagged snapshots](demo/README.md). They are no longer included on the current branch. Use the current projects under [`examples/`](examples/) with the native C++ GDExtension described above.
