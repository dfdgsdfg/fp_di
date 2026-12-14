/// Lifecycle status of a ViewModel/state-machine transition (aligned with
/// `StateMachineTransitionStatus`).
enum TemporalTransitionStatus {
  /// Initial state before any transition runs.
  init,

  /// Asynchronous transition in progress.
  busy,

  /// Settled state after transition completion.
  idle,

  /// Transition ended in failure.
  failure;

  /// Whether status is [TemporalTransitionStatus.init].
  bool get isInit => this == TemporalTransitionStatus.init;

  /// Whether status is [TemporalTransitionStatus.busy].
  bool get isBusy => this == TemporalTransitionStatus.busy;

  /// Whether status is [TemporalTransitionStatus.idle].
  bool get isIdle => this == TemporalTransitionStatus.idle;

  /// Whether status is [TemporalTransitionStatus.failure].
  bool get isFailure => this == TemporalTransitionStatus.failure;
}

/// Category of step recorded on the unified temporal timeline.
enum TemporalStepKind {
  /// Subject creation step.
  create,

  /// Internal event emission step.
  event,

  /// State change without an explicit event.
  stateChange,

  /// State transition driven by an event.
  transition,

  /// Transition status change step.
  transitionStatus,

  /// Internal notification emission step.
  notification,

  /// External event received by the subject.
  externalEvent,

  /// External notification emitted by the subject.
  externalNotification,

  /// Failure observation step.
  failure,

  /// Flutter widget lifecycle update step.
  widgetLifecycle,

  /// Async environment snapshot update step.
  asyncLifecycle,

  /// Subject disposal step.
  dispose,
}

/// Abstract rendering phase of a Flutter Widget / Element.
enum WidgetRenderPhase {
  /// Widget is not yet mounted in the tree.
  unmounted,

  /// `State.initState` is executing.
  initState,

  /// `State.didChangeDependencies` is executing.
  didChangeDependencies,

  /// `build` is executing.
  building,

  /// Mounted and idle between frames.
  idle,

  /// Post-frame callback phase.
  postFrame,

  /// `State.deactivate` has run.
  deactivated,

  /// `State.dispose` has run.
  disposed;

  /// Whether the widget is currently in [WidgetRenderPhase.building].
  bool get isBuilding => this == WidgetRenderPhase.building;

  /// Whether the widget is in [WidgetRenderPhase.disposed].
  bool get isDisposed => this == WidgetRenderPhase.disposed;

  /// Whether the widget is mounted (neither unmounted nor disposed).
  bool get isMounted =>
      this != WidgetRenderPhase.unmounted && this != WidgetRenderPhase.disposed;
}

/// Abstract Flutter `AppLifecycleState`.
enum AppLifecyclePhase {
  /// Application is visible and responding to user input.
  resumed,

  /// Application is inactive and not receiving user input.
  inactive,

  /// Application views are hidden from the user.
  hidden,

  /// Application is paused in the background.
  paused,

  /// Application engine is detached from views.
  detached;

  /// Whether the application is in the foreground ([resumed]).
  bool get isForeground => this == AppLifecyclePhase.resumed;

  /// Whether the application is in the background ([paused] or [detached]).
  bool get isBackground =>
      this == AppLifecyclePhase.paused || this == AppLifecyclePhase.detached;
}

/// Abstract navigation route visibility state (`RouteAware`).
enum RouteLifecyclePhase {
  /// No route is associated with this widget.
  none,

  /// Route is currently the top-most visible route.
  top,

  /// Route is covered by another route above it.
  covered,

  /// Route has begun popping (`didPop`) while exit animation/disposal is
  /// pending.
  popping,

  /// Route has been popped from the navigator.
  popped;

  /// Whether this route is currently the top-most route.
  bool get isTop => this == RouteLifecyclePhase.top;

  /// Whether the route is popping or already popped.
  bool get isExiting =>
      this == RouteLifecyclePhase.popping || this == RouteLifecyclePhase.popped;
}

/// Immutable snapshot of Flutter widget rendering and app/route lifecycle.
final class WidgetLifecycleSnapshot {
  static const Object _unchanged = Object();

