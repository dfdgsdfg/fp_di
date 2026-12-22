// Head-to-head 1:1 performance benchmark comparing `fp_di` and `fp_di_fpdart`.
//
// Run:
//   dart run packages/fp_di_fpdart/benchmark/compare_benchmark.dart
//   dart run packages/fp_di_fpdart/benchmark/compare_benchmark.dart --quick --json
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fp_di/fp_di.dart' as core;
import 'package:fp_di_fpdart/fp_di_fpdart.dart' as fp;
import 'package:fpdart/fpdart.dart';
import 'package:temporal_prop/gen.dart';

Future<void> main(List<String> args) async {
  if (args.any((arg) => arg != '--quick' && arg != '--json')) {
    stderr.writeln(
      'Usage: dart run packages/fp_di_fpdart/benchmark/compare_benchmark.dart '
      '[--quick] [--json]',
    );
    exitCode = 64;
    return;
  }
  final quick = args.contains('--quick');
  final asJson = args.contains('--json');
  final total = Stopwatch()..start();

  final report = <String, Object?>{
    'quick': quick,
    'timestampUtc': DateTime.now().toUtc().toIso8601String(),
    'dartVersion': Platform.version,
    'dagLifecycle16': await _benchDagLifecycle16(quick ? 30 : 300),
    'chainScale500': await _benchChainScale500(quick ? 2 : 10),
    'hotLookup': await _benchHotLookup(quick ? 5000 : 100000),
    'reactiveReconcile': await _benchReactiveReconcile(quick ? 20 : 200),
  };

  total.stop();
  report['totalElapsedMs'] = total.elapsedMicroseconds / 1000.0;

  if (asJson) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
    return;
  }

  stdout.writeln(
    'fp_di vs fp_di_fpdart benchmark (${quick ? 'quick' : 'full'})',
  );
  stdout.writeln(
    '${'Workload'.padRight(22)}'
    '${'fp_di (ms)'.padRight(14)}'
    '${'fpdart (ms)'.padRight(14)}'
    '${'Ratio (fpdart/fp_di)'.padRight(22)}'
    'Checksum',
  );
  for (final key in const [
    'dagLifecycle16',
    'chainScale500',
    'hotLookup',
    'reactiveReconcile',
  ]) {
    final row = report[key]! as Map<String, Object?>;
    final coreMs = (row['fpDiElapsedMs']! as num).toStringAsFixed(2);
    final fpMs = (row['fpDartElapsedMs']! as num).toStringAsFixed(2);
    final ratio = (row['ratioFpDartOverFpDi']! as num).toStringAsFixed(2);
    final ok = row['checksumMatch'] == true ? 'OK' : 'MISMATCH';
    stdout.writeln(
      '${key.padRight(22)}'
      '${coreMs.padRight(14)}'
      '${fpMs.padRight(14)}'
      '${'${ratio}x'.padRight(22)}'
      '$ok (${row['fpDiChecksum']})',
    );
  }
  stdout.writeln(
    'Total: ${(report['totalElapsedMs']! as num).toStringAsFixed(2)} ms',
  );
}

Map<String, Object?> _pairMetrics({
  required int iterations,
  required Stopwatch coreWatch,
  required Stopwatch fpWatch,
  required int coreChecksum,
  required int fpChecksum,
}) {
  if (coreChecksum != fpChecksum) {
    throw StateError(
      'Benchmark checksum mismatch: fp_di=$coreChecksum vs '
      'fp_di_fpdart=$fpChecksum',
    );
  }
  final coreUs = coreWatch.elapsedMicroseconds == 0
      ? 1
      : coreWatch.elapsedMicroseconds;
  final fpUs = fpWatch.elapsedMicroseconds == 0
      ? 1
      : fpWatch.elapsedMicroseconds;
  return {
    'iterations': iterations,
    'fpDiElapsedMs': coreWatch.elapsedMicroseconds / 1000.0,
    'fpDartElapsedMs': fpWatch.elapsedMicroseconds / 1000.0,
    'fpDiUsPerOp': coreWatch.elapsedMicroseconds / iterations,
    'fpDartUsPerOp': fpWatch.elapsedMicroseconds / iterations,
    'ratioFpDartOverFpDi': fpUs / coreUs,
    'fpDiChecksum': coreChecksum,
    'fpDartChecksum': fpChecksum,
    'checksumMatch': coreChecksum == fpChecksum,
  };
}

// ---------------------------------------------------------------------------
// 1. dagLifecycle16: 16-component shuffled DAG + required/optional + DiSetKey
// ---------------------------------------------------------------------------

