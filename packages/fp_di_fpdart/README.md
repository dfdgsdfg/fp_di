# fp_di_fpdart

> **Experimental.** This package is not published, and its API can change or go
> away without notice. The packages meant for publication are `fp_di` and
> `fp_di_flutter`.

`fp_di_fpdart` is a pure functional, algebraic data type (ADT) reference
implementation of [`fp_di`](../fp_di/README.md) built on
[fpdart](https://pub.dev/packages/fpdart). The package has zero runtime
dependency on `fp_di`. It strips operational tooling and utility helpers to
keep a focused baseline for comparing `fp_di` across four axes:

1. **ADT and algebra design**: Free applicative `DependencyNode<A>` with
   higher-kinded `DependencyAlgebra<G>`, public `Cause<E>` / `Exit<E, A>` trees,
   sealed `DiFailure` ADTs, and an immutable `Finalizers` monoid.
2. **Performance characteristics**: Head-to-head benchmarks against `fp_di` in
   [`benchmark/compare_benchmark.dart`](benchmark/compare_benchmark.dart),
   measuring persistent HAMT (`PMap`) $O(\log n)$ copies and `fpdart` wrapper
   allocations against `fp_di`'s in-place $O(1)$ object graph.
3. **Pure value vs. runtime boundary**: One immutable `RuntimeState` value with
   pure queries and transitions (`lib/src/core/`) behind an effectful shell of
   `IORef` cells and `Task` programs (`lib/src/runtime/`).
4. **User interface and ergonomics**: Total, non-throwing `Either` / `Exit` /
   `Option` / `TaskEither` APIs, `Scope.use` (`ReaderTaskEither` bracketing),
   plain `List<Component<Object?>>` declarations, and deferred validation.

Read the full four-axis analysis in
[`doc/comparison.md`](doc/comparison.md) and side-by-side code pairs in
[`doc/examples.md`](doc/examples.md).

## ZIO and fpdart mapping

| ZIO | `fp_di_fpdart` |
|---|---|
| `Cause`, `Exit` | `Cause<E>` (`Empty`, `Fail`, `Die`, `Interrupt`, `Then`, `Both`) and `Exit<E, A>` (`Either<Cause<E>, A>`) |
| `ZLayer` | `Component<A>`: one published `DiKey<A>` and the inputs that its `Dependency` reads |
| `ZLayer.make` arguments | Plain `List<Component<Object?>>` passed to `Scope` |
| `R` and `ZIO.service` | `Dependency<A>`: `Functor` and `Applicative` (`zip`, `mapN`), never `Monad` |
| `Scope` with finalizers | `Scope`: holds an immutable `Finalizers` stack |
| `Fiber.interrupt` | `Interrupt`: a canceled activation produces `Interrupt`, never `Fail` |
| `Ref` | `IORef`: the shell stores mutable cells per root runtime |
| `ZIO.scoped` | `Scope.use`: brackets `run`, program execution, and `dispose` |
| `ZIO.attempt` | Any throw inside a create step becomes `Fail(ActivationFailure)` |
| Throwing finalizer | A defect: `Die(DisposeFailure)` |

## Core architecture

- **Pure core (`lib/src/core/`)**: Holds one immutable `RuntimeState` value per
  root, stored in `PMap` persistent hash tries (`persistent_map.dart`). Every
  query (`resolve`, `satisfied`, `nodePhase`, `scopePhase`, `preCheck`) and
  every transition (`declareScope`, `createNodes`, `beginActivation`, `commit`,
  `beginRelease`, `endRelease`, `requestScopeDisposal`) is a pure function with
  no `Future`, `IORef`, or `Zone`.
- **Effectful shell (`lib/src/runtime/`)**: Holds `IORef` cells for the state,
  mutation queue, listeners, `errors` stream, running activations, `whenActive`
  waiters, and disposals. Every shell operation is a `Task` that executes
  component steps and applies pure core transitions.

## Scope and bracketing

`Scope.use` runs a scope, executes a `ReaderTaskEither<Scope, E, A>` program
against it, and disposes the scope on every exit path:

```dart
final result = await Scope(components: appComponents)
    .use(
      ReaderTaskEither<Scope, AppError, Receipt>.Do(($) async {
        final checkout = await $(read<Checkout>());
        return $(ReaderTaskEither.fromTaskEither(checkout()));
      }),
    )
    .run(); // Either<Cause<Either<DiFailure, AppError>>, Receipt>
```

Without `use`, drive the lifecycle manually with `run()` and `dispose()`:

```dart
final scope = Scope(components: appComponents);
final started = await scope.run(); // Exit<DiFailure, Scope>
final value = scope.get<Checkout>(); // Either<DiFailure, Checkout>
final stopped = await scope.dispose(); // Exit<DiFailure, Unit>
```

- A successful `run()` moves the scope from `declared` through `initializing`
  to `initialized`. A failed `run()` rolls back owned steps in reverse order
  and returns the scope to `declared` so a caller can retry.
- `dispose()` transitions through `disposeRequested` and `disposing` to
  `disposed`, cancels in-flight activations with `Interrupt`, and releases
  dependents before publishers.
- `scope.child(components:)` creates a child scope that reads ancestor keys,
  shadows duplicate keys locally, and can run before its parent.

## Dependency algebra

`Dependency<A>` is a free applicative AST (`DependencyNode<A>` in
`lib/src/syntax.dart`) with cases `PureNode`, `RequireNode`, `OptionalNode`,
`SetNode`, `MapNode`, `CancellationNode`, `LazyNode`, `ApNode`, and `StepNode`.
Building a `Dependency` executes nothing. Folding it with a
`DependencyAlgebra<G>` produces either static read sets (`_ReadsAlgebra`) or an
executable `ReaderTaskEither` program (`_ProgramAlgebra`).

| Member | Meaning |
|---|---|
| `Dependency(create:, dispose:)` | Value from a synchronous or async function; `dispose` registers ownership |
| `Dependency.of(value)`, `pure` | Existing value |
| `Dependency.task`, `Dependency.taskEither` | Value from a `Task` or `TaskEither`; `Left` fails activation |
| `Dependency.require<T>()`, `Dependency.option<T>()` | Required or `Option<T>` key read |
| `Dependency.require2` to `Dependency.require8` | Tuple read of two to eight keys |
| `Dependency.requireSet`, `optionSet`, `requireMap`, `optionMap` | Collection reads (`Set<T>`, `Map<String, T>`) |
| `Dependency.cancellation()` | `CancellationToken` of the current activation |
| `lazy()` | `Dependency<Lazy<A>>` deferred until first `force()` |
| `map`, `mapTask`, `mapTaskEither`, `ap`, `map2`, `map3`, `zip`, `mapN` | Applicative composition |

## Collections, Lazy, Cancellation, and Observation

- **Collections**: `DiSetKey<T>` collects anonymous `Component<T>.into`
  contributions; `DiMapKey<T>` collects keyed `map.entryKey(id)` components.
- **Lazy values**: `Lazy.force()` returns a lazy `TaskEither<Cause<DiFailure>,
  A>` that shares one creation across concurrent callers, never caches a
  failure, and fails with `DisposedLazyFailure` after owner disposal.
- **Cancellation**: `CancellationToken` exposes `isCanceled` and `whenCanceled`
  (`Task<Unit>`). The runtime cancels tokens on scope disposal, node disposal,
  publisher withdrawal, deactivation, or step failure.
- **Observation**: `scope.state` (`ScopeState`), `node.state` (`NodeState`),
  `scope.revision`, `ScopeState.changedSince`, `scope.states`, `addListener`,
  `scope.errors`, `ComponentNode.whenActive`, and `Scope.getWhenAvailable`
  preserve structural sharing across unchanged nodes and scopes.

## Verification and benchmarks

Run the verification suite, head-to-head benchmark, and `temporal_prop`
differential cross-verification from the workspace root:

```sh
dart run agents/scripts/test_core.dart packages/fp_di_fpdart/test
dart run agents/scripts/test_core.dart packages/fp_di_fpdart/test/pbt/differential_temporal_test.dart
dart run packages/fp_di_fpdart/benchmark/compare_benchmark.dart
```

## Examples

Each script in `example/` runs directly with `dart run`:

| File | What it shows |
|---|---|
| [`basic.dart`](example/basic.dart) | Two components in one scope and `Scope.use` |
| [`chaining.dart`](example/chaining.dart) | Multiple owned steps and `zip` with an optional read |
| [`parallel.dart`](example/parallel.dart) | Independent components activating and releasing concurrently |
| [`token_key.dart`](example/token_key.dart) | Ordering a component after a side effect via a token key |
| [`rollback.dart`](example/rollback.dart) | Reverse-order rollback on failure and retry with a second `run` |
| [`reactive.dart`](example/reactive.dart) | Shadowing, withdrawal, and tracing changes with `changedSince` |
| [`session_scope.dart`](example/session_scope.dart) | Login child scope and logout disposal |
| [`factory.dart`](example/factory.dart) | Factory component per request |
| [`cached_factory.dart`](example/cached_factory.dart) | Keyed cached instances released with the scope |
| [`cancellation.dart`](example/cancellation.dart) | Cooperative cancellation across scope, withdrawal, and token |
| [`lazy.dart`](example/lazy.dart) | Deferred creation on first `force()` |
| [`collections.dart`](example/collections.dart) | `DiSetKey` and `DiMapKey` collection contributions |
| [`state.dart`](example/state.dart) | Pure `State` machine run inside an owned store |
| [`validation.dart`](example/validation.dart) | Accumulated validation errors with `Either` |
| [`checkout.dart`](example/checkout.dart) | `ReaderTaskEither` workflow over a DI-built environment |
