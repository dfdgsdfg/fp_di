import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';
import '../trace/temporal_snapshot.dart';
import 'composed_system.dart';

/// Abstraction level for [FlutterWidgetModel].
enum WidgetProfile {
  /// Mount, `didUpdateWidget` parameter changes, and `dispose` only.
  mountDispose,

  /// Adds `build` render phase, `postFrameCallback`, `AppLifecycleState`
  /// (`resumed`/`paused`), and `RouteAware` (`top`/`covered`).
  frameAndApp,
}

/// Immutable state representing a Flutter widget's rendering, app lifecycle,
/// and route visibility.
final class FlutterWidgetState {
  static const Object _unchanged = Object();

  /// Current widget build/render lifecycle phase.
  final WidgetRenderPhase renderPhase;

  /// Current application foreground/background phase.
  final AppLifecyclePhase appLifecycle;

  /// Current route visibility phase.
  final RouteLifecyclePhase routePhase;

  /// Current widget parameter key used for `didUpdateWidget` modeling.
  final Object? paramKey;

  /// Safety latch tripped if a VM synchronously emits during `build`.
  final bool syncEmitDuringBuild;

  /// Safety latch tripped if a VM attempts to update UI state after `dispose`.
  final bool updateAfterDispose;

  /// Creates an immutable [FlutterWidgetState].
  const FlutterWidgetState({
    this.renderPhase = WidgetRenderPhase.idle,
    this.appLifecycle = AppLifecyclePhase.resumed,
    this.routePhase = RouteLifecyclePhase.top,
    this.paramKey,
    this.syncEmitDuringBuild = false,
    this.updateAfterDispose = false,
  });

  /// Whether the widget is currently mounted.
  bool get isMounted => renderPhase.isMounted;

  /// Whether the widget is currently inside `build`.
  bool get isBuilding => renderPhase.isBuilding;

  /// Whether the widget has been disposed.
  bool get isDisposed => renderPhase.isDisposed;

  /// Returns a copy with the given fields replaced.
  FlutterWidgetState copyWith({
    WidgetRenderPhase? renderPhase,
    AppLifecyclePhase? appLifecycle,
    RouteLifecyclePhase? routePhase,
    Object? paramKey = _unchanged,
    bool? syncEmitDuringBuild,
    bool? updateAfterDispose,
  }) => FlutterWidgetState(
    renderPhase: renderPhase ?? this.renderPhase,
    appLifecycle: appLifecycle ?? this.appLifecycle,
    routePhase: routePhase ?? this.routePhase,
    paramKey: identical(paramKey, _unchanged) ? this.paramKey : paramKey,
    syncEmitDuringBuild: syncEmitDuringBuild ?? this.syncEmitDuringBuild,
    updateAfterDispose: updateAfterDispose ?? this.updateAfterDispose,
  );

  /// Records an attempted UI state emit from a composed VM, latching violations
  /// if it occurred during `build` or after `dispose`.
  FlutterWidgetState recordVmUiEmit({bool isSynchronous = false}) {
    return copyWith(
      syncEmitDuringBuild: syncEmitDuringBuild || (isSynchronous && isBuilding),
      updateAfterDispose: updateAfterDispose || isDisposed,
    );
  }

  /// Converts this state into a [WidgetLifecycleSnapshot].
  WidgetLifecycleSnapshot toSnapshot() => WidgetLifecycleSnapshot(
    renderPhase: renderPhase,
    appLifecycle: appLifecycle,
    routePhase: routePhase,
    paramKey: paramKey,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FlutterWidgetState &&
          renderPhase == other.renderPhase &&
          appLifecycle == other.appLifecycle &&
          routePhase == other.routePhase &&
          paramKey == other.paramKey &&
          syncEmitDuringBuild == other.syncEmitDuringBuild &&
          updateAfterDispose == other.updateAfterDispose;

  @override
  int get hashCode => Object.hash(
    renderPhase,
    appLifecycle,
    routePhase,
    paramKey,
    syncEmitDuringBuild,
    updateAfterDispose,
  );

  @override
  String toString() =>
      'Widget(${renderPhase.name}, app=${appLifecycle.name}, '
      'route=${routePhase.name}'
      '${paramKey != null ? ', param=$paramKey' : ''}'
      '${syncEmitDuringBuild ? ', SYNC_EMIT_IN_BUILD!' : ''}'
      '${updateAfterDispose ? ', UPDATE_AFTER_DISPOSE!' : ''})';
}

/// Built-in composable model of Flutter's Widget rendering and app/route
/// lifecycle.
final class FlutterWidgetModel extends TemporalModule<FlutterWidgetState> {
  @override
  final String name;

