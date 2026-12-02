# Schola for Godot

This directory contains the Godot port of AMD Schola. The design keeps reusable reinforcement-learning logic independent from Godot, gRPC, and ONNX so that each part can be developed and tested separately.

Repository workflow and contribution requirements are defined in [`CONTRIBUTING.md`](../CONTRIBUTING.md). Binding engineering rules are defined in the [`Godot development contract`](docs/development_contract.md). This guide contains the supported toolchain and executable development commands.

## Current plugin and automation

Start with the [root README](../README.md) for the current user workflows. To install runtime/editor packages, follow [the distribution guide](docs/distribution.md). To find implementation code, tests, and shared interfaces, use [the AMD codebase map](docs/maintenance.md).

[Godot CI](../.github/workflows/godot.yml) checks formatting and dependencies, then runs native unit, inference, and transport suites and headless Godot integration tests. [Plugin packaging](../.github/workflows/godot-packages.yml) builds debug/release runtime libraries for Windows x86_64, Linux x86_64, and macOS arm64. Windows and Linux packages also include debug/release training libraries and the matching Schola Python wheel. CI checks the extracted native addons in a clean project. Successful main runs distribute dev artifacts, and the [D4 publisher](../.github/workflows/d4-release.yml) publishes versioned release assets using the same packaging workflow. CI no longer trains or exports historical course demos.

Runner jobs have timeouts, and SCons caches save time on the CI. The optional 90-minute gRPC source rebuild runs separately from normal checks.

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

You can find the pinned dependencies in [`dependencies.lock.json`](dependencies.lock.json). `godot-cpp` and Catch2 are pinned Git submodules. We use ONNX Runtime 1.30.0 (CPU, C API) for the Windows x86_64, Linux x86_64, and macOS arm64 builds. Prebuilt packages repacked from the signature-verified Microsoft NuGet distribution are committed with Git LFS under [`vendor/onnxruntime/`](vendor/onnxruntime/README.md). You can fetch them with `git lfs pull --include="Godot/vendor/onnxruntime/*.tar.gz" --exclude=""`, and confirm the checksum and install the package with `python Godot/tools/setup_onnxruntime.py`. No outside downloads are needed besides these before building the plugin.

Note that only the runtime extension has ONNX Runtime linked. ONNX Runtime has no universal macOS package, so macOS builds use `arch=arm64`.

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

The current [US15 example](examples/code_defined_spaces/README.md) demonstrates a
640×480 RGB observation and repeated nested limb/joint observations and actions.
It runs two short episodes locally through `ScholaTrainingHost`, using synthetic
pixels and joint values. It requires the runtime extension, without gRPC, Python
training, an ONNX model, or test-only bindings.

Build the runtime (Windows shown; use your platform as appropriate):

```powershell
scons -C Godot schola platform=windows target=template_debug
```

Open `Godot/examples/code_defined_spaces/main.tscn` in the editor and press F6.
Both Inspector space fields on Robot stay empty because `_define_observation_space()`
and `_define_action_space()` each return a `ScholaSpace` resource. Adjust its exported dimensions and joint counts before starting the scene.
The example does not change the project's configured main scene.

For a headless check that exits with code 0 on success and 1 on failure:

```sh
godot --headless --path Godot res://examples/code_defined_spaces/main.tscn -- --us15-smoke-test
```

