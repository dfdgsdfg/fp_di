import 'dart:async';

import 'package:temporal_prop_core/runtime.dart';

import '../../fp_di.dart';
import '../../temporal.dart';

/// Test and debug [ScopeBase] decorator that records lifecycle transitions,
/// errors, disposal holds, child scopes, and teardown onto a [TemporalMonitor].
///
/// Direct construction and [attachHost] create a monitor immediately (and
/// auto-register with [TemporalTestZone.current]). Production composition roots
/// needing zero-cost release builds SHOULD use [wrap], which returns the raw
/// delegate directly when Dart assertions are disabled or
/// [TemporalRegistry.enabled] is `false`.
///
/// {@category Observation}
final class TemporalScope extends ScopeBase {
  /// Creates a temporal observer wrapping [delegate] using [spec].
  TemporalScope(
    super.delegate, {
    required DiTemporalSpec spec,
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
    bool captureInitial = true,
  }) : _childSpec = childSpec,
       _onTemporalViolation = onTemporalViolation,
       _monitor = spec.createMonitor(name: name ?? spec.debugLabel ?? 'Scope') {
    var listenerAdded = false;
    try {
      final initial = delegate.state;
      _lastState = initial;
      if (captureInitial) {
        _monitor.onCreate(initialState: initial);
      }
      delegate.addListener(_onDelegateChanged);
      listenerAdded = true;
      _errorSubscription = delegate.errors.listen(
        _onDelegateError,
        cancelOnError: false,
      );
    } catch (_) {
      if (listenerAdded) {
        delegate.removeListener(_onDelegateChanged);
      }
      unawaited(_errorSubscription?.cancel());
      _errorSubscription = null;
      _childSpec = null;
      _onTemporalViolation = null;
      _monitor.disposeMonitor();
      rethrow;
    }
  }

  /// Attaches a [TemporalScope] to [delegate] when [host.temporalSpec] returns
  /// a non-null [DiTemporalSpec]; otherwise returns `null`.
  static TemporalScope? attachHost(
    DiTemporalSpecifiable host,
    Scope delegate, {
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
    bool captureInitial = true,
  }) {
    final spec = host.temporalSpec;
    if (spec == null) return null;
    return TemporalScope(
      delegate,
      spec: spec,
      name: name,
      childSpec: childSpec,
      onTemporalViolation: onTemporalViolation,
      captureInitial: captureInitial,
    );
  }

  /// Conditionally wraps [delegate] in a [TemporalScope] only inside Dart
  /// `assert(...)` when `TemporalRegistry.enabled` is `true`.
  ///
  /// Returns [delegate] untouched in release AOT builds so [spec],
  /// [TemporalScope], and `TemporalMonitor` tree-shake completely.
  @pragma('vm:prefer-inline')
  static Scope wrap(
    Scope delegate, {
    required DiTemporalSpec Function() spec,
    String? name,
    DiTemporalSpec? Function(Scope childScope)? childSpec,
    void Function(TemporalViolation violation, StackTrace stackTrace)?
    onTemporalViolation,
  }) {
    var wrapped = delegate;
    assert(() {
      if (TemporalRegistry.enabled) {
        wrapped = TemporalScope(
          delegate,
          spec: spec(),
          name: name,
          childSpec: childSpec,
          onTemporalViolation: onTemporalViolation,
        );
      }
      return true;
    }());
    return wrapped;
  }

  DiTemporalSpec? Function(Scope childScope)? _childSpec;
  void Function(TemporalViolation violation, StackTrace stackTrace)?
  _onTemporalViolation;
  final TemporalMonitor<
    ScopeState,
    DiException,
    ScopeTemporalEvent,
    Never,
    Never
  >
  _monitor;

  StreamSubscription<DiException>? _errorSubscription;
  late ScopeState _lastState;
  int _openHoldCount = 0;
  bool _inExplicitDispose = false;
  bool _pendingDisposalRequest = false;
  bool _pendingIgnoreHolds = false;
  TemporalViolation? _pendingRequestViolation;
  bool _observerDisposed = false;

