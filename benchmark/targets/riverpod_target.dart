import 'dart:io';

import 'package:riverpod/riverpod.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../di_harness.dart';

final _rootAProvider = Provider<DiRootA>((ref) => const DiRootA(11));
final _rootBProvider = Provider<DiRootB>((ref) => const DiRootB(99));
final _rootCProvider = Provider<DiRootC>((ref) => const DiRootC(33));
final _rootBDirectProvider = Provider<DiRootB>((ref) => const DiRootB(22));

final _appCfgProvider = Provider<DiAppCfg>((ref) => const DiAppCfg(10));
final _appHttpProvider = Provider<DiAppHttp>((ref) => const DiAppHttp(20));
final _appAuthProvider = Provider<DiAppAuth>((ref) => const DiAppAuth(30));
final _appLogProvider = Provider<DiAppLog>((ref) => const DiAppLog(40));

/// Canonical [DiBenchmarkAdapter] implementation for `riverpod`.
final class RiverpodBenchmarkAdapter implements DiBenchmarkAdapter {
  /// Creates a [RiverpodBenchmarkAdapter].
  RiverpodBenchmarkAdapter({String? version})
    : version =
          version ??
          readLockfileVersion(
            '${findWorkspaceRoot().path}/benchmark/.di_runner/pubspec.lock',
            'riverpod',
          );

  @override
  String get targetId => 'riverpod';

  @override
  String get displayName => 'riverpod';

  @override
  final String version;

  @override
  Map<String, String> get skippedWorkloads => const <String, String>{
    'selectiveDynamicGate':
        'No static Under/Over speculative parking with prefix rollback',
  };

  @override
  List<BenchmarkCase> buildCases(DiWorkloadConfig config) => <BenchmarkCase>[
    _buildHotLookupRoot(config.opsFor('hotLookupRoot')),
    _buildHotLookupScoped3(config.opsFor('hotLookupScoped3')),
    _buildSyncDag16(config.opsFor('syncDag16Lifecycle')),
    _buildAsyncDag16(config.opsFor('asyncDag16Boot')),
    _buildSessionChurn(config.opsFor('sessionScopeChurn')),
    _buildReactivePropagate(config.opsFor('reactivePropagate')),
    _buildSelectiveBranchSwitch(config.opsFor('selectiveBranchSwitch')),
  ];

