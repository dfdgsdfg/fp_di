import 'dart:collection';
import 'dart:convert';
import 'dart:developer' as developer;

import 'memory_sampler.dart';

/// Classification of an object lifecycle leak detected by
/// [DisposalLeakTracker] or `TemporalAllocationTracker`.
enum DisposalLeakKind {
  /// Object was created/registered and never disposed before scope teardown.
  notDisposed,

  /// Object had `dispose()` called, yet survived garbage collection because a
  /// strong reference chain (`retainingPath`) still keeps it reachable.
  notGced,
}

/// Record describing a single `notDisposed` or `notGced` object leak.
final class DisposalLeak {
  /// Leak classification (`notDisposed` or `notGced`).
  final DisposalLeakKind kind;

  /// Runtime type name (`object.runtimeType.toString()`).
  final String runtimeTypeName;

  /// Optional caller-supplied label identifying this instance.
  final String? label;

  /// Zero-based step index active when creation was recorded.
  final int createdStep;

  /// Action label active when creation was recorded.
  final String createdAction;

  /// Zero-based step index active when disposal was recorded, if any.
  final int? disposedStep;

  /// Action label active when disposal was recorded, if any.
  final String? disposedAction;

  /// Dart VM GC-root retaining path keeping a `notGced` object alive, if
  /// resolved.
  final RetainingPath? retainingPath;

  /// Creates a [DisposalLeak].
  const DisposalLeak({
    required this.kind,
    required this.runtimeTypeName,
    this.label,
    required this.createdStep,
    required this.createdAction,
    this.disposedStep,
    this.disposedAction,
    this.retainingPath,
  });

  /// Deserializes a [DisposalLeak] from JSON produced by [toJson].
  factory DisposalLeak.fromJson(Map<String, Object?> json) {
    final rawKind = json['kind'] as String? ?? 'notDisposed';
    final kind = DisposalLeakKind.values.firstWhere(
      (k) => k.name == rawKind,
      orElse: () => DisposalLeakKind.notDisposed,
    );
    final rawPath = json['retainingPath'];
    return DisposalLeak(
      kind: kind,
      runtimeTypeName: json['runtimeType'] as String? ?? '',
      label: json['label'] as String?,
      createdStep: (json['createdStep'] as num?)?.toInt() ?? 0,
      createdAction: json['createdAction'] as String? ?? '',
      disposedStep: (json['disposedStep'] as num?)?.toInt(),
      disposedAction: json['disposedAction'] as String?,
      retainingPath: rawPath is Map
          ? RetainingPath.fromJson(rawPath.cast<String, Object?>())
          : null,
    );
  }

  /// Serializes this leak record to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind.name,
    'runtimeType': runtimeTypeName,
    if (label != null) 'label': label,
    'createdStep': createdStep,
    'createdAction': createdAction,
    if (disposedStep != null) 'disposedStep': disposedStep,
    if (disposedAction != null) 'disposedAction': disposedAction,
    if (retainingPath != null) 'retainingPath': retainingPath!.toJson(),
  };

  /// Formats a human-readable summary including lifecycle steps and optional
  /// [retainingPath].
  String formatSummary() {
    final tag = label == null ? runtimeTypeName : '$runtimeTypeName($label)';
    final disp = disposedStep == null
        ? ''
        : ', disposed at step #$disposedStep [$disposedAction]';
    final path = retainingPath == null
        ? ''
        : '\n      retained by: ${retainingPath!.formatChain()}';
    return '[${kind.name}] $tag '
        '(created at step #$createdStep [$createdAction]$disp)$path';
  }

  @override
  String toString() => formatSummary();
}

/// Aggregated report returned by [DisposalLeakTracker.collectLeaks].
final class DisposalLeakReport {
  /// Total objects registered via [DisposalLeakTracker.trackCreated].
  final int createdCount;

  /// Total objects marked disposed via [DisposalLeakTracker.trackDisposed].
  final int disposedCount;

  /// Total disposed objects reclaimed by GC and finalized before reporting.
  final int finalizedCount;

  /// Tracked objects never passed to `trackDisposed`.
  final List<DisposalLeak> notDisposed;

  /// Disposed objects still reachable after forced VM garbage collection.
  final List<DisposalLeak> notGced;

  /// Creates a [DisposalLeakReport].
  DisposalLeakReport({
    required this.createdCount,
    required this.disposedCount,
    required this.finalizedCount,
    required List<DisposalLeak> notDisposed,
    required List<DisposalLeak> notGced,
  }) : notDisposed = List<DisposalLeak>.unmodifiable(notDisposed),
       notGced = List<DisposalLeak>.unmodifiable(notGced);

