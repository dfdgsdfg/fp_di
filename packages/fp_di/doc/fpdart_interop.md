# Interoperability with `fpdart`

`fp_di` keeps its runtime independent of [`fpdart`](https://pub.dev/packages/fpdart)
so core DI stays lightweight and zero-external-dependency aside from `fp_cancel`.
When your application uses `fpdart` (`Option`, `Either`, `TaskEither`,
`ReaderTaskEither`), a small application-level adapter builds directly on
`package:fp_di/contract.dart`, `ScopeBase`, `CancelControllerFactory`, and
`DiChoice<L, R>`.

## How `fp_di` maps onto `fpdart`

| `fp_di` | `fpdart` equivalent | Relationship |
|---|---|---|
| `package:fp_di/contract.dart` | Pure domain contracts | Exposes `Scope`, `ComponentNode<A>`, `DisposeHold`, `Lazy<A>`, `TypedIdentityKey<T>`, `ScopeState`, `NodeState`, `package:fp_key/contract.dart`, and `package:fp_cancel/contract.dart` without runtime implementations |
| `Scope.maybeGet<T>` | `Option<T>` | Returns `None()` when no active publisher resolves; `Some(value)` otherwise |
| `Scope.get<T>` / `initialize` / `dispose` | `Either<DiException, T>` / `TaskEither<DiException, T>` | Catch `UnavailableKeyException`, `ActivationException`, or `DisposeException` at the boundary into `Left` |
| `Scope` + `initialize` + `dispose` | `ReaderTaskEither<Scope, L, R>` bracket | `useScopeTask` initializes a `Scope`, runs a reader effect against it, and disposes it on `Right`, `Left`, or throw |
| `DiChoice<L, R>` (`DiLeft`, `DiRight`) | `Either<L, R>` (`Left`, `Right`) | Structurally isomorphic binary sum type for Selective combinators (`select`, `branch`) without throwing |
| `Dependency.cancellation()` (`CancelToken`) | `ReaderTaskEither<CancelToken, L, T>` environment | Directly composes with [`fp_cancel`'s `fpdart` interop](../../fp_cancel/doc/fpdart_interop.md) |
| `ScopeBase` / `ComponentNodeBase<A>` | Delegating OOP wrappers / decorators | Wraps any `Scope` (default runtime, `FakeScope`, or custom `fpdart` adapter) while keeping extension helpers and `fp_di_flutter` compatibility |

## 1. Bridging `Scope` lookups and lifecycle to `fpdart`

Because `Scope` in `package:fp_di/contract.dart` is an `abstract interface class`,
one extension serves the default runtime, `ScopeBase` wrappers, and test fakes
equally:

```dart
import 'package:fp_di/contract.dart';
import 'package:fpdart/fpdart.dart';

extension FpDartScope on Scope {
  /// Reads [key] as an [Option], returning [None] when absent.
  Option<T> getOption<T>({TypedIdentityKey<T>? key}) =>
      Option.fromNullable(maybeGet<T>(key: key));

  /// Reads [key] into [Either], capturing [UnavailableKeyException] or
  /// [DisposedScopeError] via [onError].
  Either<L, T> getEither<L, T>({
    TypedIdentityKey<T>? key,
    required L Function(Object error, StackTrace stack) onError,
  }) => Either.tryCatch(() => get<T>(key: key), onError);

  /// Initializes this scope inside a [TaskEither].
  TaskEither<L, Scope> initializeTask<L>({
    required L Function(Object error, StackTrace stack) onError,
  }) => TaskEither.tryCatch(() => initialize(), onError);

  /// Disposes this scope inside a [TaskEither].
  TaskEither<L, Unit> disposeTask<L>({
    bool ignoreHolds = false,
    required L Function(Object error, StackTrace stack) onError,
  }) => TaskEither.tryCatch(() async {
    await dispose(ignoreHolds: ignoreHolds);
    return unit;
  }, onError);
}

/// Brackets a [ReaderTaskEither] run with [Scope.initialize] and guaranteed
/// [Scope.dispose] cleanup (matching `Scope` ownership even on [Left]).
TaskEither<L, R> useScopeTask<L, R>(
  Scope Function() createScope,
  ReaderTaskEither<Scope, L, R> use, {
  required L Function(Object error, StackTrace stack) onLifecycleError,
}) => TaskEither<L, R>(() async {
  final scope = createScope();
  try {
    await scope.initialize();
    return await use.run(scope);
  } on Object catch (error, stack) {
    return Either<L, R>.left(onLifecycleError(error, stack));
  } finally {
    try {
      await scope.dispose();
    } on Object catch (_) {
      // Preserve primary initialization or execution outcome if dispose fails,
      // or log/combine failures according to your application policy.
    }
  }
});
```

## 2. Connecting `Either<L, R>` to Selective `DiChoice<L, R>`

`DiChoice<L, R>` is isomorphic to `fpdart`'s `Either<L, R>`. Converting `Either`
to `DiChoice` lets a `Dependency` skip unused branch effects (`select`, `branch`)
without throwing `Left` as an exception:

```dart
import 'package:fp_di/fp_di.dart';
import 'package:fpdart/fpdart.dart';

extension EitherToDiChoice<L, R> on Either<L, R> {
  /// Converts [Left] to [DiLeft] and [Right] to [DiRight].
  DiChoice<L, R> toDiChoice() => match(DiLeft.new, DiRight.new);
}

extension DiChoiceToEither<L, R> on DiChoice<L, R> {
  /// Converts [DiLeft] to [Either.left] and [DiRight] to [Either.right].
  Either<L, R> toEither() => switch (this) {
    DiLeft(:final value) => Either.left(value),
    DiRight(:final value) => Either.right(value),
  };
}

Component<Endpoint> endpointComponent(
  TypedIdentityKey<Either<ConfigError, String>> flagKey,
) =>
    Component<Endpoint>(
      dependency: Dependency.require<Either<ConfigError, String>>(key: flagKey)
          .map((either) => either.toDiChoice())
          .branch(
            // Runs and allocates only when flagKey holds Left(ConfigError).
            onLeft: Dependency.require<FallbackClient>().map(
              (errClient) => (err) => errClient.defaultEndpoint(err),
            ),
            // Runs and allocates only when flagKey holds Right(url).
            onRight: Dependency.require<HttpClient>().map(
              (http) => (url) => http.endpoint(url),
            ),
          ),
    );
```

## 3. Cooperative `TaskEither` cancellation inside `Dependency`

Because `Dependency.cancellation()` returns `fp_cancel`'s `CancelToken`
directly, you can bridge `TaskEither` steps using the `raceWith` / `toCancelTask`
helpers from [`fp_cancel/doc/fpdart_interop.md`](../../fp_cancel/doc/fpdart_interop.md).
To cancel activations from an external `fpdart` or controller source across a
whole scope tree, supply `cancelControllerFactory` to the root `Scope`:

```dart
import 'package:fp_di/fp_di.dart';
import 'package:fpdart/fpdart.dart';

Component<Session> sessionComponent(
  TaskEither<AuthError, Session> Function(CancelToken token) openSession,
) => Component<Session>(
  dependency: Dependency.cancellation().map((token) async {
    final result = await openSession(token).run();
    // Returning a Left fails activation cleanly and rolls back earlier leases.
    return result.getOrElse((err) => throw err);
  }, dispose: (session) => session.close()),
);

Scope createAppScope(Module module, CancelToken externalAbort) => Scope(
  module: module,
  cancelControllerFactory: ({parent}) => CancelSource(
    parent: parent == null ? externalAbort : (parent | externalAbort),
  ),
);
```

## 4. Pure contracts (`contract.dart`) and OOP decorators (`ScopeBase`)

Domain and session contracts should import `package:fp_di/contract.dart` instead
of `package:fp_di/fp_di.dart`. At the composition root or in tests, you can:

- Wrap a live `Scope` in a `ScopeBase` subclass (for logging, telemetry, or
  `fpdart` instrumentation) while keeping `FpDartScope` extensions and
  `fp_di_flutter` widgets (`ScopeProvider`, `ScopeBoundary`) unchanged.
- Implement `Scope` directly (`implements Scope`) backed by your own container or
  `fpdart` `IORef`/`Map` state, using the public `ScopeState(...)` and
  `NodeState(...)` constructors to expose immutable snapshots to `fp_di_flutter`.

## 5. Interoperability boundaries

- **`Dependency` and `Component` stay closed**: `Dependency` and `Component` are
  `final`/`sealed` so static `requires`, `conditionalRequires`, and
  `DiShapeGraph` remain sound before setup runs. Extend and decorate at the
  `Scope` / `ComponentNode` runtime boundary, not inside `Dependency` steps.
- **`Left` during `create` vs. `Either` as a value**: `Dependency` setup fails and
  rolls back only when a step throws (or when an external/disposal cancellation
  hits `checkpoint()`). If a component should treat `Left` as a valid active state
  rather than a failed activation, publish `Either<L, R>` as its value and
  branch downstream components with `toDiChoice().branch(...)`.
- **`Scope` implementations vs. `fp_di_fpdart`**: An alternative runtime such as
  [`packages/fp_di_fpdart`](../../fp_di_fpdart/README.md) can expose lookup,
  observation, and Flutter widget tree integration through `implements Scope`;
  however, adapting `Scope.child(module: fp_di.Module)` requires interpreting
  `fp_di`'s `Module` declarations because `fp_di_fpdart` intentionally stays
  independent of `fp_di` for comparison benchmarking.
