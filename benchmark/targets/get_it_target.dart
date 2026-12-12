import 'dart:io';

import 'package:get_it/get_it.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../di_harness.dart';

/// Canonical [DiBenchmarkAdapter] implementation for `get_it`.
final class GetItBenchmarkAdapter implements DiBenchmarkAdapter {
  /// Creates a [GetItBenchmarkAdapter].
  GetItBenchmarkAdapter({String? version})
    : version =
          version ??
          readLockfileVersion(
            '${findWorkspaceRoot().path}/benchmark/.di_runner/pubspec.lock',
            'get_it',
          );

  @override
  String get targetId => 'get_it';

  @override
  String get displayName => 'get_it';

  @override
  final String version;

  @override
  Map<String, String> get skippedWorkloads => const <String, String>{
    'reactivePropagate': 'Service locator has no reactive invalidation graph',
    'selectiveBranchSwitch':
        'Service locator has no reactive conditional graph',
    'selectiveDynamicGate': 'Service locator has no conditional dynamic gating',
  };

  @override
  List<BenchmarkCase> buildCases(DiWorkloadConfig config) => <BenchmarkCase>[
    _buildHotLookupRoot(config.opsFor('hotLookupRoot')),
    _buildHotLookupScoped3(config.opsFor('hotLookupScoped3')),
    _buildSyncDag16(config.opsFor('syncDag16Lifecycle')),
    _buildAsyncDag16(config.opsFor('asyncDag16Boot')),
    _buildSessionChurn(config.opsFor('sessionScopeChurn')),
  ];