  BenchmarkCase _buildHotLookupRoot(int ops) =>
      BenchmarkCase.withSetup<_RiverpodLookupState>(
        name: 'hotLookupRoot',
        operations: ops,
        setup: () {
          final root = ProviderContainer();
          root.read(_rootAProvider);
          root.read(_rootBDirectProvider);
          root.read(_rootCProvider);
          return _RiverpodLookupState(
            root: root,
            target: root,
            bProvider: _rootBDirectProvider,
          );
        },
        warmup: (state) {
          var acc = 0;
          final c = state.target;
          final bp = state.bProvider;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => c.read(_rootAProvider).v,
              1 => c.read(bp).v,
              _ => c.read(_rootCProvider).v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final c = state.target;
          final bp = state.bProvider;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => c.read(_rootAProvider).v,
              1 => c.read(bp).v,
              _ => c.read(_rootCProvider).v,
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
      BenchmarkCase.withSetup<_RiverpodLookupState>(
        name: 'hotLookupScoped3',
        operations: ops,
        setup: () {
          final root = ProviderContainer();
          final mid = ProviderContainer(
            parent: root,
            overrides: [_rootBProvider.overrideWithValue(const DiRootB(22))],
          );
          final leaf = ProviderContainer(
            parent: mid,
            overrides: [_rootCProvider.overrideWithValue(const DiRootC(33))],
          );
          leaf.read(_rootAProvider);
          leaf.read(_rootBProvider);
          leaf.read(_rootCProvider);
          return _RiverpodLookupState(
            root: root,
            mid: mid,
            target: leaf,
            bProvider: _rootBProvider,
          );
        },
        warmup: (state) {
          var acc = 0;
          final c = state.target;
          final bp = state.bProvider;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => c.read(_rootAProvider).v,
              1 => c.read(bp).v,
              _ => c.read(_rootCProvider).v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final c = state.target;
          final bp = state.bProvider;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => c.read(_rootAProvider).v,
              1 => c.read(bp).v,
              _ => c.read(_rootCProvider).v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => <String, Object?>{
          'checksum': state.checksum,
          'disposes': 0,
        },
        teardown: (state) {
          state.target.dispose();
          state.mid?.dispose();
          state.root.dispose();
        },
      );

  BenchmarkCase _buildSyncDag16(int ops) =>
      BenchmarkCase.withSetup<_RiverpodSyncDagState>(
        name: 'syncDag16Lifecycle',
        operations: ops,
        setup: () => _RiverpodSyncDagState(),
        warmup: (state) {
          for (var i = 0; i < 4; i++) {
            state.runOnce();
          }
          state.resetCounters();
        },
        body: (state) {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final sum = state.runOnce();
            acc = (acc + sum) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  BenchmarkCase _buildAsyncDag16(int ops) =>
      BenchmarkCase.withSetup<_RiverpodAsyncDagState>(
        name: 'asyncDag16Boot',
        operations: ops,
        setup: () => _RiverpodAsyncDagState(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await state.runOnce();
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final sum = await state.runOnce();
            acc = (acc + sum) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  BenchmarkCase _buildSessionChurn(int ops) =>
      BenchmarkCase.withSetup<_RiverpodSessionState>(
        name: 'sessionScopeChurn',
        operations: ops,
        setup: () => _RiverpodSessionState(),
        warmup: (state) {
          for (var i = 0; i < 4; i++) {
            state.runOnce(i);
          }
          state.resetCounters();
        },
        body: (state) {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final v = state.runOnce(i);
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.root.dispose(),
      );

  BenchmarkCase _buildReactivePropagate(int ops) =>
      BenchmarkCase.withSetup<_RiverpodReactiveState>(
        name: 'reactivePropagate',
        operations: ops,
        setup: () => _RiverpodReactiveState(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await state.runOnce();
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final total = await state.runOnce();
            acc = (acc + total) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  BenchmarkCase _buildSelectiveBranchSwitch(int ops) =>
      BenchmarkCase.withSetup<_RiverpodSelectiveSwitchState>(
        name: 'selectiveBranchSwitch',
        operations: ops,
        setup: () => _RiverpodSelectiveSwitchState(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await state.runOnce();
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final total = await state.runOnce();
            acc = (acc + total) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );
}

final class _RiverpodLookupState {
  _RiverpodLookupState({
    required this.root,
    this.mid,
    required this.target,
    required this.bProvider,
  });

  final ProviderContainer root;
  final ProviderContainer? mid;
  final ProviderContainer target;
  final Provider<DiRootB> bProvider;
  int checksum = 0;
}

final class _RiverpodSyncDagState {
  int checksum = 0;
  int disposes = 0;

  late final _n0 = Provider<DiNode0>((ref) {
    ref.onDispose(() => disposes++);
    return const DiNode0(1);
  });
  late final _n1 = Provider<DiNode1>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode1(2 + ref.watch(_n0).v);
  });
  late final _n2 = Provider<DiNode2>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode2(3 + ref.watch(_n0).v);
  });
  late final _n3 = Provider<DiNode3>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode3(4 + ref.watch(_n1).v + ref.watch(_n2).v);
  });
  late final _n4 = Provider<DiNode4>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode4(5 + ref.watch(_n1).v);
  });
  late final _n5 = Provider<DiNode5>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode5(6 + ref.watch(_n2).v + ref.watch(_n3).v);
  });
  late final _n6 = Provider<DiNode6>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode6(7 + ref.watch(_n3).v + ref.watch(_n4).v);
  });
  late final _n7 = Provider<DiNode7>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode7(8 + ref.watch(_n4).v + ref.watch(_n5).v);
  });
  late final _n8 = Provider<DiNode8>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode8(9 + ref.watch(_n5).v + ref.watch(_n6).v);
  });
  late final _n9 = Provider<DiNode9>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode9(10 + ref.watch(_n6).v + ref.watch(_n7).v);
  });
  late final _n10 = Provider<DiNode10>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode10(11 + ref.watch(_n7).v + ref.watch(_n8).v);
  });
  late final _n11 = Provider<DiNode11>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode11(12 + ref.watch(_n8).v + ref.watch(_n9).v);
  });
  late final _n12 = Provider<DiNode12>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode12(13 + ref.watch(_n9).v + ref.watch(_n10).v);
  });
  late final _n13 = Provider<DiNode13>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode13(
      14 + ref.watch(_n10).v + ref.watch(_n11).v + ref.watch(_n12).v,
    );
  });
  late final _n14 = Provider<DiNode14>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode14(
      15 + ref.watch(_n11).v + ref.watch(_n12).v + ref.watch(_n13).v,
    );
  });
  late final _n15 = Provider<DiNode15>((ref) {
    ref.onDispose(() => disposes++);
    return DiNode15(
      16 + ref.watch(_n12).v + ref.watch(_n13).v + ref.watch(_n14).v,
    );
  });

  int runOnce() {
    final c = ProviderContainer();
    final sum =
        c.read(_n0).v +
        c.read(_n1).v +
        c.read(_n2).v +
        c.read(_n3).v +
        c.read(_n4).v +
        c.read(_n5).v +
        c.read(_n6).v +
        c.read(_n7).v +
        c.read(_n8).v +
        c.read(_n9).v +
        c.read(_n10).v +
        c.read(_n11).v +
        c.read(_n12).v +
        c.read(_n13).v +
        c.read(_n14).v +
        c.read(_n15).v;
    c.dispose();
    return sum;
  }

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

