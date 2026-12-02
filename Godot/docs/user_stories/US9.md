# US9: Test an environment without Python

- **Owner:** Shahyar
- **Status:** Complete on main
- **Priority:** Stretch goal
- **Last updated:** November 26, 2026

## Story

As a Godot developer, I want to reset and step a Schola environment without starting Python so that I can debug its reinforcement-learning behavior before running a training session.

## Rationale

Before starting a trainer, a developer needs to check that actions move the agent, rewards make sense, and episodes end and reset correctly. Unreal Schola supports this through a manual connector. In Godot, the same checks use the production environment and lifecycle APIs directly.

## Acceptance criteria

- A developer can initialize and reset an environment with an optional seed and reset options.
- A developer can submit actions for the environment's agents and retrieve observations, rewards, termination, truncation, and info results.
- Manual operations use the production US1 and US4 contracts rather than a separate simulated lifecycle.
- The interface is callable from GDScript and automated Godot tests.
- Invalid actions and environment failures produce the same structured errors as a real training session.
- The workflow requires no Python process, gRPC connection, or training dependency.
- Tests demonstrate at least one complete episode, including reset and terminal-state handling.

## Progress

The [manual environment example](../../examples/manual_environment/README.md), merged in [PR #57](https://github.com/csc301-2026-f/20-AMD-Schola/pull/57), lets a developer initialize, inspect, reset, and step an environment from GDScript through `ScholaTrainingHost`. It uses the same lifecycle as training. Reset controls accept an optional seed and reset options, while the scene displays observations, rewards, termination, truncation, info, and structured errors. `ScholaMonitor` shows episode steps, returns, reward history, and completion beside the manual controls and raw results.

Nine focused integration tests cover complete episodes and resets, terminal-state preservation, truncation, seeded resets, invalid actions that leave the environment unchanged, and fatal observation failures during step and reset. They also check seed-once reset sequences, termination precedence, and arrow-key movement while GUI controls have focus, including seed-field editing.

At the time of the example's verification, those nine tests and 14 host tests passed together headlessly on Windows after a runtime rebuild. The original five example tests also passed with rendering enabled and in a separate project containing only the runtime add-on. Manual stepping needs neither Python nor the training extension; the runtime still depends on ONNX Runtime. See the verification record below for the later whole-project results.

## Scope limits

- The story provides a callable API or small scene node, not a custom editor dock.
- It does not launch or manage Python processes from Godot.

## Current integration evidence

PRs #89 and #92 improve manual-example diagnostics and correct the monitor UI. Manual stepping continues to use the production host and does not require the training extension.

See the [verification record](../verification.md) for the checked main revision, passing CI jobs, and local verification.
