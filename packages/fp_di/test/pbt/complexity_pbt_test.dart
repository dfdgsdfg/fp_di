import 'package:fp_di/fp_di.dart';
import 'package:fp_di/tooling.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

typedef _NodeSpec = ({int id, List<(int pred, int kind)> reads});

typedef _DagSpec = ({
  List<_NodeSpec> nodes,
  List<int> order,
  int? failLogicalIndex,
  List<int> setContributors,
});

Gen<_DagSpec> _dagGen({bool includeFailure = false}) => Gen.sized((size) {
  final maxNodes = size <= 0 ? 1 : 12;
  return Gen.integer(min: 1, max: maxNodes).flatMap((nodeCount) {
    return Gen.list<List<(int, int)>>(
      Gen.list<(int, int)>(
        Gen.combine2(
          Gen.integer(min: 0, max: nodeCount - 1),
          Gen.integer(min: 0, max: 1),
        ),
        minLength: 0,
        maxLength: 3,
      ),
      minLength: nodeCount,
      maxLength: nodeCount,
    ).flatMap((rawEdges) {
      final nodes = <_NodeSpec>[];
      for (var i = 0; i < nodeCount; i++) {
        final seen = <int>{};
        final edges = <(int, int)>[];
        for (final (pred, kind) in rawEdges[i]) {
          if (pred < i && seen.add(pred)) {
            edges.add((pred, kind));
          }
        }
        nodes.add((id: i, reads: edges));
      }
      final orderGen =
          Gen.list<int>(
            Gen.integer(min: 0, max: 10000),
            minLength: nodeCount,
            maxLength: nodeCount,
          ).map((weights) {
            final indices = List<int>.generate(nodeCount, (i) => i);
            indices.sort((a, b) => weights[a].compareTo(weights[b]));
            return indices;
          });
      final failGen = includeFailure
          ? Gen.integer(min: 0, max: nodeCount - 1).map<int?>((v) => v)
          : Gen.constant<int?>(null);
      final contribGen = Gen.integer(min: 0, max: 2).map((count) {
        if (nodeCount < 2 || count == 0) return const <int>[];
        return List<int>.generate(count, (i) => i);
      });
      return Gen.combine3(orderGen, failGen, contribGen).map(
        (t) => (
          nodes: nodes,
          order: t.$1,
          failLogicalIndex: t.$2,
          setContributors: t.$3,
        ),
      );
    });
  });
});

