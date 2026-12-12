import 'dart:async';
import 'dart:io';

import 'package:fp_di_fpdart/fp_di_fpdart.dart' as fp;
import 'package:fpdart/fpdart.dart' show Task;
import 'package:temporal_prop/temporal_prop.dart';

import '../di_harness.dart';

/// Canonical [DiBenchmarkAdapter] implementation for `fp_di_fpdart`.
final class FpDiFpdartBenchmarkAdapter implements DiBenchmarkAdapter {
  /// Creates a [FpDiFpdartBenchmarkAdapter].
  FpDiFpdartBenchmarkAdapter({String? version})
    : version =
          version ??
          readPubspecVersion(
            '${findWorkspaceRoot().path}/packages/fp_di_fpdart/pubspec.yaml',
          );

  @override
  String get targetId => 'fp_di_fpdart';

  @override
  String get displayName => 'fp_di_fpdart (ADT)';

  @override
  final String version;

  @override
  Map<String, String> get skippedWorkloads => const <String, String>{
    'selectiveBranchSwitch':
        'Selective Applicative combinators are not implemented in fp_di_fpdart',
    'selectiveDynamicGate':
        'Selective Applicative combinators are not implemented in fp_di_fpdart',
  };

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
  ];

  BenchmarkCase _buildHotLookupRoot(int ops) =>
      BenchmarkCase.withSetup<_FpLookupState>(
        name: 'hotLookupRoot',
        operations: ops,
        setup: () async {
          final scope = fp.Scope(
            components: [
              fp.Component<DiRootA>.value(value: const DiRootA(11)),
              fp.Component<DiRootB>.value(value: const DiRootB(22)),
              fp.Component<DiRootC>.value(value: const DiRootC(33)),
            ],
          );
          await scope.run();
          return _FpLookupState(root: scope, target: scope);
        },
        warmup: (state) {
          var acc = 0;
          final target = state.target;
          for (var i = 0; i < ops; i++) {
            final v = switch (i % 3) {
              0 => target.get<DiRootA>().getOrElse((_) => const DiRootA(0)).v,
              1 => target.get<DiRootB>().getOrElse((_) => const DiRootB(0)).v,
              _ => target.get<DiRootC>().getOrElse((_) => const DiRootC(0)).v,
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
              0 => target.get<DiRootA>().getOrElse((_) => const DiRootA(0)).v,
              1 => target.get<DiRootB>().getOrElse((_) => const DiRootB(0)).v,
              _ => target.get<DiRootC>().getOrElse((_) => const DiRootC(0)).v,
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

  BenchmarkCase _buildHotLookupScoped3(
    int ops,
  ) => BenchmarkCase.withSetup<_FpLookupState>(
    name: 'hotLookupScoped3',
    operations: ops,
    setup: () async {
      final root = fp.Scope(
        components: [
          fp.Component<DiRootA>.value(value: const DiRootA(11)),
          fp.Component<DiRootB>.value(value: const DiRootB(99)),
        ],
      );
      await root.run();
      final mid = root
          .child(
            components: [fp.Component<DiRootB>.value(value: const DiRootB(22))],
          )
          .toNullable()!;
      await mid.run();
      final leaf = mid
          .child(
            components: [fp.Component<DiRootC>.value(value: const DiRootC(33))],
          )
          .toNullable()!;
      await leaf.run();
      return _FpLookupState(root: root, target: leaf);
    },
    warmup: (state) {
      var acc = 0;
      final target = state.target;
      for (var i = 0; i < ops; i++) {
        final v = switch (i % 3) {
          0 => target.get<DiRootA>().getOrElse((_) => const DiRootA(0)).v,
          1 => target.get<DiRootB>().getOrElse((_) => const DiRootB(0)).v,
          _ => target.get<DiRootC>().getOrElse((_) => const DiRootC(0)).v,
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
          0 => target.get<DiRootA>().getOrElse((_) => const DiRootA(0)).v,
          1 => target.get<DiRootB>().getOrElse((_) => const DiRootB(0)).v,
          _ => target.get<DiRootC>().getOrElse((_) => const DiRootC(0)).v,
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
  }) => BenchmarkCase.withSetup<_FpCounterState<List<fp.Component<Object?>>>>(
    name: name,
    operations: ops,
    setup: () {
      final state = _FpCounterState<List<fp.Component<Object?>>>();
      void onDispose(Object? _) => state.disposes++;

      fp.Dependency<T> maybeAsyncRoot<T>(T Function() make) => asyncRoots
          ? fp.Dependency<T>(create: () => Future<T>.microtask(make))
          : fp.Dependency<T>(create: make);

      fp.Dependency<T> maybeAsync<T, S>(
        fp.Dependency<S> dep,
        T Function(S) build,
      ) => asyncRoots
          ? dep.mapTask<T>(
              (v) => Task<T>(() => Future<T>.microtask(() => build(v))),
              dispose: (_) => state.disposes++,
            )
          : dep.map<T>(build, dispose: (_) => state.disposes++);

      state.payload = <fp.Component<Object?>>[
        fp.Component<DiNode0>(
          dependency: maybeAsyncRoot(
            () => const DiNode0(1),
          ).map<DiNode0>((v) => v, dispose: onDispose),
        ),
        fp.Component<DiNode1>(
          dependency: fp.Dependency.require<DiNode0>().map<DiNode1>(
            (a) => DiNode1(2 + a.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode2>(
          dependency: fp.Dependency.require<DiNode0>().map<DiNode2>(
            (a) => DiNode2(3 + a.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode3>(
          dependency: fp.Dependency.require2<DiNode1, DiNode2>().mapN<DiNode3>(
            (a, b) => DiNode3(4 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode4>(
          dependency: maybeAsync<DiNode4, DiNode1>(
            fp.Dependency.require<DiNode1>(),
            (a) => DiNode4(5 + a.v),
          ),
        ),
        fp.Component<DiNode5>(
          dependency: fp.Dependency.require2<DiNode2, DiNode3>().mapN<DiNode5>(
            (a, b) => DiNode5(6 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode6>(
          dependency: fp.Dependency.require2<DiNode3, DiNode4>().mapN<DiNode6>(
            (a, b) => DiNode6(7 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode7>(
          dependency: fp.Dependency.require2<DiNode4, DiNode5>().mapN<DiNode7>(
            (a, b) => DiNode7(8 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode8>(
          dependency: maybeAsync<DiNode8, (DiNode5, DiNode6)>(
            fp.Dependency.require2<DiNode5, DiNode6>(),
            (r) => DiNode8(9 + r.$1.v + r.$2.v),
          ),
        ),
        fp.Component<DiNode9>(
          dependency: fp.Dependency.require2<DiNode6, DiNode7>().mapN<DiNode9>(
            (a, b) => DiNode9(10 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode10>(
          dependency: fp.Dependency.require2<DiNode7, DiNode8>().mapN<DiNode10>(
            (a, b) => DiNode10(11 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode11>(
          dependency: fp.Dependency.require2<DiNode8, DiNode9>().mapN<DiNode11>(
            (a, b) => DiNode11(12 + a.v + b.v),
            dispose: onDispose,
          ),
        ),
        fp.Component<DiNode12>(
          dependency: maybeAsync<DiNode12, (DiNode9, DiNode10)>(
            fp.Dependency.require2<DiNode9, DiNode10>(),
            (r) => DiNode12(13 + r.$1.v + r.$2.v),
          ),
        ),
        fp.Component<DiNode13>(
          dependency: fp.Dependency.require3<DiNode10, DiNode11, DiNode12>()
              .mapN<DiNode13>(
                (a, b, c) => DiNode13(14 + a.v + b.v + c.v),
                dispose: onDispose,
              ),
        ),
        fp.Component<DiNode14>(
          dependency: fp.Dependency.require3<DiNode11, DiNode12, DiNode13>()
              .mapN<DiNode14>(
                (a, b, c) => DiNode14(15 + a.v + b.v + c.v),
                dispose: onDispose,
              ),
        ),
        fp.Component<DiNode15>(
          dependency: fp.Dependency.require3<DiNode12, DiNode13, DiNode14>()
              .mapN<DiNode15>(
                (a, b, c) => DiNode15(16 + a.v + b.v + c.v),
                dispose: onDispose,
              ),
        ),
      ];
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
      final components = state.payload!;
      for (var i = 0; i < ops; i++) {
        final sum = await _runDagOnce(components);
        acc = (acc + sum) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => state.metrics,
  );

  Future<int> _runDagOnce(List<fp.Component<Object?>> components) async {
    final scope = fp.Scope(components: components);
    await scope.run();
    final sum =
        scope.get<DiNode0>().getOrElse((_) => const DiNode0(0)).v +
        scope.get<DiNode1>().getOrElse((_) => const DiNode1(0)).v +
        scope.get<DiNode2>().getOrElse((_) => const DiNode2(0)).v +
        scope.get<DiNode3>().getOrElse((_) => const DiNode3(0)).v +
        scope.get<DiNode4>().getOrElse((_) => const DiNode4(0)).v +
        scope.get<DiNode5>().getOrElse((_) => const DiNode5(0)).v +
        scope.get<DiNode6>().getOrElse((_) => const DiNode6(0)).v +
        scope.get<DiNode7>().getOrElse((_) => const DiNode7(0)).v +
        scope.get<DiNode8>().getOrElse((_) => const DiNode8(0)).v +
        scope.get<DiNode9>().getOrElse((_) => const DiNode9(0)).v +
        scope.get<DiNode10>().getOrElse((_) => const DiNode10(0)).v +
        scope.get<DiNode11>().getOrElse((_) => const DiNode11(0)).v +
        scope.get<DiNode12>().getOrElse((_) => const DiNode12(0)).v +
        scope.get<DiNode13>().getOrElse((_) => const DiNode13(0)).v +
        scope.get<DiNode14>().getOrElse((_) => const DiNode14(0)).v +
        scope.get<DiNode15>().getOrElse((_) => const DiNode15(0)).v;
    await scope.dispose();
    return sum;
  }

  BenchmarkCase _buildSessionChurn(int ops) =>
      BenchmarkCase.withSetup<_FpCounterState<fp.Scope>>(
        name: 'sessionScopeChurn',
        operations: ops,
        setup: () async {
          final state = _FpCounterState<fp.Scope>();
          final root = fp.Scope(
            components: [
              fp.Component<DiAppCfg>.value(value: const DiAppCfg(10)),
              fp.Component<DiAppHttp>.value(value: const DiAppHttp(20)),
              fp.Component<DiAppAuth>.value(value: const DiAppAuth(30)),
              fp.Component<DiAppLog>.value(value: const DiAppLog(40)),
            ],
          );
          await root.run();
          state.payload = root;
          return state;
        },
        warmup: (state) async {
          final root = state.payload!;
          for (var i = 0; i < 4; i++) {
            final child = root
                .child(components: _sessionComponents(state, i))
                .toNullable()!;
            await child.run();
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
            final child = root
                .child(components: _sessionComponents(state, i))
                .toNullable()!;
            await child.run();
            final v = child.get<DiSess3>().getOrElse((_) => const DiSess3(0)).v;
            await child.dispose();
            acc = (acc + v) & 0x3fffffff;
          }
          state.checksum = acc;
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.payload?.dispose(),
      );

  List<fp.Component<Object?>> _sessionComponents(
    _FpCounterState<Object?> state,
    int cycle,
  ) {
    void onDispose(Object _) => state.disposes++;
    return [
      fp.Component<DiSess0>(
        dependency: fp.Dependency.require<DiAppCfg>().map<DiSess0>(
          (cfg) => DiSess0(cfg.v + 1),
          dispose: onDispose,
        ),
      ),
      fp.Component<DiSess1>(
        dependency: fp.Dependency.require2<DiAppHttp, DiSess0>().mapN<DiSess1>(
          (http, s0) => DiSess1(http.v + s0.v),
          dispose: onDispose,
        ),
      ),
      fp.Component<DiSess2>(
        dependency: fp.Dependency.require2<DiAppAuth, DiSess1>().mapN<DiSess2>(
          (auth, s1) => DiSess2(auth.v + s1.v),
          dispose: onDispose,
        ),
      ),
      fp.Component<DiSess3>(
        dependency: fp.Dependency.require2<DiAppLog, DiSess2>().mapN<DiSess3>(
          (log, s2) => DiSess3(log.v + s2.v + (cycle & 7)),
          dispose: onDispose,
        ),
      ),
    ];
  }

  BenchmarkCase _buildReactivePropagate(int ops) =>
      BenchmarkCase.withSetup<_FpCounterState<void>>(
        name: 'reactivePropagate',
        operations: ops,
        setup: () => _FpCounterState<void>(),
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

  Future<int> _runReactiveOnce(_FpCounterState<void> state) async {
    void onDispose(Object _) => state.disposes++;
    final root = fp.Scope(
      components: [fp.Component<DiReactSrc>.value(value: const DiReactSrc(10))],
    );
    await root.run();
    final child = root
        .child(
          components: [
            fp.Component<DiReactSrc>.value(value: const DiReactSrc(42)),
            fp.Component<DiReactMid1>(
              dependency: fp.Dependency.require<DiReactSrc>().map<DiReactMid1>(
                (s) => DiReactMid1(s.v + 1),
                dispose: onDispose,
              ),
            ),
            fp.Component<DiReactMid2>(
              dependency: fp.Dependency.require<DiReactMid1>().map<DiReactMid2>(
                (m1) => DiReactMid2(m1.v * 2),
                dispose: onDispose,
              ),
            ),
            fp.Component<DiReactLeaf>(
              dependency: fp.Dependency.require<DiReactMid2>().map<DiReactLeaf>(
                (m2) => DiReactLeaf(m2.v + 3),
                dispose: onDispose,
              ),
            ),
          ],
        )
        .toNullable()!;
    await child.run();
    final before = child
        .get<DiReactLeaf>()
        .getOrElse((_) => const DiReactLeaf(0))
        .v;
    await child.node<DiReactSrc>().toNullable()!.dispose();
    final after = child
        .get<DiReactLeaf>()
        .getOrElse((_) => const DiReactLeaf(0))
        .v;
    await root.dispose();
    return before + after;
  }
}

final class _FpLookupState {
  _FpLookupState({required this.root, required this.target});

  final fp.Scope root;
  final fp.Scope target;
  int checksum = 0;
}

final class _FpCounterState<T> {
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

/// Runs the normalized `fp_di_fpdart` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleDiTargetCli(
    FpDiFpdartBenchmarkAdapter(),
    args,
    commandName: 'dart run ../../targets/fp_di_fpdart_target.dart',
  );
}
