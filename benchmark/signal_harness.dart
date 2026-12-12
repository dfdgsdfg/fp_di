import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Deterministic oracle expectation for a single signal benchmark workload.
final class SignalWorkloadExpectation {
  /// Expected masked checksum accumulated by observers/reads during one sample.
  final int checksum;

  /// Expected listener/effect invocation count recorded during one sample.
  final int notifications;

  /// Creates a [SignalWorkloadExpectation].
  const SignalWorkloadExpectation({
    required this.checksum,
    required this.notifications,
  });

  /// Serializes this expectation to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };
}

/// Canonical workload configuration and expected oracles shared across signal
/// libraries.
final class SignalWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Operation count per timed sample for each canonical workload name.
  final Map<String, int> operationsByCase;

  /// Deterministic 256-row 4-root input pool for `diamondDagBatch`.
  final List<List<int>> batchPool;

  /// Expected oracle metrics keyed by canonical workload name.
  final Map<String, SignalWorkloadExpectation> expectations;

  const SignalWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.batchPool,
    required this.expectations,
  });

  /// Canonical ordered list of workload names.
  static const List<String> workloadOrder = <String>[
    'readAttached',
    'readDetached',
    'singleSourcePropagate',
    'deepChain10',
    'diamondGlitchFree',
    'diamondDagBatch',
    'wideFanOut100',
    'noopWriteElision',
    'selectiveInactiveWrite',
    'selectiveBranchSwitch',
  ];

  /// Builds the canonical workload configuration and precomputes exact
  /// deterministic oracles for every case.
  factory SignalWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'readAttached': quick ? 50000 : 1000000,
      'readDetached': quick ? 50000 : 1000000,
      'singleSourcePropagate': quick ? 5000 : 200000,
      'deepChain10': quick ? 2000 : 100000,
      'diamondGlitchFree': quick ? 5000 : 200000,
      'diamondDagBatch': quick ? 1024 : 40960,
      'wideFanOut100': quick ? 500 : 10000,
      'noopWriteElision': quick ? 50000 : 1000000,
      'selectiveInactiveWrite': quick ? 5000 : 200000,
      'selectiveBranchSwitch': quick ? 2000 : 100000,
    };

    // Deterministic pool generated with temporal_prop's Gen API.
    final rng = Random(0x667002);
    final tupleGen = Gen.list<int>(
      Gen.integer(min: -1000, max: 1000),
      minLength: 4,
      maxLength: 4,
    );
    final batchPool = List<List<int>>.unmodifiable([
      for (var i = 0; i < 256; i++)
        List<int>.unmodifiable(tupleGen.generate(rng, size: 48).value),
    ]);

    final expectations = <String, SignalWorkloadExpectation>{
      'readAttached': _expectConstantRead(ops['readAttached']!, 42),
      'readDetached': _expectConstantRead(ops['readDetached']!, 42),
      'singleSourcePropagate': _expectSingleSource(
        ops['singleSourcePropagate']!,
      ),
      'deepChain10': _expectDeepChain10(ops['deepChain10']!),
      'diamondGlitchFree': _expectDiamondGlitchFree(ops['diamondGlitchFree']!),
      'diamondDagBatch': _expectDiamondDagBatch(
        ops['diamondDagBatch']!,
        batchPool,
      ),
      'wideFanOut100': _expectWideFanOut100(ops['wideFanOut100']!),
      'noopWriteElision': const SignalWorkloadExpectation(
        checksum: 0,
        notifications: 0,
      ),
      'selectiveInactiveWrite': const SignalWorkloadExpectation(
        checksum: 0,
        notifications: 0,
      ),
      'selectiveBranchSwitch': _expectSelectiveBranchSwitch(
        ops['selectiveBranchSwitch']!,
      ),
    };

    return SignalWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      batchPool: batchPool,
      expectations: Map<String, SignalWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns the configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns the oracle expectation for [caseName].
  SignalWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  static SignalWorkloadExpectation _expectConstantRead(int ops, int val) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      acc = (acc + val) & 0x3fffffff;
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: 0);
  }

  static SignalWorkloadExpectation _expectSingleSource(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      acc = (acc + ((i * 3 + 1) & 0x3fffffff)) & 0x3fffffff;
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: ops);
  }

  static SignalWorkloadExpectation _expectDeepChain10(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      acc = (acc + ((i + 10) & 0x3fffffff)) & 0x3fffffff;
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: ops);
  }

  static SignalWorkloadExpectation _expectDiamondGlitchFree(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      final left = (i * 2) & 0x3fffffff;
      final right = (i * 3) & 0x3fffffff;
      acc = (acc + ((left + right) & 0x3fffffff)) & 0x3fffffff;
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: ops);
  }

  static int _evalDagSink(List<int> roots) {
    final nodes = <int>[for (final r in roots) (r + 1) & 0x3fffffff];
    for (var i = 0; i < 12; i++) {
      final left = nodes[i % nodes.length];
      final right = nodes[(i + 2) % nodes.length];
      nodes.add((left * 3 + right) & 0x3fffffff);
    }
    return nodes.last;
  }

  static SignalWorkloadExpectation _expectDiamondDagBatch(
    int ops,
    List<List<int>> pool,
  ) {
    // Roots always start from pool[255] and ops is a multiple of 256,
    // so every timed sample starts and ends on the exact same root state.
    var prevSink = _evalDagSink(pool[255]);
    var acc = 0;
    var count = 0;
    for (var i = 0; i < ops; i++) {
      final nextSink = _evalDagSink(pool[i & 255]);
      if (nextSink != prevSink) {
        acc = (acc + nextSink) & 0x3fffffff;
        count++;
        prevSink = nextSink;
      }
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: count);
  }

  static SignalWorkloadExpectation _expectWideFanOut100(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      for (var k = 0; k < 100; k++) {
        acc = (acc + ((i + k) & 0x3fffffff)) & 0x3fffffff;
      }
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: ops * 100);
  }

  static SignalWorkloadExpectation _expectSelectiveBranchSwitch(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      final val = (i & 1) == 0
          ? (3 * i + 2) & 0x3fffffff
          : (4 * i + 3) & 0x3fffffff;
      acc = (acc + val) & 0x3fffffff;
    }
    return SignalWorkloadExpectation(checksum: acc, notifications: ops);
  }
}

