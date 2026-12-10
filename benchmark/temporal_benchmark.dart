// Reproducible performance and release AOT zero-cost benchmarks for
// `temporal_prop` (V-T-VR-QL-003, R-UC-VR-QL-003).
//
// Usage (from the workspace root, after `flutter pub get`):
//
//   dart run benchmark/temporal_benchmark.dart [--quick] [--json]
//
// `--quick` scales every suite down for automated smoke testing.
// `--json` emits a single JSON document on stdout; progress goes to stderr.
//
// The debug suites need Dart asserts, because `TemporalRegistry` and
// `TemporalHostMixin` only monitor inside `assert(...)`. `dart run` disables
// asserts, so the script re-executes itself with `--enable-asserts` when
// they are off.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

const _sentinel = '__TEMPORAL_PROP_BENCH_SENTINEL_5f3a9c__';

Future<void> main(List<String> args) async {
  var assertsEnabled = false;
  assert(assertsEnabled = true);
  if (!assertsEnabled) {
    exit(await _reexecWithAsserts(args));
  }

  final parsed = _parseArgs(args);
  if (parsed == null) {
    exitCode = 64;
    return;
  }
  final (:quick, :json, :artifactDir) = parsed;

  final root = _findWorkspaceRoot();
  final debugSteps = quick ? 5000 : 50000;
  final debugWarmup = quick ? 1000 : 10000;
  final aotTransitions = quick ? 50000 : 200000;
  final mcTargets = quick ? const [1000, 5000] : const [1000, 10000, 50000];
  final pbtRuns = quick ? 20 : 100;
  final pbtMaxSteps = quick ? 15 : 25;

  late Map<String, Object?> debugMonitor;
  late Map<String, Object?> releaseAot;
  late List<Map<String, Object?>> modelChecker;
  late Map<String, Object?> pbt;

  const runner = BenchmarkRunner(defaultSamples: 1, defaultWarmupSamples: 0);
  final suite = await runner.runSuite(
    'temporal_prop_benchmark',
    [
      BenchmarkCase.custom(
        name: 'debugMonitor',
        operations: (debugSteps ~/ 4) * 4,
        run: () {
          debugMonitor = _benchDebugMonitor(
            steps: debugSteps,
            warmupSteps: debugWarmup,
          );
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'debugMonitor',
            operations: (debugMonitor['steps']! as num).toInt(),
            sampleElapsedMs: [(debugMonitor['elapsedMs']! as num).toDouble()],
            warmupSamples: 1,
            metrics: debugMonitor,
          );
        },
      ),
      BenchmarkCase.custom(
        name: 'releaseAot',
        operations: aotTransitions,
        run: () async {
          releaseAot = await _benchReleaseAot(
            root: root,
            transitions: aotTransitions,
          );
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'releaseAot',
            operations: aotTransitions,
            sampleElapsedMs: [(releaseAot['temporalMs']! as num).toDouble()],
            metrics: releaseAot,
          );
        },
      ),
      BenchmarkCase.custom(
        name: 'modelCheckerScaling',
        operations: mcTargets.last,
        run: () {
          modelChecker = [for (final n in mcTargets) _benchModelChecker(n)];
          final totalStates = modelChecker.fold<int>(
            0,
            (s, m) => s + (m['statesExplored']! as num).toInt(),
          );
          final totalMs = modelChecker.fold<double>(
            0.0,
            (s, m) => s + (m['elapsedMs']! as num).toDouble(),
          );
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'modelCheckerScaling',
            operations: totalStates,
            sampleElapsedMs: [totalMs],
            metrics: {'targets': mcTargets, 'results': modelChecker},
          );
        },
      ),
      BenchmarkCase.custom(
        name: 'pbtThroughput',
        operations: pbtRuns * pbtMaxSteps,
        run: () async {
          pbt = await _benchPbt(runs: pbtRuns, maxSteps: pbtMaxSteps);
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'pbtThroughput',
            operations: (pbt['totalSteps']! as num).toInt(),
            sampleElapsedMs: [(pbt['elapsedMs']! as num).toDouble()],
            metrics: pbt,
          );
        },
      ),
    ],
    quick: quick,
    seed: 20261205,
    artifactDir: artifactDir,
    onCaseStart: _progress,
  );

  final report = <String, Object?>{
    'timestampUtc': suite.completedAt.toIso8601String(),
    'quick': quick,
    'dartVersion': Platform.version,
    'assertsEnabled': assertsEnabled,
    'totalElapsedMs': suite.totalElapsedMs.round(),
    'debugMonitor': debugMonitor,
    'releaseAot': releaseAot,
    'modelCheckerScaling': modelChecker,
    'pbtThroughput': pbt,
    'benchmarks': suite.toJson(),
  };

  if (json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } else {
    stdout.write(_formatTable(report));
  }
}