  /// The live runtime monitor attached to this scope.
  TemporalMonitor<ScopeState, DiException, ScopeTemporalEvent, Never, Never>
  get monitor => _monitor;

  /// Verifies that no bounded liveness obligations remain unresolved.
  void checkQuiescence() => _monitor.checkQuiescence();

  @override
  Future<Scope> initialize() async {
    if (!_observerDisposed) {
      try {
        _monitor
          ..onEvent(const ScopeInitializeRequested())
          ..onTransitionStatus(TemporalTransitionStatus.busy);
      } on TemporalViolation catch (violation, stackTrace) {
        final handler = _onTemporalViolation;
        if (handler == null) rethrow;
        handler(violation, stackTrace);
      }
    }
    try {
      await delegate.initialize();
    } catch (error) {
      if (!_observerDisposed && error is! TemporalViolation) {
        try {
          _lastState = delegate.state;
          _monitor.onFailure(error);
          _monitor.onStateChange(
            _lastState,
            event: ScopeInitializeFailed(error),
          );
          _monitor.onTransitionStatus(TemporalTransitionStatus.failure);
        } on TemporalViolation catch (violation, stackTrace) {
          _routeViolation(violation, stackTrace);
        }
      }
      rethrow;
    }
    if (!_observerDisposed) {
      final settled = delegate.state;
      _lastState = settled;
      try {
        _monitor
          ..onStateChange(settled, event: const ScopeInitialized())
          ..onTransitionStatus(TemporalTransitionStatus.idle);
      } on TemporalViolation catch (violation, stackTrace) {
        final handler = _onTemporalViolation;
        if (handler == null) rethrow;
        handler(violation, stackTrace);
      }
    }
    return this;
  }

  @override
  DisposeHold disposeHold({String? debugLabel}) {
    final inner = delegate.disposeHold(debugLabel: debugLabel);
    if (_observerDisposed) return inner;
    _openHoldCount++;
    try {
      _monitor.onEvent(ScopeHoldOpened(debugLabel, _openHoldCount));
    } on TemporalViolation catch (violation, stackTrace) {
      _routeViolation(violation, stackTrace);
    }
    return _TemporalDisposeHold(
      inner,
      onClose: () {
        if (_openHoldCount > 0) {
          _openHoldCount--;
        }
        if (!_observerDisposed) {
          try {
            _monitor.onEvent(ScopeHoldClosed(debugLabel, _openHoldCount));
          } on TemporalViolation catch (violation, stackTrace) {
            _routeViolation(violation, stackTrace);
          }
        }
      },
    );
  }

  @override
  Scope child({Module? module}) {
    final rawChild = delegate.child(module: module);
    if (!_observerDisposed) {
      try {
        _monitor.onEvent(ScopeChildCreated(module?.toString()));
      } on TemporalViolation catch (violation, stackTrace) {
        _routeViolation(violation, stackTrace);
      }
    }
    final specFactory = _childSpec;
    if (specFactory != null) {
      final resolved = specFactory(rawChild);
      if (resolved != null) {
        return TemporalScope(
          rawChild,
          spec: resolved,
          childSpec: _childSpec,
          onTemporalViolation: _onTemporalViolation,
        );
      }
    }
    return rawChild;
  }

