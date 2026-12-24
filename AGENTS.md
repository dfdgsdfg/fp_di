---
description: Core guidance for the fp_di Dart runtime and Flutter adapter
globs: "**/*"
alwaysApply: true
---

# AGENTS.md

`fp_di` is a small functional, lifecycle-aware dependency-injection workspace.
Keep the Dart runtime independent of Flutter; the Flutter package is an adapter
over the runtime's public lifecycle and lookup APIs.

## Requirement Levels (RFC 2119)

This document, related agent guidance (`@agents/**/*.md`), and canonical specs  
(`@specs/**/*.md`) use uppercase keywords per  
[RFC 2119](https://www.ietf.org/rfc/rfc2119.txt):


| Keyword                      | Meaning                                                            |
| ---------------------------- | ------------------------------------------------------------------ |
| **MUST** / **REQUIRED**      | Absolute requirement                                               |
| **MUST NOT**                 | Absolute prohibition                                               |
| **SHOULD** / **RECOMMENDED** | Strong recommendation; valid reasons may exist to deviate          |
| **SHOULD NOT**               | Strong discouragement; valid reasons may exist to do it            |
| **MAY** / **OPTIONAL**       | Truly optional                                                     |
| **ASK** / **DIRECTIONAL**    | Project workflow extension: obtain user confirmation before acting |


RFC keywords are normative only when uppercase. Canonical specs use  
**MUST** / **MUST NOT**, **SHOULD** / **SHOULD NOT**, and **MAY** /  
**OPTIONAL** for accepted product and technical contracts. **ASK** /  
**DIRECTIONAL** is reserved for agent workflow guidance; unresolved spec  
choices belong in `Open Questions` instead.

## Writing Standard (ASD-STE100-based)

English prose in this document, agent guidance (`@agents/**/*.md`), and  
canonical specs (`@specs/**/*.md`) **SHOULD** follow these rules, based on the  
writing rules of ASD-STE100 Simplified Technical English. Apply them to new or  
changed text. Do not rewrite existing documents only for style.

- Write one instruction or one fact in each sentence.
- Keep procedural sentences to 20 words or fewer. Keep descriptive sentences to  
25 words or fewer.
- Use the active voice. Write procedures in the imperative.
- Use one word for one meaning. Do not use synonyms for a defined term  
(for example, do not mix `scope` and `session`).
- Do not use phrasal verbs when a single verb is clear (`remove`, not `get rid of`).
- Do not start a sentence with `it` or `this` when the referent is unclear.  
Name the subject.
- Do not omit articles (`a`, `an`, `the`) in prose sentences.
- Keep one topic in each paragraph.

Exceptions:

- RFC 2119 keywords keep the meanings above. STE dictionary limits do not  
apply to them.
- Code identifiers, technical names, product names, and quoted UI copy are  
exempt from STE vocabulary limits.
- Headings, table cells, and bullet fragments **MAY** omit articles and full  
sentence structure.
- Do not require full STE dictionary compliance. Agents cannot verify it  
reliably.

Language choice and document-specific style: [documentation rules](agents/rules/documentation.rules.md).

### Code comments

Write inline comments (`//`) only for non-obvious reasons: invariants, external
constraints, recurring pitfalls, or rule exceptions. Do not narrate what clear
code or names already show. Public API doc comments (`///`) follow
`public_member_api_docs`. Language choice follows
[documentation rules](agents/rules/documentation.rules.md#language-policy).

## Scope and ownership

The [project architecture](specs/di/architecture/spec.md) explains the package
split, shared responsibilities, and paper adoption.

- `packages/fp_key/` owns the zero-dependency pure-Dart boundary `IdentityKey`
  algebra (`RootIdentityKey`, `ValueIdentityKey`, `ObjectIdentityKey`,
  `UniqueIdentityKey`, `ScopedIdentityKey`, `TypedIdentityKey`) and `/` free
  monoid (`specs/key/`). It MUST NOT depend on Flutter or sibling packages.
- `packages/fp_key_flutter/` owns the bidirectional `LocalKey` adapter
  (`toLocalKey()`, `tryToIdentityKey()`) over `fp_key` while excluding
  `GlobalKey`. It MAY depend on `fp_key` and Flutter.
- `packages/fp_di/` owns the Dart-only component algebra, context,
  transactional activation, cleanup, dependency tracking, and runtime errors.
- `packages/fp_di_flutter/` owns `BuildContext` lookup, the publication of a
  scope to the widget tree, the scope of one widget subtree (`ScopeBuilder`),
  and Flutter-facing integration. It MAY depend on
  `fp_di`; the core package MUST NOT depend on Flutter.
- `packages/fp_signal/` owns the Dart-only synchronous signals, their
  algebra, atomic batches, and static graph inspection. It MUST NOT depend
  on Flutter or on `fp_di`.
- `packages/fp_listenable/` owns the Flutter `ValueListenable` adapter over
  `fp_signal` and the selector widget. It MAY depend on `fp_signal`.
- `packages/temporal_prop_core/` owns the zero-dependency pure-Dart temporal
  contracts (`contract.dart`: `formula/` + `trace/`) and `assert`-guarded
  runtime monitor (`TemporalMonitor`, `TemporalRegistry`, `TemporalHostMixin`,
  `TemporalTestZone`). It MUST NOT depend on Flutter or external packages.
- `packages/temporal_prop/` owns pure-Dart verification harnesses over
  `temporal_prop_core`: algebraic `TemporalSpec` re-exports, stateful PBT with
  shrinking, explicit-state BFS/Tarjan-SCC model checker, spec-to-model bridge,
  benchmarks, and `temporal_hunt` CLI. It MUST NOT depend on Flutter.
- `packages/temporal_prop_flutter/` owns the Flutter widget lifecycle observer,
  `Zone` async resource tracker, and `widget_test` matchers over
  `temporal_prop`. It MAY depend on `temporal_prop` and Flutter.
- `specs/di/` owns DI specs (`architecture/`, `lifecycle/`, `devtools/`).
- `specs/signal/` owns signal specs (`architecture/`, `core/`, `listenable/`).
- `specs/temporal/` owns temporal specs (`architecture/`, `monitor/`,
  `checker/`, `bridge/`).
- `packages/fp_cancel/` owns the zero-dependency pure-Dart algebraic
  cancellation lattice (`CancelToken`, `CancelReason`, `CancelledException`),
  `CancelSource`, `CancelScope`, and `CancelTask` (`specs/cancel/`). It
  MUST NOT depend on Flutter or sibling packages.
- `packages/fp_path/` owns pure-Dart sealed `RouteablePath` ADT, typed codecs,
  and URI matching (`specs/path/`). It MUST NOT depend on Flutter or sibling
  packages.
- `packages/dangular_state_machine/` owns the pure-Dart OOP contract-first
  state machine engine over `fp_signal` and first-class `temporal_prop`
  spec/verification (`lib/verification.dart`); `packages/dangular_view_model/`
  owns Flutter `ViewModel` (`CommandViewModel`, `FakeViewModel`), provider-free
  `ViewModelScope`, and native `fp_listenable` bindings (`specs/state_machine/`).
- `packages/dangular_router/` and `packages/dangular_overlay/` own event-queued
  navigation and declarative overlay orchestration (`specs/router/`).
- `packages/dangular_fp_di/` owns pure-Dart `fp_di` bindings; `packages/dangular/`
  is the full-stack Flutter umbrella package integrating `dangular` core
  packages, `fp_di_flutter`, and `temporal_prop_flutter` (`lib/dangular.dart`
  for runtime APIs; `lib/testing.dart` for verification and test helpers;
  `specs/dangular/`).
- `specs/di/lifecycle/` is the canonical lifecycle topic:
  [`requirements.md`](specs/di/lifecycle/requirements.md),
  [`spec.md`](specs/di/lifecycle/spec.md), and
  [`log.md`](specs/di/lifecycle/log.md), with a `gap.md` while a verified
  gap is open. Keep durable requirements, accepted design, verified gaps, and
  accepted decisions in those artifacts.
- [`specs/spec.md`](specs/spec.md) is a navigation/index document for the
  workspace; it does not duplicate the lifecycle contract.

## Entry points

- Runtime API: `packages/fp_di/lib/fp_di.dart`
- Runtime implementation: `packages/fp_di/lib/src/`, with the declarations in
  `model/`, the pure rules in `core/`, and the scope library in `runtime/`
- Flutter API: `packages/fp_di_flutter/lib/fp_di_flutter.dart`
- Flutter integration: `packages/fp_di_flutter/lib/src/`
- fpdart runtime: `packages/fp_di_fpdart/lib/fp_di_fpdart.dart`, with the
  examples in `packages/fp_di_fpdart/example/`. The package is a
  separate runtime on fpdart; it does not depend on `fp_di`, and the core
  never depends on fpdart or on this package.
- DevTools inspector: `packages/fp_di/lib/src/runtime/runtime_inspector.dart`.
  The experimental extension app is `packages/fp_di_devtools/`. A local build
  goes in `packages/fp_di/extension/devtools/`, which Git ignores. Contract:
  [DevTools extension](specs/di/devtools/spec.md).
- Signal API: `packages/fp_signal/lib/fp_signal.dart`, with the graph
  inspection in `packages/fp_signal/lib/tooling.dart`
- Listenable API: `packages/fp_listenable/lib/fp_listenable.dart`, with the
  graph inspection in `packages/fp_listenable/lib/tooling.dart`
- Temporal Core API: `packages/temporal_prop_core/lib/temporal_prop_core.dart` and
  `packages/temporal_prop_core/lib/contract.dart`
- Temporal API: `packages/temporal_prop/lib/temporal_prop.dart`, with the spec
  inspection in `packages/temporal_prop/lib/tooling.dart`
- Temporal Flutter API:
  `packages/temporal_prop_flutter/lib/temporal_prop_flutter.dart`
- Runtime examples: `packages/fp_di/example/`
- Signal examples: `packages/fp_signal/example/`. The Flutter apps in
  `packages/fp_listenable/example/` run in
  `packages/fp_listenable/test/example_test.dart`.
- Temporal example: `examples/membership_episode_example/`
- Cancel, Key, Path & Dangular APIs: `packages/fp_key/lib/fp_key.dart`,
  `packages/fp_key/lib/contract.dart`,
  `packages/fp_key_flutter/lib/fp_key_flutter.dart`,
  `packages/fp_cancel/lib/fp_cancel.dart`,
  `packages/fp_path/lib/fp_path.dart`,
  `packages/dangular_state_machine/lib/dangular_state_machine.dart`,
  `packages/dangular_state_machine/lib/verification.dart`,
  `packages/dangular_view_model/lib/dangular_view_model.dart`,
  `packages/dangular_view_model/lib/contract.dart`,
  `packages/dangular_router/lib/dangular_router.dart`,
  `packages/dangular_overlay/lib/dangular_overlay.dart`,
  `packages/dangular_fp_di/lib/dangular_fp_di.dart`,
  `packages/dangular/lib/dangular.dart`, and
  `packages/dangular/lib/testing.dart`
- Key examples: `packages/fp_key/example/` (`dart run`), and
  `packages/fp_key_flutter/example/` (run in
  `packages/fp_key_flutter/test/example_test.dart`).
- Tests: `packages/fp_key/test/`, `packages/fp_key_flutter/test/`,
  `packages/fp_di/test/`, `packages/fp_di_fpdart/test/`,
  `packages/fp_di_flutter/test/`, `packages/fp_di_devtools/test/`,
  `packages/fp_signal/test/`, `packages/fp_listenable/test/`,
  `packages/temporal_prop_core/test/`, `packages/temporal_prop/test/`,
  `packages/temporal_prop_flutter/test/`,
  `packages/fp_cancel/test/`, `packages/fp_path/test/`, `packages/dangular_*/test/`,
  `examples/membership_episode_example/test/`, `benchmark/test/`, and
  `verification/test/`
- Lifecycle notes: `packages/fp_di/doc/lifecycle.md`

## Durable invariants

- Component setup is transactional: staged publications become visible together;
  a failed activation rolls back completed effects in reverse order.
- Publisher withdrawal deactivates transitive dependents before their publishers,
  so a release runs while the values its component read are still alive.
- A component is a `Dependency` plus its published key, or plus the set key
  it contributes to. A collection read expands to plain reads of its member
  keys, so each key keeps one binding per scope. A release enters the
  graph only through a `dispose` argument of a `Dependency`; no lease or
  resource type is public.
- `initialize` may activate independent members concurrently, while each member
  commits on its own. Scope teardown releases dependents before their
  publishers, and nodes that do not read each other release concurrently.
- The Flutter package owns no scope that a caller supplies. A supplied
  `Scope` remains caller-owned. A `ScopeBuilder` owns only the scope that it
  creates, from its mount to its unmount. A `ScopeBoundary` holds the disposal
  of a caller-owned scope while it is mounted and owns no scope.
- A hold of a disposal delays the disposal mutation of a scope and never
  prevents it: a call with `ignoreHolds` does not wait, and a hold keeps no
  value of a withdrawn publisher.

The lifecycle spec owns the full contract and diagrams. Link to it instead of
copying the contract into package or folder guidance.

## Verification

The [test specification](specs/verification/test/spec.md) owns test methodology;
[formal verification](specs/verification/formal/spec.md) owns model/proof scope
and evidence limits. Run checks relevant to the changed package:

```sh
dart analyze
dart run agents/scripts/test_core.dart
dart run agents/scripts/test_core.dart packages/fp_di_fpdart/test
flutter test packages/fp_di_flutter/test
flutter test packages/fp_di_devtools/test
dart run agents/scripts/test_core.dart packages/fp_signal/test
flutter test packages/fp_listenable/test
dart run agents/scripts/test_core.dart packages/temporal_prop_core/test
dart run agents/scripts/test_core.dart packages/temporal_prop/test
flutter test packages/temporal_prop_flutter/test
dart run agents/scripts/test_core.dart examples/membership_episode_example/test
dart run agents/scripts/check_boundaries.dart
dart run agents/scripts/test_core.dart packages/fp_key/test
flutter test packages/fp_key_flutter/test
dart run agents/scripts/test_core.dart packages/fp_cancel/test
dart run agents/scripts/test_core.dart packages/fp_path/test
dart run agents/scripts/test_core.dart packages/dangular_state_machine/test
flutter test packages/dangular_view_model/test
flutter test packages/dangular_router/test
flutter test packages/dangular_overlay/test
dart run agents/scripts/test_core.dart packages/dangular_fp_di/test
flutter test packages/dangular/test
dart run agents/scripts/test_core.dart benchmark/test
dart run agents/scripts/test_core.dart verification/test
dart run agents/scripts/check_vocabulary.dart --prose
```

Examples should remain runnable with `dart run`, as the example table of
each package README lists them. [CI](.github/workflows/ci.yml) runs these
checks, the format check, the examples, the spec and vocabulary checks, the
publication dry runs, the published packages on their minimum SDK, and every
formal scenario. Run `dart format .` before a commit; the CI pins the
Flutter version of `.mise.toml`. Use [`agents/rules/verification.rules.md`](agents/rules/verification.rules.md)
for lifecycle-boundary verification and evidence.

## Release

Published packages are tagged per package under `.github/workflows/`, where each
workflow requires reviewer approval for the `pub.dev` environment.

1. Set `version` in the pubspec and move the `## Unreleased` entries of its
   `CHANGELOG.md` under that version. A breaking change needs a new minor
   version while the major version is 0.
2. Commit, push `main`, and wait for CI to pass.
3. Push foundational dependency tags first (`fp_key/v<version>`, then
   `fp_key_flutter/v<version>` once `fp_key` is on pub.dev; similarly
   `fp_cancel/v<version>` before dependents).
4. Push `fp_di/v<version>` once required `fp_key` and `fp_cancel` versions are on
   pub.dev, and push `fp_di_flutter/v<version>` once required `fp_di` and
   `fp_key_flutter` versions are on pub.dev.

## Documentation boundaries

| Topic | Rule |
|---|---|
| Concise documentation | [documentation.rules.md](agents/rules/documentation.rules.md) |
| Durable memory | [documentation_memory.rules.md](agents/rules/documentation_memory.rules.md) |
| arc42, C4, requirements, gaps, ADRs | [documentation_spec.rules.md](agents/rules/documentation_spec.rules.md) |
| Package, platform, or repository topology; domain concepts and terms | [Ontology](ontology/AGENTS.md); authoring: [documentation_ontology.rules.md](agents/rules/documentation_ontology.rules.md) |
| Lifecycle verification | [verification.rules.md](agents/rules/verification.rules.md) |

Tool entry points and relative aliases are documented in [agents/README.md](agents/README.md).

- Read the applicable rule in [`agents/rules/`](agents/rules) before changing
  a cross-cutting convention.
- `AGENTS.md` files are concise operating indexes: scope, entry points, local
  caveats, checks, and references.
- `agents/rules/` stores reusable constraints and pitfalls.
- Canonical specs store requirements, current design, verified gaps, and
  accepted decision history; temporary execution notes belong in a local
  `plan.md` or `agents/scratchpads/`.
- Preserve source provenance when documenting the paper, prior art, or an
  external standard. Do not turn research into an unreferenced assertion.

## Session workflow

Make the smallest change that satisfies the request and verify it at the
appropriate package boundary. For substantial work:

- Use a **scout** for a specific, bounded read-only lookup; escalate incomplete,
  ambiguous, or cross-cutting results to an explorer.
- Use an **explorer** for broader codebase exploration.
- Use a **worker** for bounded implementation, focused tests, or failure
  analysis; prefer Luna workers for clearly scoped tasks.
- Use **powerhouse** only for a genuine ambiguity, repeated failure,
  architectural uncertainty, or conflicting evidence, as an independent
  clean-context re-review. It uses the same Sol/high tier as Main; its value is
  independent re-examination, not a stronger-model escalation.

Do not delegate simple work or create agents without a bounded purpose. The
main thread owns decomposition and decisions, reviews worker results, and
independently verifies the integrated outcome.
Avoid parallel write-heavy agents touching overlapping files. When Orca is
available, use Codex subagents for bounded work within one implementation and
Orca worktrees for independent or competing implementation strategies.
