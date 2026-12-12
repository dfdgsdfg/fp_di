import 'dart:async';

export 'memory_sampler_stub.dart' if (dart.library.io) 'memory_sampler_io.dart';

/// Point-in-time memory reading captured before or after a benchmark workload.
final class MemorySnapshot {
  /// Resident set size in bytes reported by the OS process, when available.
  final int? rssBytes;

  /// High-water resident set size in bytes reported by the OS process, when
  /// available.
  final int? maxRssBytes;

  /// Live isolate heap usage in bytes reported by the Dart VM, when available.
  final int? heapUsageBytes;

  /// Reserved isolate heap capacity in bytes reported by the Dart VM, when
  /// available.
  final int? heapCapacityBytes;

  /// External native allocation bytes associated with the isolate, when
  /// available.
  final int? externalUsageBytes;

  /// Accumulated bytes allocated since the baseline reset, when collected.
  final int? allocatedBytes;

  /// Accumulated object instances allocated since the baseline reset, when
  /// collected.
  final int? allocatedInstances;

  /// Top allocated class byte counts keyed by `library::ClassName` or
  /// `ClassName`.
  final Map<String, int> classAllocatedBytes;

  /// Top allocated instance counts keyed by `library::ClassName` or
  /// `ClassName`.
  final Map<String, int> classAllocatedInstances;

  /// Creates an immutable [MemorySnapshot].
  const MemorySnapshot({
    this.rssBytes,
    this.maxRssBytes,
    this.heapUsageBytes,
    this.heapCapacityBytes,
    this.externalUsageBytes,
    this.allocatedBytes,
    this.allocatedInstances,
    this.classAllocatedBytes = const <String, int>{},
    this.classAllocatedInstances = const <String, int>{},
  });

  /// Whether every numeric reading and class allocation map in this snapshot
  /// is empty.
  bool get isEmpty =>
      rssBytes == null &&
      maxRssBytes == null &&
      heapUsageBytes == null &&
      heapCapacityBytes == null &&
      externalUsageBytes == null &&
      allocatedBytes == null &&
      allocatedInstances == null &&
      classAllocatedBytes.isEmpty &&
      classAllocatedInstances.isEmpty;

  /// Merges this snapshot with [other], with later non-null readings taking
  /// precedence and per-class allocation maps summing overlapping entries.
  MemorySnapshot merge(MemorySnapshot other) {
    Map<String, int> mergeMap(Map<String, int> a, Map<String, int> b) {
      if (a.isEmpty) return b;
      if (b.isEmpty) return a;
      final out = <String, int>{...a};
      for (final entry in b.entries) {
        out[entry.key] = (out[entry.key] ?? 0) + entry.value;
      }
      return Map<String, int>.unmodifiable(out);
    }

    return MemorySnapshot(
      rssBytes: other.rssBytes ?? rssBytes,
      maxRssBytes: other.maxRssBytes ?? maxRssBytes,
      heapUsageBytes: other.heapUsageBytes ?? heapUsageBytes,
      heapCapacityBytes: other.heapCapacityBytes ?? heapCapacityBytes,
      externalUsageBytes: other.externalUsageBytes ?? externalUsageBytes,
      allocatedBytes: other.allocatedBytes ?? allocatedBytes,
      allocatedInstances: other.allocatedInstances ?? allocatedInstances,
      classAllocatedBytes: mergeMap(
        classAllocatedBytes,
        other.classAllocatedBytes,
      ),
      classAllocatedInstances: mergeMap(
        classAllocatedInstances,
        other.classAllocatedInstances,
      ),
    );
  }

