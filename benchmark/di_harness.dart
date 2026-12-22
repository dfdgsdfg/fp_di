import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Root lookup type A for DI lookup benchmarks.
final class DiRootA {
  /// Creates a [DiRootA].
  const DiRootA(this.v);

  /// Payload integer.
  final int v;
}

/// Root lookup type B for DI lookup benchmarks.
final class DiRootB {
  /// Creates a [DiRootB].
  const DiRootB(this.v);

  /// Payload integer.
  final int v;
}

/// Root lookup type C for DI lookup benchmarks.
final class DiRootC {
  /// Creates a [DiRootC].
  const DiRootC(this.v);

  /// Payload integer.
  final int v;
}

/// Node 0 of the canonical 16-node layered DAG.
final class DiNode0 {
  /// Creates a [DiNode0].
  const DiNode0(this.v);

  /// Payload integer.
  final int v;
}

/// Node 1 of the canonical 16-node layered DAG.
final class DiNode1 {
  /// Creates a [DiNode1].
  const DiNode1(this.v);

  /// Payload integer.
  final int v;
}

/// Node 2 of the canonical 16-node layered DAG.
final class DiNode2 {
  /// Creates a [DiNode2].
  const DiNode2(this.v);

  /// Payload integer.
  final int v;
}

/// Node 3 of the canonical 16-node layered DAG.
final class DiNode3 {
  /// Creates a [DiNode3].
  const DiNode3(this.v);

  /// Payload integer.
  final int v;
}

/// Node 4 of the canonical 16-node layered DAG.
final class DiNode4 {
  /// Creates a [DiNode4].
  const DiNode4(this.v);

  /// Payload integer.
  final int v;
}

/// Node 5 of the canonical 16-node layered DAG.
final class DiNode5 {
  /// Creates a [DiNode5].
  const DiNode5(this.v);

  /// Payload integer.
  final int v;
}

/// Node 6 of the canonical 16-node layered DAG.
final class DiNode6 {
  /// Creates a [DiNode6].
  const DiNode6(this.v);

  /// Payload integer.
  final int v;
}

/// Node 7 of the canonical 16-node layered DAG.
final class DiNode7 {
  /// Creates a [DiNode7].
  const DiNode7(this.v);

  /// Payload integer.
  final int v;
}

/// Node 8 of the canonical 16-node layered DAG.
final class DiNode8 {
  /// Creates a [DiNode8].
  const DiNode8(this.v);

  /// Payload integer.
  final int v;
}

/// Node 9 of the canonical 16-node layered DAG.
final class DiNode9 {
  /// Creates a [DiNode9].
  const DiNode9(this.v);

  /// Payload integer.
  final int v;
}

/// Node 10 of the canonical 16-node layered DAG.
final class DiNode10 {
  /// Creates a [DiNode10].
  const DiNode10(this.v);

  /// Payload integer.
  final int v;
}

/// Node 11 of the canonical 16-node layered DAG.
final class DiNode11 {
  /// Creates a [DiNode11].
  const DiNode11(this.v);

  /// Payload integer.
  final int v;
}

/// Node 12 of the canonical 16-node layered DAG.
final class DiNode12 {
  /// Creates a [DiNode12].
  const DiNode12(this.v);

  /// Payload integer.
  final int v;
}

/// Node 13 of the canonical 16-node layered DAG.
final class DiNode13 {
  /// Creates a [DiNode13].
  const DiNode13(this.v);

  /// Payload integer.
  final int v;
}

/// Node 14 of the canonical 16-node layered DAG.
final class DiNode14 {
  /// Creates a [DiNode14].
  const DiNode14(this.v);

  /// Payload integer.
  final int v;
}

/// Node 15 of the canonical 16-node layered DAG.
final class DiNode15 {
  /// Creates a [DiNode15].
  const DiNode15(this.v);

  /// Payload integer.
  final int v;
}

/// App config service for session scope churn benchmarks.
final class DiAppCfg {
  /// Creates a [DiAppCfg].
  const DiAppCfg(this.v);

  /// Payload integer.
  final int v;
}

/// App HTTP client for session scope churn benchmarks.
final class DiAppHttp {
  /// Creates a [DiAppHttp].
  const DiAppHttp(this.v);

  /// Payload integer.
  final int v;
}

/// App auth service for session scope churn benchmarks.
final class DiAppAuth {
  /// Creates a [DiAppAuth].
  const DiAppAuth(this.v);

  /// Payload integer.
  final int v;
}

/// App logger service for session scope churn benchmarks.
final class DiAppLog {
  /// Creates a [DiAppLog].
  const DiAppLog(this.v);

