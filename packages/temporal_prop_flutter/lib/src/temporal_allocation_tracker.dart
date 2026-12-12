import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:temporal_prop/temporal_prop.dart';

/// Metadata describing an undisposed (`notDisposed`) or disposed-but-retained
/// (`notGced`) object observed by [TemporalAllocationTracker] via
/// [FlutterMemoryAllocations].
final class TemporalLeakedObject {
  /// Leak classification (`notDisposed` or `notGced`).
  final DisposalLeakKind kind;

  /// Instrumented class name reported by [ObjectCreated.className].
  final String className;

  /// Instrumented library URI reported by [ObjectCreated.library].
  final String library;

  /// Exact runtime type string (`object.runtimeType.toString()`).
  final String runtimeTypeName;

  /// Zero-based UI trial step index active when this object was created.
  final int createdStep;

  /// Step or action label active when this object was created.
  final String createdAction;

  /// Zero-based UI trial step index active when this object was disposed, if
  /// any.
  final int? disposedStep;

  /// Step or action label active when this object was disposed, if any.
  final String? disposedAction;

  /// Dart VM GC-root retaining path keeping a `notGced` object alive, if
  /// resolved.
  final RetainingPath? retainingPath;

  /// Creates a [TemporalLeakedObject] record.
  const TemporalLeakedObject({
    this.kind = DisposalLeakKind.notDisposed,
    required this.className,
    required this.library,
    required this.runtimeTypeName,
    required this.createdStep,
    required this.createdAction,
    this.disposedStep,
    this.disposedAction,
    this.retainingPath,
  });

  /// Serializes this leak descriptor to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'className': className,
    'library': library,
    'runtimeType': runtimeTypeName,
    'createdStep': createdStep,
    'createdAction': createdAction,
    if (disposedStep != null) 'disposedStep': disposedStep,
    if (disposedAction != null) 'disposedAction': disposedAction,
    if (retainingPath != null) 'retainingPath': retainingPath!.toJson(),
  };

  @override
  String toString() {
    final disp = disposedStep == null
        ? ''
        : ', disposed at step #$disposedStep [$disposedAction]';
    final path = retainingPath == null
        ? ''
        : ' retained by ${retainingPath!.formatChain()}';
    return '[${kind.name}] $runtimeTypeName '
        '(created at step #$createdStep [$createdAction]$disp, '
        '$library::$className)$path';
  }
}

final class _DisposedFlutterEntry {
  final WeakReference<Object> weakRef;
  final String className;
  final String library;
  final String runtimeTypeName;
  final int createdStep;
  final String createdAction;
  final int disposedStep;
  final String disposedAction;
  bool finalized = false;

  _DisposedFlutterEntry({
    required this.weakRef,
    required this.className,
    required this.library,
    required this.runtimeTypeName,
    required this.createdStep,
    required this.createdAction,
    required this.disposedStep,
    required this.disposedAction,
  });
}

/// Tracks [FlutterMemoryAllocations] creation and disposal events across a UI
/// trial or widget test so undisposed (`notDisposed`) and
/// retained-after-dispose (`notGced`) controllers fail deterministically and
/// shrink cleanly in `widgetPropertyTest`.
///
/// Always call [stopAndDrainLeaks], [stopAndCheckLeaks], or [track] so the
/// listener is removed and no strong references to tracked objects remain.
final class TemporalAllocationTracker {
  /// Default filter tracking [ChangeNotifier] subclasses (`ValueNotifier`,
  /// `TextEditingController`, `ScrollController`, `AnimationController`,
  /// `TabController`, `PageController`, `FocusNode`, etc.).
  static bool defaultFilter(ObjectCreated event) =>
      event.object is ChangeNotifier;

  /// Filter accepting every [ObjectCreated] event dispatched by
  /// [FlutterMemoryAllocations].
  static bool allFilter(ObjectCreated event) => true;

  final bool Function(ObjectCreated event) _filter;
  final Map<Object, TemporalLeakedObject> _active =
      HashMap<Object, TemporalLeakedObject>.identity();
  final List<_DisposedFlutterEntry> _disposedEntries =
      <_DisposedFlutterEntry>[];
  late final Finalizer<_DisposedFlutterEntry> _finalizer;

  bool _listening = false;
  int _createdCount = 0;
  int _disposedCount = 0;
  int _finalizedCount = 0;
  int _currentStep = 0;
  String _currentAction = '<Init>';

  /// Creates a [TemporalAllocationTracker] using [filter] (defaults to
  /// [defaultFilter]).
  TemporalAllocationTracker({bool Function(ObjectCreated event)? filter})
    : _filter = filter ?? defaultFilter {
    _finalizer = Finalizer<_DisposedFlutterEntry>((entry) {
      if (!entry.finalized) {
        entry.finalized = true;
        _finalizedCount++;
      }
    });
  }

  /// Number of matching [ObjectCreated] events observed since [start].
  int get createdCount => _createdCount;