  BenchmarkCase _buildHotLookupRoot(int ops) =>
      BenchmarkCase.withSetup<_GetItLookupState>(
        name: 'hotLookupRoot',
        operations: ops,
        setup: () {
          final g = GetIt.asNewInstance()
            ..registerSingleton<DiRootA>(const DiRootA(11))
            ..registerSingleton<DiRootB>(const DiRootB(22))
            ..registerSingleton<DiRootC>(const DiRootC(33));
          return _GetItLookupState(g);
        },
        warmup: (state) {
          var acc = 0;
          final g = state.getIt;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => g<DiRootA>().v,
              1 => g<DiRootB>().v,
              _ => g<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final g = state.getIt;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => g<DiRootA>().v,
              1 => g<DiRootB>().v,
              _ => g<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => <String, Object?>{
          'checksum': state.checksum,
          'disposes': 0,
        },
        teardown: (state) => state.getIt.reset(),
      );

  BenchmarkCase _buildHotLookupScoped3(int ops) =>
      BenchmarkCase.withSetup<_GetItLookupState>(
        name: 'hotLookupScoped3',
        operations: ops,
        setup: () {
          final g = GetIt.asNewInstance()
            ..registerSingleton<DiRootA>(const DiRootA(11))
            ..registerSingleton<DiRootB>(const DiRootB(99))
            ..pushNewScope(
              scopeName: 'mid',
              init: (s) => s.registerSingleton<DiRootB>(const DiRootB(22)),
            )
            ..pushNewScope(
              scopeName: 'leaf',
              init: (s) => s.registerSingleton<DiRootC>(const DiRootC(33)),
            );
          return _GetItLookupState(g);
        },
        warmup: (state) {
          var acc = 0;
          final g = state.getIt;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => g<DiRootA>().v,
              1 => g<DiRootB>().v,
              _ => g<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        body: (state) {
          var acc = 0;
          final g = state.getIt;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => g<DiRootA>().v,
              1 => g<DiRootB>().v,
              _ => g<DiRootC>().v,
            };
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => <String, Object?>{
          'checksum': state.checksum,
          'disposes': 0,
        },
        teardown: (state) => state.getIt.reset(),
      );

  BenchmarkCase _buildSyncDag16(int ops) =>
      BenchmarkCase.withSetup<_GetItCounterState>(
        name: 'syncDag16Lifecycle',
        operations: ops,
        setup: () => _GetItCounterState(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await _runSyncDagOnce(state);
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final sum = await _runSyncDagOnce(state);
            acc = (acc + sum) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  Future<int> _runSyncDagOnce(_GetItCounterState state) async {
    void onDispose(Object _) => state.disposes++;
    final g = GetIt.asNewInstance();
    g.registerLazySingleton<DiNode0>(
      () => const DiNode0(1),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode1>(
      () => DiNode1(2 + g<DiNode0>().v),
      dispose: onDispose,
    );
    // Register directly against the local `g` instance inside closure body.
    g.registerLazySingleton<DiNode2>(
      () => DiNode2(3 + g<DiNode0>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode3>(
      () => DiNode3(4 + g<DiNode1>().v + g<DiNode2>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode4>(
      () => DiNode4(5 + g<DiNode1>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode5>(
      () => DiNode5(6 + g<DiNode2>().v + g<DiNode3>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode6>(
      () => DiNode6(7 + g<DiNode3>().v + g<DiNode4>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode7>(
      () => DiNode7(8 + g<DiNode4>().v + g<DiNode5>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode8>(
      () => DiNode8(9 + g<DiNode5>().v + g<DiNode6>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode9>(
      () => DiNode9(10 + g<DiNode6>().v + g<DiNode7>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode10>(
      () => DiNode10(11 + g<DiNode7>().v + g<DiNode8>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode11>(
      () => DiNode11(12 + g<DiNode8>().v + g<DiNode9>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode12>(
      () => DiNode12(13 + g<DiNode9>().v + g<DiNode10>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode13>(
      () => DiNode13(14 + g<DiNode10>().v + g<DiNode11>().v + g<DiNode12>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode14>(
      () => DiNode14(15 + g<DiNode11>().v + g<DiNode12>().v + g<DiNode13>().v),
      dispose: onDispose,
    );
    g.registerLazySingleton<DiNode15>(
      () => DiNode15(16 + g<DiNode12>().v + g<DiNode13>().v + g<DiNode14>().v),
      dispose: onDispose,
    );

    final sum =
        g<DiNode0>().v +
        g<DiNode1>().v +
        g<DiNode2>().v +
        g<DiNode3>().v +
        g<DiNode4>().v +
        g<DiNode5>().v +
        g<DiNode6>().v +
        g<DiNode7>().v +
        g<DiNode8>().v +
        g<DiNode9>().v +
        g<DiNode10>().v +
        g<DiNode11>().v +
        g<DiNode12>().v +
        g<DiNode13>().v +
        g<DiNode14>().v +
        g<DiNode15>().v;
    await g.reset();
    return sum;
  }

  BenchmarkCase _buildAsyncDag16(int ops) =>
      BenchmarkCase.withSetup<_GetItCounterState>(
        name: 'asyncDag16Boot',
        operations: ops,
        setup: () => _GetItCounterState(),
        warmup: (state) async {
          for (var i = 0; i < 4; i++) {
            await _runAsyncDagOnce(state);
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final sum = await _runAsyncDagOnce(state);
            acc = (acc + sum) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
      );

  Future<int> _runAsyncDagOnce(_GetItCounterState state) async {
    void onDispose(Object _) => state.disposes++;
    final g = GetIt.asNewInstance();
    g.registerSingletonAsync<DiNode0>(
      () => Future<DiNode0>.microtask(() => const DiNode0(1)),
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode1>(
      () => DiNode1(2 + g<DiNode0>().v),
      dependsOn: const [DiNode0],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode2>(
      () => DiNode2(3 + g<DiNode0>().v),
      dependsOn: const [DiNode0],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode3>(
      () => DiNode3(4 + g<DiNode1>().v + g<DiNode2>().v),
      dependsOn: const [DiNode1, DiNode2],
      dispose: onDispose,
    );
    g.registerSingletonAsync<DiNode4>(
      () => Future<DiNode4>.microtask(() => DiNode4(5 + g<DiNode1>().v)),
      dependsOn: const [DiNode1],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode5>(
      () => DiNode5(6 + g<DiNode2>().v + g<DiNode3>().v),
      dependsOn: const [DiNode2, DiNode3],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode6>(
      () => DiNode6(7 + g<DiNode3>().v + g<DiNode4>().v),
      dependsOn: const [DiNode3, DiNode4],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode7>(
      () => DiNode7(8 + g<DiNode4>().v + g<DiNode5>().v),
      dependsOn: const [DiNode4, DiNode5],
      dispose: onDispose,
    );
    g.registerSingletonAsync<DiNode8>(
      () => Future<DiNode8>.microtask(
        () => DiNode8(9 + g<DiNode5>().v + g<DiNode6>().v),
      ),
      dependsOn: const [DiNode5, DiNode6],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode9>(
      () => DiNode9(10 + g<DiNode6>().v + g<DiNode7>().v),
      dependsOn: const [DiNode6, DiNode7],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode10>(
      () => DiNode10(11 + g<DiNode7>().v + g<DiNode8>().v),
      dependsOn: const [DiNode7, DiNode8],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode11>(
      () => DiNode11(12 + g<DiNode8>().v + g<DiNode9>().v),
      dependsOn: const [DiNode8, DiNode9],
      dispose: onDispose,
    );
    g.registerSingletonAsync<DiNode12>(
      () => Future<DiNode12>.microtask(
        () => DiNode12(13 + g<DiNode9>().v + g<DiNode10>().v),
      ),
      dependsOn: const [DiNode9, DiNode10],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode13>(
      () => DiNode13(14 + g<DiNode10>().v + g<DiNode11>().v + g<DiNode12>().v),
      dependsOn: const [DiNode10, DiNode11, DiNode12],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode14>(
      () => DiNode14(15 + g<DiNode11>().v + g<DiNode12>().v + g<DiNode13>().v),
      dependsOn: const [DiNode11, DiNode12, DiNode13],
      dispose: onDispose,
    );
    g.registerSingletonWithDependencies<DiNode15>(
      () => DiNode15(16 + g<DiNode12>().v + g<DiNode13>().v + g<DiNode14>().v),
      dependsOn: const [DiNode12, DiNode13, DiNode14],
      dispose: onDispose,
    );

    await g.allReady();
    final sum =
        g<DiNode0>().v +
        g<DiNode1>().v +
        g<DiNode2>().v +
        g<DiNode3>().v +
        g<DiNode4>().v +
        g<DiNode5>().v +
        g<DiNode6>().v +
        g<DiNode7>().v +
        g<DiNode8>().v +
        g<DiNode9>().v +
        g<DiNode10>().v +
        g<DiNode11>().v +
        g<DiNode12>().v +
        g<DiNode13>().v +
        g<DiNode14>().v +
        g<DiNode15>().v;
    await g.reset();
    return sum;
  }

  BenchmarkCase _buildSessionChurn(int ops) =>
      BenchmarkCase.withSetup<_GetItCounterState>(
        name: 'sessionScopeChurn',
        operations: ops,
        setup: () {
          final state = _GetItCounterState();
          final g = GetIt.asNewInstance()
            ..registerSingleton<DiAppCfg>(const DiAppCfg(10))
            ..registerSingleton<DiAppHttp>(const DiAppHttp(20))
            ..registerSingleton<DiAppAuth>(const DiAppAuth(30))
            ..registerSingleton<DiAppLog>(const DiAppLog(40));
          state.current = g;
          return state;
        },
        warmup: (state) async {
          final g = state.current!;
          for (var i = 0; i < 4; i++) {
            await _runSessionOnce(g, state, i);
          }
          state.resetCounters();
        },
        body: (state) async {
          state.resetCounters();
          final g = state.current!;
          var acc = 0;
          for (var i = 0; i < ops; i++) {
            final v = await _runSessionOnce(g, state, i);
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.current?.reset(),
      );

  Future<int> _runSessionOnce(
    GetIt g,
    _GetItCounterState state,
    int cycle,
  ) async {
    void onDispose(Object _) => state.disposes++;
    g.pushNewScope(
      scopeName: 'session',
      init: (s) {
        s.registerLazySingleton<DiSess0>(
          () => DiSess0(s<DiAppCfg>().v + 1),
          dispose: onDispose,
        );
        s.registerLazySingleton<DiSess1>(
          () => DiSess1(s<DiAppHttp>().v + s<DiSess0>().v),
          dispose: onDispose,
        );
        s.registerLazySingleton<DiSess2>(
          () => DiSess2(s<DiAppAuth>().v + s<DiSess1>().v),
          dispose: onDispose,
        );
        s.registerLazySingleton<DiSess3>(
          () => DiSess3(s<DiAppLog>().v + s<DiSess2>().v + (cycle & 7)),
          dispose: onDispose,
        );
      },
    );
    final v = g<DiSess3>().v;
    await g.popScope();
    return v;
  }
}

final class _GetItLookupState {
  _GetItLookupState(this.getIt);

  final GetIt getIt;
  int checksum = 0;
}

final class _GetItCounterState {
  GetIt? current;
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

/// Runs the normalized `get_it` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleDiTargetCli(
    GetItBenchmarkAdapter(),
    args,
    commandName: 'dart run ../../targets/get_it_target.dart',
  );
}
