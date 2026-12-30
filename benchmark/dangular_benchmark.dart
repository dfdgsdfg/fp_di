import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dangular_fp_di/dangular_fp_di.dart';
import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';

const _sentinel = 'DANGULAR_BENCH_TEMPORAL_SPEC_SENTINEL_6C_20261206';

Future<void> main(List<String> args) async {
  final parsed = _parseArgs(args);
  if (parsed == null) {
    exitCode = 64;
    return;
  }
  final (:quick, :json, :artifactDir) = parsed;
  final n = quick ? 2000 : 100000;
  final diCycles = quick ? 30 : 1000;
  final aotN = quick ? 20000 : 1000000;
  final root = File.fromUri(Platform.script).absolute.parent.parent;
  stderr.writeln('Running dangular benchmarks (${quick ? 'quick' : 'full'})');

  final pathSetup = _preparePaths(n);
  const runner = BenchmarkRunner(defaultSamples: 1, defaultWarmupSamples: 0);
  final suite = await runner.runSuite(
    'dangular_benchmark',
    [
      BenchmarkCase.sync(
        name: 'fpPathThroughput',
        operations: n,
        warmup: pathSetup.warmup,
        body: pathSetup.run,
      ),
      BenchmarkCase.custom(
        name: 'stateMachineDispatch',
        operations: n,
        run: () async {
          final sw = Stopwatch()..start();
          final metrics = await _dispatch(n);
          sw.stop();
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'stateMachineDispatch',
            operations: n,
            sampleElapsedMs: [sw.elapsedMicroseconds / 1000.0],
            metrics: metrics,
          );
        },
      ),
      BenchmarkCase.custom(
        name: 'viewModelChannels',
        operations: n,
        run: () async {
          final metrics = await _channels(n);
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'viewModelChannels',
            operations: n,
            sampleElapsedMs: [(metrics['elapsedMs']! as num).toDouble()],
            metrics: metrics,
          );
        },
      ),
      BenchmarkCase.async(
        name: 'fpDiLifecycle',
        operations: diCycles,
        body: () => _lifecycle(diCycles),
        metrics: () => {'cycles': diCycles},
      ),
      BenchmarkCase.custom(
        name: 'temporalAotZeroCost',
        operations: aotN,
        run: () async {
          final metrics = await _aot(root, aotN);
          final elapsedMs = (metrics['temporalMs']! as num).toDouble();
          return BenchmarkCaseResult.fromElapsedMs(
            name: 'temporalAotZeroCost',
            operations: aotN,
            sampleElapsedMs: [elapsedMs],
            metrics: metrics,
          );
        },
      ),
    ],
    quick: quick,
    artifactDir: artifactDir,
  );

  final pathResult = suite.caseByName('fpPathThroughput');
  final diResult = suite.caseByName('fpDiLifecycle');

  final report = <String, Object?>{
    'quick': quick,
    'timestampUtc': suite.completedAt.toIso8601String(),
    'dartVersion': Platform.version,
    'fpPathThroughput': {
      'iterations': n,
      'elapsedMs': pathResult.elapsedMs.median,
      'opsPerSec': pathResult.opsPerSec,
      'usPerOp': pathResult.usPerOp,
    },
    'stateMachineDispatch': suite.caseByName('stateMachineDispatch').metrics,
    'viewModelChannels': suite.caseByName('viewModelChannels').metrics,
    'fpDiLifecycle': {
      'cycles': diCycles,
      'elapsedMs': diResult.elapsedMs.median,
      'cyclesPerSec': diResult.opsPerSec,
    },
    'temporalAotZeroCost': suite.caseByName('temporalAotZeroCost').metrics,
    'totalElapsedMs': suite.totalElapsedMs,
    'benchmarks': suite.toJson(),
  };

  if (json) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } else {
    stdout.write(suite.formatTable());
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
          'Usage: dart run benchmark/dangular_benchmark.dart '
          '[--quick] [--json] [--artifact-dir PATH]',
        );
        return null;
      }
      artifactDir = args[++i];
    } else {
      stderr.writeln(
        'Usage: dart run benchmark/dangular_benchmark.dart '
        '[--quick] [--json] [--artifact-dir PATH]',
      );
      return null;
    }
  }
  return (quick: quick, json: json, artifactDir: artifactDir);
}

final class _PathSetup {
  _PathSetup(this.n, this.step);
  final int n;
  final void Function(int i) step;
  void warmup() {
    for (var i = 0; i < 200; i++) {
      step(i);
    }
  }

  void run() {
    for (var i = 0; i < n; i++) {
      step(i);
    }
  }
}

_PathSetup _preparePaths(int n) {
  const name = PathParam<String>(name: 'name', codec: PathCodecs.string);
  final primary = PatternPath.root.literal('items').param(name).withAliases([
    PatternPath.root.literal('legacy').param(name),
  ]);
  final parser = PatternPathParser([primary]);
  const values = ['ordinary', 'a/b?c#d%+ space', '한글 🦊'];
  void step(int i) {
    final value = values[i % values.length];
    final bound = primary.toCanonical(value);
    final uri = i.isEven
        ? bound.toUri()
        : Uri(pathSegments: ['', 'legacy', value]);
    final parsed = parser.toCanonicalPath(uri);
    if (parsed == null ||
        parsed.match(primary)?.params != value ||
        parsed != bound) {
      throw StateError('Path round trip failed: $uri');
    }
  }

  return _PathSetup(n, step);
}