  /// Payload integer.
  final int v;
}

/// Session node 0 for session scope churn benchmarks.
final class DiSess0 {
  /// Creates a [DiSess0].
  const DiSess0(this.v);

  /// Payload integer.
  final int v;
}

/// Session node 1 for session scope churn benchmarks.
final class DiSess1 {
  /// Creates a [DiSess1].
  const DiSess1(this.v);

  /// Payload integer.
  final int v;
}

/// Session node 2 for session scope churn benchmarks.
final class DiSess2 {
  /// Creates a [DiSess2].
  const DiSess2(this.v);

  /// Payload integer.
  final int v;
}

/// Session node 3 for session scope churn benchmarks.
final class DiSess3 {
  /// Creates a [DiSess3].
  const DiSess3(this.v);

  /// Payload integer.
  final int v;
}

/// Reactive source node for propagation benchmarks.
final class DiReactSrc {
  /// Creates a [DiReactSrc].
  const DiReactSrc(this.v);

  /// Payload integer.
  final int v;
}

/// Reactive intermediate node 1 for propagation benchmarks.
final class DiReactMid1 {
  /// Creates a [DiReactMid1].
  const DiReactMid1(this.v);

  /// Payload integer.
  final int v;
}

/// Reactive intermediate node 2 for propagation benchmarks.
final class DiReactMid2 {
  /// Creates a [DiReactMid2].
  const DiReactMid2(this.v);

  /// Payload integer.
  final int v;
}

/// Reactive leaf node for propagation benchmarks.
final class DiReactLeaf {
  /// Creates a [DiReactLeaf].
  const DiReactLeaf(this.v);

  /// Payload integer.
  final int v;
}

/// Selective discriminant flag for conditional branch benchmarks.
final class DiSelFlag {
  /// Creates a [DiSelFlag].
  const DiSelFlag(this.enabled);

  /// Whether the true branch is selected.
  final bool enabled;
}

/// Selective left/true branch dependency for conditional branch benchmarks.
final class DiSelLeftDep {
  /// Creates a [DiSelLeftDep].
  const DiSelLeftDep(this.v);

  /// Payload integer.
  final int v;
}

/// Selective right/false branch dependency for conditional branch benchmarks.
final class DiSelRightDep {
  /// Creates a [DiSelRightDep].
  const DiSelRightDep(this.v);

  /// Payload integer.
  final int v;
}

/// Selective branch output node for conditional branch benchmarks.
final class DiSelBranchOut {
  /// Creates a [DiSelBranchOut].
  const DiSelBranchOut(this.v);

  /// Payload integer.
  final int v;
}

/// Selective downstream leaf node for conditional branch benchmarks.
final class DiSelLeaf {
  /// Creates a [DiSelLeaf].
  const DiSelLeaf(this.v);

  /// Payload integer.
  final int v;
}

/// Deterministic oracle expectation for a DI benchmark workload.
final class DiWorkloadExpectation {
  /// Expected masked checksum accumulated across timed operations.
  final int checksum;

  /// Expected number of dispose callbacks invoked inside the timed window.
  final int disposes;

  /// Creates a [DiWorkloadExpectation].
  const DiWorkloadExpectation({required this.checksum, required this.disposes});

  /// Serializes this expectation to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

/// Canonical workload configuration and oracles shared across DI targets.
final class DiWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Timed operation count keyed by canonical workload name.
  final Map<String, int> operationsByCase;

  /// Expected oracle metrics keyed by canonical workload name.
  final Map<String, DiWorkloadExpectation> expectations;

