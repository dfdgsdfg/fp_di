import 'package:temporal_prop/temporal_prop.dart';

/// Abstraction profile for [FlutterFrameSchedulerModel].
enum SchedulerProfile {
  /// Models scheduler phases and dirty flags only.
  framePhases,

  /// Adds `Ticker` lifecycle, mute while paused/covered, and host disposal.
  withTickers,
}

/// Abstract Flutter `SchedulerPhase` pipeline modeled per frame.
enum FrameSchedulerPhase {
  /// No frame callbacks are currently executing.
  idle,

  /// Executing `Ticker` / transient frame callbacks.
  transientCallbacks,

  /// Draining microtasks scheduled between transient and persistent callbacks.
  midFrameMicrotasks,

  /// Executing build, layout, and paint (`persistentCallbacks`).
  persistentCallbacks,

  /// Executing post-frame callbacks before returning to [idle].
  postFrameCallbacks,
}

/// Lifecycle state of a modeled `Ticker` owned by a widget or controller.
enum TickerPhase {
  /// Ticker is stopped.
  stopped,

  /// Ticker is actively ticking on frames.
  active,

  /// Ticker is muted while backgrounded or covered by another route.
  muted,

  /// Ticker has been permanently disposed.
  disposed,
}

/// Immutable state of Flutter's frame scheduler phases, dirty bits, and
/// tickers.
final class FlutterFrameSchedulerState {
  /// Current scheduler phase.
  final FrameSchedulerPhase phase;

  /// Whether at least one element needs build.
  final bool needsBuild;

  /// Whether at least one render object needs layout.
  final bool needsLayout;

  /// Whether at least one render object needs paint.
  final bool needsPaint;

  /// Current `Ticker` lifecycle phase.
  final TickerPhase tickerPhase;

  /// Whether the ticker's owning `State` / host is disposed.
  final bool hostDisposed;

  /// Whether the app is paused or the route is covered.
  final bool appPausedOrCovered;

  /// Safety latch tripped if `setState` is invoked during
  /// [FrameSchedulerPhase.persistentCallbacks].
  final bool setStateInPersistentCallbacks;

  /// Creates an immutable [FlutterFrameSchedulerState].
  const FlutterFrameSchedulerState({
    this.phase = FrameSchedulerPhase.idle,
    this.needsBuild = false,
    this.needsLayout = false,
    this.needsPaint = false,
    this.tickerPhase = TickerPhase.stopped,
    this.hostDisposed = false,
    this.appPausedOrCovered = false,
    this.setStateInPersistentCallbacks = false,
  });

  /// Returns a copy of this state with the given fields replaced.
  FlutterFrameSchedulerState copyWith({
    FrameSchedulerPhase? phase,
    bool? needsBuild,
    bool? needsLayout,
    bool? needsPaint,
    TickerPhase? tickerPhase,
    bool? hostDisposed,
    bool? appPausedOrCovered,
    bool? setStateInPersistentCallbacks,
  }) => FlutterFrameSchedulerState(
    phase: phase ?? this.phase,
    needsBuild: needsBuild ?? this.needsBuild,
    needsLayout: needsLayout ?? this.needsLayout,
    needsPaint: needsPaint ?? this.needsPaint,
    tickerPhase: tickerPhase ?? this.tickerPhase,
    hostDisposed: hostDisposed ?? this.hostDisposed,
    appPausedOrCovered: appPausedOrCovered ?? this.appPausedOrCovered,
    setStateInPersistentCallbacks:
        setStateInPersistentCallbacks ?? this.setStateInPersistentCallbacks,
  );