double _rate(int count, Stopwatch watch) =>
    count *
    1000000 /
    (watch.elapsedMicroseconds == 0 ? 1 : watch.elapsedMicroseconds);

Map<String, Object?> _metrics(int n, Stopwatch watch) => {
  'iterations': n,
  'elapsedMs': watch.elapsedMicroseconds / 1000,
  'opsPerSec': _rate(n, watch),
  'usPerOp': watch.elapsedMicroseconds / n,
};

final class _Emit extends Command<int, int> {
  _Emit(this.policy, {this.asynchronous = false});
  @override
  final CommandPolicy policy;
  final bool asynchronous;
  @override
  Type get eventType => int;
  @override
  FutureOr<void> execute(CommandContext<int, int> context) {
    if (asynchronous) return _later(context);
    context.emit(context.event);
  }

  Future<void> _later(CommandContext<int, int> context) async {
    await Future<void>.value();
    context.emit(context.event);
  }
}

final class _Machine extends CommandStateMachine<int, int> {
  _Machine(this.command) : super(initialState: 0) {
    on(command);
  }
  final Command<int, int> command;
  @override
  void onError(Object error, StackTrace stackTrace) =>
      Error.throwWithStackTrace(error, stackTrace);
}

Future<Map<String, Object?>> _dispatch(int n) async {
  final emitter = StateEmitter<int>(initialState: 0);
  var observed = 0;
  final detach = emitter.listen((value) => observed = value);
  for (var i = 0; i < 200; i++) {
    emitter.emit(i);
  }
  final watch = Stopwatch()..start();
  for (var i = 1; i <= n; i++) {
    emitter.emit(i);
  }
  watch.stop();
  if (observed != n) throw StateError('StateEmitter dropped emissions');
  final result = <String, Object?>{
    'iterations': n,
    'stateEmitterOpsPerSec': _rate(n, watch),
  };
  detach();
  emitter.close();
  for (final entry in <String, CommandPolicy>{
    'inline': const CommandPolicy.inline(),
    'sequential': const CommandPolicy.sequential(),
    'restartable': const CommandPolicy.restartable(),
  }.entries) {
    final async = entry.key != 'inline';
    final machine = _Machine(_Emit(entry.value, asynchronous: async));
    await machine.init();
    try {
      for (var i = 0; i < 200; i++) {
        await machine.addCompletable(i);
      }
      watch.reset();
      watch.start();
      if (async) {
        // Burst dispatch exercises queueing and restart cancellation.
        await Future.wait([
          for (var i = 1; i <= n; i++) machine.addCompletable(i),
        ]);
      } else {
        for (var i = 1; i <= n; i++) {
          machine.add(i);
        }
      }
      watch.stop();
      if (machine.state.value != n) {
        throw StateError('${entry.key} did not settle');
      }
      result['${entry.key}OpsPerSec'] = _rate(n, watch);
    } finally {
      await machine.dispose();
    }
  }
  return result;
}

final class _ChannelCommand extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) {
    final host = context.capability<_ChannelHost>()!;
    host.transition.emit(TemporalTransitionStatus.busy);
    context.emit(context.event);
    host.notifications.add(context.event);
    host.transition.emit(TemporalTransitionStatus.idle);
  }
}

final class _ChannelHost extends CommandStateMachine<int, int> {
  _ChannelHost() : super(initialState: 0) {
    registerCapability<_ChannelHost>(this);
    registerDisposer(transition.close);
    registerDisposer(notifications.close);
    on(_ChannelCommand());
  }

  final SeededStateEmitter<TemporalTransitionStatus> transition =
      SeededStateEmitter<TemporalTransitionStatus>(
        initialState: TemporalTransitionStatus.init,
      );
  final StreamController<int> notifications = StreamController<int>.broadcast();
}

Future<Map<String, Object?>> _channels(int n) async {
  final vm = _ChannelHost();
  await vm.init();
  var states = 0;
  var transitions = 0;
  var notifications = 0;
  final stateOff = vm.state.listen((_) => states++);
  final transitionOff = vm.transition.listen((_) => transitions++);
  final drained = Completer<void>();
  final subscription = vm.notifications.stream.listen((_) {
    if (++notifications == n) drained.complete();
  });
  final watch = Stopwatch()..start();
  try {
    for (var i = 1; i <= n; i++) {
      vm.add(i);
    }
    await drained.future;
    watch.stop();
    if (states != n || transitions != n * 2 || notifications != n) {
      throw StateError('ViewModel channel delivery mismatch');
    }
    return _metrics(n, watch);
  } finally {
    stateOff();
    transitionOff();
    await subscription.cancel();
    await vm.dispose();
  }
}

final class _Resource {}

