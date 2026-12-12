import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';

import 'memory_sampler.dart';

String? _objectIdOfWeakRef(WeakReference<Object> ref) {
  final target = ref.target;
  if (target == null) return null;
  return developer.Service.getObjectId(target);
}

/// Synchronous OS process RSS sampler backed by `dart:io` [ProcessInfo].
final class RssMemorySampler implements MemorySampler {
  /// Whether process RSS readings are supported on the active runtime (`true`).
  static const bool isSupported = true;

  /// Creates an [RssMemorySampler].
  const RssMemorySampler();

  @override
  String get name => 'rss';

  @override
  MemorySnapshot captureBefore() => MemorySnapshot(
    rssBytes: ProcessInfo.currentRss,
    maxRssBytes: ProcessInfo.maxRss,
  );

  @override
  MemorySnapshot captureAfter() => MemorySnapshot(
    rssBytes: ProcessInfo.currentRss,
    maxRssBytes: ProcessInfo.maxRss,
  );

  @override
  void close() {}
}

/// Zero-dependency Dart VM Service memory and allocation profiler speaking
/// JSON-RPC 2.0 over `dart:io` [WebSocket].
final class VmServiceMemorySampler implements MemorySampler {
  /// Whether Dart VM Service profiling is supported on the active runtime
  /// (`true`).
  static const bool isSupported = true;

  /// Whether `captureBefore` requests a VM garbage collection alongside
  /// resetting allocation accumulators.
  final bool gcBeforeCapture;

  /// Whether `captureAfter` requests a VM garbage collection before reading
  /// live heap and accumulated allocations.
  final bool gcAfterCapture;

  /// Whether `captureAfter` collects top per-class allocation breakdowns.
  final bool collectClassAllocations;

  /// Maximum number of non-zero allocated classes stored per sample.
  final int topClasses;

  /// Optional predicate filtering which `(className, libraryUri)` entries count
  /// toward `allocatedBytes`, `allocatedInstances`, and per-class maps.
  final bool Function(String className, String? libraryUri)? classFilter;

  /// Timeout applied to individual VM Service JSON-RPC calls.
  final Duration rpcTimeout;

  final WebSocket _socket;
  String _isolateId;
  final bool _enabledWebServer;
  final Map<String, Completer<Map<String, Object?>>> _pending =
      <String, Completer<Map<String, Object?>>>{};
  late final StreamSubscription<Object?> _subscription;
  var _nextRpcId = 1;
  var _closed = false;

  /// Target VM Service isolate ID profiled by this sampler.
  String get isolateId => _isolateId;

