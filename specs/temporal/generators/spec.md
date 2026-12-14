---
type: spec
title: "Value Generators and Stateless Property Testing — Spec"
description: "Design of lazy Rose-tree ShrinkTree<T>, Gen<T> generator combinators, integrated shrinking, stateless forAll/forAllAsync runners, and two-phase joint shrinking for PbtAction.withInput in temporal_prop."
tags: [temporal, pbt, generators, shrinking, property-testing]
---

# Value Generators and Stateless Property Testing — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`temporal_prop` adds zero-dependency lazy Rose-tree value generators (`ShrinkTree<T>`, `Gen<T>`), stateless property runners (`forAll`, `forAllAsync`, `forAllGuided`), and two-phase joint shrinking for stateful `PbtAction.withInput` actions. This closes the gap between input-space fuzzing (previously delegated to `kiri_check`) and temporal-trace verification inside one pure-Dart engine.

This design fulfills [the value generator requirements](requirements.md), records durable choices in [the decision log](log.md), and integrates with [Project architecture](../architecture/spec.md) and [Verification checker](../checker/spec.md).

## Context & Boundaries

C4 component view inside pure-Dart **`packages/temporal_prop/`** (`dependencies: {}`, zero Flutter or `package:test` runtime coupling).

```mermaid
flowchart LR
  subgraph Core["packages/temporal_prop (Zero Runtime Deps)"]
    Tree["ShrinkTree<T> (Lazy Rose Tree)"]
    Gen["Gen<T> Combinators and Primitives"]
    ForAll["forAll / forAllAsync / forAllGuided"]
    Stateful["PbtAction.withInput + Two-Phase Joint Shrinker"]
    Fuzz["AsyncFuzzController + TemporalMonitor"]
    Tree --> Gen
    Gen --> ForAll
    Gen --> Stateful
    Stateful --> Fuzz
  end
  LawTests["Dart or Flutter test(...) Algebraic Law Suites"] --> ForAll
  VmTests["Stateful VM Temporal Suites"] --> Stateful
```

## Constraints & Solution Strategy

1. **Lazy Rose Trees (`ShrinkTree<T>`) for Integrated Shrinking**:
   - Decoupled shrink functions (`List<T> Function(T)`) break invariants as soon as generators compose via `flatMap` or `where` because the shrinker loses knowledge of earlier choices.
   - Instead, every `Gen<T>` samples a lazy `ShrinkTree<T>` pairing a root `value` with lazily computed `Iterable<ShrinkTree<T>> children`, so `map`, `flatMap`, and `where` automatically preserve domain invariants while shrinking.
2. **Deterministic Seed Splitting and Edge-Case Bias**:
   - Each trial `i` derives an isolated `Random(trialSeed)` and a progressive size parameter (`size = (i * maxSize) ~/ max(1, runs - 1)`), while dedicating early trials to deterministic boundary seeds (`0`, `min`, `max`, empty string/collections).
   - Replaying any `seed` reproduces the exact sequence of `ShrinkTree<T>` samples across Dart VM runs.
3. **Zero `package:test` Dependency**:
   - `forAll`, `forAllAsync`, and `forAllGuided` throw `StatelessPropertyFailure<T>` (implementing `AssertionError`) or `PropertyVacuityFailure` directly, so callers invoke them inside standard `test(...)` or `testWidgets(...)` blocks without adding `package:test` to `temporal_prop` runtime dependencies.
4. **Two-Phase Joint Shrinking with Deterministic `shrinkPath` Replay**:
   - Jointly searching all step-removal and argument-shrink combinations explodes combinatorially on long async traces.
   - Instead, `temporalPropertyTest` and `runTemporalGenerator` run **Phase 1** (existing DDMin + single-step elimination on `RecordedPbtStep`) to obtain minimal steps, followed by **Phase 2** (greedy Rose-tree descent on surviving `RecordedInputStep` items up to `maxValueShrinkSteps`), storing `List<int> shrinkPath` child indices so `TemporalCounterexampleRecord` replays any Dart type `A` from JSON without requiring a custom serializer for `A`.
