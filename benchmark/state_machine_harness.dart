import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Shared immutable state used by state machine benchmark targets.
final class SmBenchState {
  /// Primary slice updated in dispatch and alternating selector workloads.
  final int a;

  /// Secondary slice updated on even steps or holding sub-event indices.
  final int b;

  /// Monotonic transition counter tracked across a sample.
  final int version;

  /// Creates an [SmBenchState].
  const SmBenchState({this.a = 0, this.b = 0, this.version = 0});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SmBenchState &&
          other.a == a &&
          other.b == b &&
          other.version == version;

  @override
  int get hashCode => Object.hash(a, b, version);
}

/// Deterministic oracle expectation for a state machine benchmark case.
final class StateMachineWorkloadExpectation {
  /// Expected listener notification count for one timed sample.
  final int expectedCount;

  /// Whether [expectedCount] (`count`) must match strictly.
  final bool strictCount;

  /// Expected masked checksum across the sample when non-null.
  final int? expectedChecksum;

  /// Expected final value reported for oracle validation.
  final int? expectedFinalValue;

  /// Expected stale emissions allowed (always `0`).
  final int expectedStaleEmits;

  /// Creates a [StateMachineWorkloadExpectation].
  const StateMachineWorkloadExpectation({
    required this.expectedCount,
    this.strictCount = true,
    this.expectedChecksum,
    this.expectedFinalValue,
    this.expectedStaleEmits = 0,
  });
}

/// Canonical workload configuration and oracles shared across state machine
/// benchmark targets.
final class StateMachineWorkloadConfig {
  /// Whether quick mode operation counts are active.
  final bool quick;

  /// Operation count per timed sample keyed by canonical workload name.
  final Map<String, int> operationsByCase;

  /// Oracle expectations keyed by canonical workload name.
  final Map<String, StateMachineWorkloadExpectation> expectations;

  const StateMachineWorkloadConfig._({
    required this.quick,
    required this.operationsByCase,
    required this.expectations,
  });

  /// Canonical ordered list of state machine workload names.
  static const List<String> workloadOrder = <String>[
    'syncDispatch',
    'sequentialAsync',
    'restartableBurst',
    'droppableBurst',
    'selectorFanOut32',
    'lifecycleChurn',
  ];

  /// Builds canonical workload counts and exact precomputed oracles.
  factory StateMachineWorkloadConfig({required bool quick}) {
    final ops = <String, int>{
      'syncDispatch': quick ? 5000 : 100000,
      'sequentialAsync': quick ? 200 : 2000,
      'restartableBurst': quick ? 100 : 1000,
      'droppableBurst': quick ? 100 : 1000,
      'selectorFanOut32': quick ? 500 : 5000,
      'lifecycleChurn': quick ? 100 : 1000,
    };

    final expectations = <String, StateMachineWorkloadExpectation>{
      'syncDispatch': _expectSeries(ops['syncDispatch']!),
      'sequentialAsync': _expectSeries(ops['sequentialAsync']!),
      'restartableBurst': _expectSeries(ops['restartableBurst']!),
      'droppableBurst': _expectSeries(ops['droppableBurst']!),
      'selectorFanOut32': _expectFanOut32(ops['selectorFanOut32']!),
      'lifecycleChurn': StateMachineWorkloadExpectation(
        expectedCount: ops['lifecycleChurn']! * 3,
        expectedFinalValue: ops['lifecycleChurn']! * 3,
        expectedChecksum: _expectLifecycleChecksum(ops['lifecycleChurn']!),
      ),
    };

    return StateMachineWorkloadConfig._(
      quick: quick,
      operationsByCase: Map<String, int>.unmodifiable(ops),
      expectations: Map<String, StateMachineWorkloadExpectation>.unmodifiable(
        expectations,
      ),
    );
  }

