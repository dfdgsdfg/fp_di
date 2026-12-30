import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart' show mustCallSuper;

import 'contract.dart';

/// Initialize before dispatch or host mounting. Caller-owned hosts do not
/// dispose this machine automatically; use `PageOverlayHost.owned` or dispose
/// explicitly when the page lifecycle ends.
///
/// Built-in page overlay commands and constructor [extraCommands] serialize
/// FIFO on [commandLane]. Subclasses may override built-in events or register
/// custom events in their constructor via [on], [onDelegated], or [onPlan]
/// using `DispatchPolicy.onLane(commandLane)` before [init].
class PageOverlayStateMachine
    extends CommandStateMachine<PageOverlayState, PageOverlayEvent>
    implements PageOverlayTarget {
  /// Creates a [PageOverlayStateMachine].
  ///
  /// When supplying a custom [stateEmitter], it must already be seeded with an
  /// initial [PageOverlayState].
  PageOverlayStateMachine({
    List<Command<PageOverlayState, dynamic>> extraCommands = const [],
    CommandLane? commandLane,
    super.observers,
    super.parentCancelToken,
    super.stateEmitter,
    super.selectorOverrides,
  }) : assert(
         stateEmitter == null || stateEmitter.hasValue,
         'A custom stateEmitter supplied to PageOverlayStateMachine must be '
         'seeded.',
       ),
       commandLane = commandLane ?? CommandLane('overlay.page'),
       super(initialState: PageOverlayState()) {
    registerCapability<PageOverlayTarget>(this);
    final laneDispatch = DispatchPolicy.onLane(this.commandLane);
    for (final command in extraCommands) {
      onDelegated(command, dispatch: laneDispatch);
    }
  }

  /// Shared FIFO [CommandLane] used by built-in page overlay commands and
  /// constructor [extraCommands].
  final CommandLane commandLane;

  final Set<Type> _registeredEventTypes = <Type>{};
  final Set<Type> _customCommandTypes = <Type>{};
  bool _defaultsRegistered = false;

  @override
  bool get isAlive =>
      isInitialized && !isDisposing && !isDisposed && !cancelToken.isCancelled;

  @override
  void on<Ev extends PageOverlayEvent>(
    Command<PageOverlayState, Ev> command, {
    DispatchPolicy dispatch = const DispatchPolicy.none(),
  }) {
    super.on<Ev>(command, dispatch: dispatch);
    _registeredEventTypes.add(command.eventType);
    _customCommandTypes.add(command.eventType);
  }

  @override
  void onDelegated(
    Command<dynamic, dynamic> command, {
    DispatchPolicy dispatch = const DispatchPolicy.none(),
  }) {
    super.onDelegated(command, dispatch: dispatch);
    _registeredEventTypes.add(command.eventType);
    _customCommandTypes.add(command.eventType);
  }

  @override
  void onPlan<Ev extends PageOverlayEvent>(
    CommandPlan<PageOverlayState, PageOverlayEvent> Function(Ev event)
    buildPlan, {
    CommandPolicy policy = const CommandPolicy.concurrent(),
    DispatchPolicy dispatch = const DispatchPolicy.none(),
    Iterable<CommandLane> childLanes = const [],
  }) {
    super.onPlan<Ev>(
      buildPlan,
      policy: policy,
      dispatch: dispatch,
      childLanes: childLanes,
    );
    _registeredEventTypes.add(Ev);
    _customCommandTypes.add(Ev);
  }

  @override
  FutureOr<void> init() {
    if (!_defaultsRegistered && !isInitialized && !isDisposing && !isDisposed) {
      _defaultsRegistered = true;
      final laneDispatch = DispatchPolicy.onLane(commandLane);
      for (final type in const [
        PushPageOverlayEvent,
        PopPageOverlayEvent,
        PopPageOverlaysByPrefixEvent,
        PopAllPageOverlaysEvent,
      ]) {
        if (!_registeredEventTypes.contains(type)) {
          super.on(_PageCommand(type, this), dispatch: laneDispatch);
          _registeredEventTypes.add(type);
        }
      }
    }
    return super.init();
  }

  bool _isRouteActive(PageOverlayRoute<dynamic> route) {
    final current = state.valueOrNull;
    if (current == null) return false;
    return current.stack.any((active) => identical(active, route));
  }

  /// Settles route futures carried by an [event] that settled without starting
  /// command or plan execution.
  ///
  /// Subclasses overriding this hook MUST invoke
  /// `super.onUnstartedEventSettled(event, reason)` so built-in
  /// [PushPageOverlayEvent] route futures never hang.
  @override
  @mustCallSuper
  void onUnstartedEventSettled(
    PageOverlayEvent event,
    UnstartedEventReason reason,
  ) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      if (cursor is PushPageOverlayEvent && !_isRouteActive(cursor.route)) {
        cursor.route.onDismiss(null);
      }
      if (cursor is DelegatableEvent) {
        final next = cursor.event;
        if (identical(next, cursor)) break;
        cursor = next;
      } else {
        break;
      }
    }
  }

  @override
  Object? unwrapEvent(PageOverlayEvent event) {
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      final next = cursor.event;
      if (identical(next, cursor) || next == null) break;
      cursor = next;
      if (_customCommandTypes.contains(cursor.runtimeType)) {
        return cursor;
      }
    }
    return identical(cursor, event) ? null : cursor;
  }

  List<CancelToken>? _collectCancelTokens(PageOverlayEvent event) {
    List<CancelToken>? tokens;
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedPageOverlayEvent) {
        (tokens ??= <CancelToken>[]).add(cursor.cancelToken);
      }
      final next = cursor.event;
      if (identical(next, cursor)) break;
      cursor = next;
    }
    return tokens;
  }

  /// Returns the combined [CancelToken] from any enclosing
  /// [CancelGuardedPageOverlayEvent] wrappers on [event].
  ///
  /// Subclasses overriding this hook SHOULD compose with
  /// `super.eventCancelToken(event)` so guarded page overlay events stay
  /// cancelled.
  @override
  CancelToken? eventCancelToken(PageOverlayEvent event) {
    final tokens = _collectCancelTokens(event);
    if (tokens == null || tokens.isEmpty) return null;
    if (tokens.length == 1) return tokens.single;
    return CancelToken.any(tokens);
  }

  @override
  void pushPageOverlay(PageOverlayRoute<dynamic> route) {
    if (!isAlive) {
      if (!_isRouteActive(route)) {
        route.onDismiss(null);
      }
      return;
    }
    add(PushPageOverlayEvent(route));
  }

  @override
  void popPageOverlay(IdentityKey key, [Object? result]) =>
      add(PopPageOverlayEvent(key, result));
  @override
  void popPageOverlaysByPrefix(IdentityKey prefix) =>
      add(PopPageOverlaysByPrefixEvent(prefix));
  @override
  void popAllPageOverlays() => add(const PopAllPageOverlaysEvent());
  PageOverlayEvent _unwrapEvent(PageOverlayEvent raw) {
    Object? cursor = raw;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      final next = cursor.event;
      if (identical(next, cursor) || next is! PageOverlayEvent) break;
      cursor = next;
    }
    return cursor is PageOverlayEvent ? cursor : raw;
  }

  /// Applies the built-in page overlay transition for [context.event].
  ///
  /// Overriding commands may invoke this helper after custom guards or async
  /// preconditions to reuse default stack mutation and dismissal settlement.
  void applyDefaultPageOverlayEvent(
    CommandContext<PageOverlayState, PageOverlayEvent> context,
  ) => _apply(context);

  void _apply(CommandContext<PageOverlayState, PageOverlayEvent> c) {
    final old = c.currentState.stack;
    final removed = <PageOverlayRoute<dynamic>>[];
    final List<PageOverlayRoute<dynamic>> next;
    final event = _unwrapEvent(c.event);
    switch (event) {
      case PushPageOverlayEvent(:final route):
        if (route.isDismissed) {
          return;
        }
        removed.addAll(
          old.where((r) => r.key == route.key && !identical(r, route)),
        );
        next = [...old.where((r) => r.key != route.key), route];
      case PopPageOverlayEvent(:final key, :final result):
        for (final route in old.where((r) => r.key == key)) {
          route.dismissDynamic(result);
        }
        next = old.where((r) => r.key != key).toList();
      case PopPageOverlaysByPrefixEvent(:final prefix):
        removed.addAll(old.where((r) => r.key.hasPrefix(prefix)));
        next = old.where((r) => !r.key.hasPrefix(prefix)).toList();
      case PopAllPageOverlaysEvent():
        removed.addAll(old);
        next = [];
      default:
        throw UnsupportedError(
          "Unsupported page overlay event: ${c.event.runtimeType}",
        );
    }
    c.emit(PageOverlayState(stack: next));
    for (final route in removed) {
      route.onDismiss(null);
    }
  }

  /// Drains active page overlays so attached hosts clear immediately, then
  /// disposes the state machine.
  ///
  /// Subclasses overriding this method MUST invoke `super.dispose`.
  @override
  @mustCallSuper
  FutureOr<void> dispose() {
    if (isInitialized &&
        !isDisposing &&
        !isDisposed &&
        !cancelToken.isCancelled &&
        state.value.stack.isNotEmpty) {
      super.add(const PopAllPageOverlaysEvent());
    }
    return super.dispose();
  }

  /// Settles all remaining page overlay route futures.
  ///
  /// Subclasses overriding this hook MUST invoke `super.onDispose`.
  @override
  @mustCallSuper
  void onDispose() {
    for (final route in state.value.stack) {
      route.onDismiss(null);
    }
  }
}

final class _PageCommand extends Command<PageOverlayState, PageOverlayEvent> {
  const _PageCommand(this.eventType, this.machine);
  @override
  final Type eventType;
  final PageOverlayStateMachine machine;
  @override
  void execute(CommandContext<PageOverlayState, PageOverlayEvent> c) =>
      machine._apply(c);
}
