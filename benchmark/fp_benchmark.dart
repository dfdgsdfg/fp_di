import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fp_di/fp_di.dart';
import 'package:fp_path/fp_path.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/temporal_prop.dart';

Future<void> main(List<String> args) async {
  final parsed = _parseArgs(args);
  if (parsed == null) {
    exitCode = 64;
    return;
  }
  final (:quick, :json, :artifactDir) = parsed;
  final diCycles = quick ? 30 : 400;
  final signalBatches = quick ? 1000 : 40000;
  final pathIterations = quick ? 2000 : 80000;

  stderr.writeln('Running fp_ benchmarks (${quick ? 'quick' : 'full'})');

  // Each BenchmarkCase owns its setup, warmup, body, metrics, and teardown.
  const runner = BenchmarkRunner(defaultSamples: 3, defaultWarmupSamples: 1);
  final suite = await runner.runSuite(
    'fp_benchmark',
    [
      BenchmarkCase.withSetup<_DiDagSetup>(
        name: 'fpDiDagLifecycle',
        operations: diCycles,
        setup: () => _prepareDiDag(diCycles),
        warmup: (setup) async {
          for (var i = 0; i < 10; i++) {
            await setup.runOne();
          }
        },
        body: (setup) => setup.runCycles(),
        metrics: (setup) => {
          'cycles': diCycles,
          'componentsPerCycle': setup.componentsPerCycle,
          'checksum': setup.lastChecksum,
        },
      ),
      BenchmarkCase.withSetup<_SignalDagSetup>(
        name: 'fpSignalDagBatch',
        operations: signalBatches,
        setup: () => _prepareSignalDag(signalBatches),
        warmup: (setup) => setup.warmup(),
        body: (setup) => setup.runBatches(),
        teardown: (setup) => setup.dispose(),
        metrics: (setup) => {
          'batches': signalBatches,
          'nodesInGraph': setup.nodesInGraph,
          'checksum': setup.lastChecksum,
        },
      ),
      BenchmarkCase.withSetup<_PathMixedSetup>(
        name: 'fpPathMixedRoundTrip',
        operations: pathIterations,
        setup: () => _preparePathMixed(pathIterations),
        warmup: (setup) => setup.warmup(),
        body: (setup) => setup.runIterations(),
        metrics: (setup) => {
          'iterations': pathIterations,
          'matched': setup.lastMatched,
          'missed': setup.lastMissed,
        },
      ),
    ],
    quick: quick,
    seed: 0x667001,
    artifactDir: artifactDir,
  );

  final diResult = suite.caseByName('fpDiDagLifecycle');
  final signalResult = suite.caseByName('fpSignalDagBatch');
  final pathResult = suite.caseByName('fpPathMixedRoundTrip');

  final report = <String, Object?>{
    'quick': quick,
    'timestampUtc': suite.completedAt.toIso8601String(),
    'dartVersion': Platform.version,
    'fpDiDagLifecycle': {
      'cycles': diCycles,
      'componentsPerCycle': diResult.metrics['componentsPerCycle'],
      'elapsedMs': diResult.elapsedMs.median,
      'cyclesPerSec': diResult.opsPerSec,
      'usPerCycle': diResult.usPerOp,
      'checksum': diResult.metrics['checksum'],
    },
    'fpSignalDagBatch': {
      'batches': signalBatches,
      'nodesInGraph': signalResult.metrics['nodesInGraph'],
      'elapsedMs': signalResult.elapsedMs.median,
      'batchesPerSec': signalResult.opsPerSec,
      'usPerBatch': signalResult.usPerOp,
      'checksum': signalResult.metrics['checksum'],
    },
    'fpPathMixedRoundTrip': {
      'iterations': pathIterations,
      'elapsedMs': pathResult.elapsedMs.median,
      'opsPerSec': pathResult.opsPerSec,
      'usPerOp': pathResult.usPerOp,
      'matched': pathResult.metrics['matched'],
      'missed': pathResult.metrics['missed'],
    },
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
          'Usage: dart run benchmark/fp_benchmark.dart '
          '[--quick] [--json] [--artifact-dir PATH]',
        );
        return null;
      }
      artifactDir = args[++i];
    } else {
      stderr.writeln(
        'Usage: dart run benchmark/fp_benchmark.dart '
        '[--quick] [--json] [--artifact-dir PATH]',
      );
      return null;
    }
  }
  return (quick: quick, json: json, artifactDir: artifactDir);
}

final class _DiDagSetup {
  _DiDagSetup({
    required this.cycles,
    required this.componentsPerCycle,
    required this.runOne,
  });

