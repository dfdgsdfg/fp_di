import 'dart:math';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/tooling.dart';
import 'package:temporal_prop/gen.dart';
import 'package:test/test.dart';

void main() {
  group('shape cost', () {
    // Bounds are generous: they separate linear-ish from cubic or exponential
    // growth, not one machine from another.
    const depth = 5000;
    const bound = Duration(seconds: 1);

    test(
      'a 5000-deep Dependency.map chain computes every shape within a bound',
      () {
        var chain = Dependency.require<int>(
          key: const TypedIdentityKey.named('shared'),
        );
        for (var i = 1; i < depth; i++) {
          chain = chain.map((v) => v + i);
        }
        final component = Component.effect(dependency: chain);
        final watch = Stopwatch()..start();
        final requires = component.requires;
        final optional = component.optional;
        final key = component.key;
        final reads = component.reads;
        final name = component.debugLabel;
        watch.stop();

        expect(requires, {const TypedIdentityKey<int>.named('shared')});
        expect(optional, isEmpty);
        expect(key, isNull);
        expect(reads, {const TypedIdentityKey<int>.named('shared')});
        expect(name, isNull);
        expect(watch.elapsed, lessThan(bound));
      },
    );

    test(
      'a 5000-deep map-with-dispose chain computes every shape within a bound',
      () {
        var chain = Dependency.maybe<int>(
          key: const TypedIdentityKey.named('w'),
        );
        for (var i = 1; i < depth; i++) {
          chain = chain.map<int?>((v) => v, dispose: (_) {});
        }
        final component = Component.effect(dependency: chain);
        final watch = Stopwatch()..start();
        final requires = component.requires;
        final optional = component.optional;
        final key = component.key;
        final reads = component.reads;
        watch.stop();

        expect(requires, isEmpty);
        expect(optional, {const TypedIdentityKey<int>.named('w')});
        expect(key, isNull);
        expect(reads, {const TypedIdentityKey<int>.named('w')});
        expect(watch.elapsed, lessThan(bound));
      },
    );

    test('a left-nested zip of 2000 distinct requires stays bounded', () {
      const width = 2000;
      final watch = Stopwatch()..start();
      Dependency<Object?> zip = Dependency.require<int>(
        key: const TypedIdentityKey.named('r0'),
      );
      for (var i = 1; i < width; i++) {
        zip = (
          zip,
          Dependency.require<int>(key: TypedIdentityKey<int>.named('r$i')),
        ).zip;
      }
      final component = Component.effect(dependency: zip);
      final requires = component.requires;
      final optional = component.optional;
      final key = component.key;
      final reads = component.reads;
      watch.stop();

      expect(requires.length, width);
      expect(optional, isEmpty);
      expect(key, isNull);
      expect(reads.length, width);
      expect(watch.elapsed, lessThan(bound));
    });

    test('shape getters return stable results across calls', () {
      final tree = Component(
        dependency: (
          Dependency.require<int>(key: const TypedIdentityKey.named('a')),
          Dependency.maybe<double>(key: const TypedIdentityKey.named('w')),
        ).zip.map((v) => v.$1),
        key: const TypedIdentityKey<int>.named('out'),
      );

      expect(identical(tree.requires, tree.requires), isTrue);
      expect(identical(tree.optional, tree.optional), isTrue);
      expect(identical(tree.reads, tree.reads), isTrue);
      expect(tree.requires, tree.requires);
      expect(
        () => tree.requires.add(const TypedIdentityKey<int>.named('z')),
        throwsUnsupportedError,
      );
    });
  });

  group('shape of a small tree', () {
    const a = TypedIdentityKey<int>.named('a');
    const s = TypedIdentityKey<String>.named('s');
    const w = TypedIdentityKey<double>.named('w');
    const out = TypedIdentityKey<String>.named('out');

    test('matches the hand-computed algebra', () {
      final needsA = Dependency.require<int>(key: a);
      final needsS = Dependency.require<String>(key: s);
      final watchesW = Dependency.maybe<double>(key: w);

      // zip is a union: I = {a} ∪ {s} ∪ {} = {a, s}; W = {} ∪ {} ∪ {w} = {w}.
      // Nothing is subtracted, and published adds P = {out}.
      final tree = Component(
        dependency: ((needsA, needsS).zip, watchesW).zip.map((v) => v.$1.$2),
        debugLabel: 'tree',
        key: out,
      );
      expect(tree.requires, {a, s});
      expect(tree.optional, {w});
      expect(tree.key, out);
      expect(tree.reads, {a, s, w});
      expect(tree.debugLabel, 'tree');

      // A component that publishes a key it also requires keeps the
      // requirement: there is no subtraction rule.
      final selfKey = Component(dependency: needsS, key: s);
      expect(selfKey.requires, {s});
      expect(selfKey.key, s);

      // A published value has no requirement.
      final publishesS = Component<String>.value(value: 'x', key: s);
      expect(publishesS.requires, isEmpty);
      expect(publishesS.optional, isEmpty);
      expect(publishesS.key, s);
      expect(publishesS.reads, isEmpty);
    });

    test('wrappers preserve or extend the source shape', () {
      final source = Dependency.require<int>(key: a);
      expect(Component.effect(dependency: source.map((v) => v)).requires, {a});
      expect(
        Component.effect(
          dependency: source.map<int>((v) => v, dispose: (_) {}),
        ).requires,
        {a},
      );
      expect(
        Component.effect(dependency: source.map<int>((v) => v).lazy()).requires,
        {a},
      );

      final base = Component.effect(dependency: source);
      final published = Component(
        dependency: source,
        key: const TypedIdentityKey<int>.named('out'),
      );
      expect(published.requires, {a});
      expect(published.key, const TypedIdentityKey<int>.named('out'));
      expect(base.key, isNull);

      final named = Component.effect(dependency: source, debugLabel: 'label');
      expect(named.requires, {a});
      expect(named.key, isNull);
      expect(named.debugLabel, 'label');
    });

    test(
      'Gen-seeded 200-node DAG computes shape and runs lifecycle within bounds',
      () async {
        // Setup only: build a 200-component shuffled acyclic DAG using Gen.
        const memberCount = 200;
        const setKey = DiSetKey<int>(name: 'gen_tags');
        final rng = Random(0xF0D101);
        final keys = [
          for (var i = 0; i < memberCount; i++)
            TypedIdentityKey<int>.named('g$i'),
        ];
        final predGen = Gen.list<int>(
          Gen.integer(min: 0, max: memberCount - 1),
          minLength: 1,
          maxLength: 3,
        );
        final kindGen = Gen.integer(min: 0, max: 1);

        final ordered = <ComponentBase>[];
        for (var i = 0; i < memberCount; i++) {
          var dep = Dependency<int>(create: () => i + 1);
          if (i > 0) {
            final preds = <int>{
              for (final raw in predGen.generate(rng, size: 32).value)
                if (raw < i) raw,
            };
            for (final p in preds) {
              if (kindGen.generate(rng, size: 16).value == 0) {
                dep = (
                  dep,
                  Dependency.require<int>(key: keys[p]),
                ).zip.map((r) => r.$1 + r.$2);
              } else {
                dep = (
                  dep,
                  Dependency.maybe<int>(key: keys[p]),
                ).zip.map((r) => r.$1 + (r.$2 ?? 0));
              }
            }
          }
          if (i == memberCount - 1) {
            dep = (
              dep,
              Dependency.requireSet<int>(key: setKey),
            ).zip.map((r) => r.$1 + r.$2.length);
          }
          ordered.add(
            Component<int>(
              key: keys[i],
              dependency: dep.map((v) => v, dispose: (_) {}),
            ),
          );
        }
        ordered.addAll([
          Component<int>.into(
            key: setKey,
            dependency: Dependency<int>(create: () => 1, dispose: (_) {}),
          ),
          Component<int>.into(
            key: setKey,
            dependency: Dependency<int>(create: () => 2, dispose: (_) {}),
          ),
        ]);
        final shuffled = List<ComponentBase>.of(ordered)..shuffle(rng);
        final module = Module(components: shuffled);

        final shapeSw = Stopwatch()..start();
        late DiShapeGraph graph;
        for (var i = 0; i < 50; i++) {
          graph = DiShapeGraph.of(module);
        }
        shapeSw.stop();
        expect(graph.cycles, isEmpty);
        expect(graph.module.components.length, ordered.length);
        expect(shapeSw.elapsed, lessThan(const Duration(seconds: 2)));

        var checksum = 0;
        final lifeSw = Stopwatch()..start();
        for (var c = 0; c < 20; c++) {
          final scope = Scope(module: module);
          await scope.initialize();
          checksum += scope.get<int>(key: keys.last);
          await scope.dispose();
        }
        lifeSw.stop();

        print(
          'di.gen_dag_200: '
          'shape_50=${shapeSw.elapsedMicroseconds / 1000.0} ms, '
          'lifecycle_20=${lifeSw.elapsedMicroseconds / 1000.0} ms',
        );
        expect(checksum, isNonZero);
        expect(lifeSw.elapsed, lessThan(const Duration(seconds: 3)));
      },
    );
  });
}
