import 'dart:async';

import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../formula/temporal_spec.dart';
import '../trace/temporal_snapshot.dart';
import '../trace/trace_buffer.dart';
import 'past_evaluator.dart';
import 'temporal_test_zone.dart';

/// Sink interface receiving lifecycle and channel events from a ViewModel,
/// state machine, widget observer, or async zone.
abstract interface class TemporalSink<S, N, E, ExtE, ExtN> {
  /// Records subject creation with optional initial channels.
  ///
  /// Set [hasInitialState] to `true` when [initialState] is an explicit `null`
  /// value of a nullable [S] type.
  void onCreate({
    S? initialState,
    bool hasInitialState = false,
    WidgetLifecycleSnapshot? widget,
    AsyncLifecycleSnapshot? asyncEnv,
  });

  /// Records an internal event emission.
  void onEvent(E event, {String? label});

  /// Records a state update, optionally associated with [event].
  void onStateChange(S nextState, {E? event, String? label});

  /// Records a transition lifecycle status change.
  void onTransitionStatus(TemporalTransitionStatus status, {String? label});

  /// Records an internal notification emission.
  void onNotification(N notification, {String? label});

  /// Records an external event received by the subject.
  void onExternalEvent(ExtE externalEvent, {String? label});

  /// Records an external notification emitted by the subject.
  void onExternalNotification(ExtN externalNotification, {String? label});

  /// Records a failure observed on the subject.
  void onFailure(Object failure, {String? label});

  /// Records an updated widget lifecycle snapshot.
  void onWidgetLifecycle(WidgetLifecycleSnapshot widget, {String? label});

  /// Records an updated async environment snapshot.
  void onAsyncLifecycle(AsyncLifecycleSnapshot asyncEnv, {String? label});

  /// Records subject disposal and verifies liveness obligations.
  void onDispose();

  /// Fails if any liveness obligation remains unresolved at quiescence.
  void checkQuiescence();
}