5. **Well-Formed UTF-16 Default for `Gen.string`**:
   - `Gen.string` generates valid Unicode scalar values excluding unpaired UTF-16 surrogates (`0xD800..0xDFFF`) and leading `U+FEFF` by default so URI/UTF-8/JSON round-trip laws (such as `fp_path` codecs) test meaningful edge characters (`'/'`, `'?'`, `'#'`, multi-byte CJK, emoji) without spurious UTF-16 surrogate replacement failures.

## Building Blocks

### 1. Lazy Rose Tree (`packages/temporal_prop/lib/src/pbt/shrink_tree.dart`)

- `final class ShrinkTree<T>`:
  - `final T value;`
  - `Iterable<ShrinkTree<T>> get children;` (lazy `Iterable` evaluated on demand during shrinking).
  - `ShrinkTree.singleton(T value)` — leaf node with zero children.
  - `ShrinkTree.expand(T root, Iterable<T> Function(T value) shrinkStep)` — unfolds a greedy lazy tree from any stateless shrink step function.
  - `ShrinkTree<R> map<R>(R Function(T value) transform)` — maps root and children lazily.
  - `ShrinkTree<R> flatMap<R>(ShrinkTree<R> Function(T value) next)` — interleaves shrinking the outer `T` choice first (`children.map((c) => c.flatMap(next))`) before shrinking the inner `R` tree (`inner.children`), preserving `flatMap` dependency invariants.
  - `ShrinkTree<T>? where(bool Function(T value) predicate)` — prunes invalid roots and recursively filters children so every surviving tree node satisfies `predicate`.

### 2. Generator Algebra (`packages/temporal_prop/lib/src/pbt/gen.dart`)

- `final class Gen<T>` wraps `ShrinkTree<T> Function(Random rng, int size)`:

| Category | Constructors / Combinators | Shrinking Behavior |
|---|---|---|
| **Primitives** | `Gen.constant`, `Gen.boolean`, `Gen.integer({int min, int max})`, `Gen.doubleValue({double min, double max, bool allowNan = false, bool allowInfinity = false})`, `Gen.string({int minLength = 0, int maxLength, bool asciiOnly = false, List<String> alphabet})`, `Gen.bytes({int minLength = 0, int maxLength})`, `Gen.enumValue<E extends Enum>(List<E> values)` | `boolean` shrinks `true -> false`; `integer`/`doubleValue` shrink via binary search toward `0` (clamped to `[min, max]`); `string`/`bytes` shrink length via DDMin-style chunks + character simplification; `enumValue` shrinks toward index `0` |
| **Collections & Choice** | `Gen.constantFrom<T>(List<T> values)`, `Gen.oneOf<T>(List<Gen<T>> generators)`, `Gen.frequency<T>(List<(int weight, Gen<T> gen)> weighted)`, `nullable()`, `Gen.list<E>(Gen<E> element, {int minLength = 0, int maxLength})`, `Gen.set<E>(Gen<E> element, {int minLength = 0, int maxLength})`, `Gen.mapOf<K, V>(Gen<K> keys, Gen<V> values, {int minLength = 0, int maxLength})` | `nullable` tries `null` first; `list`/`set`/`mapOf` remove chunks and individual elements down to `minLength` and then shrink surviving elements/entries; `set`/`mapOf` preserve uniqueness invariants across element shrinks |
| **Recursive & Sized** | `Gen.sized<T>(Gen<T> Function(int size) build)`, `Gen.recursive<T>({required Gen<T> base, required Gen<T> Function(Gen<T> self, int depth) step, int maxDepth = 4})` | `recursive` falls back to `base` when `size <= 0` or depth reaches `maxDepth` and shrinks toward base cases first |
| **Combinators** | `map`, `flatMap`, `where({int maxFilterAttempts = 200})`, `Gen.combine2` through `Gen.combine8` (returning typed Dart 3 records `(A, B, ...)`) | `combineN` shrinks component 1, then component 2, ..., through component N while preserving earlier component values |
| **App-Domain** | `Gen.dateTime`, `Gen.duration`, `Gen.bigInt`, `Gen.identifier`, `Gen.slug`, `Gen.uuid`, `Gen.email`, `Gen.uri`, `Gen.jsonValue`, `Gen.jsonObject` | Numeric timestamps, durations, and `BigInt` use arbitrary-width `BigInt` uniform window sampling and shrink toward epoch/`0`; identifiers, slugs, UUIDs, emails, URIs, and JSON values shrink length/complexity while keeping valid RFC/JSON invariants |

