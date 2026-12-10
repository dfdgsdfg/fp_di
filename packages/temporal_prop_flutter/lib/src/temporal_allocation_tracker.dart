import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:temporal_prop/temporal_prop.dart';

/// Metadata describing an undisposed object observed by
/// [TemporalAllocationTracker] via [FlutterMemoryAllocations].
final class TemporalLeakedObject {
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

  /// Creates a [TemporalLeakedObject] record.
  const TemporalLeakedObject({
    required this.className,
    required this.library,
    required this.runtimeTypeName,
    required this.createdStep,
    required this.createdAction,
  });

  /// Serializes this leak descriptor to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'className': className,
    'library': library,
    'runtimeType': runtimeTypeName,
    'createdStep': createdStep,
    'createdAction': createdAction,
  };

  @override
  String toString() =>
      '$runtimeTypeName (created at step #$createdStep [$createdAction], '
      '$library::$className)';
}

/// Tracks [FlutterMemoryAllocations] creation and disposal events across a UI
/// trial or widget test so undisposed controllers and notifiers fail
/// deterministically and shrink cleanly in `widgetPropertyTest`.
///
/// Always call [stopAndDrainLeaks] (or use [track]) so the listener is removed
/// and no strong references to tracked objects are retained.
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

  bool _listening = false;
  int _createdCount = 0;
  int _disposedCount = 0;
  int _currentStep = 0;
  String _currentAction = '<Init>';

  /// Creates a [TemporalAllocationTracker] using [filter] (defaults to
  /// [defaultFilter]).
  TemporalAllocationTracker({bool Function(ObjectCreated event)? filter})
    : _filter = filter ?? defaultFilter;

  /// Number of matching [ObjectCreated] events observed since [start].
  int get createdCount => _createdCount;

  /// Number of matching tracked objects disposed before [stopAndDrainLeaks].
  int get disposedCount => _disposedCount;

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
      if (_active.remove(event.object) != null) {
        _disposedCount++;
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

  /// Detaches from [FlutterMemoryAllocations.instance], returns every still
  /// undisposed [TemporalLeakedObject], and clears internal object references.
  List<TemporalLeakedObject> stopAndDrainLeaks() {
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

  /// Stops tracking and returns a [TemporalViolation] if any tracked objects
  /// remain undisposed, or `null` when zero objects leaked.
  TemporalViolation? checkNoLeaks({
    List<String> traceSteps = const <String>[],
    String monitorName = 'FlutterMemoryAllocations',
    String propertyName = 'NoLeakedDisposables',
  }) {
    final leaks = stopAndDrainLeaks();
    if (leaks.isEmpty) return null;
    final formatted = <String>[
      for (var i = 0; i < traceSteps.length; i++)
        '#${i + 1} [step] | ${traceSteps[i]}',
      for (final leak in leaks) '#  [leaked] | $leak',
    ];
    return TemporalViolation(
      monitorName: monitorName,
      propertyName: propertyName,
      propertyKind: 'Disposal',
      formulaDescription:
          'every tracked ChangeNotifier/disposable object created in scope is '
          'disposed before teardown completes',
      reason:
          '${leaks.length} undisposed object(s) remained after teardown: '
          '${leaks.map((l) => l.runtimeTypeName).join(', ')}',
      stepIndex: traceSteps.length,
      formattedTrace: formatted,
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