/// Online runtime temporal logic monitor.
///
/// Designed to be attached inside Dart `assert(...)` blocks so that release AOT
/// builds strip the monitor completely (zero runtime cost).
final class TemporalMonitor<S, N, E, ExtE, ExtN>
    implements TemporalSink<S, N, E, ExtE, ExtN>, ManagedTemporalMonitor {
  /// Zone value key set to `true` while [TemporalMonitor] schedules its own
  /// internal `within: Duration` deadline timers so external async trackers
  /// (such as `TemporalAsyncZone`) do not count monitor timers as user timers.
  static const Symbol internalTimerZoneKey = #temporal_prop_internal_timer;

  @override
  final String name;

  /// List of temporal properties monitored on recorded snapshots.
  final List<SnapshotProperty<S, N, E, ExtE, ExtN>> properties;
  final TraceRingBuffer<TemporalSnapshot<S, N, E, ExtE, ExtN>> _trace;

  final List<_CompiledProperty<S, N, E, ExtE, ExtN>> _compiled = [];
  final Map<String, TemporalPropertyCoverage> _coverage = {};
  late final _ViolationCallback<S, N, E, ExtE, ExtN> _violationEmitter =
      _emitViolation;
  late final _TimerScheduler<S, N, E, ExtE, ExtN> _timerScheduler =
      _scheduleLivenessTimer;

  int _stepIndex = 0;
  S? _currentState;
  bool _hasState = false;
  TemporalTransitionStatus _status = TemporalTransitionStatus.init;
  bool _disposed = false;
  WidgetLifecycleSnapshot? _widget;
  AsyncLifecycleSnapshot? _asyncEnv;
  bool _created = false;
  bool _monitorDisposed = false;
  TemporalZoneSession? _session;

  /// Creates an online monitor evaluating [properties] on each snapshot.
  TemporalMonitor({
    required this.name,
    required this.properties,
    int maxTraceHistory = 64,
  }) : _trace = TraceRingBuffer<TemporalSnapshot<S, N, E, ExtE, ExtN>>(
         maxTraceHistory,
       ) {
    for (final prop in properties) {
      if (_coverage.containsKey(prop.name)) {
        throw ArgumentError.value(
          prop.name,
          'properties',
          'Duplicate temporal property name "${prop.name}"',
        );
      }
      final cov = TemporalPropertyCoverage(
        propertyName: prop.name,
        propertyKind: prop.kindLabel,
      );
      _coverage[prop.name] = cov;
      _compiled.add(_CompiledProperty.fromProperty(prop, cov));
    }
    final session = TemporalTestZone.current;
    if (session != null) {
      _session = session;
      session.registerMonitor(this);
    }
  }

  @override
  Map<String, TemporalPropertyCoverage> get coverage =>
      Map<String, TemporalPropertyCoverage>.unmodifiable(_coverage);

  /// Recent trace snapshots retained by this monitor.
  List<TemporalSnapshot<S, N, E, ExtE, ExtN>> get trace => _trace.toList();

  /// Number of steps recorded so far.
  int get currentStepIndex => _stepIndex;

  @override
  void onCreate({
    S? initialState,
    bool hasInitialState = false,
    WidgetLifecycleSnapshot? widget,
    AsyncLifecycleSnapshot? asyncEnv,
  }) {
    if (_created) return;
    if (hasInitialState && initialState == null && null is! S) {
      throw ArgumentError.value(
        initialState,
        'initialState',
        'hasInitialState cannot be true with null for non-nullable state '
            'type $S.',
      );
    }
    _created = true;
    if (hasInitialState || initialState != null) {
      _currentState = initialState;
      _hasState = true;
    }
    if (widget != null) _widget = widget;
    if (asyncEnv != null) _asyncEnv = asyncEnv;

    _recordStep(
      TemporalStepKind.create,
      prevState: null,
      hasPrevState: false,
      state: _currentState,
    );
  }

  @override
  void onEvent(E event, {String? label}) {
    _ensureCreated();
    _recordStep(TemporalStepKind.event, event: event, label: label);
  }

  @override
  void onStateChange(S nextState, {E? event, String? label}) {
    _ensureCreated();
    final hadState = _hasState;
    final prev = hadState ? _currentState : null;
    _currentState = nextState;
    _hasState = true;
    _recordStep(
      event != null
          ? TemporalStepKind.transition
          : TemporalStepKind.stateChange,
      prevState: prev,
      hasPrevState: hadState,
      state: nextState,
      event: event,
      label: label,
    );
  }

  @override
  void onTransitionStatus(TemporalTransitionStatus status, {String? label}) {
    _ensureCreated();
    _status = status;
    _recordStep(TemporalStepKind.transitionStatus, label: label);
  }

  @override
  void onNotification(N notification, {String? label}) {
    _ensureCreated();
    _recordStep(
      TemporalStepKind.notification,
      notification: notification,
      label: label,
    );
  }

  @override
  void onExternalEvent(ExtE externalEvent, {String? label}) {
    _ensureCreated();
    _recordStep(
      TemporalStepKind.externalEvent,
      externalEvent: externalEvent,
      label: label,
    );
  }

  @override
  void onExternalNotification(ExtN externalNotification, {String? label}) {
    _ensureCreated();
    _recordStep(
      TemporalStepKind.externalNotification,
      externalNotification: externalNotification,
      label: label,
    );
  }

  @override
  void onFailure(Object failure, {String? label}) {
    _ensureCreated();
    _recordStep(TemporalStepKind.failure, failure: failure, label: label);
  }

  @override
  void onWidgetLifecycle(WidgetLifecycleSnapshot widget, {String? label}) {
    _ensureCreated();
    _widget = widget;
    _recordStep(TemporalStepKind.widgetLifecycle, label: label);
  }

  @override
  void onAsyncLifecycle(AsyncLifecycleSnapshot asyncEnv, {String? label}) {
    _ensureCreated();
    _asyncEnv = asyncEnv;
    _recordStep(TemporalStepKind.asyncLifecycle, label: label);
  }

  @override
  void onDispose() {
    if (_disposed) return;
    try {
      _ensureCreated();
      _disposed = true;
      _runCheckingBatch((emit) {
        for (final compiled in _compiled) {
          if (compiled is _LivenessCompiled<S, N, E, ExtE, ExtN> &&
              compiled.allowDispose) {
            compiled.clearObligation();
          }
        }
        _recordStep(TemporalStepKind.dispose, emit: emit);

        // Check remaining liveness obligations at dispose boundary.
        for (final compiled in _compiled) {
          if (compiled is _LivenessCompiled<S, N, E, ExtE, ExtN> &&
              compiled.hasPendingObligation) {
            final allowDispose = compiled.allowDispose;
            final openedAt = compiled.openedAtStep;
            compiled.cancelTimer();
            compiled.clearObligation();
            if (!allowDispose) {
              emit(
                compiled.property,
                compiled.coverage,
                reason:
                    'Unresolved liveness obligation opened at step #$openedAt '
                    'when disposed (allowDispose=false)',
              );
            }
          }
        }
      });
    } finally {
      disposeMonitor();
    }
  }

  @override
  void checkQuiescence() {
    _runCheckingBatch((emit) {
      for (final compiled in _compiled) {
        if (compiled is _LivenessCompiled<S, N, E, ExtE, ExtN> &&
            compiled.hasPendingObligation) {
          final openedAt = compiled.openedAtStep;
          compiled.cancelTimer();
          compiled.clearObligation();
          emit(
            compiled.property,
            compiled.coverage,
            reason:
                'Unresolved liveness obligation opened at step #$openedAt '
                'at quiescence',
          );
        }
      }
    });
  }

  @override
  void disposeMonitor() {
    _monitorDisposed = true;
    for (final compiled in _compiled) {
      if (compiled is _LivenessCompiled<S, N, E, ExtE, ExtN>) {
        compiled.cancelTimer();
      }
    }
    final session = _session;
    _session = null;
    session?.unregisterMonitor(this);
  }

  @pragma('vm:prefer-inline')
  void _ensureCreated() {
    if (!_created) {
      onCreate();
    }
  }

  void _runCheckingBatch(
    void Function(_ViolationCallback<S, N, E, ExtE, ExtN> emit) action,
  ) {
    TemporalViolation? firstThrown;
    void batchEmit(
      SnapshotProperty<S, N, E, ExtE, ExtN> property,
      TemporalPropertyCoverage cov, {
      required String reason,
    }) {
      try {
        _emitViolation(property, cov, reason: reason);
      } on TemporalViolation catch (v) {
        firstThrown ??= v;
      }
    }

    action(batchEmit);
    if (firstThrown != null) {
      throw firstThrown!;
    }
  }

  void _recordStep(
    TemporalStepKind kind, {
    S? prevState,
    bool hasPrevState = false,
    S? state,
    E? event,
    N? notification,
    ExtE? externalEvent,
    ExtN? externalNotification,
    Object? failure,
    String? label,
    _ViolationCallback<S, N, E, ExtE, ExtN>? emit,
  }) {
    final snapshot = TemporalSnapshot<S, N, E, ExtE, ExtN>(
      stepIndex: _stepIndex++,
      kind: kind,
      label: label,
      prevState: prevState,
      hasPrevState: hasPrevState,
      state: _hasState ? _currentState : state,
      hasState: _hasState,
      event: event,
      notification: notification,
      status: _status,
      externalEvent: externalEvent,
      externalNotification: externalNotification,
      failure: failure,
      disposed: _disposed,
      widget: _widget,
      asyncEnv: _asyncEnv,
    );
    _trace.add(snapshot);

    final compiledList = _compiled;
    final length = compiledList.length;
    if (emit != null) {
      for (var i = 0; i < length; i++) {
        compiledList[i].evaluate(snapshot, emit, _timerScheduler);
      }
      return;
    }
    TemporalViolation? firstThrown;
    for (var i = 0; i < length; i++) {
      try {
        compiledList[i].evaluate(snapshot, _violationEmitter, _timerScheduler);
      } on TemporalViolation catch (v) {
        firstThrown ??= v;
      }
    }
    if (firstThrown != null) {
      _rethrowViolation(firstThrown);
    }
  }

  @pragma('vm:never-inline')
  Never _rethrowViolation(TemporalViolation violation) => throw violation;

  @pragma('vm:never-inline')
  Timer? _scheduleLivenessTimer(
    Duration duration,
    _LivenessCompiled<S, N, E, ExtE, ExtN> compiled,
  ) {
    if (_monitorDisposed) return null;
    final openedAt = compiled.openedAtStep;
    return runZoned(
      () => Timer(duration, () {
        if (!compiled.hasPendingObligation) return;
        compiled.onObligationTimedOut();
        compiled.clearObligation();
        _emitViolation(
          compiled.property,
          compiled.coverage,
          reason:
              'Liveness obligation opened at step #$openedAt exceeded '
              'within=${duration.inMilliseconds}ms',
        );
      }),
      zoneValues: const <Object?, Object?>{internalTimerZoneKey: true},
    );
  }

  @pragma('vm:never-inline')
  void _emitViolation(
    SnapshotProperty<S, N, E, ExtE, ExtN> property,
    TemporalPropertyCoverage cov, {
    required String reason,
  }) {
    cov.violations++;
    final violation = TemporalViolation.fromSnapshots(
      monitorName: name,
      propertyName: property.name,
      propertyKind: property.kindLabel,
      formulaDescription: property.describe(),
      reason: reason,
      stepIndex: _stepIndex > 0 ? _stepIndex - 1 : 0,
      trace: _trace.toList(),
    );

    final zone = TemporalTestZone.current;
    if (zone != null) {
      zone.reportViolation(violation);
      return;
    }
    throw violation;
  }
}