  const DiWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.expectations,
  });

  /// Canonical ordered list of DI benchmark workloads.
  static const List<String> workloadOrder = <String>[
    'hotLookupRoot',
    'hotLookupScoped3',
    'syncDag16Lifecycle',
    'asyncDag16Boot',
    'sessionScopeChurn',
    'reactivePropagate',
    'selectiveBranchSwitch',
    'selectiveDynamicGate',
  ];

  /// Builds canonical workload counts and exact deterministic oracles.
  factory DiWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'hotLookupRoot': quick ? 50000 : 500000,
      'hotLookupScoped3': quick ? 50000 : 500000,
      'syncDag16Lifecycle': quick ? 30 : 300,
      'asyncDag16Boot': quick ? 30 : 300,
      'sessionScopeChurn': quick ? 40 : 400,
      'reactivePropagate': quick ? 40 : 400,
      'selectiveBranchSwitch': quick ? 40 : 400,
      'selectiveDynamicGate': quick ? 40 : 400,
    };

    final expectations = <String, DiWorkloadExpectation>{
      'hotLookupRoot': _expectHotLookup(ops['hotLookupRoot']!),
      'hotLookupScoped3': _expectHotLookup(ops['hotLookupScoped3']!),
      'syncDag16Lifecycle': _expectDag16(ops['syncDag16Lifecycle']!),
      'asyncDag16Boot': _expectDag16(ops['asyncDag16Boot']!),
      'sessionScopeChurn': _expectSessionChurn(ops['sessionScopeChurn']!),
      'reactivePropagate': _expectReactivePropagate(ops['reactivePropagate']!),
      'selectiveBranchSwitch': _expectSelectiveBranchSwitch(
        ops['selectiveBranchSwitch']!,
      ),
      'selectiveDynamicGate': _expectSelectiveDynamicGate(
        ops['selectiveDynamicGate']!,
      ),
    };

    return DiWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      expectations: Map<String, DiWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns expected oracle metrics for [caseName].
  DiWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Deterministic per-cycle sum of all 16 nodes in the canonical DAG.
  static int get dag16CycleSum {
    const n0 = 1;
    const n1 = 2 + n0;
    const n2 = 3 + n0;
    const n3 = 4 + n1 + n2;
    const n4 = 5 + n1;
    const n5 = 6 + n2 + n3;
    const n6 = 7 + n3 + n4;
    const n7 = 8 + n4 + n5;
    const n8 = 9 + n5 + n6;
    const n9 = 10 + n6 + n7;
    const n10 = 11 + n7 + n8;
    const n11 = 12 + n8 + n9;
    const n12 = 13 + n9 + n10;
    const n13 = 14 + n10 + n11 + n12;
    const n14 = 15 + n11 + n12 + n13;
    const n15 = 16 + n12 + n13 + n14;
    return n0 +
        n1 +
        n2 +
        n3 +
        n4 +
        n5 +
        n6 +
        n7 +
        n8 +
        n9 +
        n10 +
        n11 +
        n12 +
        n13 +
        n14 +
        n15;
  }

  static DiWorkloadExpectation _expectHotLookup(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      final v = switch (i % 3) {
        0 => 11,
        1 => 22,
        _ => 33,
      };
      acc = (acc + v) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: 0);
  }

  static DiWorkloadExpectation _expectDag16(int ops) {
    final sum = dag16CycleSum;
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      acc = (acc + sum) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: ops * 16);
  }

  static DiWorkloadExpectation _expectSessionChurn(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      // cfg(10)+1=11 -> http(20)+11=31 -> auth(30)+31=61 -> log(40)+61+(i&7)
      final s3 = 101 + (i & 7);
      acc = (acc + s3) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: ops * 4);
  }

  static DiWorkloadExpectation _expectReactivePropagate(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      // before = (42 + 1) * 2 + 3 = 89; after = (10 + 1) * 2 + 3 = 25 -> 114
      acc = (acc + 114) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: ops * 6);
  }

  static DiWorkloadExpectation _expectSelectiveBranchSwitch(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      // before = (100 * 2 + 1) + 10 = 211; afterDead = 211;
      // afterSwitch = (20 * 3 + 2) + 10 = 72 -> 494
      acc = (acc + 494) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: ops * 4);
  }

  static DiWorkloadExpectation _expectSelectiveDynamicGate(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      // DiSelRightDep(20).v + 5 = 25
      acc = (acc + 25) & 0x3fffffff;
    }
    return DiWorkloadExpectation(checksum: acc, disposes: ops * 3);
  }
}

/// Adapter contract implemented by each DI library benchmark target.
abstract interface class DiBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable display label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Optional map of unsupported workloads to concise human-readable reasons.
  Map<String, String> get skippedWorkloads;

  /// Builds supported [BenchmarkCase] entries for [config].
  List<BenchmarkCase> buildCases(DiWorkloadConfig config);
}

/// Executes a [DiBenchmarkAdapter] and validates oracle metrics per workload.
final class DiBenchmarkHarness {
  /// Creates a [DiBenchmarkHarness].
  const DiBenchmarkHarness();

