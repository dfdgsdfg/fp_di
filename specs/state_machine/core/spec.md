---
type: spec
title: "State Machine Core — Spec"
description: "Pure-Dart OOP architecture of dangular_state_machine: contracts, StateCell, command policies, cooperative cancellation, scheduling, and mixins."
tags: [state-machine, command, concurrency, cancellation]
---

# State Machine Core — Spec

[Requirements](requirements.md) · [Decisions](log.md)

## Overview

`dangular_state_machine` is a zero-dependency pure-Dart OOP state machine
engine. It exposes minimal consumer contracts (`abstract interface class`) for
faking and encapsulation, a single Template Method base implementation
(`abstract class CommandStateMachine<S, E>`) unifying synchronous and
policy-driven commands over one `StateCell<S>`, hierarchical `CancelToken`
propagation, machine-wide `scheduleEvent`, and composable `mixin` capabilities.

This design fulfills [the state machine requirements](requirements.md) and
records durable decisions in [the decision log](log.md).

## Context & Boundaries

C4 component view within a **Dart isolate** (`packages/dangular_state_machine/`).
The core depends only on the Dart SDK (`dart:async`, `dart:collection`).

```mermaid
flowchart LR
  subgraph core[dangular_state_machine - Pure Dart, 0 Runtime Deps]
    contracts[Public Contracts: StateSource, EventSink, StateMachine, Command, Observer]
    cell[StateCell - Sync Read + Listener + Stream View]
    cancel[CancelToken & CancelTokenController]
    runner[CommandRunner & Pure-Dart EventPolicy Transformers]
    base[CommandStateMachine - Template Method Lifecycle & Disposers]
    mixins[Capability Mixins: ShadowState, ExternalChannel, PeriodicEvent]
    contracts --> base
    cell --> base
    cancel --> runner
    runner --> base
    mixins --> base
  end
  caller[ViewModel, Router, Overlay, or Pure Dart Domain] -->|extends or implements| core
```

## Building Blocks

### 1. Public OOP Contracts (`lib/contract.dart` & `lib/src/*/contract.dart`)

- `typedef VoidCallback = void Function();`
- `abstract interface class StateSource<S>`:
  - `S? get valueOrNull;`
  - `S get value;` (throws `StateError` if `!hasValue`)
  - `bool get hasValue;`
  - `Stream<S> get stream;` (broadcast stream emitting subsequent values)
  - `VoidCallback listen(void Function(S state) listener);` (returns unsubscribe handle)
- `abstract interface class EventSink<E>`:
  - `void add(E event);`
  - `Future<void> addCompletable(E event);`
- `abstract interface class StateMachine<S, E> implements EventSink<E>`:
  - `StateSource<S> get state;`
  - `bool get isInitialized;`
  - `bool get isDisposing;`
  - `bool get isDisposed;`
  - `FutureOr<void> init();`
  - `FutureOr<void> dispose();`
  - `void registerObserver(StateMachineObserver observer);`
  - `void unregisterObserver(StateMachineObserver observer);`
- `abstract interface class StateMachineObserver`:
  - `void onCreate(StateMachine<dynamic, dynamic> sm) {}`
  - `void onEvent(StateMachine<dynamic, dynamic> sm, Object event) {}`
  - `void onChange(StateMachine<dynamic, dynamic> sm, Object? previous, Object next) {}`
  - `void onError(StateMachine<dynamic, dynamic> sm, Object error, StackTrace stackTrace) {}`
  - `void onDispose(StateMachine<dynamic, dynamic> sm) {}`

### 2. Cooperative Cancellation (`lib/src/cancel/`)

- `abstract interface class CancelToken`:
  - `bool get isCancelled;`
  - `VoidCallback addListener(VoidCallback onCancel);` (fires immediately if already cancelled)
- `final class CancelTokenController implements CancelToken`:
  - `CancelTokenController({CancelToken? parent})` — links to `parent` and
    auto-cancels synchronously when `parent` cancels; unsubscribes on `dispose()`.
  - `CancelToken get token;` (read-only view)
  - `void cancel();` (idempotent; marks cancelled before invoking listeners so
    reentrant checks observe `isCancelled == true`, snapshots listener list).
  - `void dispose();`

### 3. Unified State Storage (`lib/src/state/`)

- `abstract interface class MutableStateSource<S> implements StateSource<S>`
- `final class StateCell<S> implements MutableStateSource<S>`:
  - Holds optional initial state, synchronous `value`/`valueOrNull`/`hasValue`,
    O(1) listener registration/removal (safe against mutation during notify),
    and a lazy broadcast `StreamController<S>` created only when `.stream` is
    read.
  - `void emit(S nextState)` — no-op after `close()`.
  - Replaces the legacy split between `BehaviorSubject` (`Inlineable`/`Transformable`)
    and `ValueNotifier` (`Pullable`) with a single zero-dependency primitive.