### 3. Stateless Runners (`packages/temporal_prop/lib/src/pbt/for_all.dart`)

- `PropertyCheckReport forAll<T>(Gen<T> gen, void Function(T value) property, {int runs = 100, int? seed, int maxSize = 64, bool shrink = true, int maxShrinkSteps = 200})`
- `Future<PropertyCheckReport> forAllAsync<T>(Gen<T> gen, FutureOr<void> Function(T value) property, {int runs = 100, int? seed, int maxSize = 64, bool shrink = true, int maxShrinkSteps = 200})`
- `Future<PropertyCheckReport> forAllGuided<T>(Gen<T> gen, FutureOr<void> Function(T value, ForAllContext ctx) property, {int runs = 100, int? seed, int maxSize = 64, bool shrink = true, int maxShrinkSteps = 200, List<String> requireClassified = const []})`
- `ForAllContext`: exposes `void classify(String label)` and `void tag(String category, String value)` backed by the same distribution counter schema as `PbtContext`.
- Failure types:
  - `StatelessPropertyFailure<T>` (`seed`, `runIndex`, `originalValue`, `shrunkValue`, `shrinkSteps`, `cause`, `stackTrace`).
  - `PropertyVacuityFailure` (`missingLabels`, `report`) thrown when any `requireClassified` label records zero hits.
  - `GeneratorFilterExhaustedError` (`attempts`) thrown when `Gen.where` exceeds `maxFilterAttempts`.

### 4. Stateful Joint Shrinking and Initial-State Generation (`packages/temporal_prop/lib/src/pbt/`)

- `PbtAction.withInput<VM, A>({required String name, required Gen<A> input, required FutureOr<void> Function(VM vm, A input, PbtContext ctx) run, int weight = 1, bool Function(VM vm)? guard})`:
  - Samples `input` using `ctx.rng` and trial size, and executes `run(vm, value, ctx)`.
- `RecordedInputStep extends RecordedPbtStep`:
  - Extends `RecordedActionStep` metadata with `final List<int> shrinkPath` (serialized to JSON `'kind': 'inputAction'`, `'shrinkPath': [...]`).
  - During replay, reconstructs `ShrinkTree<A>` from `Gen<A>` using `Random(stepSeed)` and `size`, and follows `shrinkPath` indices (`node = node.children.elementAt(idx)`) to recover the exact shrunk payload `A` without needing a JSON decoder for `A`.
- `TemporalGenerator.withInitialState<VM, Init>` & `temporalPropertyTestWithInitialState<VM, Init>` (`temporal_generator.dart`, `initial_state_spec.dart`, `property_runner.dart`):
  - Keep `TemporalGenerator<VM>` single-generic by erasing `Init` behind package-internal `InitialStateSpec<VM>` (`TypedInitialStateSpec<VM, Init>`).
  - Split each trial's `createSeed` deterministically into `initialSeed` (for `Gen<Init>.generate`) and `vmRngSeed` (for the VM constructor `Random`), preventing PRNG correlation between `initialState` sampling and `create`.
  - Run bounded fixpoint shrinking in `_shrinkSteps`: Phase 1 DDMin step chunk deletion followed by a bounded fixpoint loop alternating single-step deletion, Phase 2a initial-state `ShrinkTree<Init>` descent (`initialShrinkPath`), and Phase 2b `RecordedInputStep` `ShrinkTree<A>` descent (`shrinkPath`).
  - Record optional `initialShrinkPath`, `initialStateSize`, and `initialStateDescription` on `TemporalPropertyFailure` and `TemporalCounterexampleRecord` (omitted when absent for full legacy JSON compatibility), supporting `replayCounterexample` and multi-isolate `runTemporalGeneratorParallel`.