  @override
  Future<void> dispose({bool ignoreHolds = false}) async {
    var hasPendingError = false;
    TemporalViolation? requestViolation;
    TemporalViolation? finalizeViolation;
    if (!_observerDisposed) {
      _pendingDisposalRequest = true;
      _pendingIgnoreHolds = ignoreHolds;
      _pendingRequestViolation = null;
      _inExplicitDispose = true;
    }
    try {
      await delegate.dispose(ignoreHolds: ignoreHolds);
      _flushPendingDisposalRequest();
    } catch (error) {
      _pendingDisposalRequest = false;
      hasPendingError = true;
      if (!_observerDisposed && error is! TemporalViolation) {
        try {
          _monitor
            ..onFailure(error)
            ..onTransitionStatus(TemporalTransitionStatus.failure);
        } on TemporalViolation catch (violation, stackTrace) {
          _routeViolation(violation, stackTrace);
        }
      }
      rethrow;
    } finally {
      _pendingDisposalRequest = false;
      if (delegate.state.phase == ScopePhase.disposed) {
        finalizeViolation = _finalizeObserver(
          preservePendingError: hasPendingError,
        );
      }
      requestViolation = _pendingRequestViolation;
      _pendingRequestViolation = null;
      _inExplicitDispose = false;
    }
    if (finalizeViolation != null) {
      throw finalizeViolation;
    }
    if (requestViolation != null) {
      throw requestViolation;
    }
  }

  void _flushPendingDisposalRequest() {
    if (!_pendingDisposalRequest || _observerDisposed) return;
    _pendingDisposalRequest = false;
    try {
      _monitor
        ..onEvent(ScopeDisposalRequested(_pendingIgnoreHolds))
        ..onTransitionStatus(TemporalTransitionStatus.busy);
    } on TemporalViolation catch (violation, stackTrace) {
      final handler = _onTemporalViolation;
      if (handler != null) {
        handler(violation, stackTrace);
      } else {
        _pendingRequestViolation ??= violation;
      }
    }
  }

  void _onDelegateChanged() {
    if (_observerDisposed) return;
    if (_pendingDisposalRequest && delegate.isDisposed) {
      _flushPendingDisposalRequest();
    }
    final next = delegate.state;
    final diff = next.changedSince(_lastState);
    _lastState = next;
    try {
      _monitor.onStateChange(
        next,
        event: ScopeTransitioned(delegate.revision, diff),
      );
    } on TemporalViolation catch (violation, stackTrace) {
      _routeViolation(violation, stackTrace);
    }
    if (next.phase == ScopePhase.disposed &&
        !_inExplicitDispose &&
        !_observerDisposed) {
      _finalizeObserver();
    }
  }

  void _onDelegateError(DiException exception) {
    if (_observerDisposed) return;
    try {
      _monitor.onNotification(exception);
    } on TemporalViolation catch (violation, stackTrace) {
      _routeViolation(violation, stackTrace);
    }
  }

  TemporalViolation? _finalizeObserver({bool preservePendingError = false}) {
    if (_observerDisposed) return null;
    _observerDisposed = true;
    delegate.removeListener(_onDelegateChanged);
    unawaited(_errorSubscription?.cancel());
    _errorSubscription = null;
    try {
      _lastState = delegate.state;
      _monitor
        ..onStateChange(_lastState, event: const ScopeDisposed())
        ..onDispose();
      return null;
    } on TemporalViolation catch (violation, stackTrace) {
      if (_onTemporalViolation != null ||
          preservePendingError ||
          !_inExplicitDispose) {
        _routeViolation(violation, stackTrace);
        return null;
      }
      return violation;
    } finally {
      _monitor.disposeMonitor();
      _childSpec = null;
      _onTemporalViolation = null;
    }
  }

  void _routeViolation(TemporalViolation violation, StackTrace stackTrace) {
    final handler = _onTemporalViolation;
    if (handler != null) {
      handler(violation, stackTrace);
      return;
    }
    Zone.current.handleUncaughtError(violation, stackTrace);
  }
}

final class _TemporalDisposeHold implements DisposeHold {
  _TemporalDisposeHold(this._inner, {required void Function() onClose})
    : _onClose = onClose;

  DisposeHold? _inner;
  void Function()? _onClose;
  bool _closed = false;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    final onClose = _onClose;
    final inner = _inner;
    _onClose = null;
    _inner = null;
    try {
      onClose?.call();
    } finally {
      inner?.close();
    }
  }
}