typedef _ViolationCallback<S, N, E, ExtE, ExtN> =
    void Function(
      SnapshotProperty<S, N, E, ExtE, ExtN> property,
      TemporalPropertyCoverage coverage, {
      required String reason,
    });

typedef _TimerScheduler<S, N, E, ExtE, ExtN> =
    Timer? Function(
      Duration duration,
      _LivenessCompiled<S, N, E, ExtE, ExtN> compiled,
    );

sealed class _CompiledProperty<S, N, E, ExtE, ExtN> {
  final SnapshotProperty<S, N, E, ExtE, ExtN> property;
  final TemporalPropertyCoverage coverage;

  _CompiledProperty(this.property, this.coverage);

  void evaluate(
    TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  );

  static _CompiledProperty<S, N, E, ExtE, ExtN> fromProperty<
    S,
    N,
    E,
    ExtE,
    ExtN
  >(SnapshotProperty<S, N, E, ExtE, ExtN> prop, TemporalPropertyCoverage cov) {
    return switch (prop) {
      AlwaysProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>() =>
        _AlwaysCompiled<S, N, E, ExtE, ExtN>(prop, cov),
      TransitionProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>() =>
        _TransitionCompiled<S, N, E, ExtE, ExtN>(prop, cov),
      LeadsToProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>() =>
        _LeadsToCompiled<S, N, E, ExtE, ExtN>(prop, cov),
      EventuallyProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>>() =>
        _EventuallyCompiled<S, N, E, ExtE, ExtN>(prop, cov),
    };
  }
}

