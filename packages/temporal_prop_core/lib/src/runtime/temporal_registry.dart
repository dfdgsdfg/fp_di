import '../formula/temporal_property.dart';
import '../formula/temporal_spec.dart';
import 'temporal_monitor.dart';
import 'temporal_test_zone.dart';

/// Opt-in registry attaching [TemporalMonitor] instances to host objects via an
/// [Expando] inside Dart `assert(...)` blocks.
///
/// Outside [TemporalTestZone], [enabled] defaults to `false` (configurable via
/// `--dart-define=TEMPORAL_PROP_ENABLED=true` or setting [enabled] at runtime)
/// so debug Flutter apps avoid continuous frame/microtask tracking overhead
/// unless opted in. Inside [TemporalTestZone] (`TemporalTestZone.capture`,
/// `temporalPropertyTest`, `widgetPropertyTest`), monitoring activates
/// automatically in debug/test runs.
abstract final class TemporalRegistry {
  static const bool _defaultEnabled = bool.fromEnvironment(
    'TEMPORAL_PROP_ENABLED',
    defaultValue: false,
  );
  static bool _enabled = _defaultEnabled;

  static bool get _isActive => _enabled || TemporalTestZone.current != null;

  static final Expando<
    TemporalMonitor<dynamic, dynamic, dynamic, dynamic, dynamic>
  >
  _monitors =
      Expando<TemporalMonitor<dynamic, dynamic, dynamic, dynamic, dynamic>>(
        'temporal_prop_registry',
      );

  /// Whether `assert`-based runtime monitoring is currently active.
  ///
  /// Outside [TemporalTestZone], defaults to
  /// `bool.fromEnvironment('TEMPORAL_PROP_ENABLED', defaultValue: false)`.
  /// Inside [TemporalTestZone] (`temporalPropertyTest`, `widgetPropertyTest`,
  /// `TemporalTestZone.capture`/`runManaged`), always returns `true` in
  /// debug/test builds.
  ///
  /// Set `TemporalRegistry.enabled = true` (or pass
  /// `--dart-define=TEMPORAL_PROP_ENABLED=true`) to enable monitor attachment,
  /// recording, and Flutter observer/zone tracking in live debug apps.
  /// Always returns `false` when Dart assertions are disabled.
  @pragma('vm:prefer-inline')
  static bool get enabled {
    var active = false;
    assert(() {
      active = _isActive;
      return true;
    }());
    return active;
  }

  /// Sets the explicit opt-in flag for `assert`-based runtime monitoring
  /// outside [TemporalTestZone].
  ///
  /// Has no effect when Dart assertions are disabled.
  @pragma('vm:prefer-inline')
  static set enabled(bool value) {
    assert(() {
      _enabled = value;
      return true;
    }());
  }

  /// Attaches a monitor to [host] in debug/test builds when active.
  ///
  /// The [build] factory is never invoked when [enabled] is `false`.
  @pragma('vm:prefer-inline')
  static void attach<S, N, E, ExtE, ExtN>(
    Object host, {
    required TemporalMonitor<S, N, E, ExtE, ExtN> Function() build,
  }) {
    assert(() {
      if (!_isActive) return true;
      final previous = _monitors[host];
      final monitor = build();
      if (!identical(previous, monitor)) {
        previous?.disposeMonitor();
      }
      _monitors[host] = monitor;
      return true;
    }());
  }

  /// Attaches a monitor from an algebraic [TemporalSpec] in debug/test builds
  /// when active. When [enabled] is `false`, the [spec] closure is not called.
  ///
  /// Set [hasInitialState] to `true` when [initialState] is an explicit `null`
  /// value of a nullable [S] type.
  @pragma('vm:prefer-inline')
  static void attachSpec<S, N, E, ExtE, ExtN>(
    Object host, {
    required TemporalSpec<S, N, E, ExtE, ExtN> Function() spec,
    String? name,
    S? initialState,
    bool hasInitialState = false,
  }) {
    assert(() {
      if (!_isActive) return true;
      final previous = _monitors[host];
      final resolved = spec();
      final monitor = resolved.createMonitor(
        name: name ?? resolved.debugLabel ?? host.runtimeType.toString(),
      );
      previous?.disposeMonitor();
      monitor.onCreate(
        initialState: initialState,
        hasInitialState: hasInitialState,
      );
      _monitors[host] = monitor;
      return true;
    }());
  }