  final int cycles;
  final int componentsPerCycle;
  final Future<int> Function() runOne;
  int lastChecksum = 0;

  Future<void> runCycles() async {
    var checksum = 0;
    for (var i = 0; i < cycles; i++) {
      checksum += await runOne();
    }
    lastChecksum = checksum;
  }
}

_DiDagSetup _prepareDiDag(int cycles) {
  // Setup only: build a 16-component shuffled acyclic DAG using Gen.
  const memberCount = 16;
  final rng = Random(0x667001);
  final keys = [
    for (var i = 0; i < memberCount; i++)
      TypedIdentityKey<int>.named('node_$i'),
  ];
  const tagSet = DiSetKey<int>(name: 'tags');
  final edgeGen = Gen.list<int>(
    Gen.integer(min: 0, max: memberCount - 1),
    minLength: 1,
    maxLength: 3,
  );
  final kindGen = Gen.integer(min: 0, max: 2);

  final ordered = <ComponentBase>[];
  for (var i = 0; i < memberCount; i++) {
    final key = keys[i];
    if (i == 0) {
      ordered.add(
        Component<int>(
          dependency: Dependency<int>(create: () => 1, dispose: (_) {}),
          key: key,
        ),
      );
      continue;
    }
    final rawDeps = edgeGen.generate(rng, size: 32).value;
    final predecessors = <int>{
      for (final d in rawDeps)
        if (d < i) d,
    }.toList();
    var dep = Dependency<int>(create: () => i + 1);
    for (final pred in predecessors) {
      final mode = kindGen.generate(rng, size: 16).value;
      if (mode == 0) {
        dep = (
          dep,
          Dependency.require<int>(key: keys[pred]),
        ).zip.map<int>((r) => r.$1 + r.$2);
      } else {
        dep = (
          dep,
          Dependency.maybe<int>(key: keys[pred]),
        ).zip.map<int>((r) => r.$1 + (r.$2 ?? 0));
      }
    }
    if (i == memberCount - 1) {
      dep = (
        dep,
        Dependency.requireSet<int>(key: tagSet),
      ).zip.map<int>((r) => r.$1 + r.$2.length);
    }
    dep = dep.map<int>((v) => v, dispose: (_) {});
    ordered.add(Component<int>(dependency: dep, key: key));
  }
  // Contribute two items into tagSet before the final reader.
  ordered.addAll([
    Component<int>.into(
      key: tagSet,
      dependency: Dependency<int>(create: () => 10, dispose: (_) {}),
    ),
    Component<int>.into(
      key: tagSet,
      dependency: Dependency<int>(create: () => 20, dispose: (_) {}),
    ),
  ]);
  final shuffled = List<ComponentBase>.of(ordered)..shuffle(rng);
  final module = Module(components: shuffled);

  Future<int> runOne() async {
    final scope = Scope(module: module);
    await scope.initialize();
    var sum = 0;
    for (final k in keys) {
      sum += scope.get<int>(key: k);
    }
    await scope.dispose();
    return sum;
  }

  return _DiDagSetup(
    cycles: cycles,
    componentsPerCycle: shuffled.length,
    runOne: runOne,
  );
}

final class _SignalDagSetup {
  _SignalDagSetup({
    required this.batches,
    required this.pool,
    required this.roots,
    required this.sink,
    required this.nodesInGraph,
  }) {
    _onSink = () => _checksum = (_checksum + sink.value) & 0x3fffffff;
    sink.addListener(_onSink);
  }

  final int batches;
  final List<List<int>> pool;
  final List<MutableSignal<int>> roots;
  final Signal<int> sink;
  final int nodesInGraph;
  late final void Function() _onSink;
  int _checksum = 0;
  int lastChecksum = 0;

  void warmup() {
    for (var i = 0; i < 200; i++) {
      final row = pool[i & 255];
      SignalBatch.run(() {
        for (var r = 0; r < 4; r++) {
          roots[r].value = row[r];
        }
      });
    }
    _checksum = 0;
  }

  void runBatches() {
    _checksum = 0;
    for (var i = 0; i < batches; i++) {
      final row = pool[i & 255];
      SignalBatch.run(() {
        for (var r = 0; r < 4; r++) {
          roots[r].value = row[r];
        }
      });
    }
    lastChecksum = _checksum;
  }

  void dispose() {
    sink.removeListener(_onSink);
    for (final r in roots) {
      r.dispose();
    }
  }
}