void main() {
  group('Track 2 fp_di deterministic complexity PBT', () {
    test(
      'exact 1x create and dependent-first 1x dispose across DAGs',
      () async {
        await forAllAsync<_DagSpec>(
          _dagGen(),
          (dag) async {
            final nodeCount = dag.nodes.length;
            final keys = [
              for (var i = 0; i < nodeCount; i++)
                TypedIdentityKey<int>.named('n$i'),
            ];
            const setKey = DiSetKey<int>(name: 'set');
            final createCounts = List<int>.filled(nodeCount, 0);
            final disposeCounts = List<int>.filled(nodeCount, 0);
            final releaseOrder = <int>[];

            ComponentBase buildComponent(int id) {
              final spec = dag.nodes[id];
              var dep = Dependency<int>(create: () => id + 1);
              for (final (pred, kind) in spec.reads) {
                if (kind == 0) {
                  dep = (
                    dep,
                    Dependency.require<int>(key: keys[pred]),
                  ).zip.map((r) => r.$1 + r.$2);
                } else {
                  dep = (
                    dep,
                    Dependency.maybe<int>(key: keys[pred]),
                  ).zip.map((r) => r.$1 + (r.$2 ?? 0));
                }
              }
              if (id == nodeCount - 1 && dag.setContributors.isNotEmpty) {
                dep = (
                  dep,
                  Dependency.requireSet<int>(key: setKey),
                ).zip.map((r) => r.$1 + r.$2.length);
              }
              return Component<int>(
                key: keys[id],
                dependency: dep.map<int>(
                  (v) {
                    createCounts[id]++;
                    return v;
                  },
                  dispose: (_) {
                    disposeCounts[id]++;
                    releaseOrder.add(id);
                  },
                ),
              );
            }

            var contribCreates = 0;
            var contribDisposes = 0;
            final ordered = <ComponentBase>[
              for (final id in dag.order) buildComponent(id),
              for (final idx in dag.setContributors)
                Component<int>.into(
                  key: setKey,
                  dependency: Dependency<int>(
                    create: () {
                      contribCreates++;
                      return idx + 100;
                    },
                    dispose: (_) => contribDisposes++,
                  ),
                ),
            ];

            final scope = Scope(module: Module(components: ordered));
            try {
              await scope.initialize();
              for (var i = 0; i < nodeCount; i++) {
                expect(createCounts[i], 1);
                expect(disposeCounts[i], 0);
              }
              expect(contribCreates, dag.setContributors.length);
              expect(contribDisposes, 0);
            } finally {
              await scope.dispose();
            }

            for (var i = 0; i < nodeCount; i++) {
              expect(disposeCounts[i], 1);
            }
            expect(contribDisposes, dag.setContributors.length);

            // Dependents release strictly before every publisher they read.
            final pos = <int, int>{
              for (var i = 0; i < releaseOrder.length; i++) releaseOrder[i]: i,
            };
            for (final node in dag.nodes) {
              for (final (pred, _) in node.reads) {
                expect(pos[node.id], lessThan(pos[pred]!));
              }
            }
          },
          runs: 100,
          seed: 0xD1001,
        );
      },
    );

    test(
      'activation failure rolls back every acquired member exactly once',
      () async {
        await forAllAsync<_DagSpec>(
          _dagGen(includeFailure: true),
          (dag) async {
            final nodeCount = dag.nodes.length;
            final failId = dag.failLogicalIndex ?? 0;
            final keys = [
              for (var i = 0; i < nodeCount; i++)
                TypedIdentityKey<int>.named('f$i'),
            ];
            final acquired = List<bool>.filled(nodeCount, false);
            final createCounts = List<int>.filled(nodeCount, 0);
            final disposeCounts = List<int>.filled(nodeCount, 0);

            ComponentBase buildComponent(int id) {
              var dep = Dependency<int>(create: () => id + 1);
              for (final (pred, kind) in dag.nodes[id].reads) {
                if (kind == 0) {
                  dep = (
                    dep,
                    Dependency.require<int>(key: keys[pred]),
                  ).zip.map((r) => r.$1 + r.$2);
                } else {
                  dep = (
                    dep,
                    Dependency.maybe<int>(key: keys[pred]),
                  ).zip.map((r) => r.$1 + (r.$2 ?? 0));
                }
              }
              return Component<int>(
                key: keys[id],
                dependency: dep.map<int>((v) {
                  createCounts[id]++;
                  if (id == failId) {
                    throw StateError('injected failure at $id');
                  }
                  acquired[id] = true;
                  return v;
                }, dispose: (_) => disposeCounts[id]++),
              );
            }

            final scope = Scope(
              module: Module(
                components: [for (final id in dag.order) buildComponent(id)],
              ),
            );
            try {
              await expectLater(
                scope.initialize(),
                throwsA(isA<ActivationException>()),
              );

              for (var i = 0; i < nodeCount; i++) {
                expect(createCounts[i], lessThanOrEqualTo(1));
                expect(disposeCounts[i], acquired[i] ? 1 : 0);
                expect(scope.maybeGet<int>(key: keys[i]), isNull);
              }
            } finally {
              await scope.dispose();
            }
          },
          runs: 80,
          seed: 0xD1002,
        );
      },
    );

    test('DiShapeGraph.of reports exact edge count and zero cycles', () {
      forAll<_DagSpec>(
        _dagGen(),
        (dag) {
          final nodeCount = dag.nodes.length;
          final keys = [
            for (var i = 0; i < nodeCount; i++)
              TypedIdentityKey<int>.named('s$i'),
          ];
          var expectedEdges = 0;
          final components = <ComponentBase>[];
          for (final id in dag.order) {
            var dep = Dependency<int>(create: () => id);
            for (final (pred, kind) in dag.nodes[id].reads) {
              expectedEdges++;
              if (kind == 0) {
                dep = (
                  dep,
                  Dependency.require<int>(key: keys[pred]),
                ).zip.map((r) => r.$1 + r.$2);
              } else {
                dep = (
                  dep,
                  Dependency.maybe<int>(key: keys[pred]),
                ).zip.map((r) => r.$1 + (r.$2 ?? 0));
              }
            }
            components.add(Component<int>(key: keys[id], dependency: dep));
          }

          final module = Module(components: components);
          final graph = DiShapeGraph.of(module);
          expect(graph.module.components.length, nodeCount);
          expect(graph.depths.length, nodeCount);
          expect(graph.edges.length, expectedEdges);
          expect(graph.cycles, isEmpty);
          expect(graph.undeclared, isEmpty);
          expect(graph.duplicates, isEmpty);
        },
        runs: 120,
        seed: 0xD1003,
      );
    });
  });
}