({bool quick, bool json, String? artifactDir})? _parseArgs(List<String> args) {
  var quick = false;
  var json = false;
  String? artifactDir;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--quick') {
      quick = true;
    } else if (arg == '--json') {
      json = true;
    } else if (arg == '--artifact-dir') {
      if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
        stderr.writeln(
          'Usage: temporal_benchmark.dart [--quick] [--json] '
          '[--artifact-dir PATH]',
        );
        return null;
      }
      artifactDir = args[++i];
    } else {
      stderr.writeln('Unknown argument: $arg');
      stderr.writeln(
        'Usage: temporal_benchmark.dart [--quick] [--json] '
        '[--artifact-dir PATH]',
      );
      return null;
    }
  }
  return (quick: quick, json: json, artifactDir: artifactDir);
}

// ---------------------------------------------------------------------------
// Process helpers
// ---------------------------------------------------------------------------

Future<int> _reexecWithAsserts(List<String> args) async {
  final script = Platform.script.toFilePath();
  final root = _findWorkspaceRoot(start: File(script).parent);
  final process = await Process.start(Platform.resolvedExecutable, [
    '--enable-asserts',
    '--packages=${root.path}/.dart_tool/package_config.json',
    script,
    ...args,
  ], mode: ProcessStartMode.inheritStdio);
  return process.exitCode;
}

Directory _findWorkspaceRoot({Directory? start}) {
  var dir = (start ?? File(Platform.script.toFilePath()).parent).absolute;
  while (true) {
    if (File('${dir.path}/.dart_tool/package_config.json').existsSync() &&
        File('${dir.path}/pubspec.yaml').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Could not locate the workspace .dart_tool/package_config.json. '
        'Run `flutter pub get` first.',
      );
    }
    dir = parent;
  }
}

void _progress(String suite) => stderr.writeln('[temporal_benchmark] $suite');

double _round(double v, [int digits = 3]) =>
    double.parse(v.toStringAsFixed(digits));

double _perSec(int count, int elapsedUs) =>
    elapsedUs <= 0 ? count * 1e6 : _round(count * 1e6 / elapsedUs, 1);

// ---------------------------------------------------------------------------
// 1. debugMonitor: TemporalRegistry.attachSpec + record + TemporalMonitor
// ---------------------------------------------------------------------------

const _ringSize = 1000;

TemporalSpec<int, void, String, void, void> _debugSpec() => TemporalSpec.all([
  TemporalSpec.invariant(
    'stateInRange',
    holds: (s) => !s.hasState || (s.state! >= 0 && s.state! < _ringSize),
    label: '0 <= state < $_ringSize',
  ),
  TemporalSpec.transition(
    'stepByOne',
    (prev, next, _) => next == (prev + 1) % _ringSize,
    label: "state' == (state + 1) % $_ringSize",
  ),
  TemporalSpec.always(
    'progressAfterTick',
    (t) => t
        .prop((s) => s.hasState && s.state! > 0, label: 'state > 0')
        .implies(t.once((s) => s.event == 'tick', label: 'event == tick')),
  ),
  TemporalSpec.always(
    'changeWhileBusySinceTick',
    (t) => t
        .prop((s) => s.isStateTransition, label: 'stateTransition')
        .implies(
          t.since(
            t.prop((s) => s.status.isBusy, label: 'busy'),
            t.prop(
              (s) => s.kind == TemporalStepKind.event && s.event == 'tick',
              label: 'tickEvent',
            ),
          ),
        ),
  ),
  TemporalSpec.leadsTo(
    'busyResolves',
    trigger: (s) => s.status.isBusy,
    target: (s) => s.status.isIdle,
    triggerLabel: 'busy',
    targetLabel: 'idle',
    withinSteps: 4,
  ),
], debugLabel: 'BenchmarkDebugSpec');