  /// Number of matching tracked objects disposed before stopping.
  int get disposedCount => _disposedCount;

  /// Number of disposed tracked objects finalized after becoming unreachable.
  int get finalizedCount => _finalizedCount;

  /// Number of tracked objects still undisposed right now.
  int get activeCount => _active.length;

  /// Attaches this tracker to [FlutterMemoryAllocations.instance] when
  /// [kFlutterMemoryAllocationsEnabled] is `true`.
  void start() {
    if (_listening || !kFlutterMemoryAllocationsEnabled) return;
    _listening = true;
    FlutterMemoryAllocations.instance.addListener(_onObjectEvent);
  }

  /// Updates the logical step tag stamped onto subsequent allocations.
  void markStep(int stepIndex, String actionLabel) {
    _currentStep = stepIndex;
    _currentAction = actionLabel;
  }

  void _onObjectEvent(ObjectEvent event) {
    if (!_listening) return;
    if (event is ObjectCreated) {
      if (!_filter(event)) return;
      _createdCount++;
      _active[event.object] = TemporalLeakedObject(
        className: event.className,
        library: event.library,
        runtimeTypeName: event.object.runtimeType.toString(),
        createdStep: _currentStep,
        createdAction: _currentAction,
      );
    } else if (event is ObjectDisposed) {
      final active = _active.remove(event.object);
      if (active == null) return;
      _disposedCount++;
      try {
        final entry = _DisposedFlutterEntry(
          weakRef: WeakReference<Object>(event.object),
          className: active.className,
          library: active.library,
          runtimeTypeName: active.runtimeTypeName,
          createdStep: active.createdStep,
          createdAction: active.createdAction,
          disposedStep: _currentStep,
          disposedAction: _currentAction,
        );
        _finalizer.attach(event.object, entry, detach: entry);
        _disposedEntries.add(entry);
      } on ArgumentError {
        // Ignore values ineligible for WeakReference/Finalizer.
      }
    }
  }

  static bool _isFrameworkSingleton(Object object) {
    if (object is! ValueNotifier<bool>) return false;
    try {
      final binding = WidgetsBinding.instance;
      return identical(
            object,
            binding.debugShowWidgetInspectorOverrideNotifier,
          ) ||
          identical(object, binding.debugWidgetInspectorSelectionOnTapEnabled);
    } on Object {
      return false;
    }
  }

  static bool _isFrameworkSingletonRef(WeakReference<Object> ref) {
    final target = ref.target;
    return target != null && _isFrameworkSingleton(target);
  }

  List<TemporalLeakedObject> _drainActiveLeaks() {
    if (!_listening && _active.isEmpty) {
      return const <TemporalLeakedObject>[];
    }
    if (_listening) {
      _listening = false;
      if (kFlutterMemoryAllocationsEnabled) {
        FlutterMemoryAllocations.instance.removeListener(_onObjectEvent);
      }
    }
    if (_active.isEmpty) {
      return const <TemporalLeakedObject>[];
    }
    final leaks = <TemporalLeakedObject>[
      for (final entry in _active.entries)
        if (!_isFrameworkSingleton(entry.key)) entry.value,
    ];
    _active.clear();
    return List<TemporalLeakedObject>.unmodifiable(leaks);
  }

  void _clearDisposedEntries() {
    for (final entry in _disposedEntries) {
      _finalizer.detach(entry);
    }
    _disposedEntries.clear();
  }

  /// Detaches from [FlutterMemoryAllocations.instance], returns every still
  /// undisposed (`notDisposed`) [TemporalLeakedObject], and clears all
  /// internal references.
  List<TemporalLeakedObject> stopAndDrainLeaks() {
    final leaks = _drainActiveLeaks();
    _clearDisposedEntries();
    return leaks;
  }