/// Adapter contract implemented by each reactive signal library target.
abstract interface class SignalBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable display label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Builds the canonical [BenchmarkCase] suite for [config].
  List<BenchmarkCase> buildCases(SignalWorkloadConfig config);
}

/// Normalized harness executing a [SignalBenchmarkAdapter] through
/// [BenchmarkRunner] and asserting exact oracle correctness on every case.
final class SignalBenchmarkHarness {
  /// Creates a [SignalBenchmarkHarness].
  const SignalBenchmarkHarness();

  /// Runs [adapter] across all canonical workloads and verifies oracle parity.
  Future<BenchmarkSuiteReport> runAdapter(
    SignalBenchmarkAdapter adapter, {
    required bool quick,
    int samples = 5,
    int warmupSamples = 2,
    String? artifactDir,
  }) async {
    final config = SignalWorkloadConfig(quick: quick);
    final runner = BenchmarkRunner(
      defaultSamples: samples,
      defaultWarmupSamples: warmupSamples,
    );
    final suite = await runner.runSuite(
      'signal_${adapter.targetId}',
      adapter.buildCases(config),
      quick: quick,
      seed: 0x736967,
      metadata: <String, Object?>{
        'targetId': adapter.targetId,
        'displayName': adapter.displayName,
        'version': adapter.version,
      },
      artifactDir: artifactDir,
    );

    for (final result in suite.results) {
      final expected = config.expectedFor(result.name);
      final actualChecksum = result.metrics['checksum'];
      final actualNotifications = result.metrics['notifications'];
      if (actualChecksum != expected.checksum ||
          actualNotifications != expected.notifications) {
        throw StateError(
          'Oracle mismatch on ${adapter.targetId}.${result.name}: '
          'expected checksum=${expected.checksum} '
          'notifications=${expected.notifications}, '
          'got checksum=$actualChecksum notifications=$actualNotifications',
        );
      }
    }
    return suite;
  }
}