  /// Runs [adapter] and checks exact `checksum` and `disposes` oracle parity.
  Future<BenchmarkSuiteReport> runAdapter(
    DiBenchmarkAdapter adapter, {
    required bool quick,
    int samples = 5,
    int warmupSamples = 2,
    String? artifactDir,
  }) async {
    final config = DiWorkloadConfig(quick: quick);
    final runner = BenchmarkRunner(
      defaultSamples: samples,
      defaultWarmupSamples: warmupSamples,
    );
    final suite = await runner.runSuite(
      'di_${adapter.targetId}',
      adapter.buildCases(config),
      quick: quick,
      seed: 0x6469,
      metadata: <String, Object?>{
        'targetId': adapter.targetId,
        'displayName': adapter.displayName,
        'version': adapter.version,
        if (adapter.skippedWorkloads.isNotEmpty)
          'skippedWorkloads': adapter.skippedWorkloads,
      },
      artifactDir: artifactDir,
    );

    for (final result in suite.results) {
      final expected = config.expectedFor(result.name);
      final actualChecksum = result.metrics['checksum'];
      final actualDisposes = result.metrics['disposes'];
      if (actualChecksum != expected.checksum ||
          actualDisposes != expected.disposes) {
        throw StateError(
          'Oracle mismatch on ${adapter.targetId}.${result.name}: '
          'expected checksum=${expected.checksum} '
          'disposes=${expected.disposes}, '
          'got checksum=$actualChecksum disposes=$actualDisposes',
        );
      }
    }
    return suite;
  }
}

/// Canonical [DiBenchmarkAdapter] implementation for `fp_di`.
final class FpDiBenchmarkAdapter implements DiBenchmarkAdapter {
  /// Creates a [FpDiBenchmarkAdapter].
  FpDiBenchmarkAdapter({String? version})
    : version =
          version ??
          readPubspecVersion(
            '${findWorkspaceRoot().path}/packages/fp_di/pubspec.yaml',
          );

  @override
  String get targetId => 'fp_di';

  @override
  String get displayName => 'fp_di (core)';

  @override
  final String version;

  @override
  Map<String, String> get skippedWorkloads => const <String, String>{};

  @override
  List<BenchmarkCase> buildCases(DiWorkloadConfig config) => <BenchmarkCase>[
    _buildHotLookupRoot(config.opsFor('hotLookupRoot')),
    _buildHotLookupScoped3(config.opsFor('hotLookupScoped3')),
    _buildDag16(
      name: 'syncDag16Lifecycle',
      ops: config.opsFor('syncDag16Lifecycle'),
      asyncRoots: false,
    ),
    _buildDag16(
      name: 'asyncDag16Boot',
      ops: config.opsFor('asyncDag16Boot'),
      asyncRoots: true,
    ),
    _buildSessionChurn(config.opsFor('sessionScopeChurn')),
    _buildReactivePropagate(config.opsFor('reactivePropagate')),
    _buildSelectiveBranchSwitch(config.opsFor('selectiveBranchSwitch')),
    _buildSelectiveDynamicGate(config.opsFor('selectiveDynamicGate')),
  ];