  /// Current widget rendering phase.
  final WidgetRenderPhase renderPhase;

  /// Current application lifecycle phase.
  final AppLifecyclePhase appLifecycle;

  /// Current navigation route visibility phase.
  final RouteLifecyclePhase routePhase;

  /// Optional widget parameter key tracked across rebuilds.
  final Object? paramKey;

  /// Number of open overlay/modal routes observed by a navigator observer.
  final int activeModalCount;

  /// Number of tracked post-frame callbacks awaiting execution.
  final int pendingPostFrameCallbacks;

  /// Whether a tracked post-frame callback fired after route exit or widget
  /// disposal.
  final bool postFrameFiredAfterDispose;

  /// Creates an immutable widget lifecycle snapshot.
  const WidgetLifecycleSnapshot({
    this.renderPhase = WidgetRenderPhase.idle,
    this.appLifecycle = AppLifecyclePhase.resumed,
    this.routePhase = RouteLifecyclePhase.top,
    this.paramKey,
    this.activeModalCount = 0,
    this.pendingPostFrameCallbacks = 0,
    this.postFrameFiredAfterDispose = false,
  });

  /// Whether [renderPhase] is [WidgetRenderPhase.building].
  bool get isBuilding => renderPhase.isBuilding;

  /// Whether [renderPhase] indicates the widget is mounted.
  bool get isMounted => renderPhase.isMounted;

  /// Whether [renderPhase] is [WidgetRenderPhase.disposed].
  bool get isDisposed => renderPhase.isDisposed;

  /// Returns a copy with the specified fields updated.
  WidgetLifecycleSnapshot copyWith({
    WidgetRenderPhase? renderPhase,
    AppLifecyclePhase? appLifecycle,
    RouteLifecyclePhase? routePhase,
    Object? paramKey = _unchanged,
    int? activeModalCount,
    int? pendingPostFrameCallbacks,
    bool? postFrameFiredAfterDispose,
  }) => WidgetLifecycleSnapshot(
    renderPhase: renderPhase ?? this.renderPhase,
    appLifecycle: appLifecycle ?? this.appLifecycle,
    routePhase: routePhase ?? this.routePhase,
    paramKey: identical(paramKey, _unchanged) ? this.paramKey : paramKey,
    activeModalCount: activeModalCount ?? this.activeModalCount,
    pendingPostFrameCallbacks:
        pendingPostFrameCallbacks ?? this.pendingPostFrameCallbacks,
    postFrameFiredAfterDispose:
        postFrameFiredAfterDispose ?? this.postFrameFiredAfterDispose,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WidgetLifecycleSnapshot &&
          renderPhase == other.renderPhase &&
          appLifecycle == other.appLifecycle &&
          routePhase == other.routePhase &&
          paramKey == other.paramKey &&
          activeModalCount == other.activeModalCount &&
          pendingPostFrameCallbacks == other.pendingPostFrameCallbacks &&
          postFrameFiredAfterDispose == other.postFrameFiredAfterDispose;

  @override
  int get hashCode => Object.hash(
    renderPhase,
    appLifecycle,
    routePhase,
    paramKey,
    activeModalCount,
    pendingPostFrameCallbacks,
    postFrameFiredAfterDispose,
  );

  @override
  String toString() {
    final postFrameSuffix = pendingPostFrameCallbacks != 0
        ? ', postFrame=$pendingPostFrameCallbacks'
        : '';
    return 'Widget(phase=${renderPhase.name}, app=${appLifecycle.name}, '
        'route=${routePhase.name}'
        '${paramKey != null ? ', param=$paramKey' : ''}'
        '${activeModalCount != 0 ? ', modals=$activeModalCount' : ''}'
        '$postFrameSuffix'
        '${postFrameFiredAfterDispose ? ', POST_FRAME_AFTER_DISPOSE!' : ''})';
  }
}

/// Immutable snapshot of Dart async/event-loop resources.
final class AsyncLifecycleSnapshot {
  /// Number of pending futures tracked in the zone.
  final int pendingFutures;

