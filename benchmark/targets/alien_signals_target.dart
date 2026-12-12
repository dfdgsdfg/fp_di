import 'dart:io';

import 'package:alien_signals/alien_signals.dart';
import 'package:temporal_prop/temporal_prop.dart';

import '../signal_harness.dart';

/// Canonical [SignalBenchmarkAdapter] implementation for `alien_signals`.
final class AlienSignalsBenchmarkAdapter implements SignalBenchmarkAdapter {
  /// Creates an [AlienSignalsBenchmarkAdapter].
  AlienSignalsBenchmarkAdapter({String? version})
    : version =
          version ??
          readPubspecVersion(
            '${findWorkspaceRoot().path}/benchmark/alien_signals/pubspec.yaml',
          );

  @override
  String get targetId => 'alien_signals';

  @override
  String get displayName => 'alien_signals';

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
      final src = signal<int>(41);
      final derived = computed<int>((_) => (src() + 1) & 0x3fffffff);
      final eff = effect(() {
        final _ = derived();
      });
      return _AlienReadState(src: src, derived: derived, eff: eff);
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived()) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived()) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'notifications': 0,
    },
    teardown: (state) {
      state.eff?.call();
    },
  );

  BenchmarkCase _buildReadDetached(int ops) => BenchmarkCase.withSetup(
    name: 'readDetached',
    operations: ops,
    setup: () {
      final src = signal<int>(41);
      final derived = computed<int>((_) => (src() + 1) & 0x3fffffff);
      return _AlienReadState(src: src, derived: derived);
    },
    warmup: (state) {
      var acc = 0;
      for (var i = 0; i < ops; i++) {
        acc = (acc + state.derived()) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    body: (state) {
      var acc = 0;
      final derived = state.derived;
      for (var i = 0; i < ops; i++) {
        acc = (acc + derived()) & 0x3fffffff;
      }
      state.checksum = acc;
    },
    metrics: (state) => <String, Object?>{
      'checksum': state.checksum,
      'notifications': 0,
    },
  );

  BenchmarkCase _buildSingleSourcePropagate(int ops) => BenchmarkCase.withSetup(
    name: 'singleSourcePropagate',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final derived = computed<int>((_) => (src() * 3 + 1) & 0x3fffffff);
      return _AlienSingleState(src: src, sink: derived);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.set(i);
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.set(i);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDeepChain10(int ops) => BenchmarkCase.withSetup(
    name: 'deepChain10',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      Signal<int> cur = src;
      for (var stage = 0; stage < 10; stage++) {
        final prev = cur;
        cur = computed<int>((_) => (prev() + 1) & 0x3fffffff);
      }
      return _AlienSingleState(src: src, sink: cur);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.set(i);
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.set(i);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildDiamondGlitchFree(int ops) => BenchmarkCase.withSetup(
    name: 'diamondGlitchFree',
    operations: ops,
    setup: () {
      final src = signal<int>(0);
      final left = computed<int>((_) => (src() * 2) & 0x3fffffff);
      final right = computed<int>((_) => (src() * 3) & 0x3fffffff);
      final sum = computed<int>((_) => (left() + right()) & 0x3fffffff);
      return _AlienSingleState(src: src, sink: sum);
    },
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.set(i);
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.set(i);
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
          final roots = [for (var r = 0; r < 4; r++) signal<int>(init[r])];
          final nodes = <Signal<int>>[
            for (final r in roots) computed<int>((_) => (r() + 1) & 0x3fffffff),
          ];
          for (var i = 0; i < 12; i++) {
            final left = nodes[i % nodes.length];
            final right = nodes[(i + 2) % nodes.length];
            nodes.add(
              computed<int>((_) => (left() * 3 + right()) & 0x3fffffff),
            );
          }
          return _AlienDagState(roots: roots, sink: nodes.last);
        },
        warmup: (state) {
          for (var i = 0; i < 256; i++) {
            final row = pool[i];
            startBatch();
            for (var r = 0; r < 4; r++) {
              state.roots[r].set(row[r]);
            }
            endBatch();
          }
        },
        body: (state) {
          state.resetCounters();
          final roots = state.roots;
          for (var i = 0; i < ops; i++) {
            final row = pool[i & 255];
            startBatch();
            for (var r = 0; r < 4; r++) {
              roots[r].set(row[r]);
            }
            endBatch();
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildWideFanOut100(int ops) => BenchmarkCase.withSetup(
    name: 'wideFanOut100',
    operations: ops,
    setup: () => _AlienFanOutState(signal<int>(0), 100),
    warmup: (state) {
      for (var i = 1; i <= ops; i++) {
        state.src.set(i);
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 1; i <= ops; i++) {
        src.set(i);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildNoopWriteElision(int ops) => BenchmarkCase.withSetup(
    name: 'noopWriteElision',
    operations: ops,
    setup: () {
      final src = signal<int>(42);
      final derived = computed<int>((_) => (src() + 1) & 0x3fffffff);
      return _AlienSingleState(src: src, sink: derived);
    },
    warmup: (state) {
      for (var i = 0; i < ops; i++) {
        state.src.set(42);
      }
    },
    body: (state) {
      state.resetCounters();
      final src = state.src;
      for (var i = 0; i < ops; i++) {
        src.set(42);
      }
    },
    metrics: (state) => state.metrics,
    teardown: (state) => state.dispose(),
  );

  BenchmarkCase _buildSelectiveInactiveWrite(int ops) =>
      BenchmarkCase.withSetup(
        name: 'selectiveInactiveWrite',
        operations: ops,
        setup: () => _AlienSelectiveInactiveState(),
        warmup: (state) {
          for (var i = 1; i <= ops; i++) {
            state.inactive.set(i);
          }
        },
        body: (state) {
          state.resetCounters();
          final inactive = state.inactive;
          for (var i = 1; i <= ops; i++) {
            inactive.set(i);
          }
        },
        metrics: (state) => state.metrics,
        teardown: (state) => state.dispose(),
      );

  BenchmarkCase _buildSelectiveBranchSwitch(int ops) => BenchmarkCase.withSetup(
    name: 'selectiveBranchSwitch',
    operations: ops,
    setup: () => _AlienSelectiveSwitchState(),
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

final class _AlienReadState {
  _AlienReadState({required this.src, required this.derived, this.eff});

  final WritableSignal<int> src;
  final Computed<int> derived;
  final Effect? eff;
  int checksum = 0;
}

final class _AlienSingleState {
  _AlienSingleState({required this.src, required this.sink}) {
    _eff = effect(() {
      checksum = (checksum + sink()) & 0x3fffffff;
      notifications++;
    });
  }

  final WritableSignal<int> src;
  final Signal<int> sink;
  late final Effect _eff;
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
    _eff();
  }
}

final class _AlienDagState {
  _AlienDagState({required this.roots, required this.sink}) {
    _eff = effect(() {
      checksum = (checksum + sink()) & 0x3fffffff;
      notifications++;
    });
  }

  final List<WritableSignal<int>> roots;
  final Signal<int> sink;
  late final Effect _eff;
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
    _eff();
  }
}

final class _AlienFanOutState {
  _AlienFanOutState(this.src, int fanOut) {
    _scope = effectScope(() {
      for (var k = 0; k < fanOut; k++) {
        final node = computed<int>((_) => (src() + k) & 0x3fffffff);
        effect(() {
          checksum = (checksum + node()) & 0x3fffffff;
          notifications++;
        });
      }
    });
  }

  final WritableSignal<int> src;
  late final EffectScope _scope;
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
    _scope();
  }
}

final class _AlienSelectiveInactiveState {
  _AlienSelectiveInactiveState() {
    Computed<int> prev = computed<int>((_) {
      inactiveEvals++;
      return (inactive() + 1) & 0x3fffffff;
    });
    for (var s = 1; s < 5; s++) {
      final parent = prev;
      prev = computed<int>((_) {
        inactiveEvals++;
        return (parent() + 1) & 0x3fffffff;
      });
    }
    final m5 = prev;
    final sink = computed<int>((_) => cond() ? active() : m5());
    _eff = effect(() {
      checksum = (checksum + sink()) & 0x3fffffff;
      notifications++;
    });
  }

  final WritableSignal<bool> cond = signal<bool>(true);
  final WritableSignal<int> active = signal<int>(10);
  final WritableSignal<int> inactive = signal<int>(0);
  late final Effect _eff;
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
    _eff();
  }
}

final class _AlienSelectiveSwitchState {
  _AlienSelectiveSwitchState() {
    final sharedDerived = computed<int>((_) => (shared() + 1) & 0x3fffffff);
    final leftBranch = computed<int>(
      (_) => (sharedDerived() * 2 + leftSrc()) & 0x3fffffff,
    );
    final rightBranch = computed<int>(
      (_) => (sharedDerived() * 3 + rightSrc()) & 0x3fffffff,
    );
    final sink = computed<int>((_) => cond() ? leftBranch() : rightBranch());
    _eff = effect(() {
      checksum = (checksum + sink()) & 0x3fffffff;
      notifications++;
    });
  }

  final WritableSignal<bool> cond = signal<bool>(true);
  final WritableSignal<int> shared = signal<int>(0);
  final WritableSignal<int> leftSrc = signal<int>(1);
  final WritableSignal<int> rightSrc = signal<int>(2);
  late final Effect _eff;
  int checksum = 0;
  int notifications = 0;

  void step(int i) {
    final nextCond = (i & 1) == 0;
    startBatch();
    cond.set(nextCond);
    shared.set(i);
    if (nextCond) {
      leftSrc.set(i);
    } else {
      rightSrc.set(i);
    }
    endBatch();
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
    _eff();
  }
}

/// Runs the normalized `alien_signals` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleTargetCli(
    AlienSignalsBenchmarkAdapter(),
    args,
    commandName: 'dart run ../targets/alien_signals_target.dart',
  );
}