/// Reads the declared `version:` field from a `pubspec.yaml` file at [path].
String readPubspecVersion(String path, {String fallback = 'unknown'}) {
  final file = File(path);
  if (!file.existsSync()) return fallback;
  final match = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(file.readAsStringSync());
  return match?.group(1) ?? fallback;
}

/// Resolves the workspace root containing `pubspec.yaml` and
/// `benchmark/signal_harness.dart`.
Directory findWorkspaceRoot([Directory? start]) {
  var dir = (start ?? Directory.current).absolute;
  while (!File('${dir.path}/pubspec.yaml').existsSync() ||
      !File('${dir.path}/benchmark/signal_harness.dart').existsSync()) {
    if (dir.parent.path == dir.path) {
      throw StateError('Workspace root not found');
    }
    dir = dir.parent;
  }
  return dir;
}

/// Parsed CLI options for a single-target signal benchmark entrypoint.
final class SingleTargetCliArgs {
  /// Whether `--quick` was passed.
  final bool quick;

  /// Whether `--json` was passed.
  final bool json;

  /// Timed sample count (`--samples`).
  final int samples;

  /// Warmup iteration count (`--warmup`).
  final int warmupSamples;

  /// Optional artifact bundle directory (`--artifact-dir`).
  final String? artifactDir;

  /// Creates [SingleTargetCliArgs].
  const SingleTargetCliArgs({
    required this.quick,
    required this.json,
    required this.samples,
    required this.warmupSamples,
    required this.artifactDir,
  });
}

/// Parses standard CLI options shared by `signal_harness.dart` and target
/// adapters. Returns `null` after printing usage on invalid arguments.
SingleTargetCliArgs? parseSingleTargetCliArgs(
  List<String> args, {
  required String commandName,
}) {
  var quick = false;
  var json = false;
  var samples = 5;
  var warmup = 2;
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: $commandName [--quick] [--json] '
      '[--samples N] [--warmup N] [--artifact-dir PATH]',
    );
  }

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--quick') {
      quick = true;
    } else if (arg == '--json') {
      json = true;
    } else if (arg == '--samples') {
      if (i + 1 >= args.length) {
        printUsage();
        return null;
      }
      final parsed = int.tryParse(args[++i]);
      if (parsed == null || parsed < 1) {
        printUsage();
        return null;
      }
      samples = parsed;
    } else if (arg == '--warmup') {
      if (i + 1 >= args.length) {
        printUsage();
        return null;
      }
      final parsed = int.tryParse(args[++i]);
      if (parsed == null || parsed < 0) {
        printUsage();
        return null;
      }
      warmup = parsed;
    } else if (arg == '--artifact-dir') {
      if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
        printUsage();
        return null;
      }
      artifactDir = args[++i];
    } else {
      printUsage();
      return null;
    }
  }

  return SingleTargetCliArgs(
    quick: quick,
    json: json,
    samples: samples,
    warmupSamples: warmup,
    artifactDir: artifactDir,
  );
}