final class _AlwaysCompiled<S, N, E, ExtE, ExtN>
    extends _CompiledProperty<S, N, E, ExtE, ExtN> {
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>> _exprEval;
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>>? _whenEval;
  final bool _exprIsImplies;
  final bool _exprHasPast;

  _AlwaysCompiled(
    AlwaysProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>> super.property,
    super.coverage,
  ) : _exprEval = PastEvaluator.compile(property.expr),
      _whenEval = property.when != null
          ? PastEvaluator.compile(property.when!)
          : null,
      _exprIsImplies = property.expr is ImpliesExpr,
      _exprHasPast = property.expr.hasPastOperators;

  @override
  void evaluate(
    TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  ) {
    coverage.evaluations++;
    final guardHolds = _whenEval?.step(snapshot) ?? true;
    if (!guardHolds) {
      if (_exprHasPast) _exprEval.observe(snapshot);
      return;
    }

    final exprHolds = _exprEval.step(snapshot);

    if (!_exprIsImplies || impliesAntecedentTriggered(_exprEval)) {
      coverage.triggers++;
    }

    if (!exprHolds) {
      onViolation(
        property,
        coverage,
        reason: 'Safety invariant evaluated to false',
      );
    }
  }
}

final class _TransitionCompiled<S, N, E, ExtE, ExtN>
    extends _CompiledProperty<S, N, E, ExtE, ExtN> {
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>> _exprEval;
  final bool Function(TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot)?
  _isTransition;
  final bool _exprIsImplies;
  final bool _hasPastOperators;

  _TransitionCompiled(
    TransitionProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>> super.property,
    super.coverage,
  ) : _exprEval = PastEvaluator.compile(property.expr),
      _isTransition = property.isTransition,
      _hasPastOperators = property.expr.hasPastOperators,
      _exprIsImplies = property.expr is ImpliesExpr;

  @override
  void evaluate(
    TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  ) {
    final isTransitionStep =
        _isTransition?.call(snapshot) ?? snapshot.isStateTransition;
    if (!isTransitionStep) {
      if (_hasPastOperators) _exprEval.observe(snapshot);
      return;
    }
    final holds = _exprEval.step(snapshot);
    coverage.evaluations++;
    if (_exprIsImplies) {
      if (impliesAntecedentTriggered(_exprEval)) coverage.triggers++;
    } else {
      coverage.triggers++;
    }
    if (!holds) {
      onViolation(
        property,
        coverage,
        reason:
            'Transition invariant violated on '
            '${snapshot.prevState} -> ${snapshot.state}',
      );
    }
  }
}