  /// Returns configured operation count for [caseName].
  int opsFor(String caseName) =>
      operationsByCase[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  /// Returns oracle expectation for [caseName].
  StateMachineWorkloadExpectation expectedFor(String caseName) =>
      expectations[caseName] ??
      (throw ArgumentError.value(caseName, 'caseName', 'Unknown workload'));

  static StateMachineWorkloadExpectation _expectSeries(int ops) {
    var acc = 0;
    for (var i = 1; i <= ops; i++) {
      acc = (acc + i) & 0x3fffffff;
    }
    return StateMachineWorkloadExpectation(
      expectedCount: ops,
      expectedChecksum: acc,
      expectedFinalValue: ops,
    );
  }

  static StateMachineWorkloadExpectation _expectFanOut32(int ops) {
    var acc = 0;
    var a = 0;
    var b = 0;
    for (var i = 1; i <= ops; i++) {
      if (i.isOdd) {
        a = (i + 1) ~/ 2;
        for (var k = 0; k < 16; k++) {
          acc = (acc + a + k) & 0x3fffffff;
        }
      } else {
        b = i ~/ 2;
        for (var k = 0; k < 16; k++) {
          acc = (acc + b + k) & 0x3fffffff;
        }
      }
    }
    return StateMachineWorkloadExpectation(
      expectedCount: ops * 16,
      expectedChecksum: acc,
      expectedFinalValue: a + b,
    );
  }

  static int _expectLifecycleChecksum(int ops) {
    var acc = 0;
    for (var i = 0; i < ops; i++) {
      acc = (acc + 6) & 0x3fffffff;
    }
    return acc;
  }
}

/// Adapter contract implemented by each state machine benchmark target.
abstract interface class StateMachineBenchmarkAdapter {
  /// Stable identifier used for artifacts, diffs, and CLI filtering.
  String get targetId;

  /// Human-readable target label.
  String get displayName;

  /// Package version string resolved for this benchmark target.
  String get version;

  /// Builds the canonical 6 [BenchmarkCase] workloads for [config].
  List<BenchmarkCase> buildCases(StateMachineWorkloadConfig config);
}

/// Normalized harness executing a [StateMachineBenchmarkAdapter] via
/// [BenchmarkRunner] and verifying exact oracle expectations.
final class StateMachineBenchmarkHarness {
  /// Creates a [StateMachineBenchmarkHarness].
  const StateMachineBenchmarkHarness();

  /// Executes [adapter] with normalized settings and verifies all oracles.
  Future<BenchmarkSuiteReport> runAdapter(
    StateMachineBenchmarkAdapter adapter, {
    bool quick = false,
    int samples = 5,
    int warmupSamples = 2,
    String? artifactDir,
  }) async {
    final config = StateMachineWorkloadConfig(quick: quick);
    final runner = BenchmarkRunner(
      defaultSamples: samples,
      defaultWarmupSamples: warmupSamples,
    );
    final suite = await runner.runSuite(
      'sm_${adapter.targetId}',
      adapter.buildCases(config),
      quick: quick,
      seed: 0x736d626d,
      metadata: <String, Object?>{
        'targetId': adapter.targetId,
        'displayName': adapter.displayName,
        'version': adapter.version,
      },
      artifactDir: artifactDir,
    );

    for (final result in suite.results) {
      final expected = config.expectedFor(result.name);
      final metrics = result.metrics;
      final finalValue = metrics['finalValue'];
      if (expected.expectedFinalValue != null &&
          finalValue != expected.expectedFinalValue) {
        throw StateError(
          'Final value mismatch on ${adapter.targetId}.${result.name}: '
          'expected ${expected.expectedFinalValue}, got $finalValue',
        );
      }
      final staleEmits = metrics['staleEmits'] ?? 0;
      if (staleEmits != expected.expectedStaleEmits) {
        throw StateError(
          'Stale emission mismatch on ${adapter.targetId}.${result.name}: '
          'expected ${expected.expectedStaleEmits}, got $staleEmits',
        );
      }
      final count = metrics['count'];
      if (expected.strictCount && count != expected.expectedCount) {
        throw StateError(
          'Count mismatch on ${adapter.targetId}.${result.name}: '
          'expected ${expected.expectedCount}, got $count',
        );
      }
      if (expected.strictCount && expected.expectedChecksum != null) {
        final checksum = metrics['checksum'];
        if (checksum != expected.expectedChecksum) {
          throw StateError(
            'Checksum mismatch on ${adapter.targetId}.${result.name}: '
            'expected ${expected.expectedChecksum}, got $checksum',
          );
        }
      }
    }
    return suite;
  }
}

sealed class _DangularEvent {
  const _DangularEvent();
}

final class _SyncEv extends _DangularEvent {
  const _SyncEv(this.value);
  final int value;
}

final class _SeqEv extends _DangularEvent {
  const _SeqEv(this.version);
  final int version;
}

final class _BurstEv extends _DangularEvent {
  const _BurstEv(this.burst, this.sub);
  final int burst;
  final int sub;
}

final class _UpdateSliceEv extends _DangularEvent {
  const _UpdateSliceEv(this.value, {required this.updateA});
  final int value;
  final bool updateA;
}

final class _SyncCmd extends Command<SmBenchState, _SyncEv> {
  @override
  void execute(CommandContext<SmBenchState, _SyncEv> context) {
    final v = context.event.value;
    context.emit(SmBenchState(a: v, version: v));
  }
}

final class _SeqCmd extends Command<SmBenchState, _SeqEv> {
  @override
  CommandPolicy get policy => CommandPolicy.sequential();