final class _RiverpodAsyncDagState {
  int checksum = 0;
  int disposes = 0;

  late final _n0 = FutureProvider<DiNode0>((ref) {
    ref.onDispose(() => disposes++);
    return Future<DiNode0>.microtask(() => const DiNode0(1));
  });
  late final _n1 = FutureProvider<DiNode1>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n0.future);
    return DiNode1(2 + a.v);
  });
  late final _n2 = FutureProvider<DiNode2>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n0.future);
    return DiNode2(3 + a.v);
  });
  late final _n3 = FutureProvider<DiNode3>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n1.future);
    final b = await ref.watch(_n2.future);
    return DiNode3(4 + a.v + b.v);
  });
  late final _n4 = FutureProvider<DiNode4>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n1.future);
    return Future<DiNode4>.microtask(() => DiNode4(5 + a.v));
  });
  late final _n5 = FutureProvider<DiNode5>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n2.future);
    final b = await ref.watch(_n3.future);
    return DiNode5(6 + a.v + b.v);
  });
  late final _n6 = FutureProvider<DiNode6>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n3.future);
    final b = await ref.watch(_n4.future);
    return DiNode6(7 + a.v + b.v);
  });
  late final _n7 = FutureProvider<DiNode7>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n4.future);
    final b = await ref.watch(_n5.future);
    return DiNode7(8 + a.v + b.v);
  });
  late final _n8 = FutureProvider<DiNode8>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n5.future);
    final b = await ref.watch(_n6.future);
    return Future<DiNode8>.microtask(() => DiNode8(9 + a.v + b.v));
  });
  late final _n9 = FutureProvider<DiNode9>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n6.future);
    final b = await ref.watch(_n7.future);
    return DiNode9(10 + a.v + b.v);
  });
  late final _n10 = FutureProvider<DiNode10>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n7.future);
    final b = await ref.watch(_n8.future);
    return DiNode10(11 + a.v + b.v);
  });
  late final _n11 = FutureProvider<DiNode11>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n8.future);
    final b = await ref.watch(_n9.future);
    return DiNode11(12 + a.v + b.v);
  });
  late final _n12 = FutureProvider<DiNode12>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n9.future);
    final b = await ref.watch(_n10.future);
    return Future<DiNode12>.microtask(() => DiNode12(13 + a.v + b.v));
  });
  late final _n13 = FutureProvider<DiNode13>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n10.future);
    final b = await ref.watch(_n11.future);
    final c = await ref.watch(_n12.future);
    return DiNode13(14 + a.v + b.v + c.v);
  });
  late final _n14 = FutureProvider<DiNode14>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n11.future);
    final b = await ref.watch(_n12.future);
    final c = await ref.watch(_n13.future);
    return DiNode14(15 + a.v + b.v + c.v);
  });
  late final _n15 = FutureProvider<DiNode15>((ref) async {
    ref.onDispose(() => disposes++);
    final a = await ref.watch(_n12.future);
    final b = await ref.watch(_n13.future);
    final c = await ref.watch(_n14.future);
    return DiNode15(16 + a.v + b.v + c.v);
  });

  Future<int> runOnce() async {
    final c = ProviderContainer();
    final values = await Future.wait<int>([
      c.read(_n0.future).then((n) => n.v),
      c.read(_n1.future).then((n) => n.v),
      c.read(_n2.future).then((n) => n.v),
      c.read(_n3.future).then((n) => n.v),
      c.read(_n4.future).then((n) => n.v),
      c.read(_n5.future).then((n) => n.v),
      c.read(_n6.future).then((n) => n.v),
      c.read(_n7.future).then((n) => n.v),
      c.read(_n8.future).then((n) => n.v),
      c.read(_n9.future).then((n) => n.v),
      c.read(_n10.future).then((n) => n.v),
      c.read(_n11.future).then((n) => n.v),
      c.read(_n12.future).then((n) => n.v),
      c.read(_n13.future).then((n) => n.v),
      c.read(_n14.future).then((n) => n.v),
      c.read(_n15.future).then((n) => n.v),
    ]);
    c.dispose();
    var sum = 0;
    for (final v in values) {
      sum += v;
    }
    return sum;
  }

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

final class _RiverpodSessionState {
  _RiverpodSessionState() {
    root.read(_appCfgProvider);
    root.read(_appHttpProvider);
    root.read(_appAuthProvider);
    root.read(_appLogProvider);
  }

  final ProviderContainer root = ProviderContainer();
  int _cycle = 0;
  int checksum = 0;
  int disposes = 0;