  /// Detaches from [FlutterMemoryAllocations.instance] and returns both
  /// `notDisposed` objects and (when [checkNotGced] is `true`) `notGced`
  /// objects with optional [RetainingPath]s.
  ///
  /// Uses [DisposalLeakTracker.forceGc] (`reachabilityBarrier` fallback) when
  /// Dart VM Service is unavailable (such as plain `flutter test`), so
  /// `notGced` still detects retained disposed objects while [RetainingPath]
  /// is populated when VM Service is enabled (`flutter test --enable-vmservice`
  /// or an explicit [vmServiceSampler]).
  Future<List<TemporalLeakedObject>> stopAndCheckLeaks({
    bool checkNotGced = true,
    bool resolveRetainingPaths = true,
    VmServiceMemorySampler? vmServiceSampler,
    int gcCycles = 2,
    int retainingPathLimit = 20,
    bool autoConnectVmService = true,
  }) async {
    if (gcCycles < 1) {
      throw ArgumentError.value(gcCycles, 'gcCycles', 'Must be >= 1');
    }
    if (retainingPathLimit < 1) {
      throw ArgumentError.value(
        retainingPathLimit,
        'retainingPathLimit',
        'Must be >= 1',
      );
    }
    final leaks = List<TemporalLeakedObject>.of(_drainActiveLeaks());
    if (checkNotGced && _disposedEntries.isNotEmpty) {
      var ownedSampler = false;
      var sampler = vmServiceSampler;
      if (sampler == null &&
          autoConnectVmService &&
          VmServiceMemorySampler.isSupported) {
        sampler = await VmServiceMemorySampler.tryConnect(
          collectClassAllocations: false,
        );
        ownedSampler = sampler != null;
      }
      try {
        final gcCompleted = await DisposalLeakTracker.forceGc(
          vmServiceSampler: sampler,
          cycles: gcCycles,
        );
        if (gcCompleted) {
          for (final entry in _disposedEntries) {
            if (!entry.finalized &&
                entry.weakRef.target != null &&
                !_isFrameworkSingletonRef(entry.weakRef)) {
              final path = (sampler != null && resolveRetainingPaths)
                  ? await sampler.getRetainingPathForWeakRef(
                      entry.weakRef,
                      limit: retainingPathLimit,
                    )
                  : null;
              leaks.add(
                TemporalLeakedObject(
                  kind: DisposalLeakKind.notGced,
                  className: entry.className,
                  library: entry.library,
                  runtimeTypeName: entry.runtimeTypeName,
                  createdStep: entry.createdStep,
                  createdAction: entry.createdAction,
                  disposedStep: entry.disposedStep,
                  disposedAction: entry.disposedAction,
                  retainingPath: path,
                ),
              );
            }
          }
        }
      } finally {
        if (ownedSampler && sampler != null) {
          await sampler.close();
        }
        _clearDisposedEntries();
      }
    } else {
      _clearDisposedEntries();
    }
    return List<TemporalLeakedObject>.unmodifiable(leaks);
  }

  TemporalViolation? _violationFromLeaks(
    List<TemporalLeakedObject> leaks, {
    required List<String> traceSteps,
    required String monitorName,
    required String propertyName,
  }) {
    if (leaks.isEmpty) return null;
    final formatted = <String>[
      for (var i = 0; i < traceSteps.length; i++)
        '#${i + 1} [step] | ${traceSteps[i]}',
      for (final leak in leaks) '#  [leaked] | $leak',
    ];
    final labels = leaks
        .map((l) => '${l.runtimeTypeName}(${l.kind.name})')
        .join(', ');
    return TemporalViolation(
      monitorName: monitorName,
      propertyName: propertyName,
      propertyKind: 'Disposal',
      formulaDescription:
          'every tracked ChangeNotifier/disposable object created in scope is '
          'disposed and garbage-collected after teardown completes',
      reason:
          '${leaks.length} leaked object(s) remained after teardown: $labels',
      stepIndex: traceSteps.length,
      formattedTrace: formatted,
    );
  }

  /// Stops tracking and returns a [TemporalViolation] if any tracked objects
  /// remain undisposed (`notDisposed`), or `null` when zero objects leaked.
  TemporalViolation? checkNoLeaks({
    List<String> traceSteps = const <String>[],
    String monitorName = 'FlutterMemoryAllocations',
    String propertyName = 'NoLeakedDisposables',
  }) => _violationFromLeaks(
    stopAndDrainLeaks(),
    traceSteps: traceSteps,
    monitorName: monitorName,
    propertyName: propertyName,
  );

  /// Stops tracking and returns a [TemporalViolation] if any tracked objects
  /// leaked as `notDisposed` or `notGced`, or `null` when clean.
  Future<TemporalViolation?> checkNoLeaksAsync({
    List<String> traceSteps = const <String>[],
    String monitorName = 'FlutterMemoryAllocations',
    String propertyName = 'NoLeakedDisposables',
    bool checkNotGced = true,
    bool resolveRetainingPaths = true,
    VmServiceMemorySampler? vmServiceSampler,
    int gcCycles = 2,
    int retainingPathLimit = 20,
    bool autoConnectVmService = true,
  }) async {
    final leaks = await stopAndCheckLeaks(
      checkNotGced: checkNotGced,
      resolveRetainingPaths: resolveRetainingPaths,
      vmServiceSampler: vmServiceSampler,
      gcCycles: gcCycles,
      retainingPathLimit: retainingPathLimit,
      autoConnectVmService: autoConnectVmService,
    );
    return _violationFromLeaks(
      leaks,
      traceSteps: traceSteps,
      monitorName: monitorName,
      propertyName: propertyName,
    );
  }

  /// Runs [body] with an active [TemporalAllocationTracker], returning any
  /// undisposed objects captured when [body] completes or throws.
  static Future<List<TemporalLeakedObject>> track(
    Future<void> Function(TemporalAllocationTracker tracker) body, {
    bool Function(ObjectCreated event)? filter,
  }) async {
    final tracker = TemporalAllocationTracker(filter: filter)..start();
    try {
      await body(tracker);
      return tracker.stopAndDrainLeaks();
    } finally {
      tracker.stopAndDrainLeaks();
    }
  }
}
