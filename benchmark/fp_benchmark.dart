import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fp_di/fp_di.dart';
import 'package:fp_path/fp_path.dart';
import 'package:fp_signal/fp_signal.dart';
import 'package:temporal_prop/gen.dart';

Future<void> main(List<String> args) async {
  if (args.any((arg) => arg != '--quick' && arg != '--json')) {
    stderr.writeln(
      'Usage: dart run benchmark/fp_benchmark.dart [--quick] [--json]',
    );
    exitCode = 64;
    return;
  }
  final quick = args.contains('--quick');
  final total = Stopwatch()..start();
  stderr.writeln('Running fp_ benchmarks (${quick ? 'quick' : 'full'})');
  final report = <String, Object?>{
    'quick': quick,
    'timestampUtc': DateTime.now().toUtc().toIso8601String(),
    'dartVersion': Platform.version,
    'fpDiDagLifecycle': await _benchDiDag(quick ? 30 : 400),
    'fpSignalDagBatch': _benchSignalDag(quick ? 1000 : 40000),
    'fpPathMixedRoundTrip': _benchPathMixed(quick ? 2000 : 80000),
  };
  total.stop();
  report['totalElapsedMs'] = total.elapsedMicroseconds / 1000;

  if (args.contains('--json')) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } else {
    stdout.writeln('fp_ benchmark (${quick ? 'quick' : 'full'})');
    stdout.writeln(
      'Section                   Metric                     Value',
    );
    for (final entry in report.entries) {
      if (entry.value is! Map) continue;
      for (final metric in (entry.value! as Map).entries) {
        stdout.writeln(
          '${entry.key.padRight(26)}'
          '${metric.key.toString().padRight(27)}'
          '${metric.value}',
        );
      }
    }
    stdout.writeln('Total: ${report['totalElapsedMs']} ms');
  }
}

double _rate(int count, Stopwatch watch) =>
    count *
    1000000 /
    (watch.elapsedMicroseconds == 0 ? 1 : watch.elapsedMicroseconds);

Future<Map<String, Object?>> _benchDiDag(int cycles) async {
  // Setup only: build a 16-component shuffled acyclic DAG using Gen.
  const memberCount = 16;
  final rng = Random(0x667001);
  final keys = [
    for (var i = 0; i < memberCount; i++) DiKey<int>(name: 'node_$i'),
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

  for (var i = 0; i < 10; i++) {
    await runOne();
  }

  var checksum = 0;
  final watch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    checksum += await runOne();
  }
  watch.stop();

  return {
    'cycles': cycles,
    'componentsPerCycle': shuffled.length,
    'elapsedMs': watch.elapsedMicroseconds / 1000,
    'cyclesPerSec': _rate(cycles, watch),
    'usPerCycle': watch.elapsedMicroseconds / cycles,
    'checksum': checksum,
  };
}

Map<String, Object?> _benchSignalDag(int batches) {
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
  final sink = nodes.last;
  var checksum = 0;
  void onSink() => checksum = (checksum + sink.value) & 0x3fffffff;
  sink.addListener(onSink);

  for (var i = 0; i < 200; i++) {
    final row = pool[i & 255];
    SignalBatch.run(() {
      for (var r = 0; r < 4; r++) {
        roots[r].value = row[r];
      }
    });
  }
  checksum = 0;

  final watch = Stopwatch()..start();
  for (var i = 0; i < batches; i++) {
    final row = pool[i & 255];
    SignalBatch.run(() {
      for (var r = 0; r < 4; r++) {
        roots[r].value = row[r];
      }
    });
  }
  watch.stop();

  sink.removeListener(onSink);
  for (final r in roots) {
    r.dispose();
  }

  return {
    'batches': batches,
    'nodesInGraph': roots.length + nodes.length,
    'elapsedMs': watch.elapsedMicroseconds / 1000,
    'batchesPerSec': _rate(batches, watch),
    'usPerBatch': watch.elapsedMicroseconds / batches,
    'checksum': checksum,
  };
}

Map<String, Object?> _benchPathMixed(int iterations) {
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

  void runWarmup(int i) {
    if ((i & 7) == 0) {
      parser.toCanonicalPath(missUris[(i >> 3) & 63]);
    } else {
      final bound = validBindings[i & 255];
      parser.toCanonicalPath(bound.toUri());
    }
  }

  for (var i = 0; i < 200; i++) {
    runWarmup(i);
  }

  var matched = 0;
  var missed = 0;
  final watch = Stopwatch()..start();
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
  watch.stop();

  if (matched + missed != iterations) {
    throw StateError('Path benchmark invariant mismatch: $matched / $missed');
  }

  return {
    'iterations': iterations,
    'elapsedMs': watch.elapsedMicroseconds / 1000,
    'opsPerSec': _rate(iterations, watch),
    'usPerOp': watch.elapsedMicroseconds / iterations,
    'matched': matched,
    'missed': missed,
  };
}
