import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart' show mustCallSuper;
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Call [init] before dispatching events. Dispose after all hosts unmount.
class OverlayNavigatorStateMachine
    extends CommandStateMachine<OverlayNavigatorState, OverlayNavigatorEvent>
    implements OverlayNavigator {
  /// Creates an [OverlayNavigatorStateMachine].
  OverlayNavigatorStateMachine({
    List<OverlayNavigatorObserver> observers = const [],
    List<Command<OverlayNavigatorState, dynamic>> extraCommands = const [],
  }) : _navigatorObservers = List.unmodifiable(observers),
       super(initialState: OverlayNavigatorState()) {
    for (final type in const [
      PushOverlayEvent,
      PopOverlayEvent,
      PopOverlayByPrefixEvent,
      PopAllOverlayEvent,
      SetStackOverlayEvent,
      RouteChangedOverlayEvent,
    ]) {
      if (!extraCommands.any((command) => command.eventType == type)) {
        on(_OverlayCommand(type, this));
      }
    }
    extraCommands.forEach(onDelegated);
  }

  final List<OverlayNavigatorObserver> _navigatorObservers;

  @override
  OverlayNavigatorState get currentState => state.value;

  static void _settleDroppedEvent(Object? event) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      switch (cursor) {
        case PushOverlayEvent(:final route):
          route.onDismiss(null);
        case SetStackOverlayEvent(:final routes):
          for (final route in routes) {
            route.onDismiss(null);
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
  void add(OverlayNavigatorEvent event) {
    if (isDisposing || isDisposed) {
      _settleDroppedEvent(event);
    }
    super.add(event);
  }

  @override
  Future<void> addCompletable(OverlayNavigatorEvent event) {
    if (isDisposing || isDisposed) {
      _settleDroppedEvent(event);
    }
    return super.addCompletable(event);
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
        for (final observer in _navigatorObservers) {
          _notifyObserver(() => observer.didPush(route));
        }
      }
      for (final (previousRoute, newRoute) in replaced) {
        for (final observer in _navigatorObservers) {
          _notifyObserver(
            () => observer.didReplace(
              previousRoute: previousRoute,
              newRoute: newRoute,
            ),
          );
        }
      }
      for (final (route, result) in popped) {
        for (final observer in _navigatorObservers) {
          _notifyObserver(() => observer.didPop(route, result));
        }
      }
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
        for (final observer in _navigatorObservers) {
          _notifyObserver(() => observer.didPop(route, null));
        }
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