final class _BenchHost {
  int state = 0;
}

/// Drives [steps] monitored steps through the registry. A 4-step cycle mixes
/// an event, two status changes, and one state transition.
int _driveDebugHost(_BenchHost host, int steps) {
  for (var i = 0; i < steps; i++) {
    switch (i & 3) {
      case 0:
        TemporalRegistry.record<int, void, String, void, void>(
          host,
          (m) => m.onEvent('tick'),
        );
      case 1:
        TemporalRegistry.record<int, void, String, void, void>(
          host,
          (m) => m.onTransitionStatus(TemporalTransitionStatus.busy),
        );
      case 2:
        host.state = (host.state + 1) % _ringSize;
        final next = host.state;
        TemporalRegistry.record<int, void, String, void, void>(
          host,
          (m) => m.onStateChange(next, event: 'tick'),
        );
      default:
        TemporalRegistry.record<int, void, String, void, void>(
          host,
          (m) => m.onTransitionStatus(TemporalTransitionStatus.idle),
        );
    }
  }
  return steps;
}

_BenchHost _attachDebugHost() {
  final host = _BenchHost();
  TemporalRegistry.attachSpec<int, void, String, void, void>(
    host,
    spec: _debugSpec,
    initialState: host.state,
  );
  return host;
}

Map<String, Object?> _benchDebugMonitor({
  required int steps,
  required int warmupSteps,
}) {
  final wasEnabled = TemporalRegistry.enabled;
  TemporalRegistry.enabled = true;
  try {
    // Round steps to whole 4-step cycles so every obligation closes.
    final measured = (steps ~/ 4) * 4;
    final warm = (warmupSteps ~/ 4) * 4;

    final warmHost = _attachDebugHost();
    _driveDebugHost(warmHost, warm);
    TemporalRegistry.record<int, void, String, void, void>(
      warmHost,
      (m) => m.onDispose(),
    );
    TemporalRegistry.detach(warmHost);

    final host = _attachDebugHost();
    final monitor = TemporalRegistry.monitorOf<int, void, String, void, void>(
      host,
    );
    if (monitor == null) {
      throw StateError(
        'TemporalRegistry did not attach a monitor (asserts off?)',
      );
    }
    final startIndex = monitor.currentStepIndex;

    final sw = Stopwatch()..start();
    _driveDebugHost(host, measured);
    sw.stop();

    final recorded = monitor.currentStepIndex - startIndex;
    if (recorded != measured) {
      throw StateError('Monitor recorded $recorded of $measured steps');
    }
    final coverage = monitor.coverage;
    final vacuous = [
      for (final c in coverage.values)
        if (!c.wasTriggered) c.propertyName,
    ];
    if (vacuous.isNotEmpty) {
      throw StateError('Vacuous debugMonitor properties: $vacuous');
    }
    TemporalRegistry.record<int, void, String, void, void>(
      host,
      (m) => m.onDispose(),
    );
    TemporalRegistry.detach(host);

    final us = sw.elapsedMicroseconds;
    return <String, Object?>{
      'steps': measured,
      'warmupSteps': warm,
      'properties': coverage.length,
      'elapsedMs': _round(us / 1000),
      'usPerStep': _round(us / measured, 4),
      'stepsPerSec': _perSec(measured, us),
    };
  } finally {
    TemporalRegistry.enabled = wasEnabled;
  }
}