  /// Records a `setState` / `markNeedsBuild` call, latching
  /// [setStateInPersistentCallbacks] if called during persistent callbacks.
  FlutterFrameSchedulerState recordSetState() => copyWith(
    needsBuild: true,
    setStateInPersistentCallbacks:
        setStateInPersistentCallbacks ||
        phase == FrameSchedulerPhase.persistentCallbacks,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FlutterFrameSchedulerState &&
          phase == other.phase &&
          needsBuild == other.needsBuild &&
          needsLayout == other.needsLayout &&
          needsPaint == other.needsPaint &&
          tickerPhase == other.tickerPhase &&
          hostDisposed == other.hostDisposed &&
          appPausedOrCovered == other.appPausedOrCovered &&
          setStateInPersistentCallbacks == other.setStateInPersistentCallbacks;

  @override
  int get hashCode => Object.hash(
    phase,
    needsBuild,
    needsLayout,
    needsPaint,
    tickerPhase,
    hostDisposed,
    appPausedOrCovered,
    setStateInPersistentCallbacks,
  );

  @override
  String toString() =>
      'Frame(${phase.name}, build=$needsBuild, layout=$needsLayout, '
      'paint=$needsPaint, ticker=${tickerPhase.name}'
      '${appPausedOrCovered ? ', pausedOrCovered' : ''}'
      '${hostDisposed ? ', disposed' : ''}'
      '${setStateInPersistentCallbacks ? ', SETSTATE_IN_PERSISTENT!' : ''})';
}

/// Tier 2 model of Flutter's `SchedulerPhase` pipeline, dirty flags, and
/// `Ticker` lifecycle contracts.
final class FlutterFrameSchedulerModel
    extends TemporalModule<FlutterFrameSchedulerState> {
  @override
  final String name;

  /// Abstraction level controlling whether `Ticker` and host disposal
  /// transitions are included.
  final SchedulerProfile profile;

  /// Creates a [FlutterFrameSchedulerModel].
  FlutterFrameSchedulerModel({
    this.name = 'scheduler',
    this.profile = SchedulerProfile.framePhases,
  });

  @override
  Iterable<FlutterFrameSchedulerState> initialStates() => const [
    FlutterFrameSchedulerState(needsBuild: true),
  ];

  @override
  List<ModelAction<FlutterFrameSchedulerState>> get actions => [
    if (profile == SchedulerProfile.withTickers)
      ModelAction<FlutterFrameSchedulerState>.deterministic(
        name: 'startTicker',
        guard: (s) => !s.hostDisposed && s.tickerPhase == TickerPhase.stopped,
        step: (s) => s.copyWith(
          tickerPhase: s.appPausedOrCovered
              ? TickerPhase.muted
              : TickerPhase.active,
          needsBuild: !s.appPausedOrCovered ? true : s.needsBuild,
        ),
      ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'scheduleFrame',
      guard: (s) =>
          s.phase == FrameSchedulerPhase.idle &&
          !s.hostDisposed &&
          (s.needsBuild ||
              s.needsLayout ||
              s.needsPaint ||
              s.tickerPhase == TickerPhase.active),
      step: (s) => s.copyWith(
        phase: s.tickerPhase == TickerPhase.active
            ? FrameSchedulerPhase.transientCallbacks
            : FrameSchedulerPhase.midFrameMicrotasks,
      ),
    ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'markNeedsBuild',
      guard: (s) =>
          s.phase != FrameSchedulerPhase.persistentCallbacks &&
          !s.hostDisposed &&
          !s.needsBuild,
      step: (s) => s.copyWith(needsBuild: true),
    ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'finishTransient',
      guard: (s) => s.phase == FrameSchedulerPhase.transientCallbacks,
      step: (s) => s.copyWith(phase: FrameSchedulerPhase.midFrameMicrotasks),
    ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'finishMidFrameMicrotasks',
      guard: (s) => s.phase == FrameSchedulerPhase.midFrameMicrotasks,
      step: (s) => s.copyWith(
        phase: FrameSchedulerPhase.persistentCallbacks,
        needsLayout: s.needsBuild || s.needsLayout,
        needsPaint: s.needsBuild || s.needsLayout || s.needsPaint,
        needsBuild: false,
      ),
    ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'finishPersistent',
      guard: (s) => s.phase == FrameSchedulerPhase.persistentCallbacks,
      step: (s) => s.copyWith(
        phase: FrameSchedulerPhase.postFrameCallbacks,
        needsLayout: false,
        needsPaint: false,
      ),
    ),
    ModelAction<FlutterFrameSchedulerState>.deterministic(
      name: 'finishPostFrame',
      guard: (s) => s.phase == FrameSchedulerPhase.postFrameCallbacks,
      step: (s) => s.copyWith(phase: FrameSchedulerPhase.idle),
    ),
    if (profile == SchedulerProfile.withTickers) ...[
      ModelAction<FlutterFrameSchedulerState>.deterministic(
        name: 'pauseOrCover',
        guard: (s) => !s.hostDisposed && !s.appPausedOrCovered,
        step: (s) => s.copyWith(
          appPausedOrCovered: true,
          tickerPhase: s.tickerPhase == TickerPhase.active
              ? TickerPhase.muted
              : s.tickerPhase,
        ),
      ),
      ModelAction<FlutterFrameSchedulerState>.deterministic(
        name: 'resumeOrReveal',
        guard: (s) => !s.hostDisposed && s.appPausedOrCovered,
        step: (s) => s.copyWith(
          appPausedOrCovered: false,
          tickerPhase: s.tickerPhase == TickerPhase.muted
              ? TickerPhase.active
              : s.tickerPhase,
        ),
      ),
      ModelAction<FlutterFrameSchedulerState>.deterministic(
        name: 'disposeHost',
        guard: (s) =>
            !s.hostDisposed &&
            s.phase != FrameSchedulerPhase.persistentCallbacks,
        step: (s) =>
            s.copyWith(hostDisposed: true, tickerPhase: TickerPhase.disposed),
      ),
    ],
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('finishTransient'),
    FairnessConstraint.weakFair('finishMidFrameMicrotasks'),
    FairnessConstraint.weakFair('finishPersistent'),
    FairnessConstraint.weakFair('finishPostFrame'),
  ];

  @override
  List<AlwaysProperty<FlutterFrameSchedulerState>> get invariants => [
    TemporalProperty.always(
      'noSetStateInPersistentCallbacks',
      prop<FlutterFrameSchedulerState>(
        (s) => !s.setStateInPersistentCallbacks,
        label: '!setStateInPersistentCallbacks',
      ),
    ),
    TemporalProperty.always(
      'noLeakedTickerOnDispose',
      prop<FlutterFrameSchedulerState>(
        (s) =>
            !s.hostDisposed ||
            s.tickerPhase == TickerPhase.disposed ||
            s.tickerPhase == TickerPhase.stopped,
        label: 'hostDisposed => ticker disposed/stopped',
      ),
    ),
    TemporalProperty.always(
      'tickerMutedWhilePausedOrCovered',
      prop<FlutterFrameSchedulerState>(
        (s) => !s.appPausedOrCovered || s.tickerPhase != TickerPhase.active,
        label: 'appPausedOrCovered => ticker != active',
      ),
    ),
  ];

  @override
  List<TemporalProperty<FlutterFrameSchedulerState>> get liveness => [
    TemporalProperty.leadsTo(
      'frameCompletesToIdle',
      prop<FlutterFrameSchedulerState>(
        (s) => s.phase != FrameSchedulerPhase.idle,
        label: 'phase != idle',
      ),
      prop<FlutterFrameSchedulerState>(
        (s) => s.phase == FrameSchedulerPhase.idle,
        label: 'phase == idle',
      ),
    ),
  ];
}