### 4. Commands, Context & Pure-Dart Concurrency Policies (`lib/src/command/`)

- `sealed class EventPolicy`:
  - `const EventPolicy.inline()` (synchronous fast path when command returns non-Future)
  - `const EventPolicy.concurrent()`
  - `const EventPolicy.sequential()`
  - `const EventPolicy.restartable()`
  - `const EventPolicy.droppable()`
  - `const EventPolicy.debounceSequential([Duration duration = const Duration(milliseconds: 300)])`
  - `const EventPolicy.debounceRestartable([Duration duration = const Duration(milliseconds: 300)])`
  - `const EventPolicy.debounceDroppable([Duration duration = const Duration(milliseconds: 300)])`
- `abstract interface class CommandEmitter<S>`:
  - `bool get isDone;`
  - `void call(S nextState);` (no-op when `isDone` or cancelled)
  - `Future<void> onEach<T>(Stream<T> stream, {required void Function(T data) onData, void Function(Object error, StackTrace stackTrace)? onError});`
  - `Future<void> forEach<T>(Stream<T> stream, {required S Function(T data) onData, S Function(Object error, StackTrace stackTrace)? onError});`
- `abstract interface class CommandContext<S, E>`:
  - `E get event;`
  - `S get currentState;`
  - `S? get currentStateOrNull;`
  - `bool get hasState;`
  - `CommandEmitter<S> get emit;`
  - `CancelToken get cancelToken;`
  - `void reportError(Object error, [StackTrace? stackTrace]);`
  - `T? capability<T extends Object>();` (typed lookup for host mixins such as
    shadow state or external channel without exploding command generics)
- `abstract class Command<S, E>`:
  - `Type get eventType;`
  - `EventPolicy get policy => const EventPolicy.inline();`
  - `FutureOr<void> execute(CommandContext<S, E> context);`
  - Optional aspect hooks: `FutureOr<void> before(...)`, `after(...)`,
    `afterSuccess(...)`, `afterFailure(...)`.
- `abstract interface class CompletableEvent`:
  - `Completer<void> get completer;`
  - `mixin CompletableEventMixin implements CompletableEvent`

### 5. Template Method `CommandStateMachine<S, E>` (`lib/src/machine/`)

- Constructor is pure (assigns fields, binds optional `parentCancelToken`,
  attaches initial `observers`, optionally seeds `initialState`, notifies
  `onCreate`; **never** runs `init()`).
- `List<Command<S, dynamic>> get commands => const [];`
- `List<Command<S, dynamic>> get delegatedCommands => const [];`
- `FutureOr<void> init()` is non-overridable lifecycle orchestration (registers
  commands once, checks duplicate `eventType`, invokes `@protected onInit()`).
- `FutureOr<void> dispose()` is non-overridable lifecycle orchestration
  (guards idempotently via `isDisposing`/`isDisposed`, cancels machine
  `CancelTokenController`, invokes registered disposers in LIFO order, invokes
  `@protected onDispose()`, closes `StateCell`, notifies `onDispose`).
- `@protected void registerDisposer(FutureOr<void> Function() disposer)` —
  guarantees mixin cleanup without requiring `super.dispose()`.
- `@protected FutureOr<void> scheduleEvent(E event, FutureOr<void> Function(E scheduled) run, {required bool shouldComplete})` —
  default invokes `run(event)` directly; subclasses such as routers override
  this hook to enforce cross-event queues.

### 6. Capability Mixins (`lib/src/mixins/`)

- `mixin ShadowStateMixin<U, S, E> on CommandStateMachine<S, E>`: holds
  mutable shadow state `U` invisible to `state` listeners, exposed to commands
  via `context.capability<ShadowStateAccess<U>>()`.
- `mixin ExternalChannelMixin<EE, EN, S, E> on CommandStateMachine<S, E>`:
  provides `Stream<EN> get externalNotifications`,
  `void onExternalEvent(EE event)`, and `context.capability<ExternalNotificationEmitter<EN>>()`,
  auto-closing via `registerDisposer`.
- `mixin PeriodicEventMixin<S, E> on CommandStateMachine<S, E>`: drives
  `startPeriodicEvent()` / `stopPeriodicEvent()` using `Timer.periodic` and a
  fresh `E periodicEvent()` factory, short-circuiting on `isDisposing || isDisposed`
  and auto-cancelling via `registerDisposer`.

## Runtime Behavior

### Command Execution & Hierarchical Cancellation Flow