// ---------------------------------------------------------------------------
// 2. releaseAot: dart compile exe, baseline VM vs TemporalHostMixin VM
// ---------------------------------------------------------------------------

/// Builds an AOT entrypoint. Both variants share the same VM logic and loop;
/// the temporal variant only adds the mixin, the spec, and record calls.
String _aotSource({required bool temporal, required int transitions}) {
  final import = temporal
      ? "import 'package:temporal_prop/temporal_prop.dart';\n"
      : '';
  final mixin = temporal
      ? ' with TemporalHostMixin<int, void, String, void, void>'
      : '';
  final init = temporal
      ? '    initTemporalMonitor(initialState: _value);\n'
      : '';
  final spec = temporal
      ? '''
  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.all(
        [
          TemporalSpec.invariant(
            '${_sentinel}_range',
            holds: (s) => !s.hasState || s.state! >= 0,
            label: '${_sentinel}_range',
          ),
          TemporalSpec.transition(
            '${_sentinel}_step',
            (prev, next, _) => next == prev + 1 || next == 0,
            label: '${_sentinel}_step',
          ),
          TemporalSpec.always(
            '${_sentinel}_once',
            (t) => t
                .prop((s) => s.hasState && s.state! > 0, label: '${_sentinel}_pos')
                .implies(t.once((s) => s.event == 'inc', label: '${_sentinel}_inc')),
          ),
          TemporalSpec.leadsTo(
            '${_sentinel}_busy',
            trigger: (s) => s.status.isBusy,
            target: (s) => s.status.isIdle,
            withinSteps: 4,
          ),
        ],
        debugLabel: '$_sentinel',
      );

'''
      : '';
  String rec(String call) =>
      temporal ? '    recordTemporal((m) => m.$call);\n' : '';

  return '''
// Generated by benchmark/temporal_benchmark.dart. Do not edit.
$import
final class BenchVM$mixin {
  int _value = 0;
  int _checksum = 0;

  BenchVM() {
$init  }

$spec  // Prevent asymmetric auto-inlining of this synthetic 2-line method caused
  // by pre-DCE Kernel node counts so baseline and temporal measure the same
  // compiled method body.
  @pragma('vm:never-inline')
  void step(int i) {
${rec("onEvent('inc')")}${rec('onTransitionStatus(TemporalTransitionStatus.busy)')}    _value = _value >= 1000000 ? 0 : _value + 1;
    _checksum = (_checksum * 31 + _value + i) & 0x3fffffff;
${rec("onStateChange(_value, event: 'inc')")}${rec('onTransitionStatus(TemporalTransitionStatus.idle)')}  }

  int get checksum => _checksum;
}

void main(List<String> args) {
  final n = args.isEmpty ? $transitions : int.parse(args.first);
  final vm = BenchVM();
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    vm.step(i);
  }
  sw.stop();
  print('\${sw.elapsedMicroseconds} \${vm.checksum}');
}
''';
}