### 5. Public Barrels

- `packages/temporal_prop/lib/gen.dart`: exports `shrink_tree.dart`, `gen.dart`, and `for_all.dart`.
- `packages/temporal_prop/lib/pbt.dart` and `packages/temporal_prop/lib/temporal_prop.dart`: re-export `gen.dart`.

## Algebraic Laws

- **`ShrinkTree<T>` Rose-Tree Monad:** For pure functions and terminating trees, `(ShrinkTree.singleton, flatMap)` satisfies left identity, right identity, and associativity modulo isomorphic shrink-candidate ordering (`ShrinkTree.flatMap` shrinks outer `T` choices before inner `R` choices).
- **Filtered tree invariant (`where`):** Every node `n` in `tree.where(p)` satisfies `p(n.value) == true` recursively down all lazy `children`.
- **`Gen<T>` distributional monad and applicative laws:** `(Gen.constant, flatMap)` and `combine2..8` satisfy Functor, Applicative, and Monad laws **in probability distribution** across independent random seeds.
- **Explicit pointwise non-law:** Because `flatMap` splits PRNG streams, `Gen.constant(a).flatMap(f).generate(Random(seed), size)` does not match `f(a).generate(Random(seed), size)` pointwise for a fixed `Random(seed)` instance.

## Runtime Behavior

### Stateless `forAll` / `forAllAsync` Execution and Shrinking

```mermaid
flowchart TD
  Start["forAll / forAllAsync (seed, runs, maxSize)"] --> Trial["Sample trial i: edge cases or Random(trialSeed)"]
  Trial --> BuildTree["Build lazy ShrinkTree<T> from Gen<T>"]
  BuildTree --> Eval["Run property(tree.value)"]
  Eval --> Pass{Passed?}
  Pass -- yes --> Next{"More runs?"}
  Next -- yes --> Trial
  Next -- no --> Vacuity{"requireClassified satisfied?"}
  Vacuity -- yes --> Done["Return PropertyCheckReport"]
  Vacuity -- no --> ThrowVac["Throw PropertyVacuityFailure"]
  Pass -- no --> ShrinkLoop["Greedy descent on node.children while budget < maxShrinkSteps"]
  ShrinkLoop --> ChildFail{"First failing child found?"}
  ChildFail -- yes --> Advance["node = child; increment shrinkSteps"]
  Advance --> ShrinkLoop
  ChildFail -- no --> Fail["Throw StatelessPropertyFailure (seed, originalValue, shrunkValue)"]
```

### Two-Phase Joint Shrinking for `PbtAction.withInput` and `Gen<Init>`

```mermaid
sequenceDiagram
  participant Runner as temporalPropertyTest
  participant DDMin as Phase 1 DDMin Shrinker
  participant Tree as Phase 2 ShrinkTree Walker
  participant VM as Target VM + TemporalMonitor

  Runner->>VM: execute trials with initialState and RecordedInputStep
  VM-->>Runner: TemporalViolation(propertyName)
  Runner->>DDMin: minimize step sequence preserving propertyName
  DDMin-->>Runner: minimal steps S_min
  loop Fixpoint passes while steps or values shrink
    Runner->>DDMin: prune single redundant steps
    opt Generator has InitialStateSpec
      Runner->>Tree: descend ShrinkTree<Init> from createSeed
      opt Same TemporalViolation(propertyName) occurs
        Runner->>Tree: commit child index to initialShrinkPath
      end
    end
    loop For each RecordedInputStep in S_min
      Runner->>Tree: reconstruct ShrinkTree<A> from stepSeed
      loop Walk children up to maxValueShrinkSteps
        Runner->>VM: replay S_min with initialShrinkPath and child index
        opt Same TemporalViolation(propertyName) occurs
          Runner->>Tree: commit child index to shrinkPath
        end
      end
    end
  end
  Runner-->>Runner: emit TemporalPropertyFailure + JSON corpus with shrink paths
```

