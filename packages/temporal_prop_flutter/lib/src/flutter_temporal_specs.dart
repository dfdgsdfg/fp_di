import 'package:temporal_prop/temporal_prop.dart';

/// Composable Flutter temporal rule presets targeting common UI phase, async,
/// navigation, and post-frame ordering bugs.
///
/// Compose presets directly with `+` or append domain rules onto [standard].
abstract final class FlutterTemporalSpecs {
  /// Forbids host state changes, transitions, notifications, or events from
  /// firing synchronously during Flutter's widget `build()` phase.
  static TemporalSpec<S, N, E, ExtE, ExtN>
  noBuildPhaseSideEffects<S, N, E, ExtE, ExtN>({
    String name = 'NoBuildPhaseSideEffects',
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
    name,
    when: (s) => s.widget?.isBuilding == true,
    holds: (s) =>
        s.kind != TemporalStepKind.stateChange &&
        s.kind != TemporalStepKind.transition &&
        s.kind != TemporalStepKind.notification &&
        s.kind != TemporalStepKind.event,
  );

  /// Requires zero active timers in `TemporalAsyncZone` when the host widget or
  /// ViewModel disposes.
  static TemporalSpec<S, N, E, ExtE, ExtN>
  noLeakedTimerOnDispose<S, N, E, ExtE, ExtN>({
    String name = 'NoLeakedTimerOnDispose',
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
    name,
    when: (s) =>
        (s.kind == TemporalStepKind.dispose || s.widget?.isDisposed == true) &&
        s.asyncEnv != null,
    holds: (s) => s.asyncEnv!.activeTimers == 0,
  );

  /// Forbids opening more than [maxModals] overlapping modal/popup routes (for
  /// example double-opening dialogs or bottom sheets on concurrent failures).
  static TemporalSpec<S, N, E, ExtE, ExtN> noDoubleModal<S, N, E, ExtE, ExtN>({
    String name = 'NoDoubleModal',
    int maxModals = 1,
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
    name,
    holds: (s) => (s.widget?.activeModalCount ?? 0) <= maxModals,
  );

  /// Once a widget's enclosing route starts popping (`didPop`) or finishes
  /// exiting, forbids subsequent host state mutations, transitions,
  /// notifications, or events during the exit transition window.
  static TemporalSpec<S, N, E, ExtE, ExtN>
  noWorkAfterRoutePop<S, N, E, ExtE, ExtN>({
    String name = 'NoWorkAfterRoutePop',
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.always(
    name,
    (t) => t
        .once((s) => s.widget?.routePhase.isExiting ?? false)
        .implies(
          t.prop(
            (s) =>
                s.kind != TemporalStepKind.stateChange &&
                s.kind != TemporalStepKind.transition &&
                s.kind != TemporalStepKind.notification &&
                s.kind != TemporalStepKind.event,
          ),
        ),
  );

  /// Forbids tracked post-frame callbacks from firing after the host widget
  /// begins exiting or has disposed.
  static TemporalSpec<S, N, E, ExtE, ExtN> noPostFrameAfterDispose<
    S,
    N,
    E,
    ExtE,
    ExtN
  >({String name = 'NoPostFrameAfterDispose'}) =>
      TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
        name,
        holds: (s) => !(s.widget?.postFrameFiredAfterDispose ?? false),
      );

  /// Requires all tracked post-frame callbacks to have settled before host
  /// disposal.
  static TemporalSpec<S, N, E, ExtE, ExtN>
  noPendingPostFrameOnDispose<S, N, E, ExtE, ExtN>({
    String name = 'NoPendingPostFrameOnDispose',
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
    name,
    when: (s) =>
        s.kind == TemporalStepKind.dispose || s.widget?.isDisposed == true,
    holds: (s) => (s.widget?.pendingPostFrameCallbacks ?? 0) == 0,
  );

  /// Forbids active background timers while `AppLifecycleState` is `paused` or
  /// `detached`.
  static TemporalSpec<S, N, E, ExtE, ExtN>
  noBackgroundTimers<S, N, E, ExtE, ExtN>({
    String name = 'NoBackgroundTimers',
  }) => TemporalSpec<S, N, E, ExtE, ExtN>.invariant(
    name,
    when: (s) =>
        s.widget?.appLifecycle.isBackground == true && s.asyncEnv != null,
    holds: (s) => s.asyncEnv!.activeTimers == 0,
  );

  /// Standard Flutter lifecycle preset combining [noBuildPhaseSideEffects],
  /// [noLeakedTimerOnDispose], [noDoubleModal], and [noPostFrameAfterDispose].
  static TemporalSpec<S, N, E, ExtE, ExtN> standard<S, N, E, ExtE, ExtN>() =>
      TemporalSpec<S, N, E, ExtE, ExtN>.all([
        noBuildPhaseSideEffects<S, N, E, ExtE, ExtN>(),
        noLeakedTimerOnDispose<S, N, E, ExtE, ExtN>(),
        noDoubleModal<S, N, E, ExtE, ExtN>(),
        noPostFrameAfterDispose<S, N, E, ExtE, ExtN>(),
      ]);
}
