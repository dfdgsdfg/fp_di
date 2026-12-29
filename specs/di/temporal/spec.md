---
type: spec
title: "DI Temporal Contracts — Specification"
description: "Contract-only temporal_prop_core integration in package:fp_di/temporal.dart, types-only DiTemporalSpecs and liftTo contracts, isolated package:fp_di/testing.dart TemporalScope observer, and release AOT tree-shaking."
tags: [di, temporal, contract, verification]
---

# DI Temporal Contracts — Specification

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`fp_di` promotes temporal contracts as pure-Dart declarations in `package:fp_di/temporal.dart` by importing only `package:temporal_prop_core/contract.dart` (types re-exported via `show`), while isolating all live `TemporalMonitor`, `TemporalTestZone`, and `TemporalRegistry` observation into `package:fp_di/testing.dart` via `TemporalScope extends ScopeBase`. Core runtime libraries (`package:fp_di/fp_di.dart` and `package:fp_di/contract.dart`) declare zero temporal imports or fields, and release AOT builds strip unreferenced formula ASTs and `TemporalScope.wrap` guards completely.

This specification satisfies [the DI temporal requirements](requirements.md), records design decisions in [the decision log](log.md), and aligns directly with [the signal temporal specification](../../signal/temporal/spec.md), [the DI architecture](../architecture/spec.md), [the DI runtime lifecycle](../lifecycle/spec.md), [the temporal architecture](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/architecture/spec.md), [the temporal runtime monitor](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/monitor/spec.md), and [the spec-to-model bridge](../https://github.com/dfdgsdfg/temporal_prop/blob/main/specs/temporal/bridge/spec.md).

## Context & Boundaries

C4 component view within a **host Dart or Flutter isolate**:

```mermaid
flowchart LR
  subgraph TempCore["package:temporal_prop_core (Zero Runtime Deps)"]
    TCContract["contract.dart (TemporalSpec, TemporalSnapshot, Expr AST)"]
    TCRuntime["runtime.dart (TemporalMonitor, TemporalTestZone, TemporalRegistry)"]
  end

  subgraph ProdBoundary["fp_di Production Libraries"]
    DiCore["fp_di.dart & contract.dart (Scope, ScopeBase, Module)"]
    DiTemp["fp_di/temporal.dart (DiTemporalSpec, DiTemporalSpecs, ScopeTemporalEvent)"]
    DiCore -->|"zero temporal imports"| DiCore
    DiTemp -->|"extends DI values"| DiCore
  end

  subgraph TestBoundary["Isolated Test & Verification Libraries"]
    DiTest["fp_di/testing.dart (TemporalScope extends ScopeBase)"]
    DiFlutter["fp_di_flutter (ScopeProvider, ScopeBoundary)"]
    Harness["temporal_prop & temporal_prop_flutter"]
  end

  DiTemp -->|"imports contracts only (show types)"| TCContract
  DiTest -->|"wraps Scope via ScopeBase"| DiCore
  DiTest -->|"consumes DI specs"| DiTemp
  DiTest -->|"feeds TemporalMonitor"| TCRuntime
  DiFlutter -->|"mounts caller Scope or TemporalScope"| DiCore
  Harness -->|"PBT, ModelChecker, widgetPropertyTest"| DiTest
```

### Package & Import Boundaries

| Surface | Allowed Dependencies | Forbidden Dependencies | Production Cost |
|---|---|---|---|
| `packages/fp_di/lib/fp_di.dart` & [contract.dart](../../../packages/fp_di/lib/contract.dart) | `fp_cancel` | `temporal_prop_core`, `temporal_prop`, `flutter` | Zero temporal imports or fields |
| `packages/fp_di/lib/src/{model,core,runtime}/` | `fp_cancel` (`dart:async` in `runtime/`) | `temporal_prop_core` (contract or runtime) | Zero temporal imports or fields |
| `packages/fp_di/lib/temporal.dart` | [fp_di/contract.dart](../../../packages/fp_di/lib/contract.dart), [temporal_prop_core/contract.dart](https://github.com/dfdgsdfg/temporal_prop/blob/main/packages/temporal_prop_core/lib/contract.dart) (`show` types only) | `temporal_prop_core/runtime.dart`, `temporal_prop`, `temporal_prop_flutter`, `flutter` | Zero runtime monitors or timers |
| `packages/fp_di/lib/testing.dart` | [fp_di/fp_di.dart](../../../packages/fp_di/lib/fp_di.dart) (`ScopeBase`), `fp_di/temporal.dart`, [temporal_prop_core/runtime.dart](https://github.com/dfdgsdfg/temporal_prop/blob/main/packages/temporal_prop_core/lib/runtime.dart) | Importing into production `fp_di` barrels | Test/dev use only (`TemporalScope.wrap` strips in release) |

**pub.dev Release Precondition**: `temporal_prop_core` (`0.1.1`) is published on pub.dev, satisfying the `temporal_prop_core: ^0.1.1` dependency before releasing `fp_di` (`0.7.0`). Local workspace overrides continue resolving sibling packages during development.

## Constraints & Solution Strategy

1. **Contract-Only Production Isolation & Types-Only Re-Exports**:
   - `package:fp_di/temporal.dart` **MUST** import only `package:fp_di/contract.dart` and `package:temporal_prop_core/contract.dart` and **MUST NOT** import `runtime.dart`, `temporal_prop`, or `temporal_prop_flutter`.
   - Because `temporal_prop_core/contract.dart` exports top-level helper functions (such as `prop` and `allHold`), `temporal.dart` **MUST** re-export only explicit type symbols via `show` (`TemporalSpec`, `TemporalSnapshot`, `TemporalStepKind`, `TemporalTransitionStatus`, `TemporalFormulaScope`, `TemporalExpr`, `TemporalProperty`, `SnapshotProperty`, `TemporalViolation`), preserving a types-only public namespace with zero top-level functions or variables (`liftTo` / `TemporalSpec.contramap` preserves `widget` and `asyncEnv` snapshots automatically).
2. **Release AOT Tree-Shaking Guarantee**:
   - `Scope`, `_Runtime`, and core DI constructors **MUST NOT** accept temporal spec parameters or store temporal monitor fields.
   - `TemporalScope(...)` and `TemporalScope.attachHost(...)` live in `package:fp_di/testing.dart` for tests. For hosts wanting optional debug observation on a composition root, `@pragma('vm:prefer-inline') static Scope wrap(Scope delegate, {required DiTemporalSpec Function() spec, ...})` returns `delegate` untouched outside `assert(...)` and allocates no wrapper or spec closure in release AOT builds (allowing Dart TFA to strip `TemporalScope`, `TemporalMonitor`, `TemporalRegistry`, and formula strings).
3. **3-Channel DI Ergonomic Facade & 5-Channel Lifting**:
   - `DiTemporalSpec` binds `<ScopeState, DiException, ScopeTemporalEvent, Never, Never>` so DI users never repeat `Never, Never`, while `DiTemporalSpecLift.liftTo<S2, N2, E2, ExtE2, ExtN2>` projects DI specs cleanly onto 5-channel `ViewModel` or `StateMachine` host specs via `TemporalSpec.contramap`.
4. **Zero `_Runtime` Instrumentation & `TemporalViolation` Isolation**:
   - `TemporalScope` extends `ScopeBase` and observes strictly through the public `Scope` boundary (`state`, `revision`, `addListener`, `errors`, `initialize`, `dispose`, `disposeHold`, `child`).
   - `_RuntimeChangeBroadcaster` catches synchronous exceptions from listeners, emits `DiListenerException` on `Scope.errors`, and detaches the throwing listener. `TemporalScope` **MUST** catch `TemporalViolation` inside its `addListener` and `errors` callbacks before control returns to `_RuntimeChangeBroadcaster` and **MUST NEVER** pass `TemporalViolation` to `monitor.onFailure`.

## Building Blocks

### 1. Planned File Layout

| File | Role |
|---|---|
| `packages/fp_di/pubspec.yaml` | Add `dependencies: { temporal_prop_core: ^0.1.1 }` |
| `packages/fp_di/lib/temporal.dart` | Pure contract-only barrel: `show`-restricted type re-exports from `temporal_prop_core/contract.dart`, `ScopeTemporalEvent`, `DiTemporalSnapshot`, `DiTemporalSpec`, `DiTemporalSpecifiable`, `DiTemporalSpecs`, `DiTemporalSpecLift` |
| `packages/fp_di/lib/src/temporal/scope_temporal_event.dart` | Immutable sealed `ScopeTemporalEvent` ADT |
| `packages/fp_di/lib/src/temporal/di_temporal_spec.dart` | `DiTemporalSnapshot`, `DiTemporalSpec`, `DiTemporalSpecifiable`, `DiTemporalSpecs`, `DiTemporalSpecLift` |
| `packages/fp_di/lib/testing.dart` | Test/debug runtime barrel: `TemporalScope` (`src/testing/temporal_scope.dart`) plus re-exported `TemporalMonitor`, `TemporalTestZone`, `TemporalViolation` |
| `packages/fp_di/lib/src/testing/temporal_scope.dart` | `TemporalScope extends ScopeBase` and private `_TemporalDisposeHold` |

### 2. Event Model (`ScopeTemporalEvent`)

`ScopeTemporalEvent` is an immutable `sealed class` with structural value equality (`==` and `hashCode`) so formula predicates, `ModelChecker` states, and shrunken traces compare by value:

| Variant | Fields | Recorded When |
|---|---|---|
| `ScopeInitializeRequested` | — | `TemporalScope.initialize()` starts before delegating |
| `ScopeInitialized` | — | `delegate.initialize()` completes without throwing |
| `ScopeInitializeFailed` | `Object error` | `delegate.initialize()` throws an exception or error |
| `ScopeTransitioned` | `int revision`, `List<(NodeState?, NodeState?)> changed` | `delegate.addListener` fires with `next.changedSince(prev)` |
| `ScopeHoldOpened` | `String? debugLabel`, `int openHoldCount` | `TemporalScope.disposeHold` returns a tracked hold |
| `ScopeHoldClosed` | `String? debugLabel`, `int openHoldCount` | The first `close()` runs on a tracked hold |
| `ScopeDisposalRequested` | `bool ignoreHolds` | `TemporalScope.dispose()` starts before delegating |
| `ScopeDisposed` | — | `delegate.dispose()` settles inside `finally` before detach |
| `ScopeChildCreated` | `String? moduleLabel` | `TemporalScope.child()` creates a child scope |

### 3. Types-Only Contracts, Namespace, and Lifting (`di_temporal_spec.dart`)

- **Type Aliases & Capability Interface**:
  - `typedef DiTemporalSnapshot = TemporalSnapshot<ScopeState, DiException, ScopeTemporalEvent, Never, Never>;`
  - `typedef DiTemporalSpec = TemporalSpec<ScopeState, DiException, ScopeTemporalEvent, Never, Never>;`
  - `abstract interface class DiTemporalSpecifiable { DiTemporalSpec? get temporalSpec; }`
- **Types-Only Factory Namespace (`abstract final class DiTemporalSpecs`)**:
  - Core mirrors matching `TemporalSpec`: `empty`, `all`, `invariant`, `never`, `transition`, `always`, `leadsTo`, and `eventually` accept `DiTemporalSnapshot` predicates (matching `TemporalSpec`, since DI specs inspect `ScopeState`, `DiException`, and `ScopeTemporalEvent`).
  - DI lifecycle and graph combinators:
    - `static DiTemporalSpec lifecycle({int? disposalWithinSteps, Duration? disposalWithin, bool allowDispose = false, String? debugLabel, int? maxTraceHistory})`
    - `static DiTemporalSpec nodeActiveRequiresKey(IdentityKey dependentKey, IdentityKey publisherKey, {bool includeChildren = false, String? name, String? debugLabel})`
    - `static DiTemporalSpec nodesMutuallyExclusive(IdentityKey leftKey, IdentityKey rightKey, {bool includeChildren = false, String? name, String? debugLabel})`
    - `static DiTemporalSpec nodeEventuallyActive(IdentityKey key, {bool includeChildren = false, int? withinSteps, Duration? within, bool allowDispose = false, String? name, String? debugLabel})`
    - `static DiTemporalSpec scopeEventuallyDisposed({int? withinSteps, Duration? within, bool allowDispose = false, String? name, String? debugLabel})`
  - **Tree Traversal Scope**: `noActivationAfterDisposed` and `commitsMonotonic` traverse the entire `ScopeState` tree (`nodeStates` plus recursive `childStates`), whereas `nodeActiveRequiresKey`, `nodesMutuallyExclusive`, and `nodeEventuallyActive` inspect `state.nodeStates` by default and traverse `childStates` recursively when `includeChildren` is `true`.
  - **Publisher Release Lifetime**: `nodeActiveRequiresKey` treats `NodePhase.active` and `NodePhase.deactivating` as alive for `publisherKey` because a publisher retains its value until dependents finish releasing.
- **Contravariant Lifting (`extension DiTemporalSpecLift on DiTemporalSpec`)**:
  - `TemporalSpec<S2, N2, E2, ExtE2, ExtN2> liftTo<S2, N2, E2, ExtE2, ExtN2>({ScopeState? Function(S2 state)? state, DiException? Function(N2 notification)? notification, ScopeTemporalEvent? Function(E2 event)? event, String? debugLabel})` delegating to `contramap<S2, N2, E2, ExtE2, ExtN2>`.

#### Built-In `DiTemporalSpecs.lifecycle()` Properties

| Property Name | Kind | Formal Evaluation Contract |
|---|---|---|
| `disposalMonotonic` | Safety | Once `s.state?.phase == ScopePhase.disposed`, `s.state?.phase` **MUST** remain `ScopePhase.disposed` on all subsequent steps |
| `noActivationAfterDisposed` | Safety | Whenever `s.state?.phase == ScopePhase.disposed`, `s.state!.childStates` **MUST** be empty and no node across the `ScopeState` tree (`nodeStates` plus recursive `childStates`) **MAY** have `NodePhase.active` or `NodePhase.activating` |
| `commitsMonotonic` | Safety | For any node ID present across the `ScopeState` tree (`nodeStates` plus recursive `childStates`) in both `s.prevState` and `s.state`, `node.commits >= prevNode.commits` **MUST** hold |
| `disposalEventuallyCompletes` | Liveness | `leadsTo` from `s.event is ScopeDisposalRequested || s.state?.phase == ScopePhase.disposeRequested` to `s.state?.phase == ScopePhase.disposed` using `(disposalWithinSteps, disposalWithin, allowDispose)` |
| `holdsCloseBeforeDisposed` | Past-Time Safety | Built with `t.once` and `t.since`: `holdOpen = t.since(t.prop((x) => !(x.event is ScopeHoldClosed && (x.event as ScopeHoldClosed).openHoldCount == 0)), t.prop((x) => x.event is ScopeHoldOpened))`; whenever `s.event is ScopeDisposed` and not `t.once((x) => x.event == const ScopeDisposalRequested(true) || x.notification is IgnoredHoldsException)`, `holdOpen` **MUST** be `false` |

### 4. Test & Debug Observer (`TemporalScope` in `testing.dart`)

```dart
final class TemporalScope extends ScopeBase {
  TemporalScope(
    super.delegate, {
    required DiTemporalSpec spec,
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
    bool captureInitial = true,
  });

  static TemporalScope? attachHost(
    DiTemporalSpecifiable host,
    Scope delegate, {
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
    bool captureInitial = true,
  });

  @pragma('vm:prefer-inline')
  static Scope wrap(
    Scope delegate, {
    required DiTemporalSpec Function() spec,
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
  });

  TemporalMonitor<ScopeState, DiException, ScopeTemporalEvent, Never, Never>
  get monitor;

  void checkQuiescence();
}
```

`TemporalScope` maps live `Scope` observations onto `DiTemporalSnapshot` (`TemporalSnapshot<ScopeState, DiException, ScopeTemporalEvent, Never, Never>`) channels:

| Channel | Type | Source in `TemporalScope` |
|---|---|---|
| `prevState` / `state` | `ScopeState?` | Captured `delegate.state` on create, transition, init, and dispose |
| `event` | `ScopeTemporalEvent?` | Lifecycle events recorded on init, listener diff, hold, child, and dispose |
| `notification` | `DiException?` | Emissions from `delegate.errors` via `monitor.onNotification(exception)` |
| `status` | `TemporalTransitionStatus` | `init` initially, `busy` during `initialize`/`dispose`, `idle` on completion, `failure` on error |
| `failure` | `Object?` | Synchronous or async errors thrown by `delegate.initialize()` / `delegate.dispose()` via `monitor.onFailure(error)` |
| `disposed` | `bool` | Set by `monitor.onDispose()` at end of `dispose()` |
| `externalEvent` / `externalNotification` | `Never` | Unused by DI scopes |

## Runtime Behavior

### Release AOT `wrap` Stripping vs Active `TemporalScope` Observation

```mermaid
sequenceDiagram
  participant Caller as Caller or Test
  participant Zone as TemporalTestZone
  participant TScope as TemporalScope
  participant Delegate as Delegate Scope
  participant Mon as TemporalMonitor

  alt Release AOT build via TemporalScope.wrap
    Caller->>TScope: TemporalScope.wrap(delegate, spec: ...)
    Note over TScope,Mon: Assert stripped - returns raw delegate, spec and TemporalMonitor eliminated
    TScope-->>Caller: delegate
    Caller->>Delegate: initialize() / disposeHold() / dispose()
  else Active monitoring via TemporalScope(...) or wrap inside active assert
    Caller->>Zone: TemporalTestZone.capture(...)
    Caller->>TScope: TemporalScope(delegate, spec: spec)
    TScope->>Mon: spec.createMonitor() (registers in Zone) & onCreate(delegate.state)
    TScope->>Delegate: addListener(...) & errors.listen(...)
    Caller->>TScope: initialize()
    TScope->>Mon: onEvent(ScopeInitializeRequested) & onTransitionStatus(busy)
    TScope->>Delegate: initialize()
    Delegate-->>TScope: listener callback (prev -> next)
    TScope->>Mon: onStateChange(next, event: ScopeTransitioned(rev, diff))
    opt TemporalViolation raised inside listener or errors callback
      Note over TScope: Caught locally before returning to Delegate broadcaster
      TScope->>Zone: route violation (capture / onTemporalViolation / Zone error)
    end
    Delegate-->>TScope: initialized
    TScope->>Mon: onStateChange(delegate.state, event: ScopeInitialized) & status idle
    TScope-->>Caller: this
    Caller->>TScope: disposeHold()
    TScope->>Delegate: disposeHold()
    TScope->>Mon: onEvent(ScopeHoldOpened(label, count))
    Caller->>TScope: hold.close()
    TScope->>Mon: onEvent(ScopeHoldClosed(label, count))
    Caller->>TScope: dispose()
    TScope->>Mon: onEvent(ScopeDisposalRequested(ignoreHolds)) & status busy
    TScope->>Delegate: dispose()
    TScope->>Mon: onStateChange(delegate.state, event: ScopeDisposed) & onDispose()
  end
```

### Detailed Execution Rules

1. **Construction, Initialization Failure Cleanup, & `TemporalTestZone` Registration**:
   - `TemporalScope(...)` creates `_monitor = spec.createMonitor(name: name ?? spec.debugLabel ?? 'Scope')`, which automatically registers into `TemporalTestZone.current` inside `TemporalMonitor`'s constructor (matching `SignalTemporalObserver`, without requiring `TemporalRegistry` lookups in tests).
   - Inside one rollback block, if `captureInitial` is `true` calls `_monitor.onCreate(initialState: delegate.state)` and stores `_lastState = delegate.state`, then subscribes `_onDelegateChanged` to `delegate.addListener` and `_onDelegateError` to `delegate.errors` (with `cancelOnError: false`). If `_monitor.onCreate(...)` (including an initial-state `TemporalViolation`), `addListener`, or `errors.listen` throws, the constructor unwinds any registered listener or subscription and calls `_monitor.disposeMonitor()` before rethrowing so no orphaned monitor or `within` timer leaks into `TemporalTestZone`.
   - `TemporalScope.wrap(...)` evaluates `if (TemporalRegistry.enabled)` inside an `assert(...)` block and returns `delegate` untouched in release builds or when `TemporalRegistry.enabled` is `false`.
2. **`initialize()`**:
   - Guards against calls after `TemporalScope` disposal; emits `ScopeInitializeRequested` and `TemporalTransitionStatus.busy`.
   - Awaits `delegate.initialize()`.
   - On success: updates `_lastState = delegate.state`, emits `monitor.onStateChange(delegate.state, event: const ScopeInitialized())`, and sets `TemporalTransitionStatus.idle`.
   - On error (`!is TemporalViolation`): emits `monitor.onFailure(error)` and `monitor.onStateChange(delegate.state, event: ScopeInitializeFailed(error))`, sets `TemporalTransitionStatus.failure`, and rethrows `error`.
   - Returns `this` to preserve `ScopeBase` wrapper identity.
3. **`delegate.addListener` & `delegate.errors` Handlers (`TemporalViolation` Isolation & Indirect Child Disposal)**:
   - Inside `_onDelegateChanged`: reads `final next = delegate.state`, computes `final diff = next.changedSince(_lastState)`, updates `_lastState = next`, and invokes `monitor.onStateChange(next, event: ScopeTransitioned(delegate.revision, diff))`. If `next.phase == ScopePhase.disposed && !_inExplicitDispose && !_observerDisposed`, calls `_finalizeObserver()` so child scopes torn down indirectly via parent `Scope.dispose()` finalize their monitor and release subscriptions idempotently; explicit `TemporalScope.dispose()` leaves `_inExplicitDispose == true` so `_finalizeObserver()` waits until `dispose()`'s `finally` block.
   - Inside `_onDelegateError`: invokes `monitor.onNotification(exception)`.
   - Both handlers wrap monitor recording in `try { ... } on TemporalViolation catch (violation, stackTrace) { ... }`:
     - When `TemporalTestZone.current` captures violations (`throwOnViolation == false`), `TemporalMonitor` records the violation cleanly without throwing out of the callback.
     - Otherwise, `TemporalScope` invokes `_onTemporalViolation(violation, stackTrace)` when provided, or forwards to `Zone.current.handleUncaughtError(violation, stackTrace)`.
     - Control returns cleanly to `_RuntimeChangeBroadcaster` so the broadcaster **MUST NOT** emit `DiListenerException` or detach the temporal listener.
4. **`disposeHold({debugLabel})`**:
   - Calls `final inner = delegate.disposeHold(debugLabel: debugLabel);`, increments `_openHoldCount`, records `monitor.onEvent(ScopeHoldOpened(debugLabel, _openHoldCount))`, and returns a `_TemporalDisposeHold` handle whose `close()` is idempotent: on the first close it decrements `--_openHoldCount`, records `ScopeHoldClosed(debugLabel, _openHoldCount)`, and then calls `inner.close()` so any disposal woken by closing the last hold observes `openHoldCount == 0` beforehand.
   - When `TemporalScope.wrap` returned raw `delegate` (release builds or disabled registry), zero hold wrapper allocates.
5. **`child({module})`**:
   - Delegates to `final rawChild = delegate.child(module: module);` and emits `monitor.onEvent(ScopeChildCreated(module?.toString()))`.
   - If `_childSpec != null`, calls `_childSpec(rawChild)`: when non-null, returns a child `TemporalScope` propagating `_childSpec` and `_onTemporalViolation`.
6. **`dispose({ignoreHolds})`, `_finalizeObserver()`, & `checkQuiescence()`**:
   - `checkQuiescence()` delegates to `_monitor.checkQuiescence()`.
   - `dispose({ignoreHolds})` sets `_inExplicitDispose = true` (when `!_observerDisposed`), records `ScopeDisposalRequested(ignoreHolds)` and `TemporalTransitionStatus.busy`, awaits `delegate.dispose(ignoreHolds: ignoreHolds)` while tracking `hasPendingError`, records `monitor.onFailure(error)` on non-violation exceptions, and in `finally` clears `_inExplicitDispose = false` and runs `_finalizeObserver(preservePendingError: hasPendingError)` after `delegate.dispose()` settles (ensuring any `DisposeException` records `monitor.onFailure(error)` before `monitor.onDispose()`).
   - `_finalizeObserver({bool preservePendingError = false})` is idempotent on `_observerDisposed`: sets `_observerDisposed = true`, removes `_onDelegateChanged`, cancels the `errors` subscription, records `monitor.onStateChange(delegate.state, event: const ScopeDisposed())` if not already emitted, and invokes `monitor.onDispose()` (which runs liveness obligation checks and cancels `within` deadline timers). Inside `TemporalTestZone.capture` (`throwOnViolation == false`), `onDispose()` records violations without masking `DisposeException`. When `preservePendingError` is `true`, any `TemporalViolation` raised by `onDispose()` routes to `_onTemporalViolation` when provided or to `Zone.current.handleUncaughtError`, ensuring a pending `DisposeException` is never masked by `finally`; when `preservePendingError` is `false`, `TemporalViolation` surfaces directly from `dispose()`. Both explicit `TemporalScope.dispose()` (via `finally`) and parent-initiated indirect child disposal (via `_onDelegateChanged` when `!_inExplicitDispose`) share this finalizer.

## Verification

### <a id="v-t-di-tmp-001"></a>V-T-DI-TMP-001 — Pure Contract Entrypoint & Zero Monitor Allocation

- Verifies: `R-US-DI-TMP-001`, `R-UC-DI-TMP-001`, `R-UC-DI-TMP-002`
- Method: Pure-Dart unit test importing `package:fp_di/temporal.dart` verifying that `show`-listed `temporal_prop_core/contract.dart` types are exported with zero top-level functions or variables, `TemporalMonitor` and `TemporalRegistry` are absent, `ScopeTemporalEvent` structural equality passes, and `DiTemporalSpec` construction allocates zero monitors or active timers.
- Evidence: [temporal_contract_test.dart](../../../packages/fp_di/test/temporal/temporal_contract_test.dart) (`V-T-DI-TMP-001` group)

### <a id="v-t-di-tmp-002"></a>V-T-DI-TMP-002 — `DiTemporalSpecs` Algebra & 5-Channel `liftTo`

- Verifies: `R-US-DI-TMP-001`, `R-UC-DI-TMP-002`
- Method: Pure-Dart unit test driving synthetic and live `ScopeState` / `ScopeTemporalEvent` traces against `DiTemporalSpecs` factories (`lifecycle`, `invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`, `nodeActiveRequiresKey`, `nodesMutuallyExclusive`, `nodeEventuallyActive`, `scopeEventuallyDisposed`), composition operators (`+`, `TemporalSpec.all`, `without`, `where`, `overriddenBy`), and `DiTemporalSpecLift.liftTo<S2, N2, E2, ExtE2, ExtN2>` across conforming and failing cases.
- Evidence: [temporal_contract_test.dart](../../../packages/fp_di/test/temporal/temporal_contract_test.dart) (`V-T-DI-TMP-002` group)

### <a id="v-t-di-tmp-003"></a>V-T-DI-TMP-003 — `TemporalScope`, `attachHost`, and Zero-Cost `wrap`

- Verifies: `R-US-DI-TMP-002`, `R-UC-DI-TMP-003`
- Method: Pure-Dart unit test verifying `TemporalScope`, `TemporalScope.attachHost`, and `TemporalScope.wrap` across `initialize()`, listener state diffs (`monitor.onStateChange`), `errors` notifications, idempotent `disposeHold()` open/close decrement counts, `child()`, `checkQuiescence()`, explicit `dispose()` (`finally` finalization recording `DisposeException` via `monitor.onFailure` before `monitor.onDispose()`), parent-initiated indirect child disposal (`ScopePhase.disposed`), and listener/timer cleanup, plus verifying `TemporalScope.wrap` returns raw `delegate` untouched without calling `spec` when `TemporalRegistry.enabled` is `false`.
- Evidence: [temporal_scope_test.dart](../../../packages/fp_di/test/temporal/temporal_scope_test.dart) (`V-T-DI-TMP-003` group)

### <a id="v-t-di-tmp-004"></a>V-T-DI-TMP-004 — `TemporalViolation` Isolation Inside Listeners & Errors

- Verifies: `R-US-DI-TMP-002`, `R-UC-DI-TMP-004`
- Method: Pure-Dart unit test triggering temporal violations during `delegate.addListener` and `delegate.errors` emissions, asserting zero `DiListenerException` emissions on `delegate.errors`, continued listener attachment on subsequent transitions, zero recursive `monitor.onFailure` calls, and deterministic routing via `TemporalTestZone.capture`, `onTemporalViolation`, and `Zone.current.handleUncaughtError`.
- Evidence: [temporal_scope_test.dart](../../../packages/fp_di/test/temporal/temporal_scope_test.dart) (`V-T-DI-TMP-004` group)

### <a id="v-t-di-tmp-005"></a>V-T-DI-TMP-005 — Cross-Package `temporal_prop` & `fp_di_flutter` Integration

- Verifies: `R-US-DI-TMP-003`, `R-UC-DI-TMP-005`
- Method: Pure-Dart and Flutter widget test suite exercising `DiTemporalSpec` with `TemporalSpecBridge.lift`, `ModelChecker`, `TemporalGenerator`, and `SpecInspector`, plus passing `TemporalScope` into `ScopeProvider` and `ScopeBoundary` inside `widgetPropertyTest` without modifying `fp_di_flutter`.
- Evidence: [temporal_scope_test.dart](../../../packages/fp_di/test/temporal/temporal_scope_test.dart) (`V-T-DI-TMP-005` group) and [temporal_scope_widget_test.dart](../../../packages/fp_di_flutter/test/temporal/temporal_scope_widget_test.dart)

### <a id="v-l-di-tmp-001"></a>V-L-DI-TMP-001 — Package Boundaries, Purity, Analysis & AOT Tree-Shaking

- Verifies: `R-US-DI-TMP-001`, `R-US-DI-TMP-002`
- Method: Automated execution of `dart analyze`, `dart run agents/scripts/check_boundaries.dart`, export/dependency inspection confirming `fp_di` depends only on `fp_cancel` and `temporal_prop_core`, `temporal.dart` imports zero `runtime.dart` with zero top-level functions/variables, `fp_di.dart`/`contract.dart`/`src/{model,core,runtime}/` contain zero `temporal_prop_core` imports, and `dart compile exe` release AOT verification strips unreferenced `DiTemporalSpecs` formula strings and `TemporalScope.wrap` runtime code.
- Evidence: [temporal_aot_treeshake_test.dart](../../../packages/fp_di/test/temporal/temporal_aot_treeshake_test.dart), [check_boundaries.dart](../../../agents/scripts/check_boundaries.dart), and `dart analyze`

## Risks & Trade-offs

- **Scope-Boundary Granularity**: Observing through `ScopeBase` captures every committed state transition, listener broadcast, `errors` emission, hold, child creation, `initialize`, and `dispose`, whereas transient internal activation steps before rollback stay inside `_Runtime`. This keeps core `_Runtime` untouched and preserves release tree-shaking; internal rollback guarantees remain covered by [the lifecycle spec](../lifecycle/spec.md) and formal TLA+ models.
- **Unwrapped Hold Bypass on `holdsCloseBeforeDisposed`**: If caller code calls `disposeHold()` on an underlying unwrapped `Scope` reference rather than on `TemporalScope`, `_TemporalDisposeHold` does not observe that hold; callers enforcing `holdsCloseBeforeDisposed` MUST acquire holds through the `TemporalScope` interface.
- **Parent `ignoreHolds: true` on Child Scopes**: When a parent scope invokes `dispose(ignoreHolds: true)`, `Scope.errors` delivers `IgnoredHoldsException` synchronously to child scopes before `ScopeDisposed`. `holdsCloseBeforeDisposed` therefore accepts ancestor `ignoreHolds: true` automatically.
- **`ScopeBuilder` Ownership in `fp_di_flutter`**: `ScopeBuilder` creates and disposes its own internal `Scope`, so direct `TemporalScope` wrapping applies to caller-owned scopes passed to `ScopeProvider` and `ScopeBoundary` (unless `ScopeBuilder` adds an optional test-only decoration hook later).
- **pub.dev Release Ordering**: `packages/fp_di/pubspec.yaml` declares `temporal_prop_core: ^0.1.1`, requiring the published `temporal_prop_core 0.1.1` package on pub.dev for the next `fp_di` minor release (`0.7.0`).