  /// Combined list of [notDisposed] followed by [notGced] leaks.
  List<DisposalLeak> get allLeaks => List<DisposalLeak>.unmodifiable(
    <DisposalLeak>[...notDisposed, ...notGced],
  );

  /// Whether any `notDisposed` or `notGced` leak was detected.
  bool get hasLeaks => notDisposed.isNotEmpty || notGced.isNotEmpty;

  /// Serializes this report to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'createdCount': createdCount,
    'disposedCount': disposedCount,
    'finalizedCount': finalizedCount,
    'hasLeaks': hasLeaks,
    'notDisposedCount': notDisposed.length,
    'notGcedCount': notGced.length,
    'notDisposed': [for (final l in notDisposed) l.toJson()],
    'notGced': [for (final l in notGced) l.toJson()],
  };

  /// Returns formatted indented JSON for this report.
  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Formats a human-readable summary of all detected disposal and GC leaks.
  String formatSummary() {
    if (!hasLeaks) {
      return '[DisposalLeakReport CLEAN] created=$createdCount '
          'disposed=$disposedCount finalized=$finalizedCount';
    }
    final buf = StringBuffer()
      ..writeln(
        '[DisposalLeakReport LEAKS] notDisposed=${notDisposed.length} '
        'notGced=${notGced.length} (created=$createdCount '
        'disposed=$disposedCount finalized=$finalizedCount)',
      );
    for (final leak in allLeaks) {
      buf.writeln('  ${leak.formatSummary()}');
    }
    return buf.toString();
  }
}

final class _ActiveEntry {
  final String runtimeTypeName;
  final String? label;
  final int createdStep;
  final String createdAction;

  const _ActiveEntry({
    required this.runtimeTypeName,
    this.label,
    required this.createdStep,
    required this.createdAction,
  });
}

final class _DisposedEntry {
  final WeakReference<Object> weakRef;
  final String runtimeTypeName;
  final String? label;
  final int createdStep;
  final String createdAction;
  final int disposedStep;
  final String disposedAction;
  bool finalized = false;

  _DisposedEntry({
    required this.weakRef,
    required this.runtimeTypeName,
    this.label,
    required this.createdStep,
    required this.createdAction,
    required this.disposedStep,
    required this.disposedAction,
  });
}

/// Pure-Dart lifecycle tracker detecting both `notDisposed` objects and
/// `notGced` objects (disposed objects still retained after GC, optionally
/// enriched with VM Service `RetainingPath` chains).
final class DisposalLeakTracker {
  final Map<Object, _ActiveEntry> _active =
      HashMap<Object, _ActiveEntry>.identity();
  final List<_DisposedEntry> _disposedEntries = <_DisposedEntry>[];
  late final Finalizer<_DisposedEntry> _finalizer;

  int _createdCount = 0;
  int _disposedCount = 0;
  int _finalizedCount = 0;
  int _currentStep = 0;
  String _currentAction = '<Init>';

  /// Creates a [DisposalLeakTracker].
  DisposalLeakTracker() {
    _finalizer = Finalizer<_DisposedEntry>((entry) {
      if (!entry.finalized) {
        entry.finalized = true;
        _finalizedCount++;
      }
    });
  }

  /// Total objects recorded via [trackCreated].
  int get createdCount => _createdCount;

  /// Total objects recorded via [trackDisposed].
  int get disposedCount => _disposedCount;

  /// Total disposed objects finalized after becoming unreachable.
  int get finalizedCount => _finalizedCount;

  /// Tracked objects currently active (not yet disposed).
  int get activeCount => _active.length;

  /// Disposed objects queued for `notGced` inspection on the next
  /// [collectLeaks] call.
  int get pendingGcCount => _disposedEntries.length;

  /// Updates the active PBT or test step label stamped onto subsequent
  /// creations and disposals.
  void markStep(int stepIndex, String actionLabel) {
    _currentStep = stepIndex;
    _currentAction = actionLabel;
  }

  /// Registers [object] as created at the current step.
  void trackCreated(Object object, {String? label}) {
    final entry = _ActiveEntry(
      runtimeTypeName: object.runtimeType.toString(),
      label: label,
      createdStep: _currentStep,
      createdAction: _currentAction,
    );
    _createdCount++;
    try {
      _active[object] = entry;
    } on ArgumentError {
      // Primitives/non-identity objects cannot be stored in identity maps.
    }
  }