final class _Managed extends CommandStateMachine<int, int> {
  _Managed(CancelToken token, this.disposal)
    : super(initialState: 0, parentCancelToken: token);
  final List<String> disposal;
  @override
  void onDispose() => disposal.add('machine');
}

Future<Map<String, Object?>> _lifecycle(int cycles) async {
  final watch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    final disposal = <String>[];
    final scope = Scope(
      module: Module(
        components: [
          Component<_Resource>(
            dependency: Dependency(
              create: _Resource.new,
              dispose: (_) => disposal.add('resource'),
            ),
          ),
          stateMachineComponent<_Managed>(
            dependency: (
              Dependency.require<_Resource>(),
              Dependency.cancellation(),
            ).zip.mapN((_, token) => _Managed(token, disposal)),
          ),
        ],
      ),
    );
    await scope.initialize();
    final machine = scope.get<_Managed>();
    if (!machine.isInitialized || machine.cancelToken.isCancelled) {
      throw StateError('Scope activation failed');
    }
    await scope.dispose();
    if (!machine.isDisposed ||
        !machine.cancelToken.isCancelled ||
        disposal.join(',') != 'machine,resource') {
      throw StateError(
        'Scope disposal order or cancellation failed: $disposal',
      );
    }
  }
  watch.stop();
  return {
    'cycles': cycles,
    'elapsedMs': watch.elapsedMicroseconds / 1000,
    'cyclesPerSec': _rate(cycles, watch),
  };
}

String _aotSource(bool temporal, int iterations) =>
    '''
import 'dart:convert';
import 'package:dangular_state_machine/dangular_state_machine.dart';
${temporal ? "import 'package:dangular_state_machine/temporal.dart';" : ''}
final class Step extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}
final class Vm extends CommandStateMachine<int, int>${temporal ? ' implements StateMachineTemporalSpecifiable<int, Never, int, Never, Never>' : ''} {
  Vm() : super(initialState: 0) {
    on(Step());
  }
  ${temporal ? """
  @override
  StateMachineTemporalSpec<int, int> get temporalSpec =>
      StateMachineTemporalSpec<int, int>.invariant(
        '$_sentinel',
        holds: (s) => !s.hasState || s.state! >= 0,
        debugLabel: '$_sentinel',
      );
  """ : ''}
  @pragma('vm:never-inline')
  void step(int i) => add(i);
}
Future<void> main() async {
  final vm = Vm();
  await vm.init();
  var checksum = 0;
  final watch = Stopwatch()..start();
  for (var i = 1; i <= $iterations; i++) {
    vm.step(i);
    checksum = (checksum * 31 + vm.state.value) & 0x3fffffff;
  }
  watch.stop();
  print(jsonEncode({'us': watch.elapsedMicroseconds, 'checksum': checksum}));
  await vm.dispose();
}
''';

Future<Map<String, Object?>> _aot(Directory root, int n) async {
  stderr.writeln('Compiling baseline and temporal AOT executables');
  final temp = await Directory.systemTemp.createTemp('dangular_benchmark_');
  try {
    Future<File> compile(String name, bool temporal) async {
      final source = File('${temp.path}/$name.dart');
      final binary = File('${temp.path}/$name.exe');
      await source.writeAsString(_aotSource(temporal, n));
      final result = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        '--packages=${root.path}/.dart_tool/package_config.json',
        source.path,
        '-o',
        binary.path,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'AOT compilation failed: ${result.stdout}\n${result.stderr}',
        );
      }
      return binary;
    }

    final baseline = await compile('baseline', false);
    final temporal = await compile('temporal', true);
    Future<({double ms, int checksum})> run(File file) async {
      double? best;
      int? checksum;
      for (var i = 0; i < 3; i++) {
        final result = await Process.run(file.path, []);
        if (result.exitCode != 0) {
          throw StateError('AOT execution failed: ${result.stderr}');
        }
        final data =
            jsonDecode(result.stdout as String) as Map<String, dynamic>;
        final ms = (data['us'] as num) / 1000;
        if (best == null || ms < best) best = ms;
        final current = data['checksum'] as int;
        if (checksum != null && checksum != current) {
          throw StateError('Unstable AOT checksum');
        }
        checksum = current;
      }
      return (ms: best!, checksum: checksum!);
    }

    final baseRun = await run(baseline);
    final temporalRun = await run(temporal);
    if (baseRun.checksum != temporalRun.checksum) {
      throw StateError('AOT checksum mismatch');
    }
    final bytes = await temporal.readAsBytes();
    final stripped = !latin1.decode(bytes).contains(_sentinel);
    if (!stripped) {
      throw StateError('Temporal spec sentinel survived release AOT');
    }
    final baselineBytes = await baseline.length();
    return {
      'baselineBytes': baselineBytes,
      'temporalBytes': bytes.length,
      'byteDelta': bytes.length - baselineBytes,
      'baselineMs': baseRun.ms,
      'temporalMs': temporalRun.ms,
      'sentinelStripped': stripped,
    };
  } finally {
    await temp.delete(recursive: true);
  }
}
