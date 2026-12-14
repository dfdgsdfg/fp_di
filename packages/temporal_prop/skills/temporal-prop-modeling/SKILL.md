---
name: temporal-prop-modeling
description: >-
  Design TemporalSpec rules, native Dart TLA+-style ModelChecker suites,
  composed built-in models, stateless Gen properties, and TemporalRefinement PBT
  bridges with temporal_prop. Use when verifying async races, dispose ordering,
  or cross-boundary protocols like Pigeon or MethodChannel.
---

# Temporal Modeling & Verification (`temporal_prop`)

Follow this workflow to turn informal lifecycle or concurrency requirements
into checked specs, finite models, and live property tests.

## Dart 3 Type & State Idioms

- **Use `extension type` for domain IDs and tokens**: Define zero-wrapper
  value types (`extension type const RequestId(int value) {}`,
  `extension type const GenToken(int value) {}`) to prevent cross-channel ID
  mixups while keeping compile-time type safety and automatic `==`/`hashCode`.
- **Use immutable Dart records for finite model states**: Declare records
  (`typedef SessionState = ({bool open, GenToken gen});`) so `ModelChecker`
  state equality and hashing work out of the box without manual boilerplate.
- **Alias 5-channel specs and snapshots with `typedef`**: Keep algebraic code
  readable with local `typedef`s for
  `TemporalSpec<S, N, E, ExtE, ExtN>` and `TemporalSnapshot<...>`.
- **Use `sealed` classes and `enum`s for events and phases**: Model commands,
  channel messages, and lifecycle phases explicitly for exhaustive `switch`
  checks.

## 1. Author One Algebraic `TemporalSpec`

Combine focused rules with `+`, `TemporalSpec.all`, `contramapState`,
`contramapEvent`, `prefixed`, `when`, `overriddenBy`, `without`, or `where`:

- **Safety invariants**: `TemporalSpec.invariant('Name', holds: ...)` and
  `TemporalSpec.never('Name', ...)`.
- **Two-state transitions**:
  `TemporalSpec.transition('Name', (prev, next, s) => ...)`.
- **Past-time LTL rules**:
  `TemporalSpec.always('Name', (t) => t.once(...).implies(...))` for ordering
  checks (for example, no `Emit` after `close()` or `dispose()`).
- **Liveness**: `TemporalSpec.leadsTo('Name', trigger: ..., target: ...)` and
  `TemporalSpec.eventually(...)`.
- Attach monitors via `TemporalRegistry.attachSpec` or `TemporalHostMixin`
  (import `package:temporal_prop_core/contract.dart` for pure contracts or
  `package:temporal_prop_core/temporal_prop_core.dart` in production `lib/`;
  see the `temporal-prop-contracts` skill for release AOT tree-shaking and test
  conventions). Monitoring stays off by default outside `TemporalTestZone` in
  debug apps and activates automatically inside `TemporalTestZone`,
  `temporalPropertyTest`, and `widgetPropertyTest` (opt in explicitly via
  `TemporalRegistry.enabled = true` or
  `--dart-define=TEMPORAL_PROP_ENABLED=true`).

## 2. Model-Check with `ModelChecker.verifySuite`

Lift the spec onto a small finite `TemporalModel<S>` via
`.withSpec(spec, project: ...)`:

- Declare legitimate completion states with `isTerminalState` so
  `checkDeadlock` flags only unintended deadlocks.
- Add `FairnessConstraint.weakFair` / `strongFair` for liveness properties, and
  bound state spaces cleanly with `stateConstraint`, `stateView`, or
  symmetry `canonicalize`.
- Verify a Pass / Negative-control / Witness matrix via
  `ModelChecker.verifySuite` (optionally passing
  `artifactDir: temporalArtifactPathFor(...)` to emit `manifest.json`,
  `report.md`, and `scenarios.csv`):
  - `ModelScenario.pass` for the compliant design.
  - `ModelScenario.negative` (`ModelExpectation.violatesInvariant(...)`,
    `violatesTransition(...)`, `violatesLiveness(...)`) to confirm guards and
    teardown order actually matter.
  - `ModelScenario.witness` (`ModelWitness`) to prove critical states are
    reachable.

## 3. Compose Batteries-Included Stdlib Models

Compose standard modules via `ComposedSystem.compose` when verifying common
runtime boundaries:

- **Stream teardown & buffering**: `StreamResourceModel`
- **Event loop / microtask vs. event queue**: `DartAsyncModel`
- **Out-of-order / stale boundary replies (Pigeon, MethodChannel, Isolate)**:
  `MediationChannelModel(profile: MediationProfile.reorderedAndStale)`
- **Domain packs**: `NetworkCacheRetryModel`, `MediaPlaybackSessionModel`

## 4. Bridge to Live Dart Code & Stateless `Gen<T>`

- Connect abstract `TemporalModel<M>` to live `[VM]` with `TemporalRefinement`,
  verify step conformance via `runRefinementCheck`, and derive BFS-seeded tests
  with `toGenerator(useBfsPrefixes: true)`.
- For concurrent callback races, schedule async work with `AsyncFuzzController`
  under `AsyncInterleavingMode.concurrent` or `mixed` and shrink jointly across
  `TemporalGenerator.withInitialState` and `PbtAction.withInput`.
- Use stateless `Gen` factories (`enumValue`, `dateTime`, `duration`, `bigInt`,
  `uuid`, `slug`, `email`, `uri`, `jsonObject`) with `forAll` /
  `forAllParallel`, including deterministic operation-count complexity gates,
  and pair `BenchmarkCase.withInput` / `BenchmarkCase.withSetup` with
  `BenchmarkRunner` and `BenchmarkDiff` for `Gen`-seeded microbenchmarks.
- Enforce non-vacuity on passing PBT suites using `requireTriggered`.

## Pitfalls & Caveats

- **Broken equality explodes BFS**: Using a plain class without `==`/`hashCode`
  as `ModelChecker` state causes state-space blowup; prefer records or
  `extension type`s.
- **Missing `isTerminalState`**: Leaving disposed or closed states unmarked
  makes `checkDeadlock: true` report legitimate teardown as a deadlock.
- **Silently truncated `Pass` scenarios**: Keep `allowTruncated: false` and
  `allowConstrained: false` on `ModelScenario.pass` so state limits never mask
  unverified paths.
- **Wall-clock timers in unit tests**: Choose `allowDispose` explicitly on
  `leadsTo` / `eventually`, and prefer `withinSteps` over real `Duration`
  deadlines outside `FakeAsync`.
- **Redundant labels**: Omit unnecessary `debugLabel` arguments unless
  disambiguating otherwise identical composed specs.