/// Executes [adapter] via CLI flags and writes JSON or formatted table output.
Future<int> runSingleTargetCli(
  SignalBenchmarkAdapter adapter,
  List<String> args, {
  String commandName = 'dart run benchmark/signal_harness.dart',
}) async {
  final parsed = parseSingleTargetCliArgs(args, commandName: commandName);
  if (parsed == null) {
    return 64;
  }

  const harness = SignalBenchmarkHarness();
  final suite = await harness.runAdapter(
    adapter,
    quick: parsed.quick,
    samples: parsed.samples,
    warmupSamples: parsed.warmupSamples,
    artifactDir: parsed.artifactDir,
  );

  if (parsed.json) {
    final payload = <String, Object?>{
      'targetId': adapter.targetId,
      'displayName': adapter.displayName,
      'version': adapter.version,
      'dartVersion': Platform.version,
      'quick': parsed.quick,
      'oracleVerified': true,
      'suite': suite.toJson(),
    };
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
  } else {
    stdout.writeln(
      'Target: ${adapter.displayName} (${adapter.version}) '
      '[oracleVerified=true]',
    );
    stdout.write(suite.formatTable());
  }
  return 0;
}

/// Canonical [SignalBenchmarkAdapter] implementation for workspace `fp_signal`.
final class FpSignalBenchmarkAdapter implements SignalBenchmarkAdapter {
  /// Creates an [FpSignalBenchmarkAdapter].
  FpSignalBenchmarkAdapter({String? version})
    : version =
          version ??
          readPubspecVersion(
            '${findWorkspaceRoot().path}/packages/fp_signal/pubspec.yaml',
          );

  @override
  String get targetId => 'fp_signal';

  @override
  String get displayName => 'fp_signal';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(
    SignalWorkloadConfig config,
  ) => <BenchmarkCase>[
    _buildReadAttached(config.opsFor('readAttached')),
    _buildReadDetached(config.opsFor('readDetached')),
    _buildSingleSourcePropagate(config.opsFor('singleSourcePropagate')),
    _buildDeepChain10(config.opsFor('deepChain10')),
    _buildDiamondGlitchFree(config.opsFor('diamondGlitchFree')),
    _buildDiamondDagBatch(config.opsFor('diamondDagBatch'), config.batchPool),
    _buildWideFanOut100(config.opsFor('wideFanOut100')),
    _buildNoopWriteElision(config.opsFor('noopWriteElision')),
    _buildSelectiveInactiveWrite(config.opsFor('selectiveInactiveWrite')),
    _buildSelectiveBranchSwitch(config.opsFor('selectiveBranchSwitch')),
  ];

