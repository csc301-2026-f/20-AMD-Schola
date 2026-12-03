# Neural Swarm — Godot Arena demo plan

Status: implementation in progress. Mechanics, a scripted viewer, fixed-population
Schola integration, and initial PPO/checkpoint-evaluation scripts are implemented.
Frozen-opponent self-play, timed resumable runs and periodic evaluation are now
implemented. Learned splitting and ONNX playback remain pending.

## Current progress

- Focused Godot integration tests cover the Schola host lifecycle, mirrored
  observations and string-valued reset options across the shared wire contract.
- Eight temporary fault injections were detected by the tests.
- A one-iteration CPU PPO smoke run completed and saved a checkpoint. Two held-out
  checkpoint-evaluation matches completed; neither was won. This is integration
  verification, not evidence of learning quality.
- Mechanics-only local benchmark: approximately 1,096 arena steps/second without
  splitting and 141 with splitting over twenty seeded matches per condition.
  These figures exclude transport and learning and are not UTM measurements.
- Training supports both scripted red and frozen-opponent self-play, retains dead
  agents as absorbing states, and disables splitting. Training sides are randomized.
  Complete-episode sampling keeps the selected opponent fixed throughout a battle.
- The opponent pool retains an initial anchor plus recent policies. Timed runs save
  optimizer state, counters, matchmaking state and pool snapshots, and periodically
  evaluate on fixed seeds against the script and anchor. Best/latest pointers and
  checkpoint retention support unattended runs without unbounded checkpoint storage.
- Local regression coverage verifies exact frozen-opponent weights across PPO
  updates, fixed-seed evaluation on both sides, and restored optimizer-step and
  sampled-step counters plus matchmaking state after resume. The lab launcher
  detaches with `nohup` and accepts a user-selected number of hours.
- See `Godot/examples/neural_swarm/README.md` for executable commands and limitations.
- All three Ubuntu lab machines have passed CUDA matrix multiplication and gradient
  checks, native builds and runtime smoke checks. At least pc12 has completed GPU
  PPO training and checkpoint evaluation. The NVIDIA user-space mismatch is worked
  around with matching 580.178.04 libraries under each PC's local `/virtual` drive.
- Headless editor import crashes on the lab setup, while the arena runtime passes.
  The exact editor failure remains unresolved; training does not repeat editor import.
- Next stage: assess competitive training and integrate splitting with declared
  possible-agent identities and explicitly validated variable-population credit.

## Objective

Build a competitive 2D swarm simulation in Godot using Schola. Investigate whether agents with local observations and a shared policy learn coordinated combat and useful population compositions through self-play.

Movement, attacking and irreversible splitting are explicit mechanics. Formations, roles, flanking and retreat are hypotheses to investigate, not behaviours to script or promise.

This design crosses simulation, agent lifecycle and training boundaries. Decisions about identity, observations and reward aggregation need to be recorded because changing them can invalidate trained policies and comparisons.

## Hardware and architecture

- Training allocation: three UTM machines, each with an i7-13700K and RTX 4080, using PyTorch with CUDA. Training hours are user-controlled; no fixed runtime limit is assumed.
- Run headless Godot simulations and Python training on the same machine.
- Use Schola's current Godot integration and shared RLlib path for dynamic populations.
- Begin with parameter-shared independent PPO and a small feedforward policy. A centralized critic/MAPPO is a separate future decision.
- Export trained policies to ONNX for local Godot playback, subject to validating export and inference for the chosen action/observation spaces.
- Benchmark simulation, transport and learner throughput before selecting parallelism. Do not assume the GPU is the bottleneck.

Use the machines for independent experiments initially, rather than distributing one learner across the network. Keep Godot and Python together on each machine. First validate the same setup on one machine, then reproduce it on the other two.

For the first substantive comparison, run the same configuration with three distinct training seeds, one per machine. Next compare splitting disabled versus enabled with three seeds per condition in successive batches. Use the same evaluation opponents and held-out evaluation seeds for both conditions, and report results per training seed as well as aggregates. Additional reward or balance experiments follow only after inspecting these results.

