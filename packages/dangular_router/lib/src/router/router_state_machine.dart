import 'dart:async';
import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart' show mustCallSuper;

import '../parser/contract.dart';
import '../resolver/contract.dart';
import '../route/contract.dart';
import 'contract.dart';

/// One FIFO queue serializes commands across all router event types.
///
/// Built-in navigation commands and constructor [extraCommands] also share
/// [commandLane] so `onPlan` and `runPlan` workflows can coordinate with
/// active router mutations. Subclasses may override built-in events or register
/// custom events in their constructor via [on], [onDelegated], or [onPlan]
/// before [init].
class RouterStateMachine extends CommandStateMachine<RouterState, RouterEvent>
    implements NavigationRouter, SystemBackHandleable {
  /// Creates a [RouterStateMachine] starting with [initialRoutes].
  ///
  /// When supplying a custom [stateEmitter], it must already be seeded with an
  /// initial [RouterState].
  RouterStateMachine({
    required List<NavigationRoute> initialRoutes,
    this.parser,
    this.resolver,
    List<Command<RouterState, dynamic>> extraCommands = const [],
    CommandLane? commandLane,
    super.observers,
    super.parentCancelToken,
    super.stateEmitter,
    super.selectorOverrides,
  }) : assert(
         stateEmitter == null || stateEmitter.hasValue,
         'A custom stateEmitter supplied to RouterStateMachine must be seeded.',
       ),
       commandLane = commandLane ?? CommandLane('router.navigation'),
       super(initialState: RouterState(stack: initialRoutes)) {
    registerCapability<NavigationRouter>(this);
    final laneDispatch = DispatchPolicy.onLane(this.commandLane);
    for (final command in extraCommands) {
      onDelegated(command, dispatch: laneDispatch);
    }
    _detachCancel = cancelToken.addListener(_clearQueueAndActive);
  }

  /// Optional parser used by [ResolveRawPathRouterEvent].
  final RouteParser? parser;

  /// Optional resolver used by [ResolveRawPathRouterEvent].
  final RouteResolver<dynamic>? resolver;

  /// Shared FIFO [CommandLane] used by built-in router commands and
  /// constructor [extraCommands].
  final CommandLane commandLane;

  final Set<Type> _registeredEventTypes = <Type>{};
  final Set<Type> _customCommandTypes = <Type>{};
  bool _defaultsRegistered = false;
  final _queue = Queue<_QueueEntry>();
  _QueueEntry? _active;
  Type? _activeType;
  CancelListener? _detachCancel;
  bool _draining = false;

  @override
  void on<Ev extends RouterEvent>(
    Command<RouterState, Ev> command, {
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
  void onPlan<Ev extends RouterEvent>(
    CommandPlan<RouterState, RouterEvent> Function(Ev event) buildPlan, {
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
        PushRouterEvent,
        PopRouterEvent,
        PopUntilRouterEvent,
        ReplaceTopRouterEvent,
        SetStackRouterEvent,
        ResolveRawPathRouterEvent,
      ]) {
        if (!_registeredEventTypes.contains(type)) {
          super.on(_RouterCommand(type, this), dispatch: laneDispatch);
          _registeredEventTypes.add(type);
        }
      }
    }
    return super.init();
  }

  @override
  Future<bool> Function()? onSystemBack;
  @override
  RouterState get currentState => state.value;

  @override
  Future<void> pushRoute(
    NavigationRoute route, {
    bool allowDuplicate = false,
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(
    PushRouterEvent(route, allowDuplicate: allowDuplicate, policy: policy),
  );
  @override
  Future<void> pop({RouterQueuePolicy policy = RouterQueuePolicy.sequential}) =>
      addCompletable(PopRouterEvent(policy: policy));
  @override
  Future<void> popUntil(
    bool Function(NavigationRoute route) predicate, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(PopUntilRouterEvent(predicate, policy: policy));
  @override
  Future<void> replaceTop(
    NavigationRoute route, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(ReplaceTopRouterEvent(route, policy: policy));
  @override
  Future<void> setStack(
    List<NavigationRoute> routes, {
    RouterQueuePolicy policy = RouterQueuePolicy.sequential,
  }) => addCompletable(SetStackRouterEvent(routes, policy: policy));

  @override
  Object? unwrapEvent(RouterEvent event) {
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

  bool _isEventCancelled(RouterEvent event) {
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedRouterEvent &&
          cursor.cancelToken.isCancelled) {
        return true;
      }
      final next = cursor.event;
      if (identical(next, cursor)) break;
      cursor = next;
    }
    return cursor is CancelGuardedRouterEvent && cursor.cancelToken.isCancelled;
  }

  List<CancelToken>? _collectCancelTokens(RouterEvent event) {
    List<CancelToken>? tokens;
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedRouterEvent) {
        (tokens ??= <CancelToken>[]).add(cursor.cancelToken);
      }
      final next = cursor.event;
      if (identical(next, cursor)) break;
      cursor = next;
    }
    return tokens;
  }

  Type _queueEventType(RouterEvent event) {
    final unwrapped = unwrapEvent(event);
    return unwrapped == null ? event.runtimeType : unwrapped.runtimeType;
  }

  bool _queueHasType(Type type) {
    for (final entry in _queue) {
      if (_queueEventType(entry.event) == type) return true;
    }
    return false;
  }

  void _dropQueuedByType(Type type) {
    if (_queue.isEmpty) return;
    List<_QueueEntry>? dropped;
    _queue.removeWhere((entry) {
      if (_queueEventType(entry.event) == type) {
        (dropped ??= <_QueueEntry>[]).add(entry);
        return true;
      }
      return false;
    });
    if (dropped != null) {
      for (final entry in dropped!) {
        entry.settle();
      }
    }
  }

  void _clearQueueAndActive() {
    if (_queue.isNotEmpty) {
      for (final entry in _queue) {
        entry.settle();
      }
      _queue.clear();
    }
    final active = _active;
    _active = null;
    _activeType = null;
    active?.settle();
  }

  @override
  FutureOr<void> scheduleEvent(
    RouterEvent event,
    FutureOr<void> Function(RouterEvent) run, {
    required bool shouldComplete,
  }) {
    if (isDisposed ||
        isDisposing ||
        cancelToken.isCancelled ||
        _isEventCancelled(event)) {
      return null;
    }
    final type = _queueEventType(event);
    if (event.policy == RouterQueuePolicy.droppable &&
        (_activeType == type || _queueHasType(type))) {
      return null;
    }
    if (event.policy == RouterQueuePolicy.restartable) {
      _dropQueuedByType(type);
    }
    if (_active == null && _activeType == null && _queue.isEmpty) {
      _activeType = type;
      try {
        final result = run(event);
        if (result is Future<void>) {
          final entry = _QueueEntry(event, run);
          _active = entry;
          unawaited(
            result.whenComplete(() {
              if (identical(_active, entry)) {
                _active = null;
                _activeType = null;
              }
              entry.settle();
              _drain();
            }),
          );
          return entry.done.future;
        }
      } catch (_) {
        _activeType = null;
        if (_queue.isNotEmpty) _drain();
        rethrow;
      }
      _activeType = null;
      if (_queue.isNotEmpty) _drain();
      return null;
    }
    final entry = _QueueEntry(event, run);
    final tokens = _collectCancelTokens(event);
    if (tokens != null) {
      entry.bindCancelTokens(tokens, () {
        if (_queue.remove(entry)) {
          entry.settle();
        }
      });
    }
    _queue.add(entry);
    _drain();
    return entry.done.future;
  }

  void _drain() {
    if (_draining) return;
    _draining = true;
    try {
      while (_active == null &&
          _activeType == null &&
          _queue.isNotEmpty &&
          !isDisposed &&
          !isDisposing &&
          !cancelToken.isCancelled) {
        final entry = _queue.removeFirst();
        entry.detachCancelListeners();
        if (_isEventCancelled(entry.event)) {
          entry.settle();
          continue;
        }
        _active = entry;
        _activeType = _queueEventType(entry.event);
        var syncDone = false;
        try {
          final result = entry.run(entry.event);
          if (result is Future<void>) {
            unawaited(
              result.whenComplete(() {
                if (identical(_active, entry)) {
                  _active = null;
                  _activeType = null;
                }
                entry.settle();
                _drain();
              }),
            );
          } else {
            syncDone = true;
          }
        } catch (_) {
          if (identical(_active, entry)) {
            _active = null;
            _activeType = null;
          }
          entry.settle();
          if (_queue.isNotEmpty &&
              !isDisposed &&
              !isDisposing &&
              !cancelToken.isCancelled) {
            scheduleMicrotask(_drain);
          }
          rethrow;
        }
        if (syncDone) {
          if (identical(_active, entry)) {
            _active = null;
            _activeType = null;
          }
          entry.settle();
        }
      }
    } finally {
      _draining = false;
    }
  }

  /// Detaches parent cancellation, drains queued work, and disposes state.
  ///
  /// Subclasses overriding this method MUST invoke `super.dispose`.
  @override
  @mustCallSuper
  FutureOr<void> dispose() {
    _detachCancel?.call();
    _detachCancel = null;
    _clearQueueAndActive();
    onSystemBack = null;
    return super.dispose();
  }

  RouterEvent _unwrapEvent(RouterEvent raw) {
    Object? cursor = raw;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      final next = cursor.event;
      if (identical(next, cursor) || next is! RouterEvent) break;
      cursor = next;
    }
    return cursor is RouterEvent ? cursor : raw;
  }

  /// Applies the built-in navigation transition for [context.event].
  ///
  /// Overriding commands may invoke this helper after custom guards or async
  /// preconditions to reuse default stack mutation behavior.
  void applyDefaultRouterEvent(
    CommandContext<RouterState, RouterEvent> context,
  ) => _apply(context);

  /// Applies a resolved [routes] list with [mutation] onto [context].
  void applyResolvedRoutes(
    CommandContext<RouterState, RouterEvent> context,
    List<NavigationRoute> routes,
    RouteStackMutationType mutation,
  ) => _applyResolved(context, routes, mutation);

  void _apply(CommandContext<RouterState, RouterEvent> context) {
    final event = _unwrapEvent(context.event);
    final stack = context.currentState.stack;
    switch (event) {
      case PushRouterEvent():
        if (event.allowDuplicate || stack.last.path != event.route.path) {
          context.emit(RouterState(stack: [...stack, event.route]));
        }
      case PopRouterEvent():
        if (stack.length > 1) {
          final identity = event.pageIdentity;
          if (identity == null) {
            context.emit(
              RouterState(stack: stack.sublist(0, stack.length - 1)),
            );
          } else {
            final current = context.currentState;
            final next = [
              for (var i = 0; i < stack.length; i++)
                if (current.pageIdentityAt(i) != identity) stack[i],
            ];
            if (next.length != stack.length) {
              context.emit(RouterState(stack: next));
            }
          }
        }
      case PopUntilRouterEvent():
        var end = stack.length;
        while (end > 1 && !event.predicate(stack[end - 1])) {
          end--;
        }
        if (end != stack.length) {
          context.emit(RouterState(stack: stack.sublist(0, end)));
        }
      case ReplaceTopRouterEvent():
        context.emit(
          RouterState(
            stack: List<NavigationRoute>.generate(
              stack.length,
              (i) => i == stack.length - 1 ? event.route : stack[i],
              growable: false,
            ),
          ),
        );
      case SetStackRouterEvent():
        context.emit(RouterState(stack: event.routes));
      case ResolveRawPathRouterEvent():
        final routeParser = parser;
        final routeResolver = resolver;
        if (routeParser == null || routeResolver == null) {
          throw StateError(
            'Configure a RouteParser and RouteResolver to resolve URLs.',
          );
        }
        final result = routeResolver.resolve(
          routeParser.parseResult(event.uri),
          entryType: event.entryType,
          mutationType: event.mutationType,
        );
        switch (result) {
          case RouteResolveRejected():
            return;
          case RouteResolveProceed(:final routes, :final mutationType):
            _applyResolved(context, routes, mutationType);
          case RouteResolveRedirect(:final routes, :final mutationType):
            _applyResolved(context, routes, mutationType);
        }
      default:
        throw UnsupportedError(
          "Unsupported router event: ${event.runtimeType}",
        );
    }
  }

  void _applyResolved(
    CommandContext<RouterState, RouterEvent> context,
    List<NavigationRoute> routes,
    RouteStackMutationType mutation,
  ) {
    final stack = context.currentState.stack;
    switch (mutation) {
      case RouteStackMutationType.none:
        return;
      case RouteStackMutationType.setStack:
        context.emit(RouterState(stack: routes));
      case RouteStackMutationType.push:
        final next = [...stack];
        var changed = false;
        for (final route in routes) {
          if (next.last.path != route.path) {
            next.add(route);
            changed = true;
          }
        }
        if (changed) context.emit(RouterState(stack: next));
      case RouteStackMutationType.replaceTop:
        if (routes.isEmpty) {
          throw ArgumentError.value(routes, 'routes', 'Cannot be empty');
        }
        context.emit(
          RouterState(
            stack: [...stack.sublist(0, stack.length - 1), ...routes],
          ),
        );
      case RouteStackMutationType.pop:
        if (stack.length > 1) {
          context.emit(RouterState(stack: stack.sublist(0, stack.length - 1)));
        }
      case RouteStackMutationType.popUntil:
        if (routes.isEmpty) {
          throw ArgumentError.value(
            routes,
            'routes',
            'A target route is required',
          );
        }
        var end = stack.length;
        while (end > 1 && stack[end - 1].path != routes.last.path) {
          end--;
        }
        if (end != stack.length) {
          context.emit(RouterState(stack: stack.sublist(0, end)));
        }
    }
  }
}

final class _RouterCommand extends Command<RouterState, RouterEvent> {
  const _RouterCommand(this.eventType, this.router);
  @override
  final Type eventType;
  final RouterStateMachine router;
  @override
  void execute(CommandContext<RouterState, RouterEvent> context) =>
      router._apply(context);
}

final class _QueueEntry {
  _QueueEntry(this.event, this.run);
  final RouterEvent event;
  final FutureOr<void> Function(RouterEvent) run;
  final done = Completer<void>();
  List<CancelListener>? _cancelDetachers;

  void bindCancelTokens(List<CancelToken> tokens, void Function() onCancelled) {
    final detachers = <CancelListener>[];
    for (final token in tokens) {
      detachers.add(token.addListener(onCancelled));
    }
    _cancelDetachers = detachers;
  }

  void detachCancelListeners() {
    final detachers = _cancelDetachers;
    if (detachers == null) return;
    _cancelDetachers = null;
    for (final detach in detachers) {
      detach();
    }
  }

  void settle() {
    detachCancelListeners();
    if (!done.isCompleted) done.complete();
  }
}