abstract class _LivenessCompiled<S, N, E, ExtE, ExtN>
    extends _CompiledProperty<S, N, E, ExtE, ExtN> {
  final int? withinSteps;
  final Duration? within;
  final bool allowDispose;

  bool _pending = false;
  int _openedAtStep = -1;
  Timer? _timer;

  _LivenessCompiled(
    super.property,
    super.coverage, {
    required this.withinSteps,
    required this.within,
    required this.allowDispose,
  });

  bool get hasPendingObligation => _pending;
  int get openedAtStep => _openedAtStep;

  void openObligation(
    int stepIndex,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  ) {
    if (_pending) return;
    _pending = true;
    _openedAtStep = stepIndex;
    if (within != null) {
      _timer?.cancel();
      _timer = scheduleTimer(within!, this);
    }
  }

  void resolveObligation() {
    if (!_pending) return;
    coverage.resolutions++;
    clearObligation();
  }

  void clearObligation() {
    _pending = false;
    _openedAtStep = -1;
    cancelTimer();
  }

  void cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void onObligationTimedOut() {}

  @pragma('vm:prefer-inline')
  bool checkStepBound(
    int currentStep,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
  ) {
    if (!_pending || withinSteps == null) return false;
    final elapsed = currentStep - _openedAtStep;
    if (elapsed > withinSteps!) {
      final openedAt = _openedAtStep;
      onObligationTimedOut();
      clearObligation();
      onViolation(
        property,
        coverage,
        reason:
            'Liveness obligation opened at step #$openedAt exceeded '
            'withinSteps=$withinSteps (elapsed=$elapsed)',
      );
      return true;
    }
    return false;
  }
}