  /// Invokes [action] on the monitor attached to [host] when active in
  /// debug/test builds.
  @pragma('vm:prefer-inline')
  static void record<S, N, E, ExtE, ExtN>(
    Object host,
    void Function(TemporalMonitor<S, N, E, ExtE, ExtN> monitor) action,
  ) {
    assert(() {
      if (!_isActive) return true;
      final monitor = _monitors[host] as TemporalMonitor<S, N, E, ExtE, ExtN>?;
      if (monitor != null) {
        action(monitor);
      }
      return true;
    }());
  }

  /// Returns the monitor attached to [host] when [enabled] is `true`
  /// (debug/test only; `null` when disabled or when assertions are off).
  @pragma('vm:prefer-inline')
  static TemporalMonitor<S, N, E, ExtE, ExtN>? monitorOf<S, N, E, ExtE, ExtN>(
    Object host,
  ) {
    TemporalMonitor<S, N, E, ExtE, ExtN>? found;
    assert(() {
      if (!_isActive) return true;
      found = _monitors[host] as TemporalMonitor<S, N, E, ExtE, ExtN>?;
      return true;
    }());
    return found;
  }

  /// Detaches and cleans up any timers held by [host]'s monitor.
  @pragma('vm:prefer-inline')
  static void detach(Object host) {
    assert(() {
      final monitor = _monitors[host];
      monitor?.disposeMonitor();
      _monitors[host] = null;
      return true;
    }());
  }
}

/// Optional convenience mixin for custom ViewModels or state machines that want
/// zero-cost `assert`-only temporal monitoring without `build_runner`.
///
/// Override either [temporalSpec] (recommended: first-class composable
/// [TemporalSpec] value) or [buildTemporalProperties].
mixin TemporalHostMixin<S, N, E, ExtE, ExtN> {
  /// Override to return a composable [TemporalSpec] value.
  /// Only invoked inside `assert(...)` in debug/test builds.
  TemporalSpec<S, N, E, ExtE, ExtN> get temporalSpec =>
      TemporalSpec<S, N, E, ExtE, ExtN>(
        properties: buildTemporalProperties(),
        debugLabel: temporalMonitorName,
        maxTraceHistory: temporalMaxTraceHistory,
      );

  /// Alternative override returning raw properties directly.
  List<SnapshotProperty<S, N, E, ExtE, ExtN>> buildTemporalProperties() =>
      const [];

  /// Optional monitor name (defaults to `runtimeType.toString()`).
  String get temporalMonitorName => runtimeType.toString();

  /// Maximum number of trace snapshots retained per monitor (default 64).
  int get temporalMaxTraceHistory => 64;

  /// Call once in your VM constructor / `init`.
  ///
  /// Set [hasInitialState] to `true` when [initialState] is an explicit `null`
  /// value of a nullable [S] type.
  @pragma('vm:prefer-inline')
  void initTemporalMonitor({S? initialState, bool hasInitialState = false}) {
    assert(() {
      TemporalRegistry.attachSpec<S, N, E, ExtE, ExtN>(
        this,
        spec: () => temporalSpec,
        name: temporalMonitorName,
        initialState: initialState,
        hasInitialState: hasInitialState,
      );
      return true;
    }());
  }

  /// Runs [fn] with the attached [TemporalMonitor] in debug/test builds.
  @pragma('vm:prefer-inline')
  void recordTemporal(
    void Function(TemporalMonitor<S, N, E, ExtE, ExtN> monitor) fn,
  ) {
    TemporalRegistry.record<S, N, E, ExtE, ExtN>(this, fn);
  }

  /// Disposes and detaches the monitor attached to this host.
  @pragma('vm:prefer-inline')
  void disposeTemporalMonitor() {
    try {
      TemporalRegistry.record<S, N, E, ExtE, ExtN>(this, (m) => m.onDispose());
    } finally {
      TemporalRegistry.detach(this);
    }
  }
}