  late final _s0 = Provider<DiSess0>((ref) {
    ref.onDispose(() => disposes++);
    return DiSess0(ref.watch(_appCfgProvider).v + 1);
  });
  late final _s1 = Provider<DiSess1>((ref) {
    ref.onDispose(() => disposes++);
    return DiSess1(ref.watch(_appHttpProvider).v + ref.watch(_s0).v);
  });
  late final _s2 = Provider<DiSess2>((ref) {
    ref.onDispose(() => disposes++);
    return DiSess2(ref.watch(_appAuthProvider).v + ref.watch(_s1).v);
  });
  late final _s3 = Provider<DiSess3>((ref) {
    ref.onDispose(() => disposes++);
    return DiSess3(
      ref.watch(_appLogProvider).v + ref.watch(_s2).v + (_cycle & 7),
    );
  });

  int runOnce(int cycle) {
    _cycle = cycle;
    final child = ProviderContainer(
      parent: root,
      overrides: [
        _s0.overrideWith((ref) {
          ref.onDispose(() => disposes++);
          return DiSess0(ref.watch(_appCfgProvider).v + 1);
        }),
        _s1.overrideWith((ref) {
          ref.onDispose(() => disposes++);
          return DiSess1(ref.watch(_appHttpProvider).v + ref.watch(_s0).v);
        }),
        _s2.overrideWith((ref) {
          ref.onDispose(() => disposes++);
          return DiSess2(ref.watch(_appAuthProvider).v + ref.watch(_s1).v);
        }),
        _s3.overrideWith((ref) {
          ref.onDispose(() => disposes++);
          return DiSess3(
            ref.watch(_appLogProvider).v + ref.watch(_s2).v + (cycle & 7),
          );
        }),
      ],
    );
    final v = child.read(_s3).v;
    child.dispose();
    return v;
  }

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

final class _RiverpodReactiveState {
  int checksum = 0;
  int disposes = 0;

  late final _src = Provider<DiReactSrc>((ref) => const DiReactSrc(10));
  late final _mid1 = Provider<DiReactMid1>((ref) {
    ref.onDispose(() => disposes++);
    return DiReactMid1(ref.watch(_src).v + 1);
  });
  late final _mid2 = Provider<DiReactMid2>((ref) {
    ref.onDispose(() => disposes++);
    return DiReactMid2(ref.watch(_mid1).v * 2);
  });
  late final _leaf = Provider<DiReactLeaf>((ref) {
    ref.onDispose(() => disposes++);
    return DiReactLeaf(ref.watch(_mid2).v + 3);
  });

  Future<int> runOnce() async {
    final c = ProviderContainer(
      overrides: [_src.overrideWithValue(const DiReactSrc(42))],
    );
    final before = c.read(_leaf).v;
    c.updateOverrides([_src.overrideWithValue(const DiReactSrc(10))]);
    final after = c.read(_leaf).v;
    c.dispose();
    return before + after;
  }

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

final class _RiverpodSelectiveSwitchState {
  int checksum = 0;
  int disposes = 0;

  late final _flag = Provider<DiSelFlag>((ref) => const DiSelFlag(false));
  late final _left = Provider<DiSelLeftDep>((ref) => const DiSelLeftDep(100));
  late final _right = Provider<DiSelRightDep>((ref) => const DiSelRightDep(20));
  late final _out = Provider<DiSelBranchOut>((ref) {
    ref.onDispose(() => disposes++);
    return ref.watch(_flag).enabled
        ? DiSelBranchOut(ref.watch(_left).v * 2 + 1)
        : DiSelBranchOut(ref.watch(_right).v * 3 + 2);
  });
  late final _leaf = Provider<DiSelLeaf>((ref) {
    ref.onDispose(() => disposes++);
    return DiSelLeaf(ref.watch(_out).v + 10);
  });

  Future<int> runOnce() async {
    final c = ProviderContainer(
      overrides: [
        _flag.overrideWithValue(const DiSelFlag(true)),
        _right.overrideWithValue(const DiSelRightDep(25)),
      ],
    );
    final before = c.read(_leaf).v;
    c.updateOverrides([
      _flag.overrideWithValue(const DiSelFlag(true)),
      _right.overrideWithValue(const DiSelRightDep(20)),
    ]);
    final afterDead = c.read(_leaf).v;
    c.updateOverrides([
      _flag.overrideWithValue(const DiSelFlag(false)),
      _right.overrideWithValue(const DiSelRightDep(20)),
    ]);
    final afterSwitch = c.read(_leaf).v;
    c.dispose();
    return before + afterDead + afterSwitch;
  }

  void resetCounters() {
    checksum = 0;
    disposes = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'checksum': checksum,
    'disposes': disposes,
  };
}

/// Runs the normalized `riverpod` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleDiTargetCli(
    RiverpodBenchmarkAdapter(),
    args,
    commandName: 'dart run ../../targets/riverpod_target.dart',
  );
}