## Trade-offs & Risks

- **Lazy Rose trees vs decoupled shrinkers**: `ShrinkTree<T>` allocates lightweight lazy closures per generated node in test runs, accepted so `flatMap` and `where` retain exact domain invariants without hand-written per-type shrinkers and still incur zero overhead in release AOT builds.
- **Greedy first-failing child descent**: Descending immediately on the first failing child rather than breadth-first exploring every sibling can miss a theoretically smaller sibling branch, accepted to guarantee sub-second shrinking bounded by `maxShrinkSteps`.
- **`shrinkPath` index serialization**: Encoding shrunk stateful inputs as tree paths (`List<int> shrinkPath`) supports arbitrary Dart payload types `A` in `TemporalCounterexampleRecord` JSON files without custom codecs, assuming the underlying `Gen<A>` implementation stays deterministic across replays of the same version.

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-tp-gen-001"></a>V-T-TP-GEN-001 — `[test]` Deterministic `Gen` sampling, edge-case bias, and UTF-16 strings

- **Layer:** unit (Dart VM)
- **Target:** `ShrinkTree`, `Gen` primitives, collections, `combine2`–`combine8`, `recursive`
- **Files:** `packages/temporal_prop/test/gen_and_for_all_test.dart`
- **Fakes / Fixtures:** seeded `Random` instances and custom recursive AST fixtures
- **Pass:** identical seeds produce identical values and shrink trees; `Gen.string` outputs zero unpaired UTF-16 surrogates or leading BOMs by default; early trials hit boundary edge cases (`0`, `min`, `max`, empty collections).
- **Evidence:** present — `packages/temporal_prop/test/gen_and_for_all_test.dart`.

#### <a id="v-t-tp-gen-002"></a>V-T-TP-GEN-002 — `[test]` Integrated Rose-tree shrinking across dependent combinators

- **Layer:** unit (Dart VM)
- **Target:** `ShrinkTree`, `Gen.integer`, `Gen.doubleValue`, `Gen.string`, `Gen.list`, `Gen.set`, `Gen.mapOf`, `Gen.flatMap`, `Gen.where`, `Gen.combine2`–`Gen.combine8`
- **Files:** `packages/temporal_prop/test/gen_and_for_all_test.dart`
- **Fakes / Fixtures:** synthetic failing invariants and dependent `flatMap`/`where` constraints
- **Pass:** integers shrink toward `0`, oversized lists/sets/maps shrink to minimal failing elements, and every candidate along `flatMap`/`where` shrink paths satisfies generator invariants.
- **Evidence:** present — `packages/temporal_prop/test/gen_and_for_all_test.dart`.

#### <a id="v-t-tp-gen-003"></a>V-T-TP-GEN-003 — `[test]` Stateless `forAll`, `forAllAsync`, and `forAllGuided` runners

- **Layer:** unit (Dart VM)
- **Target:** `forAll`, `forAllAsync`, `forAllGuided`, `StatelessPropertyFailure`, `PropertyVacuityFailure`, `GeneratorFilterExhaustedError`
- **Files:** `packages/temporal_prop/test/gen_and_for_all_test.dart`
- **Fakes / Fixtures:** valid/invalid synchronous and async algebraic properties inside `test(...)`
- **Pass:** valid laws pass; failing properties throw `StatelessPropertyFailure` with reproducible `seed` and minimal `shrunkValue`; exhausted `where` filters throw `GeneratorFilterExhaustedError`; missing `requireClassified` labels throw `PropertyVacuityFailure`.
- **Evidence:** present — `packages/temporal_prop/test/gen_and_for_all_test.dart`.