  /// Number of pending microtasks tracked in the zone.
  final int pendingMicrotasks;

  /// Number of active timers tracked in the zone.
  final int activeTimers;

  /// Number of active stream subscriptions tracked in the zone.
  final int activeSubscriptions;

  /// Creates an immutable async lifecycle snapshot.
  const AsyncLifecycleSnapshot({
    this.pendingFutures = 0,
    this.pendingMicrotasks = 0,
    this.activeTimers = 0,
    this.activeSubscriptions = 0,
  });

  /// Whether no futures, microtasks, or timers are pending.
  bool get isIdle =>
      pendingFutures == 0 && pendingMicrotasks == 0 && activeTimers == 0;

  /// Returns a copy with the specified counts updated.
  AsyncLifecycleSnapshot copyWith({
    int? pendingFutures,
    int? pendingMicrotasks,
    int? activeTimers,
    int? activeSubscriptions,
  }) => AsyncLifecycleSnapshot(
    pendingFutures: pendingFutures ?? this.pendingFutures,
    pendingMicrotasks: pendingMicrotasks ?? this.pendingMicrotasks,
    activeTimers: activeTimers ?? this.activeTimers,
    activeSubscriptions: activeSubscriptions ?? this.activeSubscriptions,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AsyncLifecycleSnapshot &&
          pendingFutures == other.pendingFutures &&
          pendingMicrotasks == other.pendingMicrotasks &&
          activeTimers == other.activeTimers &&
          activeSubscriptions == other.activeSubscriptions;

  @override
  int get hashCode => Object.hash(
    pendingFutures,
    pendingMicrotasks,
    activeTimers,
    activeSubscriptions,
  );

  @override
  String toString() =>
      'Async(futures=$pendingFutures, microtasks=$pendingMicrotasks, '
      'timers=$activeTimers, subs=$activeSubscriptions)';
}

/// Unified 6+2 channel observation snapshot at a single logical step.
///
/// VM 6 channels:
/// - `prevState` / `state` (`S`)
/// - `event` (`E`)
/// - `notification` (`N`)
/// - `status` ([TemporalTransitionStatus])
/// - `externalEvent` (`ExtE`, e.g. Mediator -> VM)
/// - `externalNotification` (`ExtN`, e.g. VM -> Mediator)
///
/// Composed runtime 2 channels:
/// - `widget` ([WidgetLifecycleSnapshot])
/// - `asyncEnv` ([AsyncLifecycleSnapshot])
final class TemporalSnapshot<S, N, E, ExtE, ExtN> {
  /// Zero-based sequential index of this step.
  final int stepIndex;

  /// Category of this step on the timeline.
  final TemporalStepKind kind;

  /// Optional human-readable label for this step.
  final String? label;

  /// State prior to this step, if any.
  final S? prevState;

  /// Whether [prevState] carries an observed previous state (including an
  /// explicit `null` when [S] is nullable).
  final bool hasPrevState;

  /// Current state at this step, if any.
  final S? state;

  /// Whether [state] has been initialized.
  final bool hasState;

  /// Transient event emitted at THIS step (null on non-event steps unless
  /// associated with a transition).
  final E? event;

  /// Transient notification emitted at THIS step.
  final N? notification;

  /// Current transition status at this step.
  final TemporalTransitionStatus status;

  /// Transient external event received at THIS step.
  final ExtE? externalEvent;

  /// Transient external notification emitted at THIS step.
  final ExtN? externalNotification;

  /// Failure emitted at THIS step (or retained failure context).
  final Object? failure;

  /// Whether the monitored subject has been disposed.
  final bool disposed;

  /// Latest widget lifecycle snapshot, if tracked.
  final WidgetLifecycleSnapshot? widget;

  /// Latest async lifecycle snapshot, if tracked.
  final AsyncLifecycleSnapshot? asyncEnv;