  /// Serializes populated readings to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    if (rssBytes != null) 'rssBytes': rssBytes,
    if (maxRssBytes != null) 'maxRssBytes': maxRssBytes,
    if (heapUsageBytes != null) 'heapUsageBytes': heapUsageBytes,
    if (heapCapacityBytes != null) 'heapCapacityBytes': heapCapacityBytes,
    if (externalUsageBytes != null) 'externalUsageBytes': externalUsageBytes,
    if (allocatedBytes != null) 'allocatedBytes': allocatedBytes,
    if (allocatedInstances != null) 'allocatedInstances': allocatedInstances,
    if (classAllocatedBytes.isNotEmpty)
      'classAllocatedBytes': classAllocatedBytes,
    if (classAllocatedInstances.isNotEmpty)
      'classAllocatedInstances': classAllocatedInstances,
  };
}

/// Paired memory delta and allocation measurement for one benchmark sample.
final class MemorySample {
  /// Signed OS RSS delta (`after.rssBytes - before.rssBytes`), when available.
  final int? rssDeltaBytes;

  /// Peak OS RSS observed across the sample, when available.
  final int? peakRssBytes;

  /// Signed isolate live-heap delta (`after.heapUsageBytes - before`), when
  /// available.
  final int? heapDeltaBytes;

  /// Isolate live-heap usage immediately after the sample, when available.
  final int? liveHeapBytes;

  /// Signed external allocation delta (`after.externalUsageBytes - before`),
  /// when available.
  final int? externalDeltaBytes;

  /// Bytes allocated during the sample window, when collected.
  final int? allocatedBytes;

  /// Object instances allocated during the sample window, when collected.
  final int? allocatedInstances;

  /// Per-class allocated bytes recorded for this sample.
  final Map<String, int> classAllocatedBytes;

  /// Per-class allocated instance counts recorded for this sample.
  final Map<String, int> classAllocatedInstances;

  /// Creates a [MemorySample] directly from measured values.
  MemorySample({
    this.rssDeltaBytes,
    this.peakRssBytes,
    this.heapDeltaBytes,
    this.liveHeapBytes,
    this.externalDeltaBytes,
    this.allocatedBytes,
    this.allocatedInstances,
    Map<String, int> classAllocatedBytes = const <String, int>{},
    Map<String, int> classAllocatedInstances = const <String, int>{},
  }) : classAllocatedBytes = Map<String, int>.unmodifiable(classAllocatedBytes),
       classAllocatedInstances = Map<String, int>.unmodifiable(
         classAllocatedInstances,
       );

  /// Computes a [MemorySample] between [before] and [after] snapshots.
  factory MemorySample.between(MemorySnapshot before, MemorySnapshot after) {
    final rssDelta = (before.rssBytes != null && after.rssBytes != null)
        ? after.rssBytes! - before.rssBytes!
        : null;
    final peakRss =
        after.maxRssBytes ??
        ((before.rssBytes != null && after.rssBytes != null)
            ? (before.rssBytes! > after.rssBytes!
                  ? before.rssBytes!
                  : after.rssBytes!)
            : (after.rssBytes ?? before.rssBytes));
    final heapDelta =
        (before.heapUsageBytes != null && after.heapUsageBytes != null)
        ? after.heapUsageBytes! - before.heapUsageBytes!
        : null;
    final externalDelta =
        (before.externalUsageBytes != null && after.externalUsageBytes != null)
        ? after.externalUsageBytes! - before.externalUsageBytes!
        : null;
    return MemorySample(
      rssDeltaBytes: rssDelta,
      peakRssBytes: peakRss,
      heapDeltaBytes: heapDelta,
      liveHeapBytes: after.heapUsageBytes,
      externalDeltaBytes: externalDelta,
      allocatedBytes: after.allocatedBytes,
      allocatedInstances: after.allocatedInstances,
      classAllocatedBytes: after.classAllocatedBytes,
      classAllocatedInstances: after.classAllocatedInstances,
    );
  }