Future<Map<String, Object?>> _benchDagLifecycle16(int cycles) async {
  const memberCount = 16;
  final rng = Random(0x667001);
  final coreKeys = [
    for (var i = 0; i < memberCount; i++)
      core.TypedIdentityKey<int>.named('node_$i'),
  ];
  final fpKeys = [
    for (var i = 0; i < memberCount; i++) fp.DiKey<int>(name: 'node_$i'),
  ];
  const coreTagSet = core.DiSetKey<int>(name: 'tags');
  const fpTagSet = fp.DiSetKey<int>(name: 'tags');

  final edgeGen = Gen.list<int>(
    Gen.integer(min: 0, max: memberCount - 1),
    minLength: 1,
    maxLength: 3,
  );
  final kindGen = Gen.integer(min: 0, max: 2);

  final specs = <({int index, List<(int pred, bool required)> edges})>[];
  for (var i = 0; i < memberCount; i++) {
    if (i == 0) {
      specs.add((index: i, edges: const []));
      continue;
    }
    final rawDeps = edgeGen.generate(rng, size: 32).value;
    final preds = <int>{
      for (final d in rawDeps)
        if (d < i) d,
    }.toList();
    final edges = <(int, bool)>[
      for (final p in preds) (p, kindGen.generate(rng, size: 16).value == 0),
    ];
    specs.add((index: i, edges: edges));
  }

  final order = List<int>.generate(memberCount + 2, (i) => i)..shuffle(rng);

  final corePool = <core.ComponentBase>[];
  final fpPool = <fp.Component<Object?>>[];
  for (final spec in specs) {
    final i = spec.index;
    if (i == 0) {
      corePool.add(
        core.Component<int>(
          key: coreKeys[0],
          dependency: core.Dependency<int>(create: () => 1, dispose: (_) {}),
        ),
      );
      fpPool.add(
        fp.Component<int>(
          key: fpKeys[0],
          dependency: fp.Dependency<int>(create: () => 1, dispose: (_) {}),
        ),
      );
      continue;
    }
    var cDep = core.Dependency<int>(create: () => i + 1);
    var fDep = fp.Dependency<int>(create: () => i + 1);
    for (final (pred, req) in spec.edges) {
      if (req) {
        cDep = (
          cDep,
          core.Dependency.require<int>(key: coreKeys[pred]),
        ).zip.map<int>((r) => r.$1 + r.$2);
        fDep = (
          fDep,
          fp.Dependency.require<int>(key: fpKeys[pred]),
        ).zip.map<int>((r) => r.$1 + r.$2);
      } else {
        cDep = (
          cDep,
          core.Dependency.maybe<int>(key: coreKeys[pred]),
        ).zip.map<int>((r) => r.$1 + (r.$2 ?? 0));
        fDep = (
          fDep,
          fp.Dependency.option<int>(key: fpKeys[pred]),
        ).zip.map<int>((r) => r.$1 + r.$2.getOrElse(() => 0));
      }
    }
    if (i == memberCount - 1) {
      cDep = (
        cDep,
        core.Dependency.requireSet<int>(key: coreTagSet),
      ).zip.map<int>((r) => r.$1 + r.$2.length);
      fDep = (
        fDep,
        fp.Dependency.requireSet<int>(key: fpTagSet),
      ).zip.map<int>((r) => r.$1 + r.$2.length);
    }
    corePool.add(
      core.Component<int>(
        key: coreKeys[i],
        dependency: cDep.map<int>((v) => v, dispose: (_) {}),
      ),
    );
    fpPool.add(
      fp.Component<int>(
        key: fpKeys[i],
        dependency: fDep.map<int>((v) => v, dispose: (_) {}),
      ),
    );
  }
  corePool.addAll([
    core.Component<int>.into(
      key: coreTagSet,
      dependency: core.Dependency<int>(create: () => 10, dispose: (_) {}),
    ),
    core.Component<int>.into(
      key: coreTagSet,
      dependency: core.Dependency<int>(create: () => 20, dispose: (_) {}),
    ),
  ]);
  fpPool.addAll([
    fp.Component<int>.into(
      key: fpTagSet,
      dependency: fp.Dependency<int>(create: () => 10, dispose: (_) {}),
    ),
    fp.Component<int>.into(
      key: fpTagSet,
      dependency: fp.Dependency<int>(create: () => 20, dispose: (_) {}),
    ),
  ]);

  final coreModule = core.Module(
    components: [for (final idx in order) corePool[idx]],
  );
  final fpComponents = <fp.Component<Object?>>[
    for (final idx in order) fpPool[idx],
  ];

  Future<int> runCore() async {
    final scope = core.Scope(module: coreModule);
    await scope.initialize();
    var sum = 0;
    for (final k in coreKeys) {
      sum += scope.get<int>(key: k);
    }
    await scope.dispose();
    return sum;
  }

  Future<int> runFp() async {
    final scope = fp.Scope(components: fpComponents);
    await scope.run();
    var sum = 0;
    for (final k in fpKeys) {
      sum += scope.get<int>(key: k).getOrElse((_) => 0);
    }
    await scope.dispose();
    return sum;
  }

  for (var i = 0; i < 8; i++) {
    await runCore();
    await runFp();
  }

  var coreChecksum = 0;
  final coreWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    coreChecksum += await runCore();
  }
  coreWatch.stop();

  var fpChecksum = 0;
  final fpWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    fpChecksum += await runFp();
  }
  fpWatch.stop();

  return _pairMetrics(
    iterations: cycles,
    coreWatch: coreWatch,
    fpWatch: fpWatch,
    coreChecksum: coreChecksum,
    fpChecksum: fpChecksum,
  );
}