  @override
  Future<void> execute(CommandContext<SmBenchState, _SeqEv> context) async {
    await Future<void>.value();
    if (context.cancelToken.isCancelled) return;
    final cur = context.currentState;
    context.emit(
      SmBenchState(a: cur.a + 1, b: cur.b, version: context.event.version),
    );
  }
}

final class _RestartableCmd extends Command<SmBenchState, _BurstEv> {
  @override
  CommandPolicy get policy => CommandPolicy.restartable();

  @override
  Future<void> execute(CommandContext<SmBenchState, _BurstEv> context) async {
    await Future<void>.delayed(Duration.zero);
    if (context.cancelToken.isCancelled) return;
    final ev = context.event;
    context.emit(
      SmBenchState(
        a: ev.burst,
        b: ev.sub,
        version: context.currentState.version + 1,
      ),
    );
  }
}

final class _DroppableCmd extends Command<SmBenchState, _BurstEv> {
  @override
  CommandPolicy get policy => CommandPolicy.droppable();

  @override
  Future<void> execute(CommandContext<SmBenchState, _BurstEv> context) async {
    await Future<void>.delayed(Duration.zero);
    if (context.cancelToken.isCancelled) return;
    final ev = context.event;
    context.emit(
      SmBenchState(
        a: ev.burst,
        b: ev.sub,
        version: context.currentState.version + 1,
      ),
    );
  }
}

final class _SliceCmd extends Command<SmBenchState, _UpdateSliceEv> {
  @override
  void execute(CommandContext<SmBenchState, _UpdateSliceEv> context) {
    final cur = context.currentState;
    final ev = context.event;
    if (ev.updateA) {
      context.emit(
        SmBenchState(a: ev.value, b: cur.b, version: cur.version + 1),
      );
    } else {
      context.emit(
        SmBenchState(a: cur.a, b: ev.value, version: cur.version + 1),
      );
    }
  }
}

final class _BenchMachine
    extends CommandStateMachine<SmBenchState, _DangularEvent> {
  _BenchMachine({bool restartable = true})
    : super(initialState: const SmBenchState()) {
    on(_SyncCmd());
    on(_SeqCmd());
    on(restartable ? _RestartableCmd() : _DroppableCmd());
    on(_SliceCmd());
  }
}

/// Canonical [StateMachineBenchmarkAdapter] for workspace
/// `dangular_state_machine`.
final class DangularStateMachineBenchmarkAdapter
    implements StateMachineBenchmarkAdapter {
  /// Creates a [DangularStateMachineBenchmarkAdapter].
  DangularStateMachineBenchmarkAdapter({String? version})
    : version =
          version ??
          readSmPubspecVersion(
            '${findSmWorkspaceRoot().path}/packages/dangular_state_machine/pubspec.yaml',
          );

  @override
  String get targetId => 'dangular_state_machine';

  @override
  String get displayName => 'dangular_state_machine';

  @override
  final String version;

  @override
  List<BenchmarkCase> buildCases(StateMachineWorkloadConfig config) =>
      <BenchmarkCase>[
        _buildSyncDispatch(config.opsFor('syncDispatch')),
        _buildSequentialAsync(config.opsFor('sequentialAsync')),
        _buildBurstCase('restartableBurst', config.opsFor('restartableBurst')),
        _buildBurstCase('droppableBurst', config.opsFor('droppableBurst')),
        _buildSelectorFanOut32(config.opsFor('selectorFanOut32')),
        _buildLifecycleChurn(config.opsFor('lifecycleChurn')),
      ];

  BenchmarkCase _buildSyncDispatch(int ops) => BenchmarkCase.withSetup(
    name: 'syncDispatch',
    operations: ops,
    setup: () {
      final sm = _BenchMachine()..init();
      final state = _SmCounter();
      state.unlisten = sm.state.listen((s) {
        state.count++;
        state.checksum = (state.checksum + s.a) & 0x3fffffff;
      });
      return (sm: sm, counter: state);
    },
    warmup: (ctx) {
      for (var i = 1; i <= 32; i++) {
        ctx.sm.add(_SyncEv(i));
      }
      ctx.sm.add(const _SyncEv(0));
    },
    body: (ctx) {
      ctx.counter.reset();
      for (var i = 1; i <= ops; i++) {
        ctx.sm.add(_SyncEv(i));
      }
      ctx.counter.finalValue = ctx.sm.state.value.a;
    },
    metrics: (ctx) => ctx.counter.metrics,
    teardown: (ctx) async {
      ctx.counter.unlisten?.call();
      await ctx.sm.dispose();
    },
  );

  BenchmarkCase _buildSequentialAsync(int ops) => BenchmarkCase.withSetup(
    name: 'sequentialAsync',
    operations: ops,
    setup: () => _SmCounter(),
    warmup: (_) async {
      final m = _BenchMachine()..init();
      await m.addCompletable(const _SeqEv(1));
      await m.dispose();
    },
    body: (counter) async {
      final sm = _BenchMachine()..init();
      counter.reset();
      final unlisten = sm.state.listen((s) {
        counter.count++;
        counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
      });
      late Future<void> last;
      for (var i = 1; i <= ops; i++) {
        last = sm.addCompletable(_SeqEv(i));
      }
      await last;
      counter.finalValue = sm.state.value.a;
      unlisten();
      await sm.dispose();
    },
    metrics: (counter) => counter.metrics,
  );

  BenchmarkCase _buildBurstCase(String name, int ops) {
    final isRestartable = name == 'restartableBurst';
    final expectedSub = isRestartable ? 4 : 1;
    return BenchmarkCase.withSetup(
      name: name,
      operations: ops,
      setup: () => _SmCounter(),
      warmup: (counter) async {
        final m = _BenchMachine(restartable: isRestartable)..init();
        await m.addCompletable(const _BurstEv(1, 1));
        await m.dispose();
      },
      body: (counter) async {
        final sm = _BenchMachine(restartable: isRestartable)..init();
        counter.reset();
        final unlisten = sm.state.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
          if (s.b != expectedSub) counter.staleEmits++;
        });
        for (var burst = 1; burst <= ops; burst++) {
          final f1 = sm.addCompletable(_BurstEv(burst, 1));
          final f2 = sm.addCompletable(_BurstEv(burst, 2));
          final f3 = sm.addCompletable(_BurstEv(burst, 3));
          final f4 = sm.addCompletable(_BurstEv(burst, 4));
          await Future.wait(<Future<void>>[f1, f2, f3, f4]);
        }
        counter.finalValue = sm.state.value.a;
        unlisten();
        await sm.dispose();
      },
      metrics: (counter) => counter.metrics,
    );
  }

  BenchmarkCase _buildSelectorFanOut32(int ops) {
    final selectorsA = <StateSelector<SmBenchState?, int>>[
      for (var k = 0; k < 16; k++)
        StateSelector<SmBenchState?, int>(
          (sig) => sig.map((s) => (s?.a ?? 0) + k),
        ),
    ];
    final selectorsB = <StateSelector<SmBenchState?, int>>[
      for (var k = 0; k < 16; k++)
        StateSelector<SmBenchState?, int>(
          (sig) => sig.map((s) => (s?.b ?? 0) + k),
        ),
    ];
    return BenchmarkCase.withSetup(
      name: 'selectorFanOut32',
      operations: ops,
      setup: () => _SmCounter(),
      warmup: (_) async {
        final m = _BenchMachine()..init();
        m.add(const _UpdateSliceEv(1, updateA: true));
        m.add(const _UpdateSliceEv(1, updateA: false));
        await m.dispose();
      },
      body: (counter) async {
        final sm = _BenchMachine()..init();
        counter.reset();
        final unlistens = <void Function()>[];
        for (var k = 0; k < 16; k++) {
          final sigA = sm.state.selectBy(selectorsA[k]);
          void onA() {
            counter.count++;
            counter.checksum = (counter.checksum + sigA.value) & 0x3fffffff;
          }

          sigA.addListener(onA);
          unlistens.add(() => sigA.removeListener(onA));

          final sigB = sm.state.selectBy(selectorsB[k]);
          void onB() {
            counter.count++;
            counter.checksum = (counter.checksum + sigB.value) & 0x3fffffff;
          }

          sigB.addListener(onB);
          unlistens.add(() => sigB.removeListener(onB));
        }
        for (var i = 1; i <= ops; i++) {
          if (i.isOdd) {
            sm.add(_UpdateSliceEv((i + 1) ~/ 2, updateA: true));
          } else {
            sm.add(_UpdateSliceEv(i ~/ 2, updateA: false));
          }
        }
        final cur = sm.state.value;
        counter.finalValue = cur.a + cur.b;
        for (final u in unlistens) {
          u();
        }
        await sm.dispose();
      },
      metrics: (counter) => counter.metrics,
    );
  }

  BenchmarkCase _buildLifecycleChurn(int ops) => BenchmarkCase.withSetup(
    name: 'lifecycleChurn',
    operations: ops,
    setup: () => _SmCounter(),
    warmup: (_) async {
      final m = _BenchMachine()..init();
      m.add(const _SyncEv(1));
      await m.dispose();
    },
    body: (counter) async {
      counter.reset();
      var totalFinal = 0;
      for (var i = 0; i < ops; i++) {
        final sm = _BenchMachine()..init();
        final unlisten = sm.state.listen((s) {
          counter.count++;
          counter.checksum = (counter.checksum + s.a) & 0x3fffffff;
        });
        sm.add(const _SyncEv(1));
        sm.add(const _SyncEv(2));
        sm.add(const _SyncEv(3));
        totalFinal += sm.state.value.a;
        unlisten();
        await sm.dispose();
      }
      counter.finalValue = totalFinal;
    },
    metrics: (counter) => counter.metrics,
  );
}