  /// Serializes populated sample fields to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    if (rssDeltaBytes != null) 'rssDeltaBytes': rssDeltaBytes,
    if (peakRssBytes != null) 'peakRssBytes': peakRssBytes,
    if (heapDeltaBytes != null) 'heapDeltaBytes': heapDeltaBytes,
    if (liveHeapBytes != null) 'liveHeapBytes': liveHeapBytes,
    if (externalDeltaBytes != null) 'externalDeltaBytes': externalDeltaBytes,
    if (allocatedBytes != null) 'allocatedBytes': allocatedBytes,
    if (allocatedInstances != null) 'allocatedInstances': allocatedInstances,
    if (classAllocatedBytes.isNotEmpty)
      'classAllocatedBytes': classAllocatedBytes,
    if (classAllocatedInstances.isNotEmpty)
      'classAllocatedInstances': classAllocatedInstances,
  };
}

/// Strategy interface for capturing memory snapshots before and after each
/// benchmark sample or retention cycle outside `Stopwatch` timing.
abstract interface class MemorySampler {
  /// Short sampler identifier included in reports (for example `'rss'` or
  /// `'vm_service'`).
  String get name;

  /// Captures a baseline snapshot immediately before a measured workload.
  FutureOr<MemorySnapshot> captureBefore();

  /// Captures a post-workload snapshot immediately after a measured workload.
  FutureOr<MemorySnapshot> captureAfter();

  /// Releases any transport or observer resources owned by this sampler.
  FutureOr<void> close();
}

/// Composes multiple [MemorySampler] probes sequentially and merges their
/// [MemorySnapshot] readings into one unified sample.
final class CompositeMemorySampler implements MemorySampler {
  /// Ordered child samplers queried on every capture.
  final List<MemorySampler> samplers;

  @override
  final String name;

  /// Creates a [CompositeMemorySampler] over non-empty [samplers].
  CompositeMemorySampler(List<MemorySampler> samplers, {String? name})
    : samplers = List<MemorySampler>.unmodifiable(samplers),
      name = name ?? samplers.map((s) => s.name).join('+') {
    if (this.samplers.isEmpty) {
      throw ArgumentError.value(samplers, 'samplers', 'Must not be empty');
    }
  }

  FutureOr<MemorySnapshot> _captureAll(
    FutureOr<MemorySnapshot> Function(MemorySampler sampler) read,
  ) {
    MemorySnapshot? acc;
    for (var i = 0; i < samplers.length; i++) {
      final res = read(samplers[i]);
      if (res is Future<MemorySnapshot>) {
        return _finishCaptureAsync(acc, i, res, read);
      }
      acc = acc == null ? res : acc.merge(res);
    }
    return acc ?? const MemorySnapshot();
  }

  Future<MemorySnapshot> _finishCaptureAsync(
    MemorySnapshot? initialAcc,
    int startIndex,
    Future<MemorySnapshot> currentFuture,
    FutureOr<MemorySnapshot> Function(MemorySampler sampler) read,
  ) async {
    final first = await currentFuture;
    var acc = initialAcc == null ? first : initialAcc.merge(first);
    for (var i = startIndex + 1; i < samplers.length; i++) {
      final next = await read(samplers[i]);
      acc = acc.merge(next);
    }
    return acc;
  }

  @override
  FutureOr<MemorySnapshot> captureBefore() =>
      _captureAll((s) => s.captureBefore());

  @override
  FutureOr<MemorySnapshot> captureAfter() =>
      _captureAll((s) => s.captureAfter());

