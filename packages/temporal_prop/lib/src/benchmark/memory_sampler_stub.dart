import 'dart:async';

import 'memory_sampler.dart';

/// Non-IO fallback [RssMemorySampler] returning empty snapshots on platforms
/// without `dart:io` (such as Web).
final class RssMemorySampler implements MemorySampler {
  /// Whether process RSS readings are supported on the active runtime
  /// (`false`).
  static const bool isSupported = false;

  /// Creates an [RssMemorySampler].
  const RssMemorySampler();

  @override
  String get name => 'rss';

  @override
  MemorySnapshot captureBefore() => const MemorySnapshot();

  @override
  MemorySnapshot captureAfter() => const MemorySnapshot();

  @override
  void close() {}
}

/// Non-IO fallback [VmServiceMemorySampler] for runtimes without `dart:io`.
final class VmServiceMemorySampler implements MemorySampler {
  /// Whether Dart VM Service profiling is supported on the active runtime
  /// (`false`).
  static const bool isSupported = false;

  const VmServiceMemorySampler._();

  @override
  String get name => 'vm_service';

  /// Target VM Service isolate ID (`''` on non-`dart:io` runtimes).
  String get isolateId => '';

  /// Always throws [UnsupportedError] on runtimes without `dart:io`.
  static Future<VmServiceMemorySampler> connect({
    bool gcBeforeCapture = true,
    bool gcAfterCapture = true,
    bool collectClassAllocations = true,
    int topClasses = 10,
    bool Function(String className, String? libraryUri)? classFilter,
    bool autoEnableVmService = true,
    Uri? serviceWebSocketUri,
    String? isolateId,
    Duration rpcTimeout = const Duration(seconds: 10),
  }) => Future<VmServiceMemorySampler>.error(
    UnsupportedError('VmServiceMemorySampler requires the Dart VM (dart:io).'),
  );

  /// Always returns `null` on runtimes without `dart:io`.
  static Future<VmServiceMemorySampler?> tryConnect({
    bool gcBeforeCapture = true,
    bool gcAfterCapture = true,
    bool collectClassAllocations = true,
    int topClasses = 10,
    bool Function(String className, String? libraryUri)? classFilter,
    bool autoEnableVmService = true,
    Uri? serviceWebSocketUri,
    String? isolateId,
    Duration rpcTimeout = const Duration(seconds: 10),
  }) async => null;

  @override
  FutureOr<MemorySnapshot> captureBefore() => const MemorySnapshot();

  @override
  FutureOr<MemorySnapshot> captureAfter() => const MemorySnapshot();

  /// No-op GC request on runtimes without Dart VM Service support.
  Future<void> forceGc({int cycles = 2}) async {}

  /// Always returns `null` on runtimes without Dart VM Service support.
  Future<RetainingPath?> getRetainingPath(
    Object object, {
    int limit = 20,
  }) async => null;

  /// Always returns `null` on runtimes without Dart VM Service support.
  Future<RetainingPath?> getRetainingPathForWeakRef(
    WeakReference<Object> ref, {
    int limit = 20,
  }) async => null;

  @override
  FutureOr<void> close() {}
}