Choose run lengths after measuring throughput and learning progress. Track agent transitions, arena steps and wall time; equal wall time alone does not give equal experience when splitting changes population. Record the stopping budget and checkpoint-selection rule before each comparison. Consider distributed training only if profiling shows a single-machine bottleneck that the added complexity can address.

The current repository contains possible-agent roster APIs and dynamic-population tests. These are starting points; the arena's complete birth/death/training lifecycle still needs validation. Do not use the frozen D1 prototype as implementation evidence or reuse frozen demos.

## Initial scope and provisional scale

All numbers below are proposed starting settings, pending measurement and discussion.

| Setting | Proposal |
| --- | --- |
| Arena | Empty bounded 2D rectangle |
| Initial population | Four equal agents per team |
| Maximum living population | Sixteen per team |
| Episode duration | Up to 60 simulated seconds |
| Simulation | Fixed timestep, independent of rendering |
| Policy decisions | Ten per simulated second |
| Initial training | Fixed population; splitting disabled |
| Presentation | Circles, team colours, health bars, attack pulses |

For illustration, eight arenas with eight active agents and ten decisions per second produce 640 agent transitions per simulated second before acceleration. At 32 living agents per arena, the same setup produces 2,560. Measure both arena steps and agent transitions, along with wall time.

## Simulation contract

### Agent state

Track identity, team, parent identity, position, velocity, mass, maximum health, remaining health, attack damage and attack cooldown.

### Observations and actions

- Local observations: own state, local wall information, and nearby allies/enemies within a fixed sensing radius.
- Entity features: relative position, remaining health, size and attack strength.
- Start with fixed nearest-entity slots and presence masks; document truncation and tie-breaking.
- Use identical spaces and team-relative coordinates for both teams.
- Proposed actions: eight movement directions or stay, an attack decision, and a split decision. Confirm the encoding against RLlib training and ONNX export before implementation.
- Keep team-wide metrics outside the actor observation unless explicitly revising the decentralized policy requirement.

### Combat

- Begin with single-target attacks with explicit range and cooldown.
- Derive all agents' intents from the same step state and resolve attacks simultaneously to avoid scene-tree ordering advantages.
- Include physical blocking if shielding is to be a meaningful hypothesis.
- Define timeout, simultaneous elimination and draw semantics before training.
- Support seeded resets and event logs sufficient to inspect a match.

### Splitting invariants

- Mass is separate from remaining health.
- Children inherit half the parent's mass, maximum health, remaining health and attack damage.
- Radius derives from mass; smaller agents receive a bounded speed advantage.
- Splitting must not reset attack cooldown or create health/damage.
- Enforce minimum child mass and population limits.
- Place children without wall penetration or exploitable overlap.
- Record lineage and use distinct identities for new children.
- Respect Schola's declared possible-agent roster and episode-local identity retirement. The maximum living count is not automatically a sufficient lifetime identity budget; calculate the roster from the permitted split tree.
- Specify action/attack/split ordering, parent departure and children's first actionable step.

Before learning, compare scripted equal-budget compositions: a few large agents, many small agents and mixtures. Health/damage conservation alone does not guarantee balance: speed, coverage and target access may make immediate splitting dominant. Adjust mechanics based on evidence rather than adding rewards for particular compositions.

## Training and reward

1. Establish movement and combat against random and simple scripted opponents.
2. Train one current policy against frozen opponents, sharing weights among teammates.
3. Save checkpoints into an opponent pool and sample recent and older opponents.
4. Randomize starting sides and evaluate against a fixed opponent set.
5. Introduce splitting only after fixed-population learning and self-play work.

Start with a team outcome reward and a small normalized team health-damage differential. Avoid a separate kill bonus initially because splitting changes the number of available kills. Do not directly reward formations, flanking, retreat or split frequency.

Before interpreting results, resolve these credit-assignment issues:

- Copying a team reward to more agents changes training contributions as population grows.
- Dead agents stop producing transitions and may miss terminal rewards.
- Replacing a parent with children creates trajectory boundaries; it does not automatically pass the parent's future credit to descendants.
- Health-preservation shaping can encourage stalling; inspect timeout behaviour.