#### <a id="v-t-tp-gen-004"></a>V-T-TP-GEN-004 — `[test]` Two-phase joint shrinking for `PbtAction.withInput`

- **Layer:** integration (Dart VM)
- **Target:** `PbtAction.withInput`, `RecordedInputStep`, `temporalPropertyTest`, `runTemporalGenerator`, `replayCounterexample`
- **Files:** `packages/temporal_prop/test/pbt_shrinking_test.dart`
- **Fakes / Fixtures:** stateful fake VM with a payload-threshold + ordering temporal violation
- **Pass:** Phase 1 shrinks step count via DDMin, Phase 2 shrinks generated input payloads via `ShrinkTree` descent, the violated `propertyName` stays preserved, and JSON corpus replay reproduces the shrunk trace deterministically.
- **Evidence:** present — `packages/temporal_prop/test/pbt_shrinking_test.dart`.

#### <a id="v-l-tp-gen-001"></a>V-L-TP-GEN-001 — `[lint]` Pure-Dart zero-dependency boundary for `gen.dart` and `pbt`

- **Layer:** static-analysis
- **Target:** `packages/temporal_prop/pubspec.yaml`, `packages/temporal_prop/lib/`
- **Files:** `packages/temporal_prop/pubspec.yaml`, `agents/scripts/validate_specs.dart`, `agents/scripts/check_vocabulary.dart`
- **Fakes / Fixtures:** none
- **Pass:** `packages/temporal_prop` declares zero runtime dependencies, `lib/` contains zero `package:test` or Flutter imports, and `dart analyze --fatal-infos`, `validate_specs.dart --final`, and `check_vocabulary.dart --prose` exit 0.
- **Evidence:** present — verified via `dart analyze --fatal-infos`, `validate_specs.dart --final`, and `packages/temporal_prop/pubspec.yaml`.

#### <a id="v-t-tp-gen-005"></a>V-T-TP-GEN-005 — `[test]` Built-in app-domain generators and arbitrary-width sampling

- **Layer:** unit (Dart VM)
- **Target:** `Gen.dateTime`, `Gen.duration`, `Gen.bigInt`, `Gen.identifier`, `Gen.slug`, `Gen.uuid`, `Gen.email`, `Gen.uri`, `Gen.jsonValue`, `Gen.jsonObject`
- **Files:** `packages/temporal_prop/test/gen_and_for_all_test.dart`
- **Fakes / Fixtures:** seeded `Random` instances, boundary args, invalid bounds, `forAll` laws
- **Pass:** invalid bounds raise `ArgumentError`; `size <= 0` stays in range; wide `dateTime`/`duration`/`bigInt` ranges exceed 32-bit windows; every generated and shrunk sample satisfies RFC/JSON/regex invariants and shrinks toward domain defaults.
- **Evidence:** present — `packages/temporal_prop/test/gen_and_for_all_test.dart`.

#### <a id="v-t-tp-gen-006"></a>V-T-TP-GEN-006 — `[test]` Joint shrinking and parallel replay for `Gen<Init>` initial state

- **Layer:** integration (Dart VM)
- **Target:** `TemporalGenerator.withInitialState`, `temporalPropertyTestWithInitialState`, `runTemporalGenerator`, `runTemporalGeneratorParallel`, `replayCounterexample`
- **Files:** `packages/temporal_prop/test/pbt_shrinking_test.dart`, `packages/temporal_prop/test/parallel_stateful_test.dart`
- **Fakes / Fixtures:** stateful fake VMs with zero-step initial defects, coupled initial-state + action-payload defects, and top-level isolate builders
- **Pass:** zero-step and coupled defects shrink initial state (`initialShrinkPath`), steps, and action payloads jointly inside the fixpoint loop while preserving `propertyName`, survive JSON corpus round-trips, and replay deterministically across single and multi-isolate runs.
- **Evidence:** present — `packages/temporal_prop/test/pbt_shrinking_test.dart`, `packages/temporal_prop/test/parallel_stateful_test.dart`.