Future<Map<String, Object?>> _benchReleaseAot({
  required Directory root,
  required int transitions,
}) async {
  final packages = '${root.path}/.dart_tool/package_config.json';
  final temp = await Directory.systemTemp.createTemp('temporal_prop_bench_');
  try {
    Future<File> compile(String name, bool temporal) async {
      final src = File('${temp.path}/$name.dart');
      final exe = File('${temp.path}/$name.exe');
      await src.writeAsString(
        _aotSource(temporal: temporal, transitions: transitions),
      );
      final result = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        '--packages=$packages',
        src.path,
        '-o',
        exe.path,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'dart compile exe failed for $name:\n'
          '${result.stdout}\n${result.stderr}',
        );
      }
      return exe;
    }

    final compileWatch = Stopwatch()..start();
    final exes = await Future.wait([
      compile('baseline', false),
      compile('temporal', true),
    ]);
    compileWatch.stop();
    final baselineExe = exes[0];
    final temporalExe = exes[1];

    // Run each binary several times and keep the fastest in-process loop time.
    Future<({double ms, String checksum})> run(File exe) async {
      double? best;
      String? checksum;
      for (var r = 0; r < 5; r++) {
        final result = await Process.run(exe.path, ['$transitions']);
        if (result.exitCode != 0) {
          throw StateError('${exe.path} failed: ${result.stderr}');
        }
        final parts = (result.stdout as String).trim().split(' ');
        final ms = int.parse(parts[0]) / 1000;
        if (best == null || ms < best) best = ms;
        checksum = parts[1];
      }
      return (ms: best!, checksum: checksum!);
    }

    final baseline = await run(baselineExe);
    final temporal = await run(temporalExe);
    if (baseline.checksum != temporal.checksum) {
      throw StateError(
        'Checksum mismatch: baseline=${baseline.checksum} '
        'temporal=${temporal.checksum}',
      );
    }

    final baselineBytes = await baselineExe.length();
    final temporalBytesList = await temporalExe.readAsBytes();
    final temporalBytes = temporalBytesList.length;
    final sentinelAbsent = !latin1
        .decode(temporalBytesList, allowInvalid: true)
        .contains(_sentinel);

    return <String, Object?>{
      'transitions': transitions,
      'baselineBytes': baselineBytes,
      'temporalBytes': temporalBytes,
      'byteDelta': temporalBytes - baselineBytes,
      'sentinelAbsent': sentinelAbsent,
      'baselineMs': _round(baseline.ms),
      'temporalMs': _round(temporal.ms),
      'baselineNsPerTransition': _round(baseline.ms * 1e6 / transitions),
      'temporalNsPerTransition': _round(temporal.ms * 1e6 / transitions),
      'compileMs': compileWatch.elapsedMilliseconds,
    };
  } finally {
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  }
}

// ---------------------------------------------------------------------------
// 3. modelCheckerScaling: BFS + Tarjan SCC + WF fairness
// ---------------------------------------------------------------------------

const _block = 100;

/// Synthetic graph of [n] integer states split into blocks of [_block].
/// Each block start is an initial state, which keeps BFS depth below
/// [_block] and the `!target` region (and so Tarjan recursion) shallow.
TemporalModel<int> _syntheticModel(int n) {
  final blocks = n ~/ _block;
  return TemporalModel<int>(
    name: 'synthetic_$n',
    initialStates: [for (var b = 0; b < blocks; b++) b * _block],
    actions: [
      ModelAction<int>.deterministic(
        name: 'advance',
        step: (s) => s % _block == _block - 1 ? s - (_block - 1) : s + 1,
      ),
      ModelAction<int>.deterministic(
        name: 'jump',
        guard: (s) => s % 10 == 5,
        step: (s) => ((s ~/ _block + 1) % blocks) * _block,
      ),
      ModelAction<int>.deterministic(
        name: 'reset',
        guard: (s) => s % _block > 50,
        step: (s) => s - s % _block,
      ),
      // Non-fair self-loop inside `!target` so Tarjan SCC forms non-trivial
      // SCCs in every block that Emerson-Lei WF(advance) must prune.
      ModelAction<int>.deterministic(
        name: 'spin',
        guard: (s) => s % _block != 0 && s % 10 == 3,
        step: (s) => s,
      ),
    ],
    fairness: [FairnessConstraint.weakFair('advance')],
    invariants: [
      TemporalProperty.always<int>(
        'inRange',
        prop<int>((s) => s >= 0 && s < n, label: '0 <= s < $n'),
      ),
    ],
    transitions: [
      TemporalProperty.transition<ModelStepContext<int>>(
        'stepOrBlockStart',
        prop<ModelStepContext<int>>(
          (c) =>
              c.state == c.prevState ||
              c.state == c.prevState + 1 ||
              c.state % _block == 0,
          label: "s' == s || s' == s + 1 || s' % $_block == 0",
        ),
      ),
    ],
    liveness: [
      TemporalProperty.leadsTo<int>(
        'reachesBlockStart',
        prop<int>((s) => s % _block == 1, label: 's % $_block == 1'),
        prop<int>((s) => s % _block == 0, label: 's % $_block == 0'),
      ),
    ],
  );
}