Document reward aggregation, termination semantics and lineage credit limitations. Test conservation and lifecycle correctness before committing expensive training time.

## Milestones and acceptance gates

| Stage | Deliverables | Exit condition |
| --- | --- | --- |
| 1. Mechanics | Movement, collision, combat, seeded reset, scripted matches | Conservation checks pass; simultaneous combat and side symmetry verified |
| 2. Fixed population | Four versus four through Schola/RLlib PPO | End-to-end training works and consistently beats random/simple baselines on held-out seeds |
| 3. Self-play | Frozen opponents, checkpoint pool, evaluation harness | Fixed-opponent evaluation shows progress rather than only changing self-play reward |
| 4. Splitting | Lifecycle integration, lineage, roster limits, composition experiments | Training handles births/deaths and completes episodes; compare splitting enabled/disabled |
| 5. Demo | Saved policies, agent inspection, replay or recorded runs, metrics | Repeatable presentation works without live training |

Begin with a small end-to-end smoke run on the UTM machine before scaling workers. Validate meaningful learning before tuning network size or pursuing longer runs.

## Evaluation and demo

- Compare early and later checkpoints against the same fixed opponents and seeds.
- Report win/draw rates, remaining team health, episode duration, population and split timing.
- Compare splitting enabled and disabled under equal starting budgets.
- Repeat promising findings across training seeds when the available budget permits.
- Inspect sensing radius, selected-agent state and actions.
- Preserve checkpoint/configuration metadata and representative event logs or recordings.
- Show interesting behaviours across multiple matches; separate observed behaviour from causal claims about coordination.

A useful result may be convergence to a simple composition. Dynamic hierarchies, sacrifice and sophisticated formations are stretch research outcomes, not demo acceptance criteria.

## Alternatives and recommendation

| Approach | Benefit | Cost / limitation |
| --- | --- | --- |
| Fixed-population combat only | Simplest reliable learning and presentation baseline | Does not answer the composition question |
| Shared independent PPO with staged splitting | Uses the current RLlib path and keeps actors decentralized | Population-dependent credit and self-play stability need care |
| Centralized critic / MAPPO | Can use team state during training while keeping execution local | More training/export integration and experimental complexity |

Recommend staged shared independent PPO. Retain the fixed-population version as the baseline and fallback demo. Reconsider a centralized critic if measured learning failures persist after mechanics, observations and reward accounting are validated.

## Scope, risks and rollback

Initial non-goals: obstacles, communication actions, recurrent policies, attention networks, distributed multi-machine training and elaborate graphics.

Main risks are dominant always-split strategies, stalling, lifecycle/identity errors, population-dependent reward accounting, cycling opponents and low simulation throughput. Address these with scripted balance experiments, explicit lifecycle tests, fixed-opponent evaluation and profiling before long training runs.

Keep mechanics/configuration versioned and checkpoints attributable to those versions. Introduce splitting behind configuration so the fixed-population environment remains runnable. Keep demo-specific implementation under Godot, follow current module boundaries, and avoid changes to frozen deliverables or Unreal code unless separately required and authorized.

## Open questions

- Demo deadline and available development time.
- UTM operating system, RAM and access method for the three machines; training hours are user-controlled.
- Exact movement/action encoding, attack targeting, collision rules and split timing.
- Observation radius and nearest-entity slot counts.
- Mass-to-radius/speed functions, minimum mass and initial health/damage budgets.
- Reward normalization and treatment of parent/dead-agent future credit.
- Final acceptance thresholds and repeat-run budget after the first throughput/learning measurements.

## References

- Current repo APIs and workflow: `Godot/README.md`, `Godot/docs/development_contract.md`, `CONTRIBUTING.md`, `AGENTS.md`.
- Dynamic-population integration evidence: `Test/rllib/test_godot_dynamic_population.py` and `Test/rllib/test_rllib_dynamic.py`.
- PyTorch installation: https://pytorch.org/get-started/locally/
- RLlib examples: https://docs.ray.io/en/latest/rllib/rllib-examples.html
