import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart' show mustCallSuper, protected;
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Call [init] before dispatching events. Dispose after all hosts unmount.
///
/// Built-in overlay commands and constructor [extraCommands] serialize FIFO on
/// [commandLane]. Subclasses may override built-in events or register custom
/// events in their constructor via [on], [onDelegated], or [onPlan] using
/// `DispatchPolicy.onLane(commandLane)` before [init].
class OverlayNavigatorStateMachine
    extends CommandStateMachine<OverlayNavigatorState, OverlayNavigatorEvent>
    implements OverlayNavigator {
  /// Creates an [OverlayNavigatorStateMachine].
  ///
  /// When supplying a custom [stateEmitter], it must already be seeded with an
  /// initial [OverlayNavigatorState].
  OverlayNavigatorStateMachine({
    List<OverlayNavigatorObserver> observers = const [],
    List<Command<OverlayNavigatorState, dynamic>> extraCommands = const [],
    CommandLane? commandLane,
    Iterable<StateMachineObserver> stateMachineObservers = const [],
    super.parentCancelToken,
    super.stateEmitter,
    super.selectorOverrides,
  }) : assert(
         stateEmitter == null || stateEmitter.hasValue,
         'A custom stateEmitter supplied to OverlayNavigatorStateMachine must '
         'be seeded.',
       ),
       commandLane = commandLane ?? CommandLane('overlay.navigator'),
       _navigatorObservers = List.unmodifiable(observers),
       super(
         initialState: OverlayNavigatorState(),
         observers: stateMachineObservers,
       ) {
    registerCapability<OverlayNavigator>(this);
    registerCapability<OverlayObserverNotifier>(_OverlayObserverNotifier(this));
    final laneDispatch = DispatchPolicy.onLane(this.commandLane);
    for (final command in extraCommands) {
      onDelegated(command, dispatch: laneDispatch);
    }
  }

  /// Shared FIFO [CommandLane] used by built-in overlay commands and
  /// constructor [extraCommands].
  final CommandLane commandLane;

  final List<OverlayNavigatorObserver> _navigatorObservers;
  final Set<Type> _registeredEventTypes = <Type>{};
  final Set<Type> _customCommandTypes = <Type>{};
  bool _defaultsRegistered = false;

  /// Read-only list of [OverlayNavigatorObserver]s registered on this machine.
  @protected
  List<OverlayNavigatorObserver> get navigatorObservers => _navigatorObservers;

  @override
  OverlayNavigatorState get currentState => state.value;

  @override
  void on<Ev extends OverlayNavigatorEvent>(
    Command<OverlayNavigatorState, Ev> command, {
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
  void onPlan<Ev extends OverlayNavigatorEvent>(
    CommandPlan<OverlayNavigatorState, OverlayNavigatorEvent> Function(Ev event)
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
        PushOverlayEvent,
        PopOverlayEvent,
        PopOverlayByPrefixEvent,
        PopAllOverlayEvent,
        SetStackOverlayEvent,
        RouteChangedOverlayEvent,
      ]) {
        if (!_registeredEventTypes.contains(type)) {
          super.on(_OverlayCommand(type, this), dispatch: laneDispatch);
          _registeredEventTypes.add(type);
        }
      }
    }
    return super.init();
  }

  bool _isRouteActive(OverlayRoute<dynamic> route) {
    final current = state.valueOrNull;
    if (current == null) return false;
    return current.stack.any((active) => identical(active, route));
  }

  /// Settles route futures carried by an [event] that settled without starting
  /// command or plan execution.
  ///
  /// Subclasses overriding this hook MUST invoke
  /// `super.onUnstartedEventSettled(event, reason)` so built-in
  /// [PushOverlayEvent] and [SetStackOverlayEvent] route futures never hang.
  @override
  @mustCallSuper
  void onUnstartedEventSettled(
    OverlayNavigatorEvent event,
    UnstartedEventReason reason,
  ) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      switch (cursor) {
        case PushOverlayEvent(:final route):
          if (!_isRouteActive(route)) {
            route.onDismiss(null);
          }
        case SetStackOverlayEvent(:final routes):
          for (final route in routes) {
            if (!_isRouteActive(route)) {
              route.onDismiss(null);
            }
          }
        default:
          break;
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
  Object? unwrapEvent(OverlayNavigatorEvent event) {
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

  List<CancelToken>? _collectCancelTokens(OverlayNavigatorEvent event) {
    List<CancelToken>? tokens;
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedOverlayEvent) {
        (tokens ??= <CancelToken>[]).add(cursor.cancelToken);
      }
      final next = cursor.event;
      if (identical(next, cursor)) break;
      cursor = next;
    }
    return tokens;
  }

  /// Returns the combined [CancelToken] from any enclosing
  /// [CancelGuardedOverlayEvent] wrappers on [event].
  ///
  /// Subclasses overriding this hook SHOULD compose with
  /// `super.eventCancelToken(event)` so guarded overlay events stay cancelled.
  @override
  CancelToken? eventCancelToken(OverlayNavigatorEvent event) {
    final tokens = _collectCancelTokens(event);
    if (tokens == null || tokens.isEmpty) return null;
    if (tokens.length == 1) return tokens.single;
    return CancelToken.any(tokens);
  }

  @override
  Future<void> push(OverlayRoute<dynamic> route) =>
      addCompletable(PushOverlayEvent(route));

  @override
  Future<void> pop(IdentityKey key, [Object? result]) =>
      addCompletable(PopOverlayEvent(key: key, result: result));

  @override
  Future<void> popByPrefix(
    IdentityKey prefix, {
    bool includePinned = false,
    bool includePersistent = false,
  }) => addCompletable(
    PopOverlayByPrefixEvent(
      prefix: prefix,
      includePinned: includePinned,
      includePersistent: includePersistent,
    ),
  );

  @override
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  }) => addCompletable(
    PopAllOverlayEvent(
      includePinned: includePinned,
      includePersistent: includePersistent,
    ),
  );

  @override
  Future<void> setStack(
    List<OverlayRoute<dynamic>> routes, {
    bool preservePinned = true,
    bool preservePersistent = true,
  }) => addCompletable(
    SetStackOverlayEvent(
      routes,
      preservePinned: preservePinned,
      preservePersistent: preservePersistent,
    ),
  );

  @override
  Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath) =>
      addCompletable(RouteChangedOverlayEvent(patternPath));

  OverlayNavigatorEvent _unwrapEvent(OverlayNavigatorEvent raw) {
    Object? cursor = raw;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      final next = cursor.event;
      if (identical(next, cursor) || next is! OverlayNavigatorEvent) break;
      cursor = next;
    }
    return cursor is OverlayNavigatorEvent ? cursor : raw;
  }

  /// Applies the built-in overlay transition for [context.event].
  ///
  /// Overriding commands may invoke this helper after custom guards or async
  /// preconditions to reuse default stack mutation, dismissal settlement, and
  /// observer notification behavior.
  void applyDefaultOverlayEvent(
    CommandContext<OverlayNavigatorState, OverlayNavigatorEvent> context,
  ) => _apply(context);

  void _apply(CommandContext<OverlayNavigatorState, OverlayNavigatorEvent> c) {
    final old = c.currentState;
    var stack = old.stack;
    var path = old.currentPatternPath;
    final removed = <OverlayRoute<dynamic>>[];
    final pushed = <OverlayRoute<dynamic>>[];
    final replaced = <(OverlayRoute<dynamic>, OverlayRoute<dynamic>)>[];
    final popped = <(OverlayRoute<dynamic>, Object?)>[];

    final event = _unwrapEvent(c.event);
    switch (event) {
      case PushOverlayEvent(:final route):
        if (route.isDismissed) {
          return;
        }
        final existing = stack.where((r) => r.key == route.key).toList();
        for (final previous in existing) {
          if (!identical(previous, route)) {
            removed.add(previous);
            replaced.add((previous, route));
          }
        }
        if (existing.isEmpty) {
          pushed.add(route);
        }
        stack = [...stack.where((r) => r.key != route.key), route];
      case PopOverlayEvent(:final key, :final result):
        final matches = stack.where((r) => r.key == key).toList();
        if (matches.isEmpty) return;
        // Validate the result before removing the route.
        for (final route in matches) {
          route.dismissDynamic(result);
          popped.add((route, result));
        }
        stack = stack.where((r) => r.key != key).toList();
      case PopOverlayByPrefixEvent(
        :final prefix,
        :final includePinned,
        :final includePersistent,
      ):
        bool preserve(OverlayRoute<dynamic> r) =>
            !r.key.hasPrefix(prefix) ||
            _preserveByLayer(
              r,
              includePinned: includePinned,
              includePersistent: includePersistent,
            );
        for (final route in stack.where((r) => !preserve(r))) {
          removed.add(route);
          popped.add((route, null));
        }
        if (removed.isEmpty) return;
        stack = stack.where(preserve).toList();
      case PopAllOverlayEvent(:final includePinned, :final includePersistent):
        bool preserve(OverlayRoute<dynamic> r) => _preserveByLayer(
          r,
          includePinned: includePinned,
          includePersistent: includePersistent,
        );
        for (final route in stack.where((r) => !preserve(r))) {
          removed.add(route);
          popped.add((route, null));
        }
        if (removed.isEmpty) return;
        stack = stack.where(preserve).toList();
      case SetStackOverlayEvent(
        :final routes,
        :final preservePinned,
        :final preservePersistent,
      ):
        // Keep the last live incoming route per key.
        final acceptedByKey = <IdentityKey, OverlayRoute<dynamic>>{};
        final acceptedOrder = <IdentityKey>[];
        for (final candidate in routes) {
          if (candidate.isDismissed) {
            continue;
          }
          final priorIncoming = acceptedByKey[candidate.key];
          if (priorIncoming != null) {
            if (!identical(priorIncoming, candidate)) {
              removed.add(priorIncoming);
            }
            acceptedOrder.remove(candidate.key);
          }
          acceptedByKey[candidate.key] = candidate;
          acceptedOrder.add(candidate.key);
        }
        final incoming = [for (final key in acceptedOrder) acceptedByKey[key]!];
        final preserved = <OverlayRoute<dynamic>>[];
        final existingByKey = <IdentityKey, OverlayRoute<dynamic>>{};
        for (final current in stack) {
          existingByKey[current.key] = current;
          final incomingReplacement = acceptedByKey[current.key];
          if (incomingReplacement != null) {
            if (!identical(current, incomingReplacement)) {
              removed.add(current);
              replaced.add((current, incomingReplacement));
            }
            continue;
          }
          final keep = _preserveByLayer(
            current,
            includePinned: !preservePinned,
            includePersistent: !preservePersistent,
          );
          if (keep) {
            preserved.add(current);
          } else {
            removed.add(current);
            popped.add((current, null));
          }
        }
        for (final route in incoming) {
          if (!existingByKey.containsKey(route.key)) {
            pushed.add(route);
          }
        }
        stack = [...preserved, ...incoming];
      case RouteChangedOverlayEvent(:final patternPath):
        if (path == patternPath) return;
        path = patternPath;
      default:
        throw UnsupportedError(
          "Unsupported overlay event: ${c.event.runtimeType}",
        );
    }

    c.emit(OverlayNavigatorState(stack: stack, currentPatternPath: path));
    for (final route in removed) {
      route.onDismiss(null);
    }
    if (_navigatorObservers.isNotEmpty) {
      for (final route in pushed) {
        notifyDidPush(route);
      }
      for (final (previousRoute, newRoute) in replaced) {
        notifyDidReplace(previousRoute: previousRoute, newRoute: newRoute);
      }
      for (final (route, result) in popped) {
        notifyDidPop(route, result);
      }
    }
  }

  /// Notifies registered [OverlayNavigatorObserver]s that [route] was pushed.
  @protected
  void notifyDidPush(OverlayRoute<dynamic> route) {
    if (_navigatorObservers.isEmpty) return;
    for (final observer in _navigatorObservers) {
      _notifyObserver(() => observer.didPush(route));
    }
  }

  /// Notifies registered [OverlayNavigatorObserver]s that [previousRoute] was
  /// replaced by [newRoute].
  @protected
  void notifyDidReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) {
    if (_navigatorObservers.isEmpty) return;
    for (final observer in _navigatorObservers) {
      _notifyObserver(
        () => observer.didReplace(
          previousRoute: previousRoute,
          newRoute: newRoute,
        ),
      );
    }
  }

  /// Notifies registered [OverlayNavigatorObserver]s that [route] was popped
  /// with [result].
  @protected
  void notifyDidPop(OverlayRoute<dynamic> route, [Object? result]) {
    if (_navigatorObservers.isEmpty) return;
    for (final observer in _navigatorObservers) {
      _notifyObserver(() => observer.didPop(route, result));
    }
  }

  void _notifyObserver(void Function() callback) {
    try {
      callback();
    } catch (error, stackTrace) {
      reportError(error, stackTrace);
    }
  }

  static bool _preserveByLayer(
    OverlayRoute<dynamic> route, {
    required bool includePinned,
    required bool includePersistent,
  }) => route.layer == OverlayLayer.persistent
      ? !includePersistent
      : route.isPinned && !includePinned;

  /// Drains active overlays so attached hosts and proxies clear immediately,
  /// then disposes the state machine.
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
      super.add(
        const PopAllOverlayEvent(includePinned: true, includePersistent: true),
      );
    }
    return super.dispose();
  }

  /// Settles all remaining route futures and notifies observers.
  ///
  /// Subclasses overriding this hook MUST invoke `super.onDispose`.
  @override
  @mustCallSuper
  void onDispose() {
    final remaining = state.value.stack;
    // Settle all open route futures first so observer failures cannot stall
    // linear settlement of remaining routes.
    for (final route in remaining) {
      route.onDismiss(null);
    }
    if (_navigatorObservers.isNotEmpty) {
      for (final route in remaining) {
        notifyDidPop(route, null);
      }
    }
  }
}

final class _OverlayCommand
    extends Command<OverlayNavigatorState, OverlayNavigatorEvent> {
  const _OverlayCommand(this.eventType, this.machine);
  @override
  final Type eventType;
  final OverlayNavigatorStateMachine machine;
  @override
  void execute(
    CommandContext<OverlayNavigatorState, OverlayNavigatorEvent> c,
  ) => machine._apply(c);
}

final class _OverlayObserverNotifier implements OverlayObserverNotifier {
  const _OverlayObserverNotifier(this._machine);

  final OverlayNavigatorStateMachine _machine;

  @override
  void notifyDidPush(OverlayRoute<dynamic> route) =>
      _machine.notifyDidPush(route);

  @override
  void notifyDidReplace({
    required OverlayRoute<dynamic> previousRoute,
    required OverlayRoute<dynamic> newRoute,
  }) => _machine.notifyDidReplace(
    previousRoute: previousRoute,
    newRoute: newRoute,
  );

  @override
  void notifyDidPop(OverlayRoute<dynamic> route, [Object? result]) =>
      _machine.notifyDidPop(route, result);
}
