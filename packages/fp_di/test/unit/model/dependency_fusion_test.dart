import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/src/model/dependency.dart'
    show MapStep, ReadAllMapStep, ZipAllStep, ZipMap2Step, dependencyStepOf;
import 'package:test/test.dart';

void main() {
  group('runtime tuple-elision fusion', () {
    test('uses fused AST nodes for zip.mapN and Dependency2..8', () {
      final k1 = const TypedIdentityKey<int>.named('k1');
      final k2 = const TypedIdentityKey<int>.named('k2');
      final k3 = const TypedIdentityKey<int>.named('k3');
      final k4 = const TypedIdentityKey<int>.named('k4');
      final k5 = const TypedIdentityKey<int>.named('k5');
      final k6 = const TypedIdentityKey<int>.named('k6');
      final k7 = const TypedIdentityKey<int>.named('k7');
      final k8 = const TypedIdentityKey<int>.named('k8');

      final zip2 = (
        Dependency.require<int>(key: k1),
        Dependency.require<int>(key: k2),
      ).zip.mapN((a, b) => a + b);
      expect(dependencyStepOf(zip2), isA<ZipMap2Step<int, int, int>>());
      expect(zip2.requires, {k1, k2});

      final zip3 = (
        Dependency.require<int>(key: k1),
        Dependency.require<int>(key: k2),
        Dependency.require<int>(key: k3),
      ).zip;
      expect(dependencyStepOf(zip3), isA<ZipAllStep<(int, int, int)>>());

      final zip3Mapped = zip3.mapN((a, b, c) => a + b + c);
      final zip3Step = dependencyStepOf(zip3Mapped);
      expect(zip3Step, isA<ZipAllStep<int>>());
      expect((zip3Step as ZipAllStep<int>).isFused, isTrue);
      expect(zip3Mapped.requires, {k1, k2, k3});

      final dep2 = Dependency2<int, int, int>(
        key1: k1,
        key2: k2,
        create: (a, b) => a + b,
      );
      expect(dependencyStepOf(dep2), isA<ReadAllMapStep<int>>());
      expect(dep2.requires, {k1, k2});

      final req8Mapped =
          Dependency.require8<int, int, int, int, int, int, int, int>(
            key1: k1,
            key2: k2,
            key3: k3,
            key4: k4,
            key5: k5,
            key6: k6,
            key7: k7,
            key8: k8,
          ).mapN((a, b, c, d, e, f, g, h) => a + b + c + d + e + f + g + h);
      expect(dependencyStepOf(req8Mapped), isA<ReadAllMapStep<int>>());
      expect(req8Mapped.requires, {k1, k2, k3, k4, k5, k6, k7, k8});
    });

    test(
      'double .mapN on tuple-returning mapN preserves both steps and dispose '
      'order',
      () async {
        final log = <String>[];
        const ka = TypedIdentityKey<int>.named('a');
        const kb = TypedIdentityKey<int>.named('b');
        const kc = TypedIdentityKey<int>.named('c');

        final doubleZip2 =
            (Dependency.require<int>(key: ka), Dependency.require<int>(key: kb))
                .zip
                .mapN<(int, int)>((a, b) {
                  log.add('z2_first($a,$b)');
                  return (a + 1, b + 2);
                }, dispose: (v) => log.add('dispose z2_first $v'))
                .mapN<int>((a, b) {
                  log.add('z2_second($a,$b)');
                  return a * 10 + b;
                }, dispose: (v) => log.add('dispose z2_second $v'));
        expect(dependencyStepOf(doubleZip2), isA<MapStep<(int, int), int>>());

        final doubleZip3 =
            (
                  Dependency.require<int>(key: ka),
                  Dependency.require<int>(key: kb),
                  Dependency.require<int>(key: kc),
                ).zip
                .mapN<(int, int, int)>((a, b, c) {
                  log.add('z3_first($a,$b,$c)');
                  return (a + 1, b + 2, c + 3);
                }, dispose: (v) => log.add('dispose z3_first $v'))
                .mapN<int>((a, b, c) {
                  log.add('z3_second($a,$b,$c)');
                  return a + b + c;
                }, dispose: (v) => log.add('dispose z3_second $v'));
        expect(
          dependencyStepOf(doubleZip3),
          isA<MapStep<(int, int, int), int>>(),
        );

        final doubleReq2 = Dependency.require2<int, int>(key1: ka, key2: kb)
            .mapN<(int, int)>((a, b) {
              log.add('r2_first($a,$b)');
              return (a * 2, b * 3);
            }, dispose: (v) => log.add('dispose r2_first $v'))
            .mapN<int>((a, b) {
              log.add('r2_second($a,$b)');
              return a + b;
            }, dispose: (v) => log.add('dispose r2_second $v'));
        expect(dependencyStepOf(doubleReq2), isA<MapStep<(int, int), int>>());

        const kOutZip2 = TypedIdentityKey<int>.named('outZip2');
        const kOutZip3 = TypedIdentityKey<int>.named('outZip3');
        const kOutReq2 = TypedIdentityKey<int>.named('outReq2');

        final parent = Scope(
          module: Module(
            components: [
              Component<int>.value(key: ka, value: 1),
              Component<int>.value(key: kb, value: 2),
              Component<int>.value(key: kc, value: 3),
            ],
          ),
        );
        await parent.initialize();
        final scope = parent.child(
          module: Module(
            components: [
              Component<int>(key: kOutZip2, dependency: doubleZip2),
              Component<int>(key: kOutZip3, dependency: doubleZip3),
              Component<int>(key: kOutReq2, dependency: doubleReq2),
            ],
          ),
        );

        await scope.initialize();
        expect(scope.get<int>(key: kOutZip2), 24);
        expect(scope.get<int>(key: kOutZip3), 12);
        expect(scope.get<int>(key: kOutReq2), 8);

        await scope.dispose();
        await parent.dispose();
        expect(log, [
          'z2_first(1,2)',
          'z2_second(2,4)',
          'z3_first(1,2,3)',
          'z3_second(2,4,6)',
          'r2_first(1,2)',
          'r2_second(2,6)',
          'dispose r2_second 8',
          'dispose r2_first (2, 6)',
          'dispose z3_second 12',
          'dispose z3_first (2, 4, 6)',
          'dispose z2_second 24',
          'dispose z2_first (2, 4)',
        ]);
      },
    );

    test('zip.mapN and DependencyN preserve shape and async/dispose across '
        'arities', () async {
      final log = <String>[];
      final setKey = const DiSetKey<int>(name: 'tags');
      final optKey = const TypedIdentityKey<String>.named('opt');

      final scope = Scope(
        module: Module(
          components: [
            Component<int>.into(
              key: setKey,
              dependency: Dependency(create: () => 5),
            ),
            Component<int>.value(
              key: const TypedIdentityKey<int>.named('n1'),
              value: 1,
            ),
            Component<int>.value(
              key: const TypedIdentityKey<int>.named('n2'),
              value: 2,
            ),
            Component<int>.value(
              key: const TypedIdentityKey<int>.named('n3'),
              value: 3,
            ),
            Component<int>.value(
              key: const TypedIdentityKey<int>.named('n4'),
              value: 4,
            ),
            Component<int>(
              key: const TypedIdentityKey<int>.named('sum4'),
              dependency: Dependency4<int, int, int, int, int>(
                key1: const TypedIdentityKey<int>.named('n1'),
                key2: const TypedIdentityKey<int>.named('n2'),
                key3: const TypedIdentityKey<int>.named('n3'),
                key4: const TypedIdentityKey<int>.named('n4'),
                create: (a, b, c, d) async {
                  await Future<void>.value();
                  return a + b + c + d;
                },
                dispose: (v) => log.add('dispose sum4=$v'),
              ),
            ),
            Component<String>(
              key: const TypedIdentityKey<String>.named('joined'),
              dependency:
                  (
                    Dependency.require<int>(
                      key: const TypedIdentityKey<int>.named('n1'),
                    ),
                    Dependency<int>(
                      create: () async {
                        await Future<void>.value();
                        return 20;
                      },
                      dispose: (v) => log.add('dispose async20=$v'),
                    ),
                    Dependency.maybe<String>(key: optKey),
                    Dependency.requireSet<int>(key: setKey),
                  ).zip.mapN(
                    (n1, a20, opt, tags) =>
                        '$n1+$a20+${opt ?? "none"}+${tags.first}',
                    dispose: (v) => log.add('dispose joined=$v'),
                  ),
            ),
          ],
        ),
      );

      final joinedNode = scope.module.components.last;
      expect(joinedNode.requires, {const TypedIdentityKey<int>.named('n1')});
      expect(joinedNode.optional, {optKey});
      expect(joinedNode.collectionKeys, {setKey});

      await scope.initialize();
      expect(
        scope.get<int>(key: const TypedIdentityKey<int>.named('sum4')),
        10,
      );
      expect(
        scope.get<String>(key: const TypedIdentityKey<String>.named('joined')),
        '1+20+none+5',
      );

      await scope.dispose();
      expect(log, [
        'dispose joined=1+20+none+5',
        'dispose async20=20',
        'dispose sum4=10',
      ]);
    });
  });
}