_SignalDagSetup _prepareSignalDag(int batches) {
  // Setup only: pre-generate 256 root update tuples using Gen.
  final rng = Random(0x667002);
  final tupleGen = Gen.list<int>(
    Gen.integer(min: -1000, max: 1000),
    minLength: 4,
    maxLength: 4,
  );
  final pool = List<List<int>>.generate(
    256,
    (_) => tupleGen.generate(rng, size: 48).value,
    growable: false,
  );

  final roots = [for (var i = 0; i < 4; i++) MutableSignal<int>(i)];
  final nodes = <Signal<int>>[for (final r in roots) r.map<int>((x) => x + 1)];
  // Add 12 derived layers pairing earlier nodes in a diamond topology.
  for (var i = 0; i < 12; i++) {
    final left = nodes[i % nodes.length];
    final right = nodes[(i + 2) % nodes.length];
    nodes.add((left, right).zip.mapN<int>((a, b) => (a * 3 + b) & 0x3fffffff));
  }
  return _SignalDagSetup(
    batches: batches,
    pool: pool,
    roots: roots,
    sink: nodes.last,
    nodesInGraph: roots.length + nodes.length,
  );
}

final class _PathMixedSetup {
  _PathMixedSetup({
    required this.iterations,
    required this.parser,
    required this.validBindings,
    required this.missUris,
  });

  final int iterations;
  final PatternPathParser parser;
  final List<CanonicalPath<Object?>> validBindings;
  final List<Uri> missUris;
  int lastMatched = 0;
  int lastMissed = 0;

  void warmup() {
    for (var i = 0; i < 200; i++) {
      if ((i & 7) == 0) {
        parser.toCanonicalPath(missUris[(i >> 3) & 63]);
      } else {
        final bound = validBindings[i & 255];
        parser.toCanonicalPath(bound.toUri());
      }
    }
  }

  void runIterations() {
    var matched = 0;
    var missed = 0;
    for (var i = 0; i < iterations; i++) {
      if ((i & 7) == 0) {
        if (parser.toCanonicalPath(missUris[(i >> 3) & 63]) == null) {
          missed++;
        }
      } else {
        final bound = validBindings[i & 255];
        final parsed = parser.toCanonicalPath(bound.toUri());
        if (parsed == bound) {
          matched++;
        }
      }
    }
    if (matched + missed != iterations) {
      throw StateError('Path benchmark invariant mismatch: $matched / $missed');
    }
    lastMatched = matched;
    lastMissed = missed;
  }
}

_PathMixedSetup _preparePathMixed(int iterations) {
  const slugParam = PathParam<String>(name: 'slug', codec: PathCodecs.string);
  const idParam = PathParam<int>(name: 'id', codec: PathCodecs.integer);
  const filterParam = OptionalQueryParam<String>(
    name: 'q',
    codec: PathCodecs.string,
  );

  final home = PatternPath.root.literal('home');
  final item = PatternPath.root
      .literal('items')
      .param(slugParam)
      .param(idParam)
      .withAliases([
        PatternPath.root.literal('legacy').param(slugParam).param(idParam),
      ]);
  final entity = PatternPath.root
      .literal('entities')
      .param(slugParam)
      .optionalQuery(filterParam);
  final uuidRoute = PatternPath.root.literal('uuids').param(slugParam);
  final parser = PatternPathParser([home, item, entity, uuidRoute]);

  // Setup only: pre-generate realistic valid bound paths and miss URIs.
  final rng = Random(0x667003);
  final slugGen = Gen.slug(minLength: 2, maxLength: 16);
  final idGen = Gen.integer(min: 1, max: 100000);
  final uuidGen = Gen.uuid();
  final missUriGen = Gen.uri();

  final validBindings = List<CanonicalPath<Object?>>.generate(256, (i) {
    return switch (i % 4) {
      0 => home.toCanonical(()),
      1 => item.toCanonical((
        slugGen.generate(rng, size: 32).value,
        idGen.generate(rng, size: 48).value,
      )),
      2 => entity.toCanonical((
        slugGen.generate(rng, size: 32).value,
        i.isEven ? slugGen.generate(rng, size: 24).value : null,
      )),
      _ => uuidRoute.toCanonical(uuidGen.generate(rng, size: 32).value),
    };
  }, growable: false);

  final missUris = List<Uri>.generate(64, (_) {
    final u = missUriGen.generate(rng, size: 48).value;
    return Uri(
      pathSegments: ['unknown', ...u.pathSegments],
      queryParameters: u.hasQuery ? u.queryParameters : null,
    );
  }, growable: false);

  return _PathMixedSetup(
    iterations: iterations,
    parser: parser,
    validBindings: validBindings,
    missUris: missUris,
  );
}