Map<String, Object?> _benchModelChecker(int n) {
  final model = _syntheticModel(n);
  final checker = ModelChecker(maxStates: n + 1, maxDepth: _block * 2);
  final sw = Stopwatch()..start();
  final result = checker.verify(model);
  sw.stop();
  final passed =
      result.passed && !result.truncated && result.statesExplored == n;
  if (!passed) {
    stderr.writeln(result.formatReport());
  }
  final us = sw.elapsedMicroseconds;
  return <String, Object?>{
    'targetStates': n,
    'statesExplored': result.statesExplored,
    'transitionsExplored': result.transitionsExplored,
    'maxDepthReached': result.maxDepthReached,
    'truncated': result.truncated,
    'elapsedMs': _round(us / 1000),
    'statesPerSec': _perSec(result.statesExplored, us),
    'passed': passed,
  };
}

// ---------------------------------------------------------------------------
// 4. pbtThroughput: temporalPropertyTest + AsyncFuzzController
// ---------------------------------------------------------------------------

final class _PbtVM with TemporalHostMixin<int, void, String, void, void> {
  final AsyncFuzzController fuzz;
  int _value = 0;
  bool _busy = false;

  _PbtVM(this.fuzz) {
    initTemporalMonitor(initialState: _value);
  }

  @override
  TemporalSpec<int, void, String, void, void> get temporalSpec =>
      TemporalSpec.all([
        TemporalSpec.invariant(
          'nonNegative',
          holds: (s) => !s.hasState || s.state! >= 0,
          label: 'state >= 0',
        ),
        TemporalSpec.transition(
          'monotonic',
          (prev, next, _) => next >= prev,
          label: "state' >= state",
        ),
        TemporalSpec.always(
          'changeAfterEvent',
          (t) => t
              .prop((s) => s.isStateTransition, label: 'stateTransition')
              .implies(
                t.onceExpr(
                  t.prop(
                    (s) => s.kind == TemporalStepKind.event,
                    label: 'event',
                  ),
                ),
              ),
        ),
        TemporalSpec.leadsTo(
          'busyResolves',
          trigger: (s) => s.status.isBusy,
          target: (s) => s.status.isIdle || s.status.isFailure,
          triggerLabel: 'busy',
          targetLabel: 'idle || failure',
        ),
      ], debugLabel: 'PbtBenchVM');

  void noop() => recordTemporal((m) => m.onEvent('noop'));

  void increment() {
    recordTemporal((m) => m.onEvent('inc'));
    _value++;
    final v = _value;
    recordTemporal((m) => m.onStateChange(v, event: 'inc'));
  }

  Future<void> runAsyncJob() async {
    if (_busy) return;
    _busy = true;
    recordTemporal((m) => m.onEvent('job'));
    recordTemporal((m) => m.onTransitionStatus(TemporalTransitionStatus.busy));
    try {
      final delta = await fuzz.schedule<int>(
        'job',
        () => 2,
        onError: () => StateError('network'),
      );
      _value += delta;
      final v = _value;
      recordTemporal((m) => m.onStateChange(v, event: 'job'));
      _busy = false;
      recordTemporal(
        (m) => m.onTransitionStatus(TemporalTransitionStatus.idle),
      );
    } catch (err) {
      recordTemporal((m) => m.onFailure(err));
      _busy = false;
      recordTemporal(
        (m) => m.onTransitionStatus(TemporalTransitionStatus.failure),
      );
    }
  }

  void dispose() => disposeTemporalMonitor();
}

