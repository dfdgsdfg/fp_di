## 0.8.1

- Hardened runtime lifecycle, selective/lazy activation, cancellation
  propagation, DevTools inspector serialization, and `TemporalScope` observation
  edge cases across the adversarial review fixes, with dedicated regression
  coverage.
- Extracted pure `ComponentNode`, `ComponentNodeBase`, `DisposeHold`, and
  `CancelControllerFactory` contracts into `src/model/` with strict
  unidirectional layer boundary checks, and expanded reusable
  `TemporalGenerator` atomic PBT actions under `test/support/`.
- Updated dependency to `fp_cancel: ^0.2.1`.

## 0.8.0

- Breaking (`fp_key` `^0.1.1` integration): replaced `DiKey<T>` and `DiKeyBase`
  with `TypedIdentityKey<T>` and `IdentityKey` from `package:fp_key`, and moved
  DI-specific key checks (`needsName`, `isUnreachable`) onto the
  `DiTypedIdentityKey<T>` extension.
- Added support for scoped, nominal, and value `IdentityKey` qualifiers on
  keys (`TypedIdentityKey<T>.named(...)`, `ValueIdentityKey`,
  `ObjectIdentityKey`, `UniqueIdentityKey`, `/`, `.typed<T>()`,
  `.scoped(...)`, `.under(...)`) and aligned
  `DiCollectionKey` / `DiSetKey` / `DiMapKey` / `DiMapEntryKey` with
  `TypedIdentityKey`.
- Updated `README.md`, `doc/`, `example/`, and `skills/` to use
  `TypedIdentityKey`, `IdentityKey`, and zero-cost `extension type` domain keys.
- Added `DiSetKey.key(key:)` / `DiMapKey.key(key:)` (with `String? get name`),
  closed `.under(...)` / `.scoped(...)` actions across `DiCollectionKey`,
  `DiMapEntryKey`, `Dependency`, `Component`, and `Module` (with `localOnly`
  and `where` filters), `DiIdentityKey.isUnder`, `Module.wherePrefix` /
  `withoutPrefix`, and fail-fast `ArgumentError` guards rejecting collection
  keys in plain-key read/override/lookup APIs.

## 0.7.1

- Fixed post-disposal memory retention in `LazyHolder`, `_RuntimeDisposeHold`,
  `_TemporalDisposeHold`, and `TemporalScope` (`_childSpec` and
  `_onTemporalViolation` closures), with a 7-pattern `notGced` regression suite.
- Optimized lookup and activation hot paths with `@pragma('vm:prefer-inline')`
  and `@pragma('vm:never-inline')` fast/cold splits across `Scope.get` /
  `maybeGet`, `_RuntimeScope.resolve`, `DiKey` equality/hashing (with
  `identical` short-circuit), `RuntimeFaults` release DCE,
  `RuntimeActivation.checkpoint` / `_readOf`, and `dependency_runner` async
  helpers.
- Updated dependencies to `temporal_prop_core: ^0.1.2` and dev dependency
  `temporal_prop: ^0.1.4`.

## 0.7.0

- Added pure-Dart temporal contract entrypoint `package:fp_di/temporal.dart`
  (`temporal_prop_core: ^0.1.1`), exporting `ScopeTemporalEvent`,
  `DiTemporalSnapshot`, `DiTemporalSpec`, `DiTemporalSpecifiable`,
  `DiTemporalSpecs`, `DiTemporalSpecLift.liftTo`, and `show`-restricted contract
  types from `package:temporal_prop_core/contract.dart` with zero runtime
  monitors or top-level helpers.
- Added isolated test/debug observer entrypoint `package:fp_di/testing.dart`
  providing `TemporalScope extends ScopeBase` (`TemporalScope(...)`,
  `TemporalScope.attachHost`, and release-AOT tree-shakeable
  `TemporalScope.wrap`), `TemporalMonitor`, `TemporalTestZone`, and
  `TemporalZoneSession`.
- Hardened `DiTemporalSpecs.lifecycle()` (`holdsCloseBeforeDisposed` handling
  ancestor `dispose(ignoreHolds: true)` via `IgnoredHoldsException`),
  `DiTemporalSpecs.nodeActiveRequiresKey()` (`NodePhase.deactivating` publisher
  release lifetime), and `TemporalScope.dispose()` violation isolation, verified
  with release AOT tree-shaking tests, `ModelChecker`, and stateful PBT.