final class _LeadsToCompiled<S, N, E, ExtE, ExtN>
    extends _LivenessCompiled<S, N, E, ExtE, ExtN> {
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>> _triggerEval;
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>> _targetEval;

  _LeadsToCompiled(
    LeadsToProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>> super.property,
    super.coverage,
  ) : _triggerEval = PastEvaluator.compile(property.trigger),
      _targetEval = PastEvaluator.compile(property.target),
      super(
        withinSteps: property.withinSteps,
        within: property.within,
        allowDispose: property.allowDispose,
      );

  @override
  void evaluate(
    TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  ) {
    coverage.evaluations++;
    final triggered = _triggerEval.step(snapshot);
    final reached = _targetEval.step(snapshot);

    if (snapshot.disposed && allowDispose) return;
    checkStepBound(snapshot.stepIndex, onViolation);

    if (triggered) {
      coverage.triggers++;
      if (reached) {
        coverage.resolutions++;
        if (hasPendingObligation) resolveObligation();
        return;
      }
      if (!snapshot.disposed) {
        openObligation(snapshot.stepIndex, scheduleTimer);
      }
    } else if (reached && hasPendingObligation) {
      resolveObligation();
      return;
    }

    checkStepBound(snapshot.stepIndex, onViolation);
  }
}

final class _EventuallyCompiled<S, N, E, ExtE, ExtN>
    extends _LivenessCompiled<S, N, E, ExtE, ExtN> {
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>> _targetEval;
  final PastEvaluator<TemporalSnapshot<S, N, E, ExtE, ExtN>>? _whenEval;
  final bool _targetHasPast;
  bool _satisfiedOnce = false;
  bool _failed = false;

  _EventuallyCompiled(
    EventuallyProperty<TemporalSnapshot<S, N, E, ExtE, ExtN>> super.property,
    super.coverage,
  ) : _targetEval = PastEvaluator.compile(property.target),
      _whenEval = property.when != null
          ? PastEvaluator.compile(property.when!)
          : null,
      _targetHasPast = property.target.hasPastOperators,
      super(
        withinSteps: property.withinSteps,
        within: property.within,
        allowDispose: property.allowDispose,
      );

  @override
  void onObligationTimedOut() {
    _failed = true;
  }

  @override
  void evaluate(
    TemporalSnapshot<S, N, E, ExtE, ExtN> snapshot,
    _ViolationCallback<S, N, E, ExtE, ExtN> onViolation,
    _TimerScheduler<S, N, E, ExtE, ExtN> scheduleTimer,
  ) {
    coverage.evaluations++;

    if (snapshot.disposed && allowDispose) return;
    if (checkStepBound(snapshot.stepIndex, onViolation)) return;

    if (_satisfiedOnce || _failed) return;

    if (!hasPendingObligation) {
      final guardHolds = _whenEval?.step(snapshot) ?? true;
      if (!guardHolds) {
        if (_targetHasPast) _targetEval.observe(snapshot);
        return;
      }
      if (snapshot.disposed) return;
      coverage.triggers++;
      final reached = _targetEval.step(snapshot);
      if (reached) {
        _satisfiedOnce = true;
        coverage.resolutions++;
        return;
      }
      openObligation(snapshot.stepIndex, scheduleTimer);
      return;
    }

    final reached = _targetEval.step(snapshot);
    if (reached) {
      _satisfiedOnce = true;
      resolveObligation();
      return;
    }

    checkStepBound(snapshot.stepIndex, onViolation);
  }
}

/// Runtime monitor construction helper on algebraic [TemporalSpec] values.
extension TemporalSpecRuntime<S, N, E, ExtE, ExtN>
    on TemporalSpec<S, N, E, ExtE, ExtN> {
  /// Creates a live [TemporalMonitor] preserving all five runtime-reified
  /// channel type arguments of this spec.
  TemporalMonitor<S, N, E, ExtE, ExtN> createMonitor({String? name}) =>
      withReifiedTypes<TemporalMonitor<S, N, E, ExtE, ExtN>>(
        <S1, N1, E1, ExtE1, ExtN1>(typed) =>
            TemporalMonitor<S1, N1, E1, ExtE1, ExtN1>(
                  name: name ?? typed.debugLabel ?? 'TemporalMonitor',
                  properties: typed.properties,
                  maxTraceHistory: typed.maxTraceHistory,
                )
                as TemporalMonitor<S, N, E, ExtE, ExtN>,
      );
}