Future<Map<String, Object?>> _benchPbt({
  required int runs,
  required int maxSteps,
}) async {
  final sw = Stopwatch()..start();
  final report = await temporalPropertyTest<_PbtVM>(
    runs: runs,
    maxSteps: maxSteps,
    seed: 20261205,
    create: (_, fuzz) => _PbtVM(fuzz),
    actions: [
      PbtAction.sync('noop', (vm) => vm.noop()),
      PbtAction.sync('increment', (vm) => vm.increment(), weight: 2),
      PbtAction(
        name: 'runAsyncJob',
        weight: 2,
        run: (vm, _, _) {
          unawaited(vm.runAsyncJob());
        },
      ),
    ],
    dispose: (vm) => vm.dispose(),
    requireTriggered: const [
      'nonNegative',
      'monotonic',
      'changeAfterEvent',
      'busyResolves',
    ],
  );
  sw.stop();
  final us = sw.elapsedMicroseconds;
  return <String, Object?>{
    'runs': report.runsCompleted,
    'maxSteps': maxSteps,
    'totalSteps': report.totalSteps,
    'elapsedMs': _round(us / 1000),
    'stepsPerSec': _perSec(report.totalSteps, us),
  };
}

// ---------------------------------------------------------------------------
// Human-readable output
// ---------------------------------------------------------------------------

String _formatTable(Map<String, Object?> r) {
  final buf = StringBuffer()
    ..writeln(
      'temporal_prop benchmark (${r['quick'] == true ? 'quick' : 'full'})',
    )
    ..writeln('  ${r['timestampUtc']}  Dart ${r['dartVersion']}')
    ..writeln();

  String pad(Object? v, int w) => '$v'.padLeft(w);

  final d = r['debugMonitor']! as Map<String, Object?>;
  buf
    ..writeln('debugMonitor (TemporalRegistry + TemporalMonitor, asserts on)')
    ..writeln(
      '  steps=${d['steps']}  properties=${d['properties']}  '
      'elapsed=${d['elapsedMs']} ms  ${d['usPerStep']} us/step  '
      '${d['stepsPerSec']} steps/s',
    )
    ..writeln();

  final a = r['releaseAot']! as Map<String, Object?>;
  buf
    ..writeln('releaseAot (dart compile exe, ${a['transitions']} transitions)')
    ..writeln(
      '  ${'variant'.padRight(10)}${pad('bytes', 12)}${pad('loop ms', 10)}',
    )
    ..writeln(
      '  ${'baseline'.padRight(10)}${pad(a['baselineBytes'], 12)}'
      '${pad(a['baselineMs'], 10)}',
    )
    ..writeln(
      '  ${'temporal'.padRight(10)}${pad(a['temporalBytes'], 12)}'
      '${pad(a['temporalMs'], 10)}',
    )
    ..writeln(
      '  ns/transition: baseline=${a['baselineNsPerTransition']}  '
      'temporal=${a['temporalNsPerTransition']}',
    )
    ..writeln(
      '  byteDelta=${a['byteDelta']}  sentinelAbsent=${a['sentinelAbsent']}  '
      'compile=${a['compileMs']} ms',
    )
    ..writeln();

  buf
    ..writeln('modelCheckerScaling (BFS + Tarjan SCC + WF(advance))')
    ..writeln(
      '  ${pad('target', 8)}${pad('states', 9)}${pad('transitions', 13)}'
      '${pad('ms', 10)}${pad('states/s', 13)}${pad('passed', 8)}',
    );
  for (final m
      in (r['modelCheckerScaling']! as List).cast<Map<String, Object?>>()) {
    buf.writeln(
      '  ${pad(m['targetStates'], 8)}${pad(m['statesExplored'], 9)}'
      '${pad(m['transitionsExplored'], 13)}${pad(m['elapsedMs'], 10)}'
      '${pad(m['statesPerSec'], 13)}${pad(m['passed'], 8)}',
    );
  }
  buf.writeln();

  final p = r['pbtThroughput']! as Map<String, Object?>;
  buf
    ..writeln('pbtThroughput (temporalPropertyTest + AsyncFuzzController)')
    ..writeln(
      '  runs=${p['runs']} x maxSteps=${p['maxSteps']}  '
      'totalSteps=${p['totalSteps']}  elapsed=${p['elapsedMs']} ms  '
      '${p['stepsPerSec']} steps/s',
    )
    ..writeln()
    ..writeln('total ${r['totalElapsedMs']} ms');
  return buf.toString();
}