  /// Creates an immutable temporal snapshot for a single logical step.
  const TemporalSnapshot({
    required this.stepIndex,
    required this.kind,
    this.label,
    this.prevState,
    bool? hasPrevState,
    this.state,
    this.hasState = false,
    this.event,
    this.notification,
    this.status = TemporalTransitionStatus.init,
    this.externalEvent,
    this.externalNotification,
    this.failure,
    this.disposed = false,
    this.widget,
    this.asyncEnv,
  }) : hasPrevState = hasPrevState ?? (prevState != null);

  /// Whether [failure] is non-null.
  bool get hasFailure => failure != null;

  /// Whether this step represents a state change or transition with observed
  /// [hasPrevState] and [hasState].
  bool get isStateTransition =>
      (kind == TemporalStepKind.stateChange ||
          kind == TemporalStepKind.transition) &&
      hasPrevState &&
      hasState;

  /// Projects typed channels onto new channel types while preserving timeline
  /// metadata, [status], [failure], [disposed], [widget], and [asyncEnv].
  ///
  /// Omitted channel mappers produce `null` for that channel. When [state]
  /// maps a changed parent state (`prevState != this.state`) onto an equal
  /// mapped state (`mappedPrev == mappedState`), `prevState` becomes `null`
  /// so unrelated parent updates do not fire child transition rules.
  /// `hasState` remains `true` for non-null mapped values or when the source
  /// state is genuinely `null` and `S2` is nullable.
  ///
  /// The step [kind] is preserved even when a channel mapper is omitted or
  /// returns `null`, so consumers should check channel values directly rather
  /// than inferring non-nullness from [kind].
  TemporalSnapshot<S2, N2, E2, ExtE2, ExtN2>
  mapChannels<S2, N2, E2, ExtE2, ExtN2>({
    S2? Function(S state)? state,
    N2? Function(N notification)? notification,
    E2? Function(E event)? event,
    ExtE2? Function(ExtE externalEvent)? externalEvent,
    ExtN2? Function(ExtN externalNotification)? externalNotification,
  }) {
    final mappedPrev = !hasPrevState || state == null
        ? null
        : state(prevState as S);
    final mappedState = !hasState || state == null
        ? null
        : state(this.state as S);
    final suppressParentStutter =
        state != null &&
        hasPrevState &&
        hasState &&
        prevState != this.state &&
        mappedPrev == mappedState;
    final effectivePrev = suppressParentStutter ? null : mappedPrev;
    final mappedHasState =
        hasState && state != null && (mappedState != null || null is S2);
    final mappedHasPrevState =
        hasPrevState &&
        state != null &&
        !suppressParentStutter &&
        (mappedPrev != null || null is S2);
    return TemporalSnapshot<S2, N2, E2, ExtE2, ExtN2>(
      stepIndex: stepIndex,
      kind: kind,
      label: label,
      prevState: effectivePrev,
      hasPrevState: mappedHasPrevState,
      state: mappedState,
      hasState: mappedHasState,
      event: this.event == null || event == null
          ? null
          : event(this.event as E),
      notification: this.notification == null || notification == null
          ? null
          : notification(this.notification as N),
      status: status,
      externalEvent: this.externalEvent == null || externalEvent == null
          ? null
          : externalEvent(this.externalEvent as ExtE),
      externalNotification:
          this.externalNotification == null || externalNotification == null
          ? null
          : externalNotification(this.externalNotification as ExtN),
      failure: failure,
      disposed: disposed,
      widget: widget,
      asyncEnv: asyncEnv,
    );
  }

  /// Formats a concise one-line TLA+/Quint-style trace entry.
  String formatStep() {
    final parts = <String>[
      '#${stepIndex.toString().padLeft(2)} [${kind.name}]',
      ?label,
      if (event != null) 'event=$event',
      if (externalEvent != null) 'extEvent=$externalEvent',
      if (externalNotification != null) 'extNotif=$externalNotification',
      if (notification != null) 'notif=$notification',
      if (failure != null) 'failure=$failure',
      'status=${status.name}',
      if (disposed) 'disposed=true',
      if (hasState) 'state=$state',
      if (widget != null) '$widget',
      if (asyncEnv != null) '$asyncEnv',
    ];
    return parts.join(' | ');
  }

  @override
  String toString() => formatStep();
}