Expected output ends with `Passed: two episodes, 6 actions, each space-definition
hook called once.` for the default settings. The scene also shows a status summary when
run in a window. See [Define spaces in code](#define-spaces-in-code)
for constructors, validation, and snapshot lifetime.

## Inspect the Schola UI

### Agent identity

`ScholaAgent.agent_id` stores the configured Inspector value. Leave it empty to
use the agent node's name, or set it explicitly for an ID that stays the same when
the node is renamed. `get_resolved_agent_id()` returns that effective ID without
changing the saved property. Native adapters should use this method when registering
an agent; `get_agent_id()` returns the configured value and may be empty.

Use the same agent IDs when replicating an environment. Resolution uses the local
node name rather than a full scene path, UUID, or instance ID, so copying an entire
environment preserves its child agents' IDs when their names are unchanged.
Resolved IDs must be unique within each environment; matching IDs across separate
environments are intentional. Godot's sibling naming rules do not prevent equal
names in different descendant branches, so this resolver alone does not validate
environment-wide uniqueness. An empty fallback follows subsequent node renames;
use an explicit ID when that is undesirable.

`ScholaAgent.agent_type` is an optional policy-sharing label. Its configured value
is preserved by `get_agent_type()`. Use `get_resolved_agent_type()` for the effective
type: an explicit type takes precedence; an empty type falls back to the resolved
agent ID, which itself falls back to the node name. Resolution does not change the
saved properties. The integrated US1 adapter uses the resolved type when populating
`InteractionDefinition::agent_type`; this resolver does not implement policy sharing.

### Space resources and configuration warnings

Every agent needs an observation space, which describes what the agent sees, and an action space, which describes what the agent can do. The `observation_space` and `action_space` properties both start empty. Schola picks each side's space separately, using the first source that applies:

1. Space hooks: if the agent's script has a `_define_observation_space()` or `_define_action_space()` hook, including one inherited from a parent script, Schola calls it and uses the returned space. Refer to: [Define spaces in code](#define-spaces-in-code).
2. Components: if the agent has no `_observe()` hook but has sensors under it, Schola builds the observation space from those sensors. The same applies to `_act(action)` and actuators on the action side. The result is a Dict space with one entry per component, in scene-tree order.
3. Inspector resources: otherwise, Schola uses the `ScholaSpace` resource assigned in the Inspector.

If none of these applies, the agent fails at startup with an error asking you to assign a space in the Inspector or implement the hook.

Regarding the Inspector, it offers Box, Discrete, MultiDiscrete, MultiBinary and Dict spaces, each with inline help for its settings. Discrete and MultiBinary sizes start at 0, which is not valid, so they must be set to a positive number before the agent can run. The field shows the 0 until a size is entered. Box uses `float32` by default, and any bound that is left out is treated as unbounded.

The following rules apply to all three sources:

- Invalid hook results: if a hook returns nothing or an invalid space, the agent fails at startup. Schola does not fall back to the Inspector resource in this case.
- Hooks and components together: if a hook defines a side that is also handled by components, the hook's space must match the space built from those components.
- Saved properties: a hook's result is never saved into the Inspector property. An Inspector field that a hook replaces may stay empty or invalid without causing an error.
- Saved and effective spaces: `observation_space` and `action_space` return only what was assigned in the Inspector. `get_effective_observation_space()` and `get_effective_action_space()` also return spaces built from components. Neither one calls the space hooks.
- Configuration warnings: the Inspector checks which hooks a script defines without calling them, even in `@tool` scripts. It warns when `_observe()` is missing and no sensors provide observations, or when `_act(action)` is missing and no actuators handle actions.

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

Resources can be embedded in a scene or saved separately as `.tres` files. Shared
resources intentionally share configuration; use Godot's Make Unique operation
when an assignment needs an independent copy. The US5 owner has completed the
manual editor persistence checks.

Agent warning icons identify missing/invalid spaces and missing `_observe` or
`_act` hooks. The environment shows at most one summary per agent with warnings;
select that agent node for the specific diagnostics. The environment also reports
missing agents, missing `_get_step_result`, and duplicate resolved agent IDs, including the conflicting
node paths. Nested `ScholaEnvironment` nodes are unsupported: the Inspector warns
and training rejects environments with an environment ancestor, including through
grouping nodes. Separate non-nested environments may reuse agent IDs.
See [the nesting decision](docs/decisions/environment-nesting.md).
`_reset_episode` is optional.

Warnings refresh when resources (including nested Dict entries) or scripts change,
and when agents are added, removed, renamed, or reparented. Script-hook diagnostics
inspect inherited script metadata; gameplay scripts do not need `@tool`.
`get_configuration_errors()` checks Inspector resources on sides without
a space hook and checks scene configuration; the editor
adds missing-hook warnings. Runtime adapter calls still validate required hooks
before invoking them.

Runtime startup checks scene structure separately and obtains spaces through
the agent's validated snapshot. Editing or clearing Inspector resources after
resolution does not invalidate the running definition; editor diagnostics still
report problems in those authored fields. Recreate the scene to apply new spaces.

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

Place `ScholaSensor` and `ScholaActuator` nodes under a `ScholaAgent` to make your own custom observation and action logic. Extend either node in GDScript, then assign its `space`. You can also set `component_id` yourself; a blank ID uses the node name.

You must implement `_observe() -> Variant` for a sensor or `_act(action: Variant) -> void` for an actuator for them to work properly. To report setup problems in the Inspector and at runtime to the user, optionally implement `_get_component_errors() -> PackedStringArray`.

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

For camera sensors, check the viewport setup before running your scene:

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

- **Identity.** Python identifies agents by their resolved agent ID (`agent_id`,
  or the node name), and lists them sorted by ID, not in scene order. IDs and
  spaces are fixed when the session starts and stay the same for every episode,
  and for every session if Python reconnects. Two agents with the same ID in one
  environment stop the session from starting.
- **Spaces.** Each agent declares its own observation and action spaces, which may differ. Agents with the same `agent_type` share a policy in RLlib.
- **Steps.** Python sends one action per unfinished agent. All of them act, in
  scene-tree order, before any agent is observed, so every observation sees the
  same world. `_get_step_result(agent)` then runs once per agent, so each agent
  can get its own reward, or the environment can give every agent a shared team
  reward.
- **Episode endings.** Each agent ends its own part of the episode by returning
  `terminated` or `truncated`. A finished agent no longer acts, and Python
  receives its final result unchanged on each later step. The episode ends when
  every agent has finished.
- **Protocol errors.** A step that leaves out an unfinished agent's action, or
  acts for a finished or unknown agent, is rejected before any agent moves, and
  it ends the training session.

Train agents with different spaces using RLlib (`schola rllib train`), which
gives each agent its own policy and handles agents finishing on different steps.
Schola's SB3 wrapper requires every agent to share one observation and action
space, and every agent in an environment to finish on the same step.

## Running a trained policy

A policy exported to ONNX runs inside Godot without Python.

1. Create a `ScholaOnnxPolicy` resource and set `model_path` to your `.onnx` file.
2. Add a `ScholaInferenceStepper` node, set its `policy` to that resource, and list the `ScholaAgent` nodes to drive in `agents`.

The stepper loads the model, checks it against the agents' spaces, and every physics frame observes, runs the model, and applies the actions.

**From code.** Add or remove agents while the game runs, for example when enemies spawn or die:

```gdscript
$ScholaInferenceStepper.add_agent($Enemy)
$ScholaInferenceStepper.remove_agent($Enemy)
```

To run the model in your own loop instead of the stepper:

```gdscript
@export var policy: ScholaOnnxPolicy
var state: ScholaPolicyState

func _ready() -> void:
    policy.initialize($Enemy)
    state = policy.create_state()

func take_turn() -> void:
    var action = policy.infer($Enemy._observe(), state)
    $Enemy._act(action)
```

`state` holds the memory of recurrent models; for other models you can leave it out. The observation must be in the agent's final space, so use the stepper for agents with observation adapters such as `ScholaStacker`.

**Observation stacking.** To let the policy see recent observations, add a `ScholaStacker` to the agent's `observation_adapters`:

- Keep `observation_space` and `_observe()` in the original format. Adapters apply in array order, and the agent reports the final space.
- Output kind: Box stacks along an axis; Dict adds a slot suffix to each key. Slot 0 is the newest.
- Empty slots use `default_point`, or the input space's default if it is unset.
- Agents can share one stacker; each keeps its own history.
- Training clears the history at each episode start. With local inference, call the stepper's `reset_state(agent)` or `reset_states()` yourself.

**Exporting your game.** In the export preset, add `*.onnx` to the non-resource files and exclude `addons/schola_training/*`. ONNX Runtime ships automatically with the runtime add-on. Release exports need the extension built with `target=template_release`.

See the [inference guide](docs/inference.md) for recurrent models, the model contract, and error handling.

## Dynamic training populations

Training definitions declare all **possible agent IDs** and their spaces once.
The active population may then change during an episode or between resets. By
default, the initial `ScholaAgent` descendants supply those definitions. For
future spawns, override `ScholaEnvironment._get_possible_agents()` to return an
`Array[ScholaAgent]` of definition templates for all possible IDs. Templates may
be outside the environment; the game owns their lifetime. Only actual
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

Spawn a descendant with a declared ID, matching spaces, and matching
`agent_type`. Set `agent_id` explicitly so a node name collision cannot silently
change its identity. Schola returns a new agent's first observation with zero
reward, and Python supplies its first action on the following step.

In environments that override `_get_possible_agents()`, removing a live agent
finishes its trajectory. If `_get_step_result()` already ran, the departure
keeps the collected observation, reward, and info. Return `truncated: true` from
that hook for an external cutoff such as despawning at a level boundary. If the
node leaves before the hook runs, Schola sends the last observation with zero
reward and marks it terminated. Use `queue_free()` for removal from a gameplay
callback. An agent whose action was skipped due to detachment still finishes if
reattached later in the same step. Fixed-population environments report a freed
or removed agent as a training error.

Keep a published agent's resolved ID stable until reset. Renaming it between
requests or during dispatch closes the session before the stale action runs. An
ID that terminates or truncates is retired until reset. A node spawned with a
retired ID is ignored for the rest of that episode. Replacing a still-active
node with another using the same ID closes the session. To train a respawn in
the same episode, use a new declared ID such as `player_spawn_2` after
`player_spawn_1` dies.

At reset, IDs may be reused with entirely new nodes. The initial roster reflects
the live population after reset and observation callbacks. Unused possible IDs
never need actions or delay completion. An episode completes when all observed
agents finish. An empty initial roster accepts an empty action map to discover
births.

This preserves the existing Python/protobuf possible-agent contract. It supports
a varying population within a declared capacity, rather than adding new space
definitions during training. Use a client supporting dynamic multi-agent rosters
(such as RLlib); SB3's fixed-size vector interface still requires fixed
populations.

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

Actions always match the last published roster. If a pause is requested after an
observation was published, Schola still runs the action requested for that
observation and collects its result. The pause takes effect at the step
boundary: the response omits the agent, and the client stops sending actions for
it. On resumption, a fresh observation and the held reward and info complete
that action. The next action is requested for the fresh observation. Agents
paused before their first published observation have no pending action and join
with zero reward when ready.

Observed paused agents keep the episode open, including when all agents are
paused. Continue stepping with empty action maps while Godot gameplay schedules
resumption. Initially paused agents are omitted from reset and participate only
after their first observation; unused IDs do not hold an episode open. Reset
preserves the property unless your `_reset_episode` changes it. Removing a
paused node still produces a terminal transition with any held reward. An ID
that has finished stays retired until reset. Pause state does not permit
same-episode node replacement.

Use the updated Schola RLlib adapters for this scheduling behavior; they track
agents ready for actions separately from all episode participants. SB3 still
requires fixed populations and does not support pausing training agents.

To run the end-to-end RLlib sampler regression, build and import the Godot
project as above, install the Python test dependencies and the `rllib` extra,
then run from the repository root:

```sh
SCHOLA_TEST_GODOT=/path/to/godot python -m pytest \
  Test/rllib/test_godot_dynamic_population.py -n 0
```

## Directory structure

Two libraries: `schola` (runtime, shipped in games) and `schola_training` (gRPC, training only). The runtime library holds everything a game needs to run agents and trained policies. The training library only adds the connection to Python, so shipped games can exclude it and still run inference.

Everything lives under `Godot/`:

- `src/` holds the C++ source, split into layers. Each layer has one job, explained in [Module boundaries](#module-boundaries).
  - `core/` is plain C++. It does not touch Godot or any third-party library, so the same logic is shared by both libraries and tested on its own. Its folders are:
    - `common/`: IDs and the status values every layer uses to report errors.
    - `spaces/`: observation and action spaces, and the points (values) inside them.
    - `environment/`: the environment and agent interfaces.
    - `lifecycle/`: step, reset and autoreset coordination.
    - `adapters/`: observation transforms, such as stacking recent observations.
    - `connector/`: the connector loop, which works the same for every transport.
    - `policy/`: the policy and policy state interfaces.
    - `stepper/`: the observe, think and act loop used for inference.
  - `bindings/` connects the core to Godot. It holds every node and resource users work with. Its folders are:
    - `environment/`: `ScholaEnvironment` and `ScholaAgent` nodes.
    - `spaces/`: the space resources shown in the Inspector, and `ScholaSpaces` for building them in code.
    - `components/`: the `ScholaSensor` and `ScholaActuator` base nodes.
    - `adapters/`: observation adapter resources.
    - `lifecycle/`: `ScholaTrainingHost`, which the training library calls to step and reset environments.
    - `inference/`: the ONNX policy and inference stepper nodes.
  - `inference/` runs ONNX policies with ONNX Runtime. `runtime/` registers the runtime library's classes with Godot.
  - `transport/grpc/` is the gRPC server and the conversion to and from Protocol Buffer messages. `training/bindings/` holds the training connector node and the backend that talks to the runtime library.
  - `interop/` converts between Godot values and core types. Both libraries use it.
- `addons/` holds the packaged `schola` and `schola_training` add-ons that are copied into Godot projects.
- `examples/` holds runnable scenes:
  - `race_track/` is the full example. It covers training, evaluation and playing back a trained ONNX policy.
  - `camera_target/`, `multi_agent/`, `code_defined_spaces/` and `us8_components/` each show one feature: camera image observations, two agent types in one environment, spaces defined in GDScript, and sensors and actuators.
  - `manual_environment/` steps an environment by hand for debugging, `ui_preview/` shows the monitor UI with fake data and `basic_environment/` checks that the library loads.
- `tests/` holds four test suites:
  - `unit/`: Catch2 tests for the core, which run without Godot.
  - `inference/`: ONNX model compatibility and policy tests.
  - `transport/`: gRPC session and message conversion tests.
  - `integration/`: GdUnit4 tests that run inside Godot and cover scenes, bindings, lifecycle and UI.
- `docs/` holds the development contract, user guides and user stories. `tools/` holds the build, dependency setup, packaging and test scripts.

## Module boundaries

Each layer in `src/` has one job, and new code goes in the layer whose job it matches. User-facing Godot APIs belong in `bindings/`. `runtime/` and `training/` only register and set up their library. They do not define user story APIs.

| Layer | What it covers | Library | Depends on |
| --- | --- | --- | --- |
| `core/` | Spaces, environments, lifecycle, connector loop and policies | both | Standard C++ only |
| `bindings/` | Godot nodes, resources and the Inspector | runtime | `core`, `interop`, `inference`, Godot |
| `inference/` | ONNX policies without Python. The only layer with ONNX Runtime headers | runtime | `core`, ONNX Runtime. `register_types` also uses `bindings/inference/` |
| `interop/` | Godot values ↔ core types | both | `core`, `godot-cpp` |
| `transport/grpc/` | `GrpcConnector`, the server Python connects to | training | `core`, gRPC, Protocol Buffers |
| `training/` | `ScholaTrainingConnector` and `HostTrainingBackend` (US3) | training | `core`, `interop`, `transport`, Godot |
| `runtime/` | Registers the runtime classes | runtime | `bindings`, `inference` |

To elaborate on each layer:

- Spaces: `schola::Space` describes a Box, Discrete, MultiDiscrete, MultiBinary or Dict space, and `schola::Point` holds a value in one of those spaces. Errors are reported as a `schola::Status` from `core/common/`: `INVALID_DATA` for an invalid space definition and `INVALID_ARGUMENT` for a point that does not fit its space. Dict entries keep their order, and that order sets the flattened layout sent to Python.
- Adapters: a `schola::ObservationAdapter` changes an agent's observations and reports its output space before training or inference starts, so Python and the policy see the final shape. The agent node applies its adapters in the order they are configured. `BoxStacker` and `DictStacker` keep a fixed-length history of recent observations and follow Unreal Schola's stacking rules. Index 0 is the newest observation. Each adapter holds one agent's history and clears it at the start of every episode.
- gRPC: `GrpcConnector` receives calls on gRPC threads. Each call is handed to the Godot main thread, which does the work and replies. Keeping gRPC in its own layer keeps networking out of the core and out of games that only run inference.
- Training and runtime: `HostTrainingBackend` calls the runtime's `ScholaTrainingHost` by method name, such as `step` and `reset`. Spaces are passed as Dictionaries and points as Variants, converted by `interop/`. This way, the training library never links the runtime library's C++ classes.
- Inference: `inference/` runs ONNX policies inside the game, with no Python process or training connection. It implements the interfaces from `core/policy/` and `core/stepper/`. Its Godot classes live in `bindings/inference/` and are registered by `inference/register_types`.
- Policy state: the design follows Unreal Schola's policy state model. A policy holds no per-agent data, so one loaded model can serve many agents. Each agent's memory, such as the hidden tensors of a recurrent model, is a `schola::PolicyState` created by `Policy::create_initial_state()` and owned by the caller. Policies without memory use `EmptyPolicyState` (Unreal: `UStatelessPolicyState`), so a state is never null. `SimpleStepper` keeps one state per agent, in the order agents were added.

Note that Schola for Godot differs from Unreal Schola in three ways, following the development contract and Godot conventions:

1. The core returns a `schola::Status` instead of logging errors.
2. `add_agent()` returns the agent's index through an output parameter and rejects an agent that was already added. Unreal adds a second entry, which acts on the same agent again every step.
3. `ScholaInferenceStepper`, the Godot class, takes agent nodes instead of indices and returns a Godot `Error`.

## Dependency direction

Every layer depends on the core. The core does not depend on other layers. In other words, dependencies always point toward the core, never away from it.

- Runtime library: `runtime` depends on `bindings` and `inference`, since it registers their classes. `bindings` depends on `inference` for the policy nodes and on `interop` for value conversion. All of them depend on the core.
- Training library: `training` depends on `transport/grpc` for the server and on `interop` for value conversion. All three depend on the core.
- The core does not touch Godot, gRPC, Protocol Buffers or ONNX Runtime headers. This means it can be built and tested without any of them, which is how the Catch2 unit tests run.
- `interop/` depends only on the core and `godot-cpp`, so both libraries can include it without pulling in each other's code.
- The two libraries do not include each other. Training reaches runtime only by calling bound Godot methods, and runtime never depends on training. This is what allows a shipped game to exclude the training library.

## User-story mapping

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

The detailed acceptance criteria and D1 planning scope are in [`deliverables/D1/planning.md`](../deliverables/D1/planning.md). Engineering tasks, dependencies, assignees, and progress are tracked on the team's [Trello board](https://trello.com/b/Ry0Qkx2R).

The merged headers in each primary location define the current user-story interfaces. Changes to a cross-story contract require review from its producers and consumers.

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
