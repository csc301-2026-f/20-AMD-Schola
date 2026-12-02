# US4: Execute the episode lifecycle

- **Owner:** Shahyar
- **Status:** Complete on main
- **Last updated:** November 26, 2026

## Story

As an ML practitioner, I want Schola to coordinate observations, actions, rewards, terminal states, and resets so that training proceeds correctly across complete episodes.

## Acceptance criteria

- For each step, the lifecycle accepts actions through its core API or Godot host and returns the resulting observations.
- Each step returns the resulting observation, reward, and termination or truncation state.
- Reset restores the demonstration environment to a valid initial state and returns an initial observation.
- The coordinator supports the existing disabled, same-step, and next-step auto-reset modes with the same externally observable behavior as Schola's Python API.
- The host can coordinate more than one environment in a running scene.
- An integration test completes multiple episodes without lifecycle deadlock or state leakage between episodes.

## Progress

`ScholaTrainingHost` finds the environment nodes in a scene and coordinates a separate episode lifecycle for each one. It can run several environments together, with disabled, same-step, or next-step autoreset. The host merged in [PR #32](https://github.com/csc301-2026-f/20-AMD-Schola/pull/32) ([`80dbfa0`](https://github.com/csc301-2026-f/20-AMD-Schola/commit/80dbfa0)); [PR #52](https://github.com/csc301-2026-f/20-AMD-Schola/pull/52) added lifecycle support for agents joining or leaving during an episode.

A session becomes available only after every environment initializes successfully. Host calls run on Godot's main thread. If an environment disappears or a coordinator or environment operation fails, the host closes the whole session and preserves the original error. Failed calls do not publish partial definitions, states, or step results, and `_exit_tree` shuts the session down.

Invalid reset requests are handled before any environment resets. The host checks environment IDs, settings, signed 32-bit seeds, and string options; a rejected request leaves the session usable. Integration tests exercise the native US1 adapter across multiple environments, repeated episodes, all three autoreset modes, and session failures.

## Ownership boundary

US4 owns episode coordination and the Godot training host. Python client connectivity, gRPC transport, and Python-to-Godot integration testing belong to US3 and do not block US4 completion.

## Current integration evidence

PRs #64, #72, #81, and #86 cover reset callback timing, cross-environment deletion, re-entry, and complete action-roster validation before any environment advances. PRs #90 and #99 align host diagnostics with the shared error contract.

See the [verification record](../verification.md) for the checked main revision, passing CI jobs, and local verification.