final class _SmCounter {
  int count = 0;
  int checksum = 0;
  int finalValue = 0;
  int staleEmits = 0;
  void Function()? unlisten;

  void reset() {
    count = 0;
    checksum = 0;
    finalValue = 0;
    staleEmits = 0;
  }

  Map<String, Object?> get metrics => <String, Object?>{
    'count': count,
    'checksum': checksum,
    'finalValue': finalValue,
    'staleEmits': staleEmits,
  };
}

/// Walks upward from [Directory.current] to locate the repository root.
Directory findSmWorkspaceRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    final pkg = File(
      '${dir.path}/packages/dangular_state_machine/pubspec.yaml',
    );
    if (pubspec.existsSync() && pkg.existsSync()) return dir;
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
String readSmPubspecVersion(String pubspecPath) {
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
String readSmLockfileVersion(String lockfilePath, String packageName) {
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

/// Parsed CLI flags shared by `state_machine_harness.dart` and target scripts.
typedef SmAdapterCliArgs = ({
  bool quick,
  bool json,
  int samples,
  int warmupSamples,
  String? artifactDir,
});

/// Parses CLI flags for single-target execution. Returns `null` on invalid use.
SmAdapterCliArgs? parseSmAdapterArgs(
  List<String> args, {
  String commandName = 'dart run benchmark/state_machine_harness.dart',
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
Future<int> runSingleSmTargetCli(
  StateMachineBenchmarkAdapter adapter,
  List<String> args, {
  String commandName = 'dart run benchmark/state_machine_harness.dart',
}) async {
  final parsed = parseSmAdapterArgs(args, commandName: commandName);
  if (parsed == null) return 64;

  const harness = StateMachineBenchmarkHarness();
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
    'dartVersion': Platform.version,
    'suite': suite.toJson(),
  };

  if (parsed.json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(payload));
  } else {
    stdout.writeln('${adapter.displayName} (${adapter.version})');
    stdout.write(suite.formatTable());
  }
  return 0;
}

/// Runs the normalized `dangular_state_machine` benchmark suite directly.
Future<void> main(List<String> args) async {
  exitCode = await runSingleSmTargetCli(
    DangularStateMachineBenchmarkAdapter(),
    args,
  );
}