## 0.6.0

- Added pure contract entrypoint `package:fp_di/contract.dart` (re-exporting
  `package:fp_cancel/contract.dart`, pure declaration/state/error types, and
  interface views of `Scope`, `ComponentNode<A>`, and `DisposeHold`).
- Converted `Scope`, `ComponentNode<A>`, and `DisposeHold` to
  `abstract interface class` types while preserving `Scope(...)` factory
  compatibility.
- Added OOP delegating bases `ScopeBase` and `ComponentNodeBase<A>`, plus
  public `ScopeState` and `NodeState` factory constructors.
- Added [`doc/fpdart_interop.md`](doc/fpdart_interop.md) documenting `fpdart`
  adapters over `package:fp_di/contract.dart`, `ScopeBase`, `DiChoice`, and
  `CancelToken`.

## 0.5.0

- Breaking (`fp_cancel` `^0.2.0` integration): `fp_di` now depends on and
  re-exports `package:fp_cancel/fp_cancel.dart` (using
  `package:fp_cancel/contract.dart` at internal model/context boundaries).
  `Dependency.cancellation()` returns `Dependency<CancelToken>`, replacing
  `CancellationToken` and `CancellationController` with `CancelToken`
  (`CancelToken.never`), `CancelController`, and `CancelSource`.
- Extensible cancellation controllers: added `CancelControllerFactory` and
  `Scope(cancelControllerFactory: ...)` so applications can plug in custom
  `CancelController` or `CancelControllerBase` implementations (or custom
  `onListenerError` routing). Episodes and `Dependency.lazy()` creations dispose
  their `CancelController` once upon exit, failure rollback, or branch parking.
- Selective Applicative combinators: added `DiChoice<L, R>`, `DiLeft<L, R>`,
  and `DiRight<L, R>`, along with `select`, `branch`, `choose`, `when`, and
  `orElse` extensions on `Dependency`. Static `Under` (`requires`) and `Over`
  (`conditionalRequires`, `conditionalCollectionKeys`) gating tracks conditional
  reads, isolates unchosen-branch mutations (`coreTargetChanged`), rolls back
  activation prefixes in reverse order before parking in `NodePhase.waiting`
  (`dynamicWaitTarget`), and captures conditional snapshots inside
  `Dependency.lazy()`.
- Breaking (`package:fp_di/tooling.dart`): `DiShapeEdgeKind` adds
  `conditionalRequire` and `conditionalCollection` (with per-`(from, to, key)`
  precedence `require > conditionalRequire > optional` and
  `collection > conditionalCollection > optionalCollection`). `DiShapeGraph`
  adds optional `conditionalRequires` and `conditionalCollections` JSON arrays
  (omitted when empty) and dashed Mermaid edge rendering.
- Performance & encapsulation: activation cancellation controllers allocate
  lazily only when `Dependency.cancellation()` or `Dependency.lazy()` is
  requested, and `Dependency.cancellation()` / `Dependency.lazy()` expose a
  read-only `CancelToken` view (`controller.token`).
- Documentation & Skills: added Selective documentation to `README.md` and
  `doc/dependency.md`, added runnable `example/selective.dart`, and updated
  bundled Agent Skills (`skills/fp-di-architecture`, `skills/fp-di-lifecycle`).

## 0.4.0

- Breaking: `Module.replacing<T>` now requires `DiKey<T>` and `Component<T>`,
  and `Module.without<T>` now requires `DiKey<T>`. Collection keys fail at
  compile time, and explicit `replacing<T>` calls check that the key and the
  component share the same type.
- Performance: `.zip(...).mapN(...)` and `Dependency2`–`Dependency8` now omit
  intermediate record allocations at runtime. Synchronous dependency steps
  execute directly via `FutureOr`, and scope lookup hot paths avoid
  redundant allocations.
- Documentation: added the zero-cost opaque `extension type` wrapper pattern for
  typed `DiMapKey` entry ids in `doc/keys.md`.
- Bundled Dart `package:skills` Agent Skills (`skills/fp-di-architecture`,
  `skills/fp-di-lifecycle`).

## 0.3.0

