import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Stable [OverlayNavigator] proxy delegating to an active scoped
/// [OverlayNavigator] across session or phase switches.
final class OverlayNavigatorProxy implements OverlayNavigatorHost {
  /// Creates an [OverlayNavigatorProxy] initially delegating to
  /// [initialNavigator].
  OverlayNavigatorProxy({
    required OverlayNavigator initialNavigator,
    bool disposeActiveOnDispose = false,
    bool syncCurrentPatternPath = true,
  }) : this._(
         initialNavigator: initialNavigator,
         disposeActiveOnDispose: disposeActiveOnDispose,
         syncCurrentPatternPath: syncCurrentPatternPath,
         navigatorSignal: null,
       );

  /// Creates a declarative [OverlayNavigatorProxy] driven by
  /// [navigatorSignal].
  ///
  /// Signal updates switch delegation atomically via `switchLatest` semantics
  /// and reject imperative [switchNavigator] calls.
  factory OverlayNavigatorProxy.fromSignal(
    Signal<OverlayNavigator> navigatorSignal, {
    bool disposeActiveOnDispose = false,
    bool syncCurrentPatternPath = true,
  }) => OverlayNavigatorProxy._(
    initialNavigator: navigatorSignal.value,
    disposeActiveOnDispose: disposeActiveOnDispose,
    syncCurrentPatternPath: syncCurrentPatternPath,
    navigatorSignal: navigatorSignal,
  );

  OverlayNavigatorProxy._({
    required OverlayNavigator initialNavigator,
    required bool disposeActiveOnDispose,
    required bool syncCurrentPatternPath,
    required Signal<OverlayNavigator>? navigatorSignal,
  }) : _disposeActiveOnDispose = disposeActiveOnDispose,
       _syncCurrentPatternPath = syncCurrentPatternPath,
       _navigatorSignal = navigatorSignal,
       _activeNavigator = _requireLiveNavigator(initialNavigator),
       _emitter = SeededStateEmitter<OverlayNavigatorState>(
         initialState: initialNavigator.currentState,
       ) {
    _unlistenActive = initialNavigator.state.listen(
      (next) => _onActiveState(initialNavigator, next),
    );
    _navigatorSignal?.addListener(_onSignalChanged);
  }

  static bool _isInactive(OverlayNavigator? navigator) {
    if (navigator == null || navigator.isDisposed) return true;
    return navigator is LifecycleManageable &&
        (navigator as LifecycleManageable).isDisposing;
  }

  static OverlayNavigator _requireLiveNavigator(OverlayNavigator navigator) {
    if (_isInactive(navigator)) {
      throw StateError(
        'Cannot attach a disposed OverlayNavigator to '
        'OverlayNavigatorProxy.',
      );
    }
    if (navigator is LifecycleManageable &&
        !(navigator as LifecycleManageable).isInitialized) {
      throw StateError(
        'Cannot attach an uninitialized OverlayNavigator to '
        'OverlayNavigatorProxy.',
      );
    }
    return navigator;
  }

  final bool _disposeActiveOnDispose;
  final bool _syncCurrentPatternPath;
  final SeededStateEmitter<OverlayNavigatorState> _emitter;

  Signal<OverlayNavigator>? _navigatorSignal;
  OverlayNavigator? _activeNavigator;
  void Function()? _unlistenActive;
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  /// Currently attached delegate navigator, or `null` once disposed.
  @override
  OverlayNavigator? get activeNavigator => _activeNavigator;

  /// Monotonic switch generation incremented on every navigator switch.
  @override
  int get scopeGeneration => _generation;

  @override
  StateSource<OverlayNavigatorState> get state => _emitter;

  @override
  OverlayNavigatorState get currentState {
    if (_disposed || _isInactive(_activeNavigator)) {
      return OverlayNavigatorState(
        currentPatternPath: _emitter.value.currentPatternPath,
      );
    }
    return _emitter.value;
  }

  @override
  bool get isDisposed => _disposed;

