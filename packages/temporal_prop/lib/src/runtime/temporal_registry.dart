import '../formula/temporal_spec.dart';
import 'temporal_monitor.dart';

/// Release zero-cost registry attaching [TemporalMonitor] instances to host
/// ViewModels via an [Expando] referenced strictly inside Dart `assert(...)`.
///
/// In release AOT builds, Dart tree-shakes all `assert(...)` blocks, removing
/// the [Expando], monitors, formulas, and trace buffers with zero runtime cost
/// and zero extra fields on host VM instances.
abstract final class TemporalRegistry {
  static const bool _defaultEnabled = bool.fromEnvironment(
    'TEMPORAL_PROP_ENABLED',
    defaultValue: true,
  );
  static bool _enabled = _defaultEnabled;

  static final Expando<
    TemporalMonitor<dynamic, dynamic, dynamic, dynamic, dynamic>
  >
  _monitors =
      Expando<TemporalMonitor<dynamic, dynamic, dynamic, dynamic, dynamic>>(
        'temporal_prop_registry',
      );

  /// Whether `assert`-based runtime monitoring is active in debug/test builds.
  ///
  /// Defaults to
  /// `bool.fromEnvironment('TEMPORAL_PROP_ENABLED', defaultValue: true)`.
  /// Set to `false` at runtime (for example in `main()`) or pass
  /// `--dart-define=TEMPORAL_PROP_ENABLED=false` to skip monitor attachment,
  /// recording, and Flutter observer/zone overhead during debug runs.
  /// Always returns `false` when Dart assertions are disabled (release builds).
  @pragma('vm:prefer-inline')
  static bool get enabled {
    var active = false;
    assert(() {
      active = _enabled;
      return true;
    }());
    return active;
  }

  /// Enables or disables `assert`-based runtime monitoring in debug/test builds.
  ///
  /// Has no effect in release builds.
  @pragma('vm:prefer-inline')
  static set enabled(bool value) {
    assert(() {
      _enabled = value;
      return true;
    }());
  }

  /// Attaches a monitor to [host] in debug/test builds only.
  ///
  /// The [build] factory is never invoked when [enabled] is `false` or in
  /// release builds.
  @pragma('vm:prefer-inline')
  static void attach<S, N, E, ExtE, ExtN>(
    Object host, {
    required TemporalMonitor<S, N, E, ExtE, ExtN> Function() build,
  }) {
    assert(() {
      if (!_enabled) return true;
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
  /// only. When [enabled] is `false` or in release AOT builds, the [spec]
  /// closure is never evaluated and the spec object/formulas are tree-shaken away.
  @pragma('vm:prefer-inline')
  static void attachSpec<S, N, E, ExtE, ExtN>(
    Object host, {
    required TemporalSpec<S, N, E, ExtE, ExtN> Function() spec,
    String? name,
    S? initialState,
  }) {
    assert(() {
      if (!_enabled) return true;
      final previous = _monitors[host];
      final resolved = spec();
      final monitor = resolved.createMonitor(
        name: name ?? resolved.debugLabel ?? host.runtimeType.toString(),
      );
      previous?.disposeMonitor();
      monitor.onCreate(initialState: initialState);
      _monitors[host] = monitor;
      return true;
    }());
  }

  /// Invokes [action] on the monitor attached to [host] when [enabled] is
  /// `true` in debug/test builds. In release builds this entire call is stripped.
  @pragma('vm:prefer-inline')
  static void record<S, N, E, ExtE, ExtN>(
    Object host,
    void Function(TemporalMonitor<S, N, E, ExtE, ExtN> monitor) action,
  ) {
    assert(() {
      if (!_enabled) return true;
      final monitor = _monitors[host] as TemporalMonitor<S, N, E, ExtE, ExtN>?;
      if (monitor != null) {
        action(monitor);
      }
      return true;
    }());
  }

  /// Returns the monitor attached to [host] when [enabled] is `true`
  /// (debug/test only; always `null` when disabled or in release builds).
  @pragma('vm:prefer-inline')
  static TemporalMonitor<S, N, E, ExtE, ExtN>? monitorOf<S, N, E, ExtE, ExtN>(
    Object host,
  ) {
    TemporalMonitor<S, N, E, ExtE, ExtN>? found;
    assert(() {
      if (!_enabled) return true;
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
  @pragma('vm:prefer-inline')
  void initTemporalMonitor({S? initialState}) {
    assert(() {
      TemporalRegistry.attachSpec<S, N, E, ExtE, ExtN>(
        this,
        spec: () => temporalSpec,
        name: temporalMonitorName,
        initialState: initialState,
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
