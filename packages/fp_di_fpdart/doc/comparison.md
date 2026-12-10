# `fp_di` vs. `fp_di_fpdart` Comparison

`fp_di_fpdart` is an experimental, zero-dependency-on-`fp_di` reference runtime built on `fpdart`.
The package serves as an idiomatic algebraic data type (ADT) and pure functional comparison counterpart to [`fp_di`](../../fp_di/README.md).
Both packages implement the same reactive lifecycle, transactional rollback, and dependent-first teardown semantics.

This document compares both designs across four axes:

1. [ADT and algebra design](#1-adt-and-algebra-design)
2. [Performance characteristics](#2-performance-characteristics)
3. [Pure value vs. runtime boundary](#3-pure-value-vs-runtime-boundary)
4. [User interface and ergonomics](#4-user-interface-and-ergonomics)
5. [Mutual verification via `temporal_prop`](#5-mutual-verification-via-temporal_prop)

---

## 1. ADT and algebra design

`fp_di_fpdart` models dependencies, failure trees, finalizers, and runtime transitions as explicit ADTs and `fpdart` typeclasses.
`fp_di` keeps its public surface exception-based and zero-external-dependency, using an internal `CoreCause` and `DependencyStep` tree.

| Concept | `fp_di` | `fp_di_fpdart` |
|---|---|---|
| Dependency AST | Sealed `DependencyStep<A>` with memoized shape fields, fused multi-arity steps (`ZipMap2Step`, `ZipAllStep`, `ReadAllMapStep`), and one runtime interpreter | Sealed free applicative `DependencyNode<A>` with `fold<G>(DependencyAlgebra<G>)` over `HKT<G, A>` |
| Interpreters | Shape extraction in constructors; execution in `dependency_runner.dart` | Two independent algebras: `_ReadsAlgebra` and `_ProgramAlgebra` |
| Failure tree | Internal `CoreCause` (`CoreEmpty`, `CoreFail`, `CoreDie`, `CoreInterrupt`, `CoreThen`, `CoreBoth`); projected to thrown exceptions at API boundaries | Public `Cause<E>` (`Empty`, `Fail`, `Die`, `Interrupt`, `Then`, `Both`) with `Functor`, `Foldable`, `Eq`, `thenMonoid`, `bothMonoid` |
| Typed errors | `DiException` / `DiError` hierarchies thrown from operations | Public `sealed class DiFailure` with exhaustive final subclasses inside `Exit<E, A>` (`Either<Cause<E>, A>`) |
| Resource cleanup | Mutable `Lease` stack inside runtime activations | Immutable `Finalizers` stack with `Finalizers.monoid` (`empty`, `then`) |

### Why `Dependency` is an Applicative and not a Monad

Neither `fp_di` nor `fp_di_fpdart` exposes `flatMap` on `Dependency<A>`.
A monadic `flatMap` lets a step compute the next key to read from a runtime value.
The runtime must know every read statically before any `create` callback runs.
Restricting `Dependency<A>` to `Functor` (`map`) and `Applicative` (`pure`, `ap`, `map2`, `zip`, `mapN`) guarantees static graph analysis before activation starts.

### Catamorphism over `DependencyNode<A>`

In [syntax.dart](../lib/src/syntax.dart), each `DependencyNode<A>` variant carries no interpretation logic.
A node only dispatches to `DependencyAlgebra<G>` via `fold<G>(algebra)`:

- `_ReadsAlgebra` ([dependency.dart](../lib/src/dependency.dart)) folds the AST into static `requires`, `optional`, `collections`, and `optionalCollections` sets.
- `_ProgramAlgebra` folds the same AST into a lazy `ReaderTaskEither<StepContext, Cause<DiFailure>, A>` program.

Adding a new static analyzer or dry-run interpreter requires only a new `DependencyAlgebra<G>` implementation.

---

## 2. Performance characteristics

`fp_di` optimizes for in-place $O(1)$ runtime mutations.
`fp_di_fpdart` optimizes for immutable state transitions and total functional wrappers.

Measured on Dart `3.13.7` (`macos_arm64`) via [`compare_benchmark.dart`](../benchmark/compare_benchmark.dart) with identical checksums verified on every workload:

| Workload | Iterations | `fp_di` (ms) | `fp_di_fpdart` (ms) | `fp_di` (us/op) | `fp_di_fpdart` (us/op) | Ratio (`fpdart` / `fp_di`) |
|---|---:|---:|---:|---:|---:|---:|
| `dagLifecycle16` | 300 | 139.70 | 342.34 | 465.67 | 1141.13 | 2.45x |
| `chainScale500` | 10 | 142.42 | 352.47 | 14241.60 | 35246.90 | 2.47x |
| `hotLookup` | 100000 | 5.95 | 25.46 | 0.06 | 0.25 | 4.28x |
| `reactiveReconcile` | 200 | 12.80 | 42.40 | 63.98 | 212.02 | 3.31x |

### Root causes of the performance gap

1. **Persistent data structures vs. in-place state and caches**: `fp_di_fpdart` stores scopes, nodes, and reader indexes in persistent hash tries (`PMap` in [persistent_map.dart](../lib/src/core/persistent_map.dart)). Each transition copies a trie path, whereas `fp_di` mutates bitmask-packed `_RuntimeNode` fields in place and resolves child keys via an epoch-validated `_resolveCache` (`0.06 us` vs. `0.25 us` in `hotLookup`).
2. **Wrapper and tuple allocations vs. elision**: `fp_di_fpdart` chains `Task`, `TaskEither`, `ReaderTaskEither`, and `Either` closures and allocates `Right<DiFailure, T>` per read. `fp_di` fuses `.zip.mapN` and `Dependency2..8` to elide intermediate tuples and materializes `NodeState` lazily on read.
3. **Synchronous `FutureOr` fast-path vs. uniform `Task` lifting**: `fp_di` runs synchronous `DependencyStep` trees inline via `FutureOr` and skips empty broadcaster rounds. `fp_di_fpdart` lifts every step uniformly into `ReaderTaskEither`.
4. **Dirty-worklist reconciliation vs. `IORef` state transitions**: `fp_di` reconciles only dirty active and dormant subgraphs tracked by reverse indexes. The shell in [runtime.dart](../lib/src/runtime/runtime.dart) updates immutable state through `IORef` cells (`read().run()`, `modify(...).run()`).

---

## 3. Pure value vs. runtime boundary

Both packages separate pure lifecycle rules from effectful execution, but they draw the boundary differently.

```mermaid
flowchart LR
  subgraph fp_di_fpdart["fp_di_fpdart: Immutable Value Core"]
    PureCore["Pure Core: RuntimeState + PMap + Pure Queries/Transitions"]
    Shell["Effectful Shell: IORef cells + Task / ReaderTaskEither"]
    PureCore -->|"returns next RuntimeState"| Shell
    Shell -->|"passes previous RuntimeState"| PureCore
  end

  subgraph fp_di["fp_di: Read-Only View Core"]
    ViewCore["Core Interfaces: CoreScope / CoreNode / CoreTransition"]
    MutGraph["Mutable Runtime: In-place _RuntimeScope / _RuntimeNode fields"]
    MutGraph -.->|"implements read-only views"| ViewCore
    ViewCore -->|"computes target ids / phase rules"| MutGraph
  end
```

| Dimension | `fp_di` | `fp_di_fpdart` |
|---|---|---|
| Core representation | Read-only interfaces (`CoreScope`, `CorePublisher`, `CoreNode`) over mutable runtime objects | One immutable `RuntimeState` value containing `ScopeRecord`, `NodeRecord`, and `PMap` indexes |
| State transition | Pure planner computes targets; runtime mutates fields in place | Pure function `(RuntimeState, ...) -> RuntimeState` returns a new snapshot |
| Snapshot sharing | Caches scalar fields per `_RuntimeNode` and materializes immutable `NodeState` / `ScopeState` lazily on read when changed | Structural sharing on `RuntimeState` and `Snapshots` memo keeps unchanged `ScopeState` / `NodeState` instances |
| Core testability | Pure rules test against lightweight fake `CoreScope` implementations | Pure rules test directly on `RuntimeState` values without a runtime or `Future` |
| Memory profile | Low allocation churn; constant-time updates | Higher short-lived allocation from persistent trie nodes and state records |

---

## 4. User interface and ergonomics

`fp_di` follows standard Dart idioms (`Future`, thrown exceptions, `Module`, `Dependency1..8`, `maybe`).
`fp_di_fpdart` follows `fpdart` idioms (`TaskEither`, `ReaderTaskEither`, `Either`, `Option`, plain `List<Component<Object?>>`).

| Aspect | `fp_di` | `fp_di_fpdart` |
|---|---|---|
| Scope declaration | `Scope(module: Module(components: [...]))` | `Scope(components: <Component<Object?>>[...])` |
| Startup and teardown | `await scope.initialize()`, `await scope.dispose()` | `await scope.run()`, `await scope.dispose()` |
| Scoped bracket | Manual `try { await scope.initialize(); ... } finally { await scope.dispose(); }` | `scope.use(ReaderTaskEither<Scope, E, A>)` returns lazy `TaskEither` and disposes on every path |
| Sync lookup | `scope.get<T>()` returns `T` or throws `UnavailableKeyException` / `DisposedScopeError`; `scope.maybeGet<T>()` returns `T?` | `scope.get<T>()` returns `Either<DiFailure, T>`; `scope.getOption<T>()` returns `Option<T>` |
| Async lookup | `scope.getWhenAvailable<T>()` returns `Future<T>`; `node.whenActive` returns `Future<T>` | `scope.getWhenAvailable<T>()` returns `TaskEither<DiFailure, T>`; `node.whenActive` returns `TaskEither<DiFailure, T>` |
| Optional read | `Dependency.maybe<T>()` (`T?`) | `Dependency.option<T>()` (`Option<T>`) |
| Key validation | Duplicate keys, unnamed core keys, and `Future` keys throw at `Module` / `Component` construction | Constructors never throw; `run()` accumulates every check error into `Cause<DiFailure>` |
| Multi-key sugar | `Dependency1`..`Dependency8` classes and `(d1, d2).zip.mapN` | `(d1, d2).zip.mapN` and `Dependency.require2`..`Dependency.require8` |

---

## 5. Mutual verification via `temporal_prop`

[`test/differential_temporal_test.dart`](../test/differential_temporal_test.dart) runs `temporal_prop`'s `TemporalGenerator` and `TemporalSpec` in lockstep against both runtimes.
The test generates identical multi-scope graphs (with shadowing, required/optional reads, `DiSetKey` contributions, `Component.effect`, `Lazy`, async gates, and failures) and executes identical command sequences on `fp_di` and `fp_di_fpdart` simultaneously.

The `TemporalSpec` oracle asserts six invariants at every step and at terminal teardown:

- `ScopePhasesAgree`: Every live scope shares the exact same `ScopePhase`.
- `NodePhasesAgree`: Every node shares the exact same `NodePhase` and missing key list.
- `LookupValuesAgree`: `get` returns the exact same value on both runtimes, or fails with matching failed-node labels.
- `OperationOutcomesAgree`: Every settled `initialize`/`run`, `dispose`, `node.dispose`, and `lazy.force` agrees on success vs. failure.
- `ReleaseOrderParity`: Both runtimes release owned steps in LIFO order, release dependents before publishers, and leak zero leases.
- `DisposedMonotonic`: Disposed scope counts never decrease on either runtime.
