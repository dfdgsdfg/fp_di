import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Stable [OverlayNavigator] proxy delegating to an active scoped
/// [OverlayNavigator] across session or phase switches.
final class SwitchingOverlayNavigator implements OverlayNavigator {
  /// Creates a [SwitchingOverlayNavigator] initially delegating to
  /// [initialNavigator].
  SwitchingOverlayNavigator({
    required OverlayNavigator initialNavigator,
    bool disposeActiveOnDispose = false,
    bool syncCurrentPatternPath = true,
  }) : this._(
         initialNavigator: initialNavigator,
         disposeActiveOnDispose: disposeActiveOnDispose,
         syncCurrentPatternPath: syncCurrentPatternPath,
         navigatorSignal: null,
       );

  /// Creates a declarative [SwitchingOverlayNavigator] driven by
  /// [navigatorSignal].
  ///
  /// Signal updates switch delegation atomically via `switchLatest` semantics
  /// and reject imperative [switchNavigator] calls.
  factory SwitchingOverlayNavigator.fromSignal(
    Signal<OverlayNavigator> navigatorSignal, {
    bool disposeActiveOnDispose = false,
    bool syncCurrentPatternPath = true,
  }) => SwitchingOverlayNavigator._(
    initialNavigator: navigatorSignal.value,
    disposeActiveOnDispose: disposeActiveOnDispose,
    syncCurrentPatternPath: syncCurrentPatternPath,
    navigatorSignal: navigatorSignal,
  );

  SwitchingOverlayNavigator._({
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

  static OverlayNavigator _requireLiveNavigator(OverlayNavigator navigator) {
    if (navigator.isDisposed) {
      throw StateError(
        'Cannot attach a disposed OverlayNavigator to '
        'SwitchingOverlayNavigator.',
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
  OverlayNavigator? get activeNavigator => _activeNavigator;

  /// Monotonic switch generation incremented on every navigator switch.
  int get scopeGeneration => _generation;

  @override
  StateSource<OverlayNavigatorState> get state => _emitter;

  @override
  OverlayNavigatorState get currentState => _emitter.value;

  @override
  bool get isDisposed => _disposed;

  /// Synchronously switches delegation to [nextNavigator], incrementing
  /// [scopeGeneration] and emitting [nextNavigator]'s current state.
  void switchNavigator(OverlayNavigator nextNavigator) {
    if (_navigatorSignal != null) {
      throw StateError(
        'Cannot call switchNavigator on a signal-driven '
        'SwitchingOverlayNavigator.',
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
      throw StateError('Cannot switch a disposed SwitchingOverlayNavigator.');
    }
    _requireLiveNavigator(nextNavigator);
    final previousPath = _emitter.value.currentPatternPath;
    _unlistenActive?.call();
    _unlistenActive = null;
    _generation++;
    _activeNavigator = nextNavigator;
    _unlistenActive = nextNavigator.state.listen(
      (next) => _onActiveState(nextNavigator, next),
    );
    if (_syncCurrentPatternPath &&
        previousPath != null &&
        nextNavigator.currentState.currentPatternPath == null) {
      nextNavigator.add(RouteChangedOverlayEvent(previousPath));
    }
    _emitter.emit(nextNavigator.currentState);
  }

  void _onActiveState(OverlayNavigator source, OverlayNavigatorState next) {
    if (_disposed || !identical(_activeNavigator, source)) return;
    _emitter.emit(next);
  }

  void _settleEvent(Object event) {
    if (event is CompletableEvent && !event.completer.isCompleted) {
      event.completer.complete();
    }
  }

  @override
  void add(OverlayNavigatorEvent event) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      _settleEvent(event);
      return;
    }
    active.add(event);
  }

  @override
  Future<void> addCompletable(OverlayNavigatorEvent event) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      _settleEvent(event);
      return Future<void>.value();
    }
    return active.addCompletable(event);
  }

  @override
  Future<void> push(OverlayRoute<dynamic> route) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      route.onDismiss(null);
      return Future<void>.value();
    }
    return active.push(route);
  }

  @override
  Future<void> pop(IdentityKey key, [Object? result]) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      return Future<void>.value();
    }
    return active.pop(key, result);
  }

  @override
  Future<void> popByPrefix(
    IdentityKey prefix, {
    bool includePinned = false,
    bool includePersistent = false,
  }) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      return Future<void>.value();
    }
    return active.popByPrefix(
      prefix,
      includePinned: includePinned,
      includePersistent: includePersistent,
    );
  }

  @override
  Future<void> popAll({
    bool includePinned = false,
    bool includePersistent = false,
  }) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      return Future<void>.value();
    }
    return active.popAll(
      includePinned: includePinned,
      includePersistent: includePersistent,
    );
  }

  @override
  Future<void> setStack(
    List<OverlayRoute<dynamic>> routes, {
    bool preservePinned = true,
    bool preservePersistent = true,
  }) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      for (final route in routes) {
        route.onDismiss(null);
      }
      return Future<void>.value();
    }
    return active.setStack(
      routes,
      preservePinned: preservePinned,
      preservePersistent: preservePersistent,
    );
  }

  @override
  Future<void> setCurrentPatternPath(PatternPath<Object?>? patternPath) {
    final active = _activeNavigator;
    if (_disposed || active == null || active.isDisposed) {
      return Future<void>.value();
    }
    return active.setCurrentPatternPath(patternPath);
  }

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
    if (_disposeActiveOnDispose &&
        active is LifecycleManageable &&
        !(active as LifecycleManageable).isDisposed) {
      await (active as LifecycleManageable).dispose();
    }
    _emitter.close();
  }
}