  @override
  FutureOr<void> close() {
    Object? firstError;
    StackTrace? firstStack;
    for (var i = 0; i < samplers.length; i++) {
      try {
        final res = samplers[i].close();
        if (res is Future<void>) {
          return _finishCloseAsync(i, res, firstError, firstStack);
        }
      } on Object catch (err, st) {
        if (firstError == null) {
          firstError = err;
          firstStack = st;
        }
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }

  Future<void> _finishCloseAsync(
    int startIndex,
    Future<void> currentFuture,
    Object? errSoFar,
    StackTrace? stackSoFar,
  ) async {
    var firstError = errSoFar;
    var firstStack = stackSoFar;
    try {
      await currentFuture;
    } on Object catch (err, st) {
      if (firstError == null) {
        firstError = err;
        firstStack = st;
      }
    }
    for (var i = startIndex + 1; i < samplers.length; i++) {
      try {
        await samplers[i].close();
      } on Object catch (err, st) {
        if (firstError == null) {
          firstError = err;
          firstStack = st;
        }
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }
}

/// One step in a Dart VM [RetainingPath] reference chain keeping a live
/// object reachable from a GC root.
final class RetainingPathNode {
  /// VM Service object type (for example `'@Instance'`, `'@Field'`, or
  /// `'@Context'`).
  final String type;

  /// Class, field, or object display name.
  final String name;

  /// Library URI declaring this node, when available.
  final String? libraryUri;

  /// Field name (or context slot index) referencing the child object, if any.
  final String? parentField;

  /// List element index referencing the child object, if any.
  final int? parentListIndex;

  /// Map key summary referencing the child object, if any.
  final String? parentMapKey;

  /// Creates a [RetainingPathNode].
  const RetainingPathNode({
    required this.type,
    required this.name,
    this.libraryUri,
    this.parentField,
    this.parentListIndex,
    this.parentMapKey,
  });

  /// Deserializes a [RetainingPathNode] from [json].
  factory RetainingPathNode.fromJson(Map<String, Object?> json) =>
      RetainingPathNode(
        type: json['type'] as String? ?? '',
        name: json['name'] as String? ?? '',
        libraryUri: json['libraryUri'] as String?,
        parentField: json['parentField']?.toString(),
        parentListIndex: (json['parentListIndex'] as num?)?.toInt(),
        parentMapKey: json['parentMapKey']?.toString(),
      );

  /// Serializes this node to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    'name': name,
    if (libraryUri != null) 'libraryUri': libraryUri,
    if (parentField != null) 'parentField': parentField,
    if (parentListIndex != null) 'parentListIndex': parentListIndex,
    if (parentMapKey != null) 'parentMapKey': parentMapKey,
  };

  /// Formats this step concisely (for example `Holder.field` or `List[0]`).
  String formatShort() {
    if (parentField != null && parentField!.isNotEmpty) {
      return '$name.$parentField';
    }
    if (parentListIndex != null) {
      return '$name[$parentListIndex]';
    }
    if (parentMapKey != null && parentMapKey!.isNotEmpty) {
      return '$name[$parentMapKey]';
    }
    return name;
  }
}

/// GC-root reference chain keeping a `notGced` object alive on the Dart VM.
final class RetainingPath {
  /// GC root category reported by the Dart VM (for example `'user global'`).
  final String gcRootType;

  /// Total retaining path length reported by the VM Service.
  final int length;

  /// Ordered path nodes from the retained target (`elements.first`) up toward
  /// the GC root (`elements.last`).
  final List<RetainingPathNode> elements;

  /// Creates a [RetainingPath].
  RetainingPath({
    required this.gcRootType,
    required this.length,
    required List<RetainingPathNode> elements,
  }) : elements = List<RetainingPathNode>.unmodifiable(elements);

  /// Deserializes a [RetainingPath] from [json].
  factory RetainingPath.fromJson(Map<String, Object?> json) {
    final raw = json['elements'] as List<dynamic>? ?? const <dynamic>[];
    return RetainingPath(
      gcRootType: json['gcRootType'] as String? ?? 'unknown',
      length: (json['length'] as num?)?.toInt() ?? raw.length,
      elements: [
        for (final entry in raw)
          if (entry is Map)
            RetainingPathNode.fromJson(entry.cast<String, Object?>()),
      ],
    );
  }

  /// Serializes this retaining path to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'gcRootType': gcRootType,
    'length': length,
    'elements': [for (final e in elements) e.toJson()],
  };

  /// Formats the reference chain from GC root down to the retained object.
  String formatChain() {
    if (elements.isEmpty) return '[$gcRootType]';
    final parts = [for (final node in elements.reversed) node.formatShort()];
    return '[$gcRootType] ${parts.join(' -> ')}';
  }
}