// ---------------------------------------------------------------------------
// 2. chainScale500: 500-node linear chain reading Scope.state on transitions
// ---------------------------------------------------------------------------

Future<Map<String, Object?>> _benchChainScale500(int cycles) async {
  const count = 500;
  final coreKeys = [
    for (var i = 0; i < count; i++) core.TypedIdentityKey<int>.named('c_$i'),
  ];
  final fpKeys = [for (var i = 0; i < count; i++) fp.DiKey<int>(name: 'c_$i')];

  final coreModule = core.Module(
    components: [
      for (var i = 0; i < count; i++)
        core.Component<int>(
          key: coreKeys[i],
          dependency: i == 0
              ? core.Dependency<int>(create: () => 1)
              : core.Dependency.require<int>(
                  key: coreKeys[i - 1],
                ).map<int>((v) => v + 1),
        ),
    ],
  );
  final fpComponents = <fp.Component<Object?>>[
    for (var i = 0; i < count; i++)
      fp.Component<int>(
        key: fpKeys[i],
        dependency: i == 0
            ? fp.Dependency<int>(create: () => 1)
            : fp.Dependency.require<int>(
                key: fpKeys[i - 1],
              ).map<int>((v) => v + 1),
      ),
  ];

  Future<int> runCore() async {
    final scope = core.Scope(module: coreModule);
    var states = 0;
    scope.addListener(() {
      states = scope.state.nodeStates.length;
    });
    await scope.initialize();
    final leaf = scope.get<int>(key: coreKeys.last);
    await scope.dispose();
    return leaf + states;
  }

  Future<int> runFp() async {
    final scope = fp.Scope(components: fpComponents);
    var states = 0;
    scope.addListener(() {
      states = scope.state.nodeStates.length;
    });
    await scope.run();
    final leaf = scope.get<int>(key: fpKeys.last).getOrElse((_) => 0);
    await scope.dispose();
    return leaf + states;
  }

  await runCore();
  await runFp();

  var coreChecksum = 0;
  final coreWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    coreChecksum += await runCore();
  }
  coreWatch.stop();

  var fpChecksum = 0;
  final fpWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    fpChecksum += await runFp();
  }
  fpWatch.stop();

  return _pairMetrics(
    iterations: cycles,
    coreWatch: coreWatch,
    fpWatch: fpWatch,
    coreChecksum: coreChecksum,
    fpChecksum: fpChecksum,
  );
}

// ---------------------------------------------------------------------------
// 3. hotLookup: 3-level scope chain with shadowing
// ---------------------------------------------------------------------------