  /// Abstraction level controlling whether build and app/route transitions
  /// are modeled.
  final WidgetProfile profile;

  /// Initial widget parameter key.
  final Object? initialParamKey;

  /// Candidate parameter keys used for `didUpdateWidget` transitions.
  final List<Object> retargetParams;

  /// Whether the `dispose` action is enabled in this model.
  final bool allowDispose;

  /// Creates a [FlutterWidgetModel].
  FlutterWidgetModel({
    this.name = 'widget',
    this.profile = WidgetProfile.mountDispose,
    this.initialParamKey,
    this.retargetParams = const [],
    this.allowDispose = true,
  });

  @override
  Iterable<FlutterWidgetState> initialStates() => [
    FlutterWidgetState(
      renderPhase: profile == WidgetProfile.frameAndApp
          ? WidgetRenderPhase.building
          : WidgetRenderPhase.idle,
      paramKey: initialParamKey,
    ),
  ];

  @override
  List<ModelAction<FlutterWidgetState>> get actions => [
    if (profile == WidgetProfile.frameAndApp) ...[
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'finishBuild',
        guard: (s) => s.renderPhase == WidgetRenderPhase.building,
        step: (s) => s.copyWith(renderPhase: WidgetRenderPhase.postFrame),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'runPostFrame',
        guard: (s) => s.renderPhase == WidgetRenderPhase.postFrame,
        step: (s) => s.copyWith(renderPhase: WidgetRenderPhase.idle),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'startRebuild',
        guard: (s) => s.renderPhase == WidgetRenderPhase.idle,
        step: (s) => s.copyWith(renderPhase: WidgetRenderPhase.building),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'appPause',
        guard: (s) =>
            s.isMounted && s.appLifecycle == AppLifecyclePhase.resumed,
        step: (s) => s.copyWith(appLifecycle: AppLifecyclePhase.paused),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'appResume',
        guard: (s) => s.isMounted && s.appLifecycle == AppLifecyclePhase.paused,
        step: (s) => s.copyWith(appLifecycle: AppLifecyclePhase.resumed),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'routeCover',
        guard: (s) => s.isMounted && s.routePhase == RouteLifecyclePhase.top,
        step: (s) => s.copyWith(routePhase: RouteLifecyclePhase.covered),
      ),
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'routeReveal',
        guard: (s) =>
            s.isMounted && s.routePhase == RouteLifecyclePhase.covered,
        step: (s) => s.copyWith(routePhase: RouteLifecyclePhase.top),
      ),
    ],
    if (retargetParams.isNotEmpty)
      ModelAction.nondet<FlutterWidgetState, Object>(
        name: 'didUpdateWidget',
        guard: (s) => s.renderPhase == WidgetRenderPhase.idle,
        choices: (s) => retargetParams.where((p) => p != s.paramKey),
        step: (s, nextParam) => s.copyWith(
          paramKey: nextParam,
          renderPhase: profile == WidgetProfile.frameAndApp
              ? WidgetRenderPhase.building
              : WidgetRenderPhase.idle,
        ),
      ),
    if (allowDispose)
      ModelAction<FlutterWidgetState>.deterministic(
        name: 'dispose',
        guard: (s) =>
            s.isMounted && s.renderPhase != WidgetRenderPhase.building,
        step: (s) => s.copyWith(
          renderPhase: WidgetRenderPhase.disposed,
          routePhase: RouteLifecyclePhase.popped,
        ),
      ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    if (profile == WidgetProfile.frameAndApp) ...[
      FairnessConstraint.weakFair('finishBuild'),
      FairnessConstraint.weakFair('runPostFrame'),
    ],
  ];

  @override
  List<AlwaysProperty<FlutterWidgetState>> get invariants => [
    TemporalProperty.always(
      'noSyncEmitDuringBuild',
      prop<FlutterWidgetState>(
        (s) => !s.syncEmitDuringBuild,
        label: '!syncEmitDuringBuild',
      ),
    ),
    TemporalProperty.always(
      'noUpdateAfterDispose',
      prop<FlutterWidgetState>(
        (s) => !s.updateAfterDispose,
        label: '!updateAfterDispose',
      ),
    ),
  ];
}