  /// Synchronously switches delegation to [nextNavigator], incrementing
  /// [scopeGeneration] and emitting [nextNavigator]'s current state.
  void switchNavigator(OverlayNavigator nextNavigator) {
    if (_navigatorSignal != null) {
      throw StateError(
        'Cannot call switchNavigator on a signal-driven '
        'OverlayNavigatorProxy.',
      );
    }
    _applySwitch(nextNavigator);
  }

  void _onSignalChanged() {
    if (_disposed) return;
    final signal = _navigatorSignal;
    if (signal == null) return;
    final next = signal.value;
    if (identical(next, _activeNavigator)) return;
    _applySwitch(next);
  }

  void _applySwitch(OverlayNavigator nextNavigator) {
    if (_disposed) {
      throw StateError('Cannot switch a disposed OverlayNavigatorProxy.');
    }
    _requireLiveNavigator(nextNavigator);
    final previousPath = _emitter.value.currentPatternPath;
    _unlistenActive?.call();
    _unlistenActive = null;
    _generation++;
    _activeNavigator = nextNavigator;
    // Sync path before subscribing so synchronous updates emit once cleanly.
    if (_syncCurrentPatternPath &&
        nextNavigator.currentState.currentPatternPath != previousPath) {
      nextNavigator.add(RouteChangedOverlayEvent(previousPath));
    }
    _unlistenActive = nextNavigator.state.listen(
      (next) => _onActiveState(nextNavigator, next),
    );
    _emitter.emit(nextNavigator.currentState);
  }

  void _onActiveState(OverlayNavigator source, OverlayNavigatorState next) {
    if (_disposed || !identical(_activeNavigator, source)) return;
    if (identical(next, _emitter.value)) return;
    _emitter.emit(next);
  }

  static void _completeIfCompletable(Object? candidate) {
    if (candidate is CompletableEvent && !candidate.completer.isCompleted) {
      candidate.completer.complete();
    }
  }

  void _settleDroppedEvent(Object? event) {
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
      _completeIfCompletable(cursor);
      if (cursor is DelegatableEvent) {
        final next = cursor.event;
        if (identical(next, cursor)) break;
        cursor = next;
      } else {
        break;
      }
    }
  }

  static bool _isEventCancelled(OverlayNavigatorEvent event) {
    Object? cursor = event;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      if (cursor is CancelGuardedOverlayEvent &&
          cursor.cancelToken.isCancelled) {
        return true;
      }
      final next = cursor.event;
      if (identical(next, cursor)) break;
      cursor = next;
    }
    return cursor is CancelGuardedOverlayEvent &&
        cursor.cancelToken.isCancelled;
  }

  @override
  void add(OverlayNavigatorEvent event) {
    final active = _activeNavigator;
    if (_disposed || _isInactive(active) || _isEventCancelled(event)) {
      _settleDroppedEvent(event);
      return;
    }
    active!.add(event);
  }

  @override
  Future<void> addCompletable(OverlayNavigatorEvent event) {
    final active = _activeNavigator;
    if (_disposed || _isInactive(active) || _isEventCancelled(event)) {
      _settleDroppedEvent(event);
      return Future<void>.value();
    }
    return active!.addCompletable(event);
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

  /// Detaches subscriptions and closes this proxy's state emitter.
  Future<void> dispose() => _disposeFuture ??= _performDispose();

  Future<void> _performDispose() async {
    if (_disposed) return;
    _disposed = true;
    _navigatorSignal?.removeListener(_onSignalChanged);
    _navigatorSignal = null;
    _unlistenActive?.call();
    _unlistenActive = null;
    final active = _activeNavigator;
    _activeNavigator = null;
    try {
      if (_disposeActiveOnDispose && active != null && !_isInactive(active)) {
        if (active is LifecycleManageable) {
          await (active as LifecycleManageable).dispose();
        } else if (active is OverlayNavigatorProxy) {
          await active.dispose();
        }
      }
    } finally {
      _emitter.close();
    }
  }
}