Future<Map<String, Object?>> _benchHotLookup(int lookups) async {
  const kRoot = core.TypedIdentityKey<int>.named('root');
  const kMid = core.TypedIdentityKey<int>.named('mid');
  const kLeaf = core.TypedIdentityKey<int>.named('leaf');
  const fkRoot = fp.DiKey<int>(name: 'root');
  const fkMid = fp.DiKey<int>(name: 'mid');
  const fkLeaf = fp.DiKey<int>(name: 'leaf');

  final coreRoot = core.Scope(
    module: core.Module(
      components: [
        core.Component<int>.value(key: kRoot, value: 11),
        core.Component<int>.value(key: kMid, value: 99),
      ],
    ),
  );
  final coreMid = coreRoot.child(
    module: core.Module(
      components: [core.Component<int>.value(key: kMid, value: 22)],
    ),
  );
  final coreLeaf = coreMid.child(
    module: core.Module(
      components: [core.Component<int>.value(key: kLeaf, value: 33)],
    ),
  );
  await coreRoot.initialize();
  await coreMid.initialize();
  await coreLeaf.initialize();

  final fpRoot = fp.Scope(
    components: [
      fp.Component<int>.value(key: fkRoot, value: 11),
      fp.Component<int>.value(key: fkMid, value: 99),
    ],
  );
  final fpMid = fpRoot
      .child(components: [fp.Component<int>.value(key: fkMid, value: 22)])
      .toNullable()!;
  final fpLeaf = fpMid
      .child(components: [fp.Component<int>.value(key: fkLeaf, value: 33)])
      .toNullable()!;
  await fpRoot.run();
  await fpMid.run();
  await fpLeaf.run();

  for (var i = 0; i < 1000; i++) {
    coreLeaf.get<int>(key: kRoot);
    fpLeaf.get<int>(key: fkRoot);
  }

  var coreChecksum = 0;
  final coreWatch = Stopwatch()..start();
  for (var i = 0; i < lookups; i++) {
    final key = switch (i % 3) {
      0 => kRoot,
      1 => kMid,
      _ => kLeaf,
    };
    coreChecksum = (coreChecksum + coreLeaf.get<int>(key: key)) & 0x3fffffff;
  }
  coreWatch.stop();

  var fpChecksum = 0;
  final fpWatch = Stopwatch()..start();
  for (var i = 0; i < lookups; i++) {
    final key = switch (i % 3) {
      0 => fkRoot,
      1 => fkMid,
      _ => fkLeaf,
    };
    final v = fpLeaf.get<int>(key: key).getOrElse((_) => 0);
    fpChecksum = (fpChecksum + v) & 0x3fffffff;
  }
  fpWatch.stop();

  await coreRoot.dispose();
  await fpRoot.dispose();

  return _pairMetrics(
    iterations: lookups,
    coreWatch: coreWatch,
    fpWatch: fpWatch,
    coreChecksum: coreChecksum,
    fpChecksum: fpChecksum,
  );
}

// ---------------------------------------------------------------------------
// 4. reactiveReconcile: child shadowing + ComponentNode.dispose() fallback
// ---------------------------------------------------------------------------

Future<Map<String, Object?>> _benchReactiveReconcile(int cycles) async {
  const cSource = core.TypedIdentityKey<int>.named('source');
  const cSink = core.TypedIdentityKey<int>.named('sink');
  const fSource = fp.DiKey<int>(name: 'source');
  const fSink = fp.DiKey<int>(name: 'sink');

  Future<int> runCore() async {
    final root = core.Scope(
      module: core.Module(
        components: [core.Component<int>.value(key: cSource, value: 10)],
      ),
    );
    await root.initialize();
    final child = root.child(
      module: core.Module(
        components: [
          core.Component<int>.value(key: cSource, value: 42),
          core.Component<int>(
            key: cSink,
            dependency: core.Dependency.require<int>(
              key: cSource,
            ).map<int>((v) => v * 2, dispose: (_) {}),
          ),
        ],
      ),
    );
    await child.initialize();
    final before = child.get<int>(key: cSink);
    await child.node<int>(key: cSource).dispose();
    final after = child.get<int>(key: cSink);
    await root.dispose();
    return before + after;
  }

  Future<int> runFp() async {
    final root = fp.Scope(
      components: [fp.Component<int>.value(key: fSource, value: 10)],
    );
    await root.run();
    final child = root
        .child(
          components: [
            fp.Component<int>.value(key: fSource, value: 42),
            fp.Component<int>(
              key: fSink,
              dependency: fp.Dependency.require<int>(
                key: fSource,
              ).map<int>((v) => v * 2, dispose: (_) {}),
            ),
          ],
        )
        .toNullable()!;
    await child.run();
    final before = child.get<int>(key: fSink).getOrElse((_) => 0);
    await child.node<int>(key: fSource).toNullable()!.dispose();
    final after = child.get<int>(key: fSink).getOrElse((_) => 0);
    await root.dispose();
    return before + after;
  }

  for (var i = 0; i < 5; i++) {
    await runCore();
    await runFp();
  }

  var coreChecksum = 0;
  final coreWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    coreChecksum += await runCore();
  }
  coreWatch.stop();

  var fpChecksum = 0;
  final fpWatch = Stopwatch()..start();
  for (var i = 0; i < cycles; i++) {
    fpChecksum += await runFp();
  }
  fpWatch.stop();

  return _pairMetrics(
    iterations: cycles,
    coreWatch: coreWatch,
    fpWatch: fpWatch,
    coreChecksum: coreChecksum,
    fpChecksum: fpChecksum,
  );
}