- Breaking: `ShapeGraph`, `ShapeEdge`, and `ShapeEdgeKind` in
  `package:fp_di/tooling.dart` are renamed to `DiShapeGraph`, `DiShapeEdge`,
  and `DiShapeEdgeKind`.
- Breaking: `fp_di.shape` JSON schema is bumped to `version` 2: top-level
  `members` is renamed to `nodes` and per-node `index` is renamed to `id`.
- Breaking (debug builds only): the DevTools inspector is off by default. Set
  `Scope.debugInspector = true` before the first root scope to serve it. A
  release build never serves the inspector.
- When several members fail in one `initialize`, the rollback failures of the
  other failed members now follow those of the rethrown member in declaration
  order. Before, they followed the order in which the members failed.
- Fix: a mutation that reaches its own root again through a mutation of
  another root, as in root A, then root B, then root A, now fails at once with
  `ReentrantMutationError`. Before, it waited for itself and never completed.
- `Scope.initialize` of a disposed scope now returns a future that fails with
  `DisposedScopeError`. Before, the call threw synchronously.
- Fix: `DiKey.isUnreachable` now tests the type against `Future` and
  `FutureOr` of `dart:async`. Before, it compared the type name, so it
  rejected a class of the application called `Future`, and it missed a
  minified `Future` under dart2js.
- Breaking: a key without a name of `RegExp` or `RegExp?` is now rejected,
  like a key of the other core value types.
- `ScopeState.changedSince` and collection reads (`Dependency.requireSet`,
  `maybeSet`, `requireMap`, `maybeMap`) now return unmodifiable collections.
- Internal: the runtime keeps a failure as a cause value until the public
  error is made. The public exceptions and their fields do not change.

## 0.2.1

- Performance: `Scope.initialize`, `Module.requires`, and `Module.reads` find
  the member that publishes a key with an index, and a scope teardown checks
  only the nodes that a finished release read. A chain of 16000 members
  initialized in about 0.6 s and disposed in about 4.9 s (AOT); it now takes
  about 0.1 s and 0.04 s.
- Documentation: the example `drain_scope.dart` separates what a logout must
  finish from what it may drop, with a scope for the database of a session,
  a hold for work outside the graph, and a time limit.

## 0.2.0

- Breaking: `Scope.dispose` waits for the holds of the disposal. A consumer
  outside the runtime takes a hold with `Scope.disposeHold(debugLabel:)` and
  closes it with `DisposeHold.close()`. While a hold of the scope or of a
  descendant is open, the scope stays in `disposeRequested`: the lookups
  answer, no node starts an activation, and the disposal mutation waits
  outside the queue. `dispose(ignoreHolds: true)` does not wait, and reports
  an `IgnoredHoldsException` to `Scope.errors` when it ignores open holds.
  Without a hold, a disposal starts at once, as before.
- Added `Scope.openHolds` and `HoldState`. `describe` and the `SlowMutation`
  of a root with `onSlowMutation` name the holds that a disposal waits for,
  with the operation `Scope.dispose (waiting for holds)` and the new field
  `SlowMutation.holds`.
- Breaking: `Lazy.force()` fails with `DisposedLazyException` once the
  disposal of its owner is requested. A creation in flight continues, and the
  release awaits it.
- Breaking: `Scope.addListener` adds a listener in `disposeRequested`, and
  throws only once the disposal mutation starts.
- The DevTools inspector lists the labels of the open holds of each scope in
  `holds` of the `state` answer.
- Documentation: a guide for readers who know Riverpod,
  `doc/from_riverpod.md`. It maps providers, `Ref`, and `ProviderContainer`
  to `fp_di`, and the API reference shows it as the category Coming from
  Riverpod.
- Documentation: the get_it guide names `ScopeBuilder` of `fp_di_flutter`
  for the scope of a widget subtree.

## 0.1.0

- Initial release.
- Experimental: a debug build serves an inspector to Dart DevTools, with no
  call in the app. The DevTools extension that shows it is not in this
  package; build it from `packages/fp_di_devtools` in the repository.
  The service extensions list the live roots, the state tree of a root, the
  details of a node with the cause of an unavailable key, and the shape graph
  of a scope. After the extension listens, it posts transitions, errors, and
  slow mutations. A build without assertions registers nothing.