  BenchmarkCase _buildHotLookupRoot(int ops) =>
      BenchmarkCase.withSetup<_FpLookupState>(
        name: 'hotLookupRoot',
        operations: ops,
        setup: () async {
          final scope = Scope(
            module: Module(
              components: [
                Component<DiRootA>.value(value: const DiRootA(11)),
                Component<DiRootB>.value(value: const DiRootB(22)),
                Component<DiRootC>.value(value: const DiRootC(33)),
              ],
            ),
          );
          await scope.initialize();
          return _FpLookupState(root: scope, target: scope);
        },
        warmup: (state) {
          var acc = 0;
          final target = state.target;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => target.get<DiRootA>().v,
              1 => target.get<DiRootB>().v,
              _ => target.get<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final target = state.target;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => target.get<DiRootA>().v,
              1 => target.get<DiRootB>().v,
              _ => target.get<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => <String, Object?>{
          'checksum': state.checksum,
          'disposes': 0,
        },
        teardown: (state) => state.root.dispose(),
      );

  BenchmarkCase _buildHotLookupScoped3(int ops) =>
      BenchmarkCase.withSetup<_FpLookupState>(
        name: 'hotLookupScoped3',
        operations: ops,
        setup: () async {
          final root = Scope(
            module: Module(
              components: [
                Component<DiRootA>.value(value: const DiRootA(11)),
                Component<DiRootB>.value(value: const DiRootB(99)),
              ],
            ),
          );
          await root.initialize();
          final mid = root.child(
            module: Module(
              components: [Component<DiRootB>.value(value: const DiRootB(22))],
            ),
          );
          await mid.initialize();
          final leaf = mid.child(
            module: Module(
              components: [Component<DiRootC>.value(value: const DiRootC(33))],
            ),
          );
          await leaf.initialize();
          return _FpLookupState(root: root, target: leaf);
        },
        warmup: (state) {
          var acc = 0;
          final target = state.target;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => target.get<DiRootA>().v,
              1 => target.get<DiRootB>().v,
              _ => target.get<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final target = state.target;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => target.get<DiRootA>().v,
              1 => target.get<DiRootB>().v,
              _ => target.get<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => <String, Object?>{
          'checksum': state.checksum,
          'disposes': 0,
        },
        teardown: (state) => state.root.dispose(),
      );

  BenchmarkCase _buildDag16({
    required String name,
    required int ops,
    required bool asyncRoots,
  }) => BenchmarkCase.withSetup<_CounterState<Module>>(
    name: name,
    operations: ops,
    setup: () {
      final state = _CounterState<Module>();
      FutureOr<T> maybeAsync<T>(T value, bool isAsync) {
        if (!isAsync) return value;
        return Future<T>.microtask(() => value);
      }

      void onDispose(Object _) => state.disposes++;

      final module = Module(
        components: [
          Component<DiNode0>(
            dependency: Dependency<DiNode0>(
              create: () => maybeAsync(const DiNode0(1), asyncRoots),
              dispose: onDispose,
            ),
          ),
          Component<DiNode1>(
            dependency: Dependency1<DiNode0, DiNode1>(
              create: (a) => DiNode1(2 + a.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode2>(
            dependency: Dependency1<DiNode0, DiNode2>(
              create: (a) => DiNode2(3 + a.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode3>(
            dependency: Dependency2<DiNode1, DiNode2, DiNode3>(
              create: (a, b) => DiNode3(4 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode4>(
            dependency: Dependency1<DiNode1, DiNode4>(
              create: (a) => maybeAsync(DiNode4(5 + a.v), asyncRoots),
              dispose: onDispose,
            ),
          ),
          Component<DiNode5>(
            dependency: Dependency2<DiNode2, DiNode3, DiNode5>(
              create: (a, b) => DiNode5(6 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode6>(
            dependency: Dependency2<DiNode3, DiNode4, DiNode6>(
              create: (a, b) => DiNode6(7 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode7>(
            dependency: Dependency2<DiNode4, DiNode5, DiNode7>(
              create: (a, b) => DiNode7(8 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode8>(
            dependency: Dependency2<DiNode5, DiNode6, DiNode8>(
              create: (a, b) => maybeAsync(DiNode8(9 + a.v + b.v), asyncRoots),
              dispose: onDispose,
            ),
          ),
          Component<DiNode9>(
            dependency: Dependency2<DiNode6, DiNode7, DiNode9>(
              create: (a, b) => DiNode9(10 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode10>(
            dependency: Dependency2<DiNode7, DiNode8, DiNode10>(
              create: (a, b) => DiNode10(11 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode11>(
            dependency: Dependency2<DiNode8, DiNode9, DiNode11>(
              create: (a, b) => DiNode11(12 + a.v + b.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode12>(
            dependency: Dependency2<DiNode9, DiNode10, DiNode12>(
              create: (a, b) =>
                  maybeAsync(DiNode12(13 + a.v + b.v), asyncRoots),
              dispose: onDispose,
            ),
          ),
          Component<DiNode13>(
            dependency: Dependency3<DiNode10, DiNode11, DiNode12, DiNode13>(
              create: (a, b, c) => DiNode13(14 + a.v + b.v + c.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode14>(
            dependency: Dependency3<DiNode11, DiNode12, DiNode13, DiNode14>(
              create: (a, b, c) => DiNode14(15 + a.v + b.v + c.v),
              dispose: onDispose,
            ),
          ),
          Component<DiNode15>(
            dependency: Dependency3<DiNode12, DiNode13, DiNode14, DiNode15>(
              create: (a, b, c) => DiNode15(16 + a.v + b.v + c.v),
              dispose: onDispose,
            ),
          ),
        ],
      );
      state.payload = module;
      return state;
    },
    warmup: (state) async {
      for (var i = 0; i < 4; i++) {
        await _runDagOnce(state.payload!);
      }
      state.resetCounters();
    },
    body: (state) async {
      state.resetCounters();
      var acc = 0;
      final module = state.payload!;
      for (var i = 0; i < ops; i++) {
        final sum = await _runDagOnce(module);
        acc = (acc + sum) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => state.metrics,
  );

  Future<int> _runDagOnce(Module module) async {
    final scope = Scope(module: module);
    await scope.initialize();
    final sum =
        scope.get<DiNode0>().v +
        scope.get<DiNode1>().v +
        scope.get<DiNode2>().v +
        scope.get<DiNode3>().v +
        scope.get<DiNode4>().v +
        scope.get<DiNode5>().v +
        scope.get<DiNode6>().v +
        scope.get<DiNode7>().v +
        scope.get<DiNode8>().v +
        scope.get<DiNode9>().v +
        scope.get<DiNode10>().v +
        scope.get<DiNode11>().v +
        scope.get<DiNode12>().v +
        scope.get<DiNode13>().v +
        scope.get<DiNode14>().v +
        scope.get<DiNode15>().v;
    await scope.dispose();
    return sum;
  }

  BenchmarkCase _buildSessionChurn(int ops) =>
      BenchmarkCase.withSetup<_CounterState<Scope>>(
        name: 'sessionScopeChurn',
        operations: ops,
        setup: () async {
          final state = _CounterState<Scope>();
          final root = Scope(
            module: Module(
              components: [
                Component<DiAppCfg>.value(value: const DiAppCfg(10)),
                Component<DiAppHttp>.value(value: const DiAppHttp(20)),
                Component<DiAppAuth>.value(value: const DiAppAuth(30)),
                Component<DiAppLog>.value(value: const DiAppLog(40)),
              ],
            ),
          );
          await root.initialize();
          state.payload = root;
          return state;
        },
        warmup: (state) async {
          final root = state.payload!;
          for (var i = 0; i < 4; i++) {
            final child = root.child(module: _sessionModule(state, i));
            await child.initialize();
            child.get<DiSess3>();
            await child.dispose();
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          final root = state.payload!;
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final child = root.child(module: _sessionModule(state, i));
            await child.initialize();
            final v = child.get<DiSess3>().v;
            await child.dispose();
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.payload?.dispose(),
      );

  Module _sessionModule(_CounterState<Object?> state, int cycle) {
    void onDispose(Object _) => state.disposes++;
    return Module(
      components: [
        Component<DiSess0>(
          dependency: Dependency1<DiAppCfg, DiSess0>(
            create: (cfg) => DiSess0(cfg.v + 1),
            dispose: onDispose,
          ),
        ),
        Component<DiSess1>(
          dependency: Dependency2<DiAppHttp, DiSess0, DiSess1>(
            create: (http, s0) => DiSess1(http.v + s0.v),
            dispose: onDispose,
          ),
        ),
        Component<DiSess2>(
          dependency: Dependency2<DiAppAuth, DiSess1, DiSess2>(
            create: (auth, s1) => DiSess2(auth.v + s1.v),
            dispose: onDispose,
          ),
        ),
        Component<DiSess3>(
          dependency: Dependency2<DiAppLog, DiSess2, DiSess3>(
            create: (log, s2) => DiSess3(log.v + s2.v + (cycle & 7)),
            dispose: onDispose,
          ),
        ),
      ],
    );
  }

  BenchmarkCase _buildReactivePropagate(int ops) =>
      BenchmarkCase.withSetup<_CounterState<void>>(
        name: 'reactivePropagate',
        operations: ops,
        setup: () => _CounterState<void>(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await _runReactiveOnce(state);
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final total = await _runReactiveOnce(state);
            acc = (acc + total) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  Future<int> _runReactiveOnce(_CounterState<void> state) async {
    void onDispose(Object _) => state.disposes++;
    final root = Scope(
      module: Module(
        components: [Component<DiReactSrc>.value(value: const DiReactSrc(10))],
      ),
    );
    await root.initialize();
    final child = root.child(
      module: Module(
        components: [
          Component<DiReactSrc>.value(value: const DiReactSrc(42)),
          Component<DiReactMid1>(
            dependency: Dependency1<DiReactSrc, DiReactMid1>(
              create: (s) => DiReactMid1(s.v + 1),
              dispose: onDispose,
            ),
          ),
          Component<DiReactMid2>(
            dependency: Dependency1<DiReactMid1, DiReactMid2>(
              create: (m1) => DiReactMid2(m1.v * 2),
              dispose: onDispose,
            ),
          ),
          Component<DiReactLeaf>(
            dependency: Dependency1<DiReactMid2, DiReactLeaf>(
              create: (m2) => DiReactLeaf(m2.v + 3),
              dispose: onDispose,
            ),
          ),
        ],
      ),
    );
    await child.initialize();
    final before = child.get<DiReactLeaf>().v;
    await child
        .node<DiReactSrc>(key: const TypedIdentityKey<DiReactSrc>())
        .dispose();
    final after = child.get<DiReactLeaf>().v;
    await root.dispose();
    return before + after;
  }

  BenchmarkCase _buildSelectiveBranchSwitch(int ops) =>
      BenchmarkCase.withSetup<_CounterState<void>>(
        name: 'selectiveBranchSwitch',
        operations: ops,
        setup: () => _CounterState<void>(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await _runSelectiveSwitchOnce(state);
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final total = await _runSelectiveSwitchOnce(state);
            acc = (acc + total) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  Future<int> _runSelectiveSwitchOnce(_CounterState<void> state) async {
    void onDispose(Object _) => state.disposes++;
    final root = Scope(
      module: Module(
        components: [
          Component<DiSelFlag>.value(value: const DiSelFlag(false)),
          Component<DiSelLeftDep>.value(value: const DiSelLeftDep(100)),
          Component<DiSelRightDep>.value(value: const DiSelRightDep(20)),
        ],
      ),
    );
    await root.initialize();
    final child = root.child(
      module: Module(
        components: [
          Component<DiSelFlag>.value(value: const DiSelFlag(true)),
          Component<DiSelRightDep>.value(value: const DiSelRightDep(25)),
          Component<DiSelBranchOut>(
            dependency: Dependency.require<DiSelFlag>()
                .map<bool>((f) => f.enabled)
                .choose<DiSelBranchOut>(
                  onTrue: Dependency.require<DiSelLeftDep>()
                      .map<DiSelBranchOut>(
                        (l) => DiSelBranchOut(l.v * 2 + 1),
                        dispose: onDispose,
                      ),
                  onFalse: Dependency.require<DiSelRightDep>()
                      .map<DiSelBranchOut>(
                        (r) => DiSelBranchOut(r.v * 3 + 2),
                        dispose: onDispose,
                      ),
                ),
          ),
          Component<DiSelLeaf>(
            dependency: Dependency1<DiSelBranchOut, DiSelLeaf>(
              create: (o) => DiSelLeaf(o.v + 10),
              dispose: onDispose,
            ),
          ),
        ],
      ),
    );
    await child.initialize();
    final before = child.get<DiSelLeaf>().v;
    // Unchosen branch dependency withdrawal should not disturb active nodes.
    await child
        .node<DiSelRightDep>(key: const TypedIdentityKey<DiSelRightDep>())
        .dispose();
    final afterDead = child.get<DiSelLeaf>().v;
    // Discriminant withdrawal switches to the false branch (root right dep).
    await child
        .node<DiSelFlag>(key: const TypedIdentityKey<DiSelFlag>())
        .dispose();
    final afterSwitch = child.get<DiSelLeaf>().v;
    await root.dispose();
    return before + afterDead + afterSwitch;
  }

  BenchmarkCase _buildSelectiveDynamicGate(int ops) =>
      BenchmarkCase.withSetup<_CounterState<(Scope, Module)>>(
        name: 'selectiveDynamicGate',
        operations: ops,
        setup: () async {
          final state = _CounterState<(Scope, Module)>();
          void onDispose(Object _) => state.disposes++;
          final root = Scope(
            module: Module(
              components: [
                Component<DiSelFlag>.value(value: const DiSelFlag(false)),
                Component<DiSelRightDep>.value(value: const DiSelRightDep(20)),
              ],
            ),
          );
          await root.initialize();
          final childModule = Module(
            components: [
              Component<DiSelFlag>.value(value: const DiSelFlag(true)),
              Component<DiSelBranchOut>(
                dependency: Dependency.require<DiSelFlag>()
                    .map<bool>((f) => f.enabled, dispose: onDispose)
                    .choose<DiSelBranchOut>(
                      onTrue: Dependency.require<DiSelLeftDep>()
                          .map<DiSelBranchOut>(
                            (d) => DiSelBranchOut(d.v + 5),
                            dispose: onDispose,
                          ),
                      onFalse: Dependency.require<DiSelRightDep>()
                          .map<DiSelBranchOut>(
                            (r) => DiSelBranchOut(r.v + 5),
                            dispose: onDispose,
                          ),
                    ),
              ),
            ],
          );
          state.payload = (root, childModule);
          return state;
        },
        warmup: (state) async {
          final (root, childModule) = state.payload!;
          for (var i = 0; i < 4; i++) {
            final child = root.child(module: childModule);
            await child.initialize();
            await child
                .node<DiSelFlag>(key: const TypedIdentityKey<DiSelFlag>())
                .dispose();
            child.get<DiSelBranchOut>();
            await child.dispose();
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          final (root, childModule) = state.payload!;
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final child = root.child(module: childModule);
            await child.initialize();
            // Discriminant withdrawal wakes parked node from DiSelLeftDep wait
            // and switches to root's DiSelFlag(false) -> DiSelRightDep(20) + 5.
            await child
                .node<DiSelFlag>(key: const TypedIdentityKey<DiSelFlag>())
                .dispose();
            final v = child.get<DiSelBranchOut>().v;
            await child.dispose();
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.payload?.$1.dispose(),
      );
}

final class _FpLookupState {
  _FpLookupState({required this.root, required this.target});

  final Scope root;
  final Scope target;
  int checksum = 0;
}

final class _CounterState<T> {
  T? payload;
  int checksum = 0;
  int disposes = 0;

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

/// Walks upward from [Directory.current] to locate the repository root.
Directory findWorkspaceRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    final fpDi = File('${dir.path}/packages/fp_di/pubspec.yaml');
    if (pubspec.existsSync() && fpDi.existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Cannot locate workspace root from ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

/// Reads the `version:` field from [pubspecPath].
String readPubspecVersion(String pubspecPath) {
  final file = File(pubspecPath);
  if (!file.existsSync()) return 'unknown';
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed.startsWith('version:')) {
      return trimmed.substring('version:'.length).trim();
    }
  }
  return 'unknown';
}

/// Reads the resolved package version for [packageName] from a `pubspec.lock`.
String readLockfileVersion(String lockfilePath, String packageName) {
  final file = File(lockfilePath);
  if (!file.existsSync()) return 'unknown';
  var inPackages = false;
  var inTarget = false;
  for (final raw in file.readAsLinesSync()) {
    if (raw == 'packages:') {
      inPackages = true;
      continue;
    }
    if (!inPackages) continue;
    if (raw.isNotEmpty && !raw.startsWith(' ')) break;
    if (raw.startsWith('  ') && !raw.startsWith('    ') && raw.endsWith(':')) {
      inTarget = raw.trim() == '$packageName:';
      continue;
    }
    if (inTarget) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('version:')) {
        return trimmed
            .substring('version:'.length)
            .trim()
            .replaceAll('"', '')
            .replaceAll("'", '');
      }
    }
  }
  return 'unknown';
}

/// Parsed CLI flags shared by `di_harness.dart` and target scripts.
typedef DiAdapterCliArgs = ({
  bool quick,
  bool json,
  int samples,
  int warmupSamples,
  String? artifactDir,
});

/// Parses CLI flags for single-target execution. Returns `null` on invalid use.
DiAdapterCliArgs? parseDiAdapterArgs(
  List<String> args, {
  String commandName = 'dart run benchmark/di_harness.dart',
}) {
  var quick = false;
  var json = false;
  var samples = 5;
  var warmup = 2;
  String? artifactDir;

  void printUsage() {
    stderr.writeln(
      'Usage: $commandName [--quick] [--json] [--samples N] [--warmup N] '
      '[--artifact-dir PATH]',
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
      final v = int.tryParse(args[++i]);
      if (v == null || v < 1) {
        printUsage();
        return null;
      }
      samples = v;
    } else if (arg == '--warmup') {
      if (i + 1 >= args.length) {
        printUsage();
        return null;
      }
      final v = int.tryParse(args[++i]);
      if (v == null || v < 0) {
        printUsage();
        return null;
      }
      warmup = v;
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

  return (
    quick: quick,
    json: json,
    samples: samples,
    warmupSamples: warmup,
    artifactDir: artifactDir,
  );
}

/// Executes [adapter] via CLI flags and returns exit code (0 on success).
Future<int> runSingleDiTargetCli(
  DiBenchmarkAdapter adapter,
  List<String> args, {
  String commandName = 'dart run benchmark/di_harness.dart',
}) async {
  final parsed = parseDiAdapterArgs(args, commandName: commandName);
  if (parsed == null) return 64;

  const harness = DiBenchmarkHarness();
  final suite = await harness.runAdapter(
    adapter,
    quick: parsed.quick,
    samples: parsed.samples,
    warmupSamples: parsed.warmupSamples,
    artifactDir: parsed.artifactDir,
  );

  final payload = <String, Object?>{
    'targetId': adapter.targetId,
    'displayName': adapter.displayName,
    'version': adapter.version,
    'quick': parsed.quick,
    'oracleVerified': true,
    'skippedWorkloads': adapter.skippedWorkloads,
    'dartVersion': Platform.version,
    'suite': suite.toJson(),
  };

  if (parsed.json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
  } else {
    stdout.writeln('${adapter.displayName} (${adapter.version})');
    stdout.write(suite.formatTable());
    if (adapter.skippedWorkloads.isNotEmpty) {
      for (final entry in adapter.skippedWorkloads.entries) {
        stdout.writeln('Skipped ${entry.key}: ${entry.value}');
      }
    }
  }
  return 0;
}

/// Runs the normalized `fp_di` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleDiTargetCli(FpDiBenchmarkAdapter(), args);
}