  /// Marks [object] as disposed, releasing any strong reference in `_active`
  /// and registering a [WeakReference] + [Finalizer] for optional `notGced`
  /// checks.
  void trackDisposed(Object object) {
    final active = _active.remove(object);
    _disposedCount++;
    try {
      final entry = _DisposedEntry(
        weakRef: WeakReference<Object>(object),
        runtimeTypeName:
            active?.runtimeTypeName ?? object.runtimeType.toString(),
        label: active?.label,
        createdStep: active?.createdStep ?? _currentStep,
        createdAction: active?.createdAction ?? '<Untracked>',
        disposedStep: _currentStep,
        disposedAction: _currentAction,
      );
      _finalizer.attach(object, entry, detach: entry);
      _disposedEntries.add(entry);
    } on ArgumentError {
      // Values ineligible for WeakReference/Finalizer (e.g. small ints/strings).
    }
  }

  /// Forces [cycles] garbage-collection cycles on the Dart VM.
  ///
  /// Uses [vmServiceSampler] when provided; otherwise triggers GC via
  /// `dart:developer` `reachabilityBarrier` allocation pressure on VM runtimes.
  /// Returns `true` when GC completed, or `false` on unsupported runtimes
  /// (such as Web) or if [timeout] elapses before [cycles] complete.
  static Future<bool> forceGc({
    VmServiceMemorySampler? vmServiceSampler,
    int cycles = 2,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (cycles < 1) {
      throw ArgumentError.value(cycles, 'cycles', 'Must be >= 1');
    }
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, 'timeout', 'Must be > 0');
    }
    if (vmServiceSampler != null) {
      await vmServiceSampler.forceGc(cycles: cycles);
      return true;
    }
    if (!VmServiceMemorySampler.isSupported) {
      return false;
    }

    final watch = Stopwatch()..start();
    final startBarrier = developer.reachabilityBarrier;
    final storage = <List<int>>[];
    while (developer.reachabilityBarrier < startBarrier + cycles) {
      if (watch.elapsed >= timeout) {
        storage.clear();
        return false;
      }
      storage.add(List<int>.generate(30000, (n) => n));
      if (storage.length > 100) {
        storage.removeAt(0);
      }
      await Future<void>.delayed(Duration.zero);
    }
    storage.clear();
    await Future<void>.delayed(Duration.zero);
    return true;
  }

  /// Collects all `notDisposed` and (when [checkNotGced] is `true`) `notGced`
  /// leaks, falling back to `reachabilityBarrier` GC when VM Service is
  /// unavailable and resolving VM [RetainingPath] chains when connected.
  ///
  /// Clears tracked active and disposed entries before returning so no strong
  /// references remain attached to this tracker.
  Future<DisposalLeakReport> collectLeaks({
    VmServiceMemorySampler? vmServiceSampler,
    bool checkNotGced = true,
    bool resolveRetainingPaths = true,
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

    final notDisposed = <DisposalLeak>[
      for (final active in _active.values)
        DisposalLeak(
          kind: DisposalLeakKind.notDisposed,
          runtimeTypeName: active.runtimeTypeName,
          label: active.label,
          createdStep: active.createdStep,
          createdAction: active.createdAction,
        ),
    ];
    _active.clear();

    final notGced = <DisposalLeak>[];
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
            if (!entry.finalized && entry.weakRef.target != null) {
              final path = (sampler != null && resolveRetainingPaths)
                  ? await sampler.getRetainingPathForWeakRef(
                      entry.weakRef,
                      limit: retainingPathLimit,
                    )
                  : null;
              notGced.add(
                DisposalLeak(
                  kind: DisposalLeakKind.notGced,
                  runtimeTypeName: entry.runtimeTypeName,
                  label: entry.label,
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

    return DisposalLeakReport(
      createdCount: _createdCount,
      disposedCount: _disposedCount,
      finalizedCount: _finalizedCount,
      notDisposed: notDisposed,
      notGced: notGced,
    );
  }

  void _clearDisposedEntries() {
    for (final entry in _disposedEntries) {
      _finalizer.detach(entry);
    }
    _disposedEntries.clear();
  }

  /// Clears all tracked state and resets counters and step indices to zero.
  void reset() {
    _active.clear();
    _clearDisposedEntries();
    _createdCount = 0;
    _disposedCount = 0;
    _finalizedCount = 0;
    _currentStep = 0;
    _currentAction = '<Init>';
  }
}