```mermaid
sequenceDiagram
  participant Caller
  participant SM as CommandStateMachine
  participant Policy as EventPolicy Runner
  participant Cmd as Command
  participant Cell as StateCell

  Caller->>SM: add(event) / addCompletable(event)
  SM->>SM: scheduleEvent(event, run)
  SM->>Policy: enqueue under command.policy
  opt policy is restartable and previous active
    Policy->>Policy: previousCancel.cancel()
  end
  Policy->>Cmd: execute(CommandContext(childCancelToken))
  alt parentCancelToken cancels or SM.dispose()
    SM->>Policy: machineCancel.cancel() -> childCancelToken.cancel()
    Cmd->>Cell: emit(staleState) -> no-op (emit.isDone == true)
  else normal completion
    Cmd->>Cell: emit(nextState)
    Cell-->>Caller: notify listeners & observers
  end
  Policy-->>Caller: settle CompletableEvent
```

## Verification

All criteria bind directly to [requirements.md](requirements.md#verification).

#### <a id="v-t-sm-core-001"></a>V-T-SM-CORE-001 — `[test]` Pure construction, idempotent lifecycle, and disposer registration

- **Layer:** unit (Dart VM)
- **Target:** `CommandStateMachine`, `MutableStateSource`, `StateCell`
- **Files:** `packages/dangular_state_machine/test/lifecycle_test.dart`
- **Fakes / Fixtures:** pure-Dart test state machine subclasses
- **Pass:** constructor never runs `onInit`; duplicate `init()`/`dispose()` are idempotent; duplicate `eventType` throws `StateError`; registered disposers run in LIFO order even when subclass omits `super`.
- **Evidence:** present.

#### <a id="v-t-sm-core-002"></a>V-T-SM-CORE-002 — `[test]` Event concurrency policies and stale-emit suppression

- **Layer:** unit (Dart VM)
- **Target:** `EventPolicy`, command runner, `CommandEmitter`
- **Files:** `packages/dangular_state_machine/test/event_policy_test.dart`
- **Fakes / Fixtures:** controlled `Completer`-backed async commands
- **Pass:** `inline` runs synchronously; `concurrent`, `sequential`, `restartable`, `droppable`, and `debounce*` enforce their exact policies; cancelled commands report `emit.isDone == true` and drop late emissions.
- **Evidence:** present.

#### <a id="v-t-sm-core-003"></a>V-T-SM-CORE-003 — `[test]` Hierarchical cancellation and stream binding (`onEach`/`forEach`)

- **Layer:** unit (Dart VM)
- **Target:** `CancelTokenController`, `CommandEmitter.onEach`, `CommandEmitter.forEach`
- **Files:** `packages/dangular_state_machine/test/cancellation_test.dart`
- **Fakes / Fixtures:** parent `CancelTokenController` and broadcast/single-subscription streams
- **Pass:** cancelling parent token or disposing machine cancels child command tokens synchronously, closes active `onEach`/`forEach` subscriptions, and blocks post-cancel emissions.
- **Evidence:** present.

#### <a id="v-t-sm-core-004"></a>V-T-SM-CORE-004 — `[test]` Custom `scheduleEvent` and `CompletableEvent` settlement

- **Layer:** unit (Dart VM)
- **Target:** `CommandStateMachine.scheduleEvent`, `addCompletable`, `CompletableEventMixin`
- **Files:** `packages/dangular_state_machine/test/scheduler_test.dart`
- **Fakes / Fixtures:** queue-backed subclass covering success, error, drop, and dispose-while-queued
- **Pass:** every `addCompletable` future settles cleanly across success, error, drop, and disposal paths with zero hanging futures.
- **Evidence:** present.

#### <a id="v-t-sm-core-005"></a>V-T-SM-CORE-005 — `[test]` Capability mixins, delegated command aspects, and observers

- **Layer:** unit (Dart VM)
- **Target:** `ShadowStateMixin`, `ExternalChannelMixin`, `PeriodicEventMixin`, `Command` aspect hooks, `StateMachineObserver`
- **Files:** `packages/dangular_state_machine/test/mixins_and_observer_test.dart`
- **Fakes / Fixtures:** recording observer and multi-mixin machine
- **Pass:** shadow updates emit zero state events; external channel delivers bidirectionally and closes on dispose; periodic timer stops automatically on dispose; aspect hooks execute in order; observer captures all lifecycle callbacks.
- **Evidence:** present.

#### <a id="v-l-sm-core-001"></a>V-L-SM-CORE-001 — `[lint]` Pure-Dart zero-dependency boundary

- **Layer:** static-analysis
- **Target:** `packages/dangular_state_machine/`
- **Files:** `agents/scripts/check_boundaries.dart`, `packages/dangular_state_machine/pubspec.yaml`
- **Fakes / Fixtures:** none
- **Pass:** `dart run agents/scripts/check_boundaries.dart` and `dart analyze packages/dangular_state_machine` exit 0.
- **Evidence:** present.
