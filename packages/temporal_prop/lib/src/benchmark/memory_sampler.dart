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