  VmServiceMemorySampler._({
    required WebSocket socket,
    required String isolateId,
    required bool enabledWebServer,
    required this.gcBeforeCapture,
    required this.gcAfterCapture,
    required this.collectClassAllocations,
    required this.topClasses,
    required this.classFilter,
    required this.rpcTimeout,
  }) : _socket = socket,
       _isolateId = isolateId,
       _enabledWebServer = enabledWebServer {
    _subscription = _socket.listen(
      _onMessage,
      onError: _failPending,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  @override
  String get name => 'vm_service';

  /// Connects to the target isolate's Dart VM Service WebSocket, throwing
  /// [StateError] when VM Service profiling cannot be initialized.
  ///
  /// When [isolateId] is provided, that isolate is profiled directly; otherwise
  /// when [serviceWebSocketUri] is supplied without [isolateId], the first
  /// active isolate returned by `getVM` is selected.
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
  }) async {
    if (topClasses < 0) {
      throw ArgumentError.value(topClasses, 'topClasses', 'Must be >= 0');
    }
    if (rpcTimeout <= Duration.zero) {
      throw ArgumentError.value(rpcTimeout, 'rpcTimeout', 'Must be > 0');
    }
    String? targetIsolateId;
    if (isolateId != null) {
      final trimmed = isolateId.trim();
      if (trimmed.isEmpty) {
        throw ArgumentError.value(isolateId, 'isolateId', 'Must be non-empty');
      }
      targetIsolateId = trimmed;
    } else if (serviceWebSocketUri == null) {
      targetIsolateId = developer.Service.getIsolateId(Isolate.current);
      if (targetIsolateId == null) {
        throw StateError(
          'Cannot resolve current isolate ID from dart:developer Service.',
        );
      }
    }

    var wsUri = serviceWebSocketUri;
    var enabledWebServer = false;
    if (wsUri == null) {
      var info = await developer.Service.getInfo();
      if (info.serverWebSocketUri == null && autoEnableVmService) {
        info = await developer.Service.controlWebServer(
          enable: true,
          silenceOutput: true,
        );
        enabledWebServer = info.serverWebSocketUri != null;
      }
      wsUri = info.serverWebSocketUri;
    }

    if (wsUri == null) {
      throw StateError(
        'Dart VM Service WebSocket URI is unavailable. Start with '
        '--enable-vm-service or pass autoEnableVmService: true.',
      );
    }

    WebSocket socket;
    try {
      socket = await WebSocket.connect(wsUri.toString());
    } on Object {
      if (enabledWebServer) {
        try {
          await developer.Service.controlWebServer(
            enable: false,
            silenceOutput: true,
          );
        } on Object {
          // Best-effort cleanup if socket connection fails.
        }
      }
      rethrow;
    }

    final sampler = VmServiceMemorySampler._(
      socket: socket,
      isolateId: targetIsolateId ?? '',
      enabledWebServer: enabledWebServer,
      gcBeforeCapture: gcBeforeCapture,
      gcAfterCapture: gcAfterCapture,
      collectClassAllocations: collectClassAllocations,
      topClasses: topClasses,
      classFilter: classFilter,
      rpcTimeout: rpcTimeout,
    );

    if (targetIsolateId == null) {
      try {
        final vm = await sampler._rpc('getVM', const <String, Object?>{});
        final isolates = vm['isolates'];
        String? firstId;
        if (isolates is List) {
          for (final entry in isolates) {
            if (entry is Map && entry['id'] is String) {
              firstId = entry['id'] as String;
              break;
            }
          }
        }
        if (firstId == null || firstId.isEmpty) {
          throw StateError('No active isolate found on remote VM Service.');
        }
        sampler._isolateId = firstId;
      } on Object {
        await sampler.close();
        rethrow;
      }
    }

    return sampler;
  }