  BenchmarkCase _buildReadAttached(int ops) => BenchmarkCase.withSetup(
    name: 'readAttached',
    operations: ops,
    setup: () {
      final src = MutableSignal<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff);
      void onChange() {}
      derived.addListener(onChange);
      return _FpReadState(src: src, derived: derived, onChange: onChange);
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'notifications': 0,
    },
    teardown: (state) {
      final onChange = state.onChange;
      if (onChange != null) {
        state.derived.removeListener(onChange);
      }
      state.src.dispose();
    },
  );

  BenchmarkCase _buildReadDetached(int ops) => BenchmarkCase.withSetup(
    name: 'readDetached',
    operations: ops,
    setup: () {
      final src = MutableSignal<int>(41);
      final derived = src.map<int>((x) => (x + 1) & 0x3fffffff);
      return _FpReadState(src: src, derived: derived);
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived.value) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'notifications': 0,
    },
    teardown: (state) {
      state.src.dispose();
    },
  );

  BenchmarkCase _buildSingleSourcePropagate(int ops) => BenchmarkCase.withSetup(
    name: 'singleSourcePropagate',
    operations: ops,
    setup: () => _FpSingleState(MutableSignal<int>(0), (s) {
      return s.map<int>((x) => (x * 3 + 1) & 0x3fffffff);
    }),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDeepChain10(int ops) => BenchmarkCase.withSetup(
    name: 'deepChain10',
    operations: ops,
    setup: () => _FpSingleState(MutableSignal<int>(0), (s) {
      Signal<int> cur = s;
      for (var stage = 0; stage < 10; stage++) {
        cur = cur.map<int>((x) => (x + 1) & 0x3fffffff);
      }
      return cur;
    }),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDiamondGlitchFree(int ops) => BenchmarkCase.withSetup(
    name: 'diamondGlitchFree',
    operations: ops,
    setup: () => _FpSingleState(MutableSignal<int>(0), (s) {
      final left = s.map<int>((x) => (x * 2) & 0x3fffffff);
      final right = s.map<int>((x) => (x * 3) & 0x3fffffff);
      return (left, right).zip.mapN<int>((a, b) => (a + b) & 0x3fffffff);
    }),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDiamondDagBatch(int ops, List<List<int>> pool) =>
      BenchmarkCase.withSetup(
        name: 'diamondDagBatch',
        operations: ops,
        setup: () {
          final init = pool[255];
          final roots = [
            for (var r = 0; r < 4; r++) MutableSignal<int>(init[r]),
          ];
          final nodes = <Signal<int>>[
            for (final r in roots) r.map<int>((x) => (x + 1) & 0x3fffffff),
          ];
          for (var i = 0; i < 12; i++) {
            final left = nodes[i % nodes.length];
            final right = nodes[(i + 2) % nodes.length];
            nodes.add(
              (left, right).zip.mapN<int>((a, b) => (a * 3 + b) & 0x3fffffff),
            );
          }
          return _FpDagState(roots: roots, sink: nodes.last);
        },
        warmup: (state) {
          for (var i = 0; i < 256; i++) {
            final row = pool[i];
            SignalBatch.run(() {
              for (var r = 0; r < 4; r++) {
                state.roots[r].value = row[r];
              }
            });
          }
        },
        body: (state) {
          state.resetCounters();
          final roots = state.roots;
          for (var i = 0; i < ops; i++) {
            final row = pool[i & 255];
            SignalBatch.run(() {
              for (var r = 0; r < 4; r++) {
                roots[r].value = row[r];
              }
            });
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildWideFanOut100(int ops) => BenchmarkCase.withSetup(
    name: 'wideFanOut100',
    operations: ops,
    setup: () {
      final src = MutableSignal<int>(0);
      return _FpFanOutState(src, 100);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.value = i;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.value = i;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildNoopWriteElision(int ops) => BenchmarkCase.withSetup(
    name: 'noopWriteElision',
    operations: ops,
    setup: () => _FpSingleState(MutableSignal<int>(42), (s) {
      return s.map<int>((x) => (x + 1) & 0x3fffffff);
    }),
    warmup: (state) {
      for (var i = 0; i < ops; i++) {
        state.src.value = 42;
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 0; i < ops; i++) {
        src.value = 42;
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildSelectiveInactiveWrite(int ops) =>
      BenchmarkCase.withSetup(
        name: 'selectiveInactiveWrite',
        operations: ops,
        setup: () => _FpSelectiveInactiveState(),
        warmup: (state) {
          for (var i = 1; i <= ops; i++) {
            state.inactive.value = i;
          }
        },
        body: (state) {
          state.resetCounters();
          final inactive = state.inactive;
          for (var i = 1; i <= ops; i++) {
            inactive.value = i;
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildSelectiveBranchSwitch(int ops) => BenchmarkCase.withSetup(
    name: 'selectiveBranchSwitch',
    operations: ops,
    setup: () => _FpSelectiveSwitchState(),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.step(i);
      }
    },
    body: (state) {
      state.resetCounters();
      for (var i = 1; i <= ops; i++) {
        state.step(i);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );
}

final class _FpReadState {
  _FpReadState({required this.src, required this.derived, this.onChange});

  final MutableSignal<int> src;
  final Signal<int> derived;
  final void Function()? onChange;
  int checksum = 0;
}

final class _FpSingleState {
  _FpSingleState(this.src, Signal<int> Function(MutableSignal<int> src) build)
    : sink = build(src) {
    _listener = () {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    };
    sink.addListener(_listener);
  }

  final MutableSignal<int> src;
  final Signal<int> sink;
  late final void Function() _listener;
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    sink.removeListener(_listener);
    src.dispose();
  }
}

final class _FpDagState {
  _FpDagState({required this.roots, required this.sink}) {
    _listener = () {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    };
    sink.addListener(_listener);
  }

  final List<MutableSignal<int>> roots;
  final Signal<int> sink;
  late final void Function() _listener;
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    sink.removeListener(_listener);
    for (final r in roots) {
      r.dispose();
    }
  }
}

final class _FpFanOutState {
  _FpFanOutState(this.src, int fanOut) {
    for (var k = 0; k < fanOut; k++) {
      final node = src.map<int>((x) => (x + k) & 0x3fffffff);
      void listener() {
        checksum = (checksum + node.value) & 0x3fffffff;
        notifications++;
      }

      node.addListener(listener);
      _nodes.add(node);
      _listeners.add(listener);
    }
  }

  final MutableSignal<int> src;
  final List<Signal<int>> _nodes = <Signal<int>>[];
  final List<void Function()> _listeners = <void Function()>[];
  int checksum = 0;
  int notifications = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    for (var i = 0; i < _nodes.length; i++) {
      _nodes[i].removeListener(_listeners[i]);
    }
    src.dispose();
  }
}

final class _FpSelectiveInactiveState {
  _FpSelectiveInactiveState() {
    Signal<int> cur = inactive;
    for (var s = 0; s < 5; s++) {
      cur = cur.map<int>((x) {
        inactiveEvals++;
        return (x + 1) & 0x3fffffff;
      });
    }
    sink = cond.choose(onTrue: active, onFalse: cur);
    _listener = () {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    };
    sink.addListener(_listener);
  }

  final MutableSignal<bool> cond = MutableSignal<bool>(true);
  final MutableSignal<int> active = MutableSignal<int>(10);
  final MutableSignal<int> inactive = MutableSignal<int>(0);
  late final Signal<int> sink;
  late final void Function() _listener;
  int checksum = 0;
  int notifications = 0;
  int inactiveEvals = 0;

  void resetCounters() {
    checksum = 0;
    notifications = 0;
    inactiveEvals = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
    'inactiveEvals': inactiveEvals,
  };

  void dispose() {
    sink.removeListener(_listener);
    cond.dispose();
    active.dispose();
    inactive.dispose();
  }
}

final class _FpSelectiveSwitchState {
  _FpSelectiveSwitchState() {
    final sharedDerived = shared.map<int>((x) => (x + 1) & 0x3fffffff);
    final leftBranch = (
      sharedDerived,
      leftSrc,
    ).zip.mapN<int>((s, l) => (s * 2 + l) & 0x3fffffff);
    final rightBranch = (
      sharedDerived,
      rightSrc,
    ).zip.mapN<int>((s, r) => (s * 3 + r) & 0x3fffffff);
    sink = cond.choose(onTrue: leftBranch, onFalse: rightBranch);
    _listener = () {
      checksum = (checksum + sink.value) & 0x3fffffff;
      notifications++;
    };
    sink.addListener(_listener);
  }

  final MutableSignal<bool> cond = MutableSignal<bool>(true);
  final MutableSignal<int> shared = MutableSignal<int>(0);
  final MutableSignal<int> leftSrc = MutableSignal<int>(1);
  final MutableSignal<int> rightSrc = MutableSignal<int>(2);
  late final Signal<int> sink;
  late final void Function() _listener;
  int checksum = 0;
  int notifications = 0;

  void step(int i) {
    final nextCond = (i & 1) == 0;
    SignalBatch.run(() {
      cond.value = nextCond;
      shared.value = i;
      if (nextCond) {
        leftSrc.value = i;
      } else {
        rightSrc.value = i;
      }
    });
  }

  void resetCounters() {
    checksum = 0;
    notifications = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'notifications': notifications,
  };

  void dispose() {
    sink.removeListener(_listener);
    cond.dispose();
    shared.dispose();
    leftSrc.dispose();
    rightSrc.dispose();
  }
}

/// Runs the normalized `fp_signal` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleTargetCli(FpSignalBenchmarkAdapter(), args);
}
