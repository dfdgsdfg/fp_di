---
type: log
title: "Temporal Modules and Model Packs — Decision Log"
description: "Accepted architectural decisions for three-tier temporal module ownership and @types-style external model packs."
tags: [temporal, modules, model-packs, log]
---

# Temporal Modules and Model Packs — Decision Log

Append accepted decisions only. Newest at the bottom.

## [2026-12-09] decision | Organize temporal modules into three tiers (core Dart stdlib, external @types-style model packs, and first-party self-bundled modules)

- Context: Embedding external framework and third-party library models inside `temporal_prop` couples core verification releases to external API churn and prevents independent package ecosystems from publishing models without editing `temporal_prop`, while hand-rolling models per test duplicates platform semantics.
- Decision: Partition reusable `TemporalModule` ownership into Tier 1 core Dart stdlib (`temporal_prop/stdlib.dart` for Dart async, stream resources, and mediation channels), Tier 2 external `@types`-style model packs (`temporal_prop_<target>`), and Tier 3 first-party self-bundled verification sub-libraries in workspace packages (`dangular_state_machine`, `dangular_router` + `dangular_overlay`, `fp_di`), unified by `TemporalPackDescriptor` metadata in `temporal_prop/tooling.dart`.
- Consequences: `temporal_prop` remains zero-dependency and compact, external library models evolve on independent release cycles via `dev_dependencies`, and first-party engines keep verification modules synchronized with their runtime implementations.

## [2026-12-09] decision | Split Flutter and SDK-bound external packs into pure-Dart model packages and optional assert-only runtime probe packages

- Context: In Dart and Flutter `pub` resolution, any package declaring a `flutter` SDK dependency cannot be imported by pure-Dart `dart test` suites even if individual files avoid `dart:ui`, which blocks running `ModelChecker` on the Dart VM when models and Flutter observers share one package.
- Decision: Require SDK-bound Tier 2 targets such as Flutter to separate their pure-Dart `TemporalModule` definitions (`temporal_prop_<target>_model`, depending only on `temporal_prop`) from their `assert`-only runtime observers and test matchers (`temporal_prop_<target>`), while allowing pure-Dart targets to ship a single package.
- Consequences: Explicit-state `ModelChecker` exploration for Flutter widgets, elements, frames, and gestures executes directly on the Dart VM without booting the Flutter engine, at the cost of maintaining a pure-Dart model companion package alongside the Flutter runtime probe package.

## [2026-12-09] decision | Bundle Flutter temporal models inside temporal_prop_flutter/models.dart and group pure-Dart reference packs in temporal_prop/packs.dart

- Context: Creating a separate `temporal_prop_flutter_model` package multiplies package manifests and version coordination for Flutter teams who already run `flutter test`, while pure-Dart `dart test` suites in non-Flutter packages focus on Dart async, concurrency, and protocol invariants rather than widget lifecycles.
- Decision: Keep one package per Tier 2 target (`temporal_prop_flutter`) by separating pure-Dart `TemporalModule` declarations under `lib/models.dart` (`lib/src/models/` free of `package:flutter` and `dart:ui` imports) from `assert`-only runtime probes in the root barrel, and ship zero-dependency pure-Dart reference protocol packs (`NetworkCacheRetryModel`, `MediaPlaybackSessionModel`) in `package:temporal_prop/packs.dart`.
- Consequences: Consumers install one `temporal_prop_flutter` dependency with fast binding-free `ModelChecker` execution via `models.dart` and zero-dependency protocol packs via `temporal_prop/packs.dart`, while non-Flutter `dart test` targets avoid importing `temporal_prop_flutter`.
- Supersedes: `Split Flutter and SDK-bound external packs into pure-Dart model packages and optional assert-only runtime probe packages` (`2026-12-09`).