  /// Best-effort variant of [connect] returning `null` if the VM Service is
  /// unavailable or cannot be enabled.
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
  }) async {
    try {
      return await connect(
        gcBeforeCapture: gcBeforeCapture,
        gcAfterCapture: gcAfterCapture,
        collectClassAllocations: collectClassAllocations,
        topClasses: topClasses,
        classFilter: classFilter,
        autoEnableVmService: autoEnableVmService,
        serviceWebSocketUri: serviceWebSocketUri,
        isolateId: isolateId,
        rpcTimeout: rpcTimeout,
      );
    } on Object {
      return null;
    }
  }

  void _onMessage(Object? raw) {
    if (raw is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on Object {
      return;
    }
    if (decoded is! Map) return;
    final id = decoded['id'];
    if (id is! String) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    final error = decoded['error'];
    if (error != null) {
      completer.completeError(StateError('VM Service error: $error'));
      return;
    }
    final result = decoded['result'];
    if (result is Map) {
      completer.complete(result.cast<String, Object?>());
    } else {
      completer.complete(const <String, Object?>{});
    }
  }

  void _failPending(Object error, StackTrace stackTrace) {
    if (_pending.isEmpty) return;
    final entries = _pending.values.toList();
    _pending.clear();
    for (final completer in entries) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }

  void _onDone() {
    _failPending(
      StateError('VM Service WebSocket closed unexpectedly.'),
      StackTrace.current,
    );
  }

  Future<Map<String, Object?>> _rpc(
    String method,
    Map<String, Object?> params,
  ) async {
    if (_closed) {
      throw StateError('VmServiceMemorySampler has been closed.');
    }
    final id = '${_nextRpcId++}';
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _socket.add(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    try {
      return await completer.future.timeout(rpcTimeout);
    } finally {
      _pending.remove(id);
    }
  }

  @override
  Future<MemorySnapshot> captureBefore() async {
    final profile = await _rpc('getAllocationProfile', <String, Object?>{
      'isolateId': _isolateId,
      if (gcBeforeCapture) 'gc': true,
      'reset': true,
    });
    return _snapshotFromProfile(profile, includeAllocations: false);
  }

  @override
  Future<MemorySnapshot> captureAfter() async {
    final profile = await _rpc('getAllocationProfile', <String, Object?>{
      'isolateId': _isolateId,
      if (gcAfterCapture) 'gc': true,
    });
    return _snapshotFromProfile(profile, includeAllocations: true);
  }

  MemorySnapshot _snapshotFromProfile(
    Map<String, Object?> profile, {
    required bool includeAllocations,
  }) {
    final mem = profile['memoryUsage'] as Map?;
    final heapUsage = (mem?['heapUsage'] as num?)?.toInt();
    final heapCapacity = (mem?['heapCapacity'] as num?)?.toInt();
    final externalUsage = (mem?['externalUsage'] as num?)?.toInt();

    int? totalAllocatedBytes;
    int? totalAllocatedInstances;
    final classBytes = <String, int>{};
    final classInstances = <String, int>{};

    if (includeAllocations) {
      var bytesSum = 0;
      var instSum = 0;
      final perClass = <({String key, int bytes, int instances})>[];
      final members = profile['members'] as List?;
      if (members != null) {
        for (final rawMember in members) {
          if (rawMember is! Map) continue;
          final cls = rawMember['class'] as Map?;
          final className = cls?['name'] as String?;
          if (className == null || className.isEmpty) continue;
          // Some internal VM classes report a @Instance Null for `library`.
          final lib = cls?['library'];
          final libUri = (lib is Map && lib['type'] == '@Library')
              ? lib['uri'] as String?
              : null;
          if (classFilter != null && !classFilter!(className, libUri)) {
            continue;
          }
          final accBytes = (rawMember['accumulatedSize'] as num?)?.toInt() ?? 0;
          final accInst =
              (rawMember['instancesAccumulated'] as num?)?.toInt() ?? 0;
          if (accBytes <= 0 && accInst <= 0) continue;
          bytesSum += accBytes;
          instSum += accInst;
          if (collectClassAllocations && topClasses > 0) {
            final label = libUri != null ? '$libUri::$className' : className;
            perClass.add((key: label, bytes: accBytes, instances: accInst));
          }
        }
      }
      totalAllocatedBytes = bytesSum;
      totalAllocatedInstances = instSum;
      if (collectClassAllocations && topClasses > 0 && perClass.isNotEmpty) {
        perClass.sort((a, b) {
          final byBytes = b.bytes.compareTo(a.bytes);
          return byBytes != 0 ? byBytes : b.instances.compareTo(a.instances);
        });
        for (final entry in perClass.take(topClasses)) {
          classBytes[entry.key] = (classBytes[entry.key] ?? 0) + entry.bytes;
          classInstances[entry.key] =
              (classInstances[entry.key] ?? 0) + entry.instances;
        }
      }
    }

    return MemorySnapshot(
      rssBytes: ProcessInfo.currentRss,
      maxRssBytes: ProcessInfo.maxRss,
      heapUsageBytes: heapUsage,
      heapCapacityBytes: heapCapacity,
      externalUsageBytes: externalUsage,
      allocatedBytes: totalAllocatedBytes,
      allocatedInstances: totalAllocatedInstances,
      classAllocatedBytes: Map<String, int>.unmodifiable(classBytes),
      classAllocatedInstances: Map<String, int>.unmodifiable(classInstances),
    );
  }

  /// Requests [cycles] Dart VM garbage collections before returning so
  /// unreachable `WeakReference` and `Finalizer` targets can clear cleanly.
  Future<void> forceGc({int cycles = 2}) async {
    if (cycles < 1) {
      throw ArgumentError.value(cycles, 'cycles', 'Must be >= 1');
    }
    for (var i = 0; i < cycles; i++) {
      await _rpc('getAllocationProfile', <String, Object?>{
        'isolateId': _isolateId,
        'gc': true,
      });
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Queries the Dart VM `getRetainingPath` RPC for [object], or returns `null`
  /// if no VM Service object ID is available.
  Future<RetainingPath?> getRetainingPath(
    Object object, {
    int limit = 20,
  }) async {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'Must be >= 1');
    }
    final targetId = developer.Service.getObjectId(object);
    if (targetId == null || targetId.isEmpty) return null;
    return _getRetainingPathById(targetId, limit);
  }

  /// Queries the Dart VM `getRetainingPath` RPC for the live target of [ref],
  /// returning `null` if [ref] has already been garbage collected.
  ///
  /// Resolves the VM object ID synchronously via a separate helper so the async
  /// frame never holds a strong reference to `ref.target` before GC completes.
  Future<RetainingPath?> getRetainingPathForWeakRef(
    WeakReference<Object> ref, {
    int limit = 20,
  }) async {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'Must be >= 1');
    }
    final targetId = _objectIdOfWeakRef(ref);
    if (targetId == null || targetId.isEmpty) return null;
    return _getRetainingPathById(targetId, limit);
  }

  Future<RetainingPath?> _getRetainingPathById(
    String targetId,
    int limit,
  ) async {
    final raw = await _rpc('getRetainingPath', <String, Object?>{
      'isolateId': _isolateId,
      'targetId': targetId,
      'limit': limit,
    });
    return _parseRetainingPath(raw);
  }

  RetainingPath _parseRetainingPath(Map<String, Object?> raw) {
    final gcRootType = raw['gcRootType'] as String? ?? 'unknown';
    final length = (raw['length'] as num?)?.toInt() ?? 0;
    final elementsRaw = raw['elements'] as List<dynamic>? ?? const <dynamic>[];
    final nodes = <RetainingPathNode>[];

    String? readLibraryUri(Object? ownerOrLib) {
      if (ownerOrLib is! Map) return null;
      if (ownerOrLib['type'] == '@Library') {
        return ownerOrLib['uri'] as String?;
      }
      return null;
    }

    String? describeMapKey(Object? rawKey) {
      if (rawKey == null) return null;
      if (rawKey is String) return rawKey;
      if (rawKey is num || rawKey is bool) return '$rawKey';
      if (rawKey is Map) {
        final valueStr = rawKey['valueAsString'] as String?;
        if (valueStr != null) return valueStr;
        final keyName = rawKey['name'] as String?;
        if (keyName != null && keyName.isNotEmpty) return keyName;
        final cls = rawKey['class'] as Map?;
        final clsName = cls?['name'] as String?;
        if (clsName != null && clsName.isNotEmpty) return clsName;
      }
      return rawKey.toString();
    }

    for (final entry in elementsRaw) {
      if (entry is! Map) continue;
      final value = entry['value'];
      if (value is! Map) continue;
      final type = value['type'] as String? ?? '';
      final cls = value['class'] as Map?;
      final rawName = value['name'] as String?;
      final name = (rawName != null && rawName.isNotEmpty)
          ? rawName
          : (cls?['name'] as String? ?? type);
      final libUri =
          readLibraryUri(cls?['library']) ?? readLibraryUri(value['owner']);
      nodes.add(
        RetainingPathNode(
          type: type,
          name: name,
          libraryUri: libUri,
          parentField: entry['parentField']?.toString(),
          parentListIndex: (entry['parentListIndex'] as num?)?.toInt(),
          parentMapKey: describeMapKey(entry['parentMapKey']),
        ),
      );
    }

    return RetainingPath(
      gcRootType: gcRootType,
      length: length > 0 ? length : nodes.length,
      elements: nodes,
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _failPending(
      StateError('VmServiceMemorySampler closed while RPC was in flight.'),
      StackTrace.current,
    );
    await _subscription.cancel();
    await _socket.close();
    if (_enabledWebServer) {
      try {
        await developer.Service.controlWebServer(
          enable: false,
          silenceOutput: true,
        );
      } on Object {
        // Ignore shutdown errors if VM Service already exited.
      }
    }
  }
}
