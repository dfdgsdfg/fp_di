import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _ObjToken {
  const _ObjToken(this.id);

  final int id;
}

final class _CustomTag {
  const _CustomTag(this.value);

  final int value;
}

const List<String> _words = <String>[
  '',
  '/',
  'a',
  'b',
  'pay',
  'payments',
  'routes',
  '한글',
];

const List<_ObjToken> _objPool = <_ObjToken>[
  _ObjToken(0),
  _ObjToken(1),
  _ObjToken(2),
];

final List<UniqueIdentityKey> _uniquePool = <UniqueIdentityKey>[
  UniqueIdentityKey('u0'),
  UniqueIdentityKey('u0'),
  UniqueIdentityKey('ns'),
  UniqueIdentityKey(),
];

final Gen<IdentityKey> _genAtomic = Gen.oneOf<IdentityKey>(<Gen<IdentityKey>>[
  Gen.constant(IdentityKey.root),
  Gen.constantFrom<String>(_words).map(ValueIdentityKey<String>.new),
  Gen.integer(min: -2, max: 3).map(ValueIdentityKey<int>.new),
  Gen.constantFrom<String>(
    _words,
  ).map<IdentityKey>((s) => ValueIdentityKey<Object?>(s)),
  Gen.constantFrom<_ObjToken>(_objPool).map<IdentityKey>(ObjectIdentityKey.new),
  Gen.constantFrom<UniqueIdentityKey>(_uniquePool),
]);

final Gen<IdentityKey> _genPrefix = Gen.integer(min: 0, max: 3).flatMap((len) {
  if (len == 0) return Gen.constant(IdentityKey.root);
  return Gen.list<IdentityKey>(
    _genAtomic,
    minLength: len,
    maxLength: len,
  ).map(IdentityKey.fromSegments);
});

final Gen<IdentityKey> _genNonRootQualifier = Gen.combine2(
  Gen.constantFrom<String>(const <String>['a', 'b', 'tenant', 'pay']),
  _genPrefix,
).map((p) => ValueIdentityKey<String>(p.$1) / p.$2);

final Gen<IdentityKey> _genDiKey = Gen.oneOf<IdentityKey>(<Gen<IdentityKey>>[
  Gen.constantFrom<String>(
    _words,
  ).map<IdentityKey>(TypedIdentityKey<int>.named),
  _genNonRootQualifier.map<IdentityKey>(TypedIdentityKey<int>.new),
  Gen.constant(const TypedIdentityKey<_CustomTag>()),
  Gen.constantFrom<String>(
    _words,
  ).map<IdentityKey>((s) => DiSetKey<int>(name: s)),
  _genNonRootQualifier.map<IdentityKey>((q) => DiSetKey<int>.key(key: q)),
  Gen.constantFrom<String>(
    _words,
  ).map<IdentityKey>((s) => DiMapKey<int>(name: s)),
  _genNonRootQualifier.map<IdentityKey>((q) => DiMapKey<int>.key(key: q)),
  Gen.combine2(
    Gen.oneOf<DiMapKey<int>>(<Gen<DiMapKey<int>>>[
      Gen.constantFrom<String>(_words).map((s) => DiMapKey<int>(name: s)),
      _genNonRootQualifier.map((q) => DiMapKey<int>.key(key: q)),
    ]),
    Gen.constantFrom<String>(_words),
  ).map<IdentityKey>((p) => p.$1.entryKey(p.$2)),
]);

TypedIdentityKey<int> _plainKey(int index) => index.isEven
    ? TypedIdentityKey<int>.named('k$index')
    : (ValueIdentityKey<String>('grp') / ValueIdentityKey<int>(index))
          .typed<int>();

DiSetKey<int> _setKey(int index) => index == 0
    ? const DiSetKey<int>(name: 'set0')
    : DiSetKey<int>.key(
        key: _uniquePool[index % 2] / const ValueIdentityKey('s'),
      );

DiMapKey<int> _mapKey(int index) => index == 0
    ? const DiMapKey<int>(name: 'map0')
    : const DiMapKey<int>.key(key: ValueIdentityKey<String>('nsMap'));

// ---------------------------------------------------------------------------
// Dependency AST generator covering all 15 step kinds
// ---------------------------------------------------------------------------

final Gen<Dependency<int>> _genLeafDep = Gen.oneOf<Dependency<int>>([
  Gen.integer(min: 1, max: 7).map((v) => Dependency<int>(create: () => v)),
  Gen.constant(Dependency.cancellation().map((_) => 1)),
  Gen.integer(
    min: 0,
    max: 3,
  ).map((i) => Dependency.require<int>(key: _plainKey(i))),
  Gen.integer(
    min: 0,
    max: 3,
  ).map((i) => Dependency.maybe<int>(key: _plainKey(i)).map((v) => v ?? 0)),
  Gen.combine2(Gen.integer(min: 0, max: 1), Gen.boolean()).map((p) {
    final sk = _setKey(p.$1);
    final dep = p.$2
        ? Dependency.requireSet<int>(key: sk)
        : Dependency.maybeSet<int>(key: sk);
    return dep.map((s) => s.length);
  }),
  Gen.combine2(Gen.integer(min: 0, max: 1), Gen.boolean()).map((p) {
    final mk = _mapKey(p.$1);
    final dep = p.$2
        ? Dependency.requireMap<int>(key: mk)
        : Dependency.maybeMap<int>(key: mk);
    return dep.map((m) => m.length);
  }),
  Gen.combine2(Gen.integer(min: 0, max: 2), Gen.integer(min: 0, max: 2)).map(
    (p) => Dependency.require2<int, int>(
      key1: _plainKey(p.$1),
      key2: _plainKey(p.$2 + 1),
    ).map((r) => r.$1 + r.$2),
  ),
  Gen.combine2(Gen.integer(min: 0, max: 2), Gen.boolean()).map((p) {
    final k1 = _plainKey(p.$1);
    final k2 = _plainKey(p.$1 + 1);
    return p.$2
        ? Dependency2<int, int, int>(
            key1: k1,
            key2: k2,
            create: (a, b) => a + b,
          )
        : Dependency.require2<int, int>(
            key1: k1,
            key2: k2,
          ).mapN((a, b) => a + b);
  }),
]);

Gen<Dependency<int>> _genDepTree(int depth) {
  if (depth >= 2) return _genLeafDep;
  return Gen.oneOf<Dependency<int>>([
    _genLeafDep,
    Gen.combine2(
      _genDepTree(depth + 1),
      _genDepTree(depth + 1),
    ).map((p) => (p.$1, p.$2).zip.map((r) => r.$1 + r.$2)),
    Gen.combine2(
      _genDepTree(depth + 1),
      _genDepTree(depth + 1),
    ).map((p) => (p.$1, p.$2).zip.mapN((a, b) => a + b)),
    Gen.combine3(
      _genDepTree(depth + 1),
      _genDepTree(depth + 1),
      _genDepTree(depth + 1),
    ).flatMap(
      (p) => Gen.boolean().map(
        (fused) => fused
            ? (p.$1, p.$2, p.$3).zip.mapN((a, b, c) => a + b + c)
            : (p.$1, p.$2, p.$3).zip.map((r) => r.$1 + r.$2 + r.$3),
      ),
    ),
    _genDepTree(depth + 1).map((d) => d.lazy().map((_) => 1)),
    Gen.combine2(Gen.integer(min: 0, max: 3), _genDepTree(depth + 1)).map(
      (p) => Dependency.maybe<int>(
        key: _plainKey(p.$1),
      ).map((v) => v != null).when<int>(p.$2).map((v) => v ?? 0),
    ),
    Gen.combine3(
      Gen.integer(min: 0, max: 3),
      _genDepTree(depth + 1),
      _genDepTree(depth + 1),
    ).map(
      (p) => Dependency.maybe<int>(
        key: _plainKey(p.$1),
      ).map((v) => v != null).choose<int>(onTrue: p.$2, onFalse: p.$3),
    ),
  ]);
}

// ---------------------------------------------------------------------------
// Acyclic Module descriptor for structural + runtime localOnly PBT
// ---------------------------------------------------------------------------

typedef _MemberDesc = ({
  int id,
  int
  pubKind, // 0: plain _plainKey(id), 1: into _setKey(0), 2: entry, 3: effect
  List<int> reqPreds,
  bool readsExt,
  bool readsExtSet,
  bool readsLocalSet,
  bool selfReads,
});

typedef _ModuleDesc = ({List<_MemberDesc> members, int originIdx});

final Gen<_ModuleDesc> _genModuleDesc = Gen.integer(min: 1, max: 5).flatMap((
  count,
) {
  final memberGens = <Gen<_MemberDesc>>[
    for (var i = 0; i < count; i++)
      Gen.combine4(
        Gen.integer(min: 0, max: 3),
        Gen.list<int>(
          Gen.integer(min: 0, max: i == 0 ? 0 : i - 1),
          minLength: 0,
          maxLength: i == 0 ? 0 : 2,
        ),
        Gen.combine2(Gen.boolean(), Gen.boolean()),
        Gen.combine2(Gen.boolean(), Gen.boolean()),
      ).map((p) {
        final preds = i == 0 ? const <int>[] : (<int>{...p.$2}.toList());
        return (
          id: i,
          pubKind: p.$1,
          reqPreds: preds,
          readsExt: p.$3.$1,
          readsExtSet: p.$3.$2,
          readsLocalSet: p.$4.$1,
          selfReads: p.$4.$2,
        );
      }),
  ];
  return Gen.combine2(
    Gen.integer(min: 0, max: 2),
    memberGens.length == 1
        ? memberGens.single.map((m) => <_MemberDesc>[m])
        : _sequenceList(memberGens),
  ).map((p) => (members: p.$2, originIdx: p.$1));
});

Gen<List<T>> _sequenceList<T>(List<Gen<T>> gens) {
  if (gens.isEmpty) return Gen.constant(<T>[]);
  var acc = gens.first.map((v) => <T>[v]);
  for (var i = 1; i < gens.length; i++) {
    acc = Gen.combine2(acc, gens[i]).map((p) => <T>[...p.$1, p.$2]);
  }
  return acc;
}

const _extKey = TypedIdentityKey<int>.named('external');
const _extSetKey = DiSetKey<int>(name: 'externalSet');
const _localSetKey = DiSetKey<int>(name: 'localSet');
const _localMapKey = DiMapKey<int>(name: 'localMap');

Module _materializeModule(_ModuleDesc desc, {bool onlyAcyclicSet = true}) {
  // Only target published keys so generated local reads resolve.
  final plainPubs = <int>{
    for (final m in desc.members)
      if (m.pubKind == 0) m.id,
  };
  var maxSetContribId = -1;
  for (final m in desc.members) {
    if (m.pubKind == 1 && m.id > maxSetContribId) maxSetContribId = m.id;
  }
  final components = <ComponentBase>[];
  for (final m in desc.members) {
    Dependency<int> dep = Dependency<int>(create: () => m.id + 1);
    for (final pred in m.reqPreds) {
      if (plainPubs.contains(pred)) {
        dep = (
          dep,
          Dependency.require<int>(key: _plainKey(pred)),
        ).zip.map((r) => r.$1 + r.$2);
      }
    }
    if (m.readsExt) {
      dep = (
        dep,
        Dependency.require<int>(key: _extKey),
      ).zip.map((r) => r.$1 + r.$2);
    }
    if (m.readsExtSet) {
      dep = (
        dep,
        Dependency.requireSet<int>(key: _extSetKey),
      ).zip.map((r) => r.$1 + r.$2.length);
    }
    if (m.readsLocalSet && (!onlyAcyclicSet || m.id > maxSetContribId)) {
      // Only members strictly after all set contributors read _localSetKey.
      dep = (
        dep,
        Dependency.requireSet<int>(key: _localSetKey),
      ).zip.map((r) => r.$1 + r.$2.length);
    }
    if (m.selfReads && m.pubKind == 0) {
      dep = (
        dep,
        Dependency.require<int>(key: _plainKey(m.id)),
      ).zip.map((r) => r.$1 + r.$2 + 100);
    }

    components.add(switch (m.pubKind) {
      0 => Component<int>(key: _plainKey(m.id), dependency: dep),
      1 => Component<int>.into(key: _localSetKey, dependency: dep),
      2 => Component<int>(
        key: _localMapKey.entryKey('e${m.id}'),
        dependency: dep,
      ),
      _ => Component<int>.effect(dependency: dep),
    });
  }
  return Module(debugLabel: 'mod${desc.originIdx}', components: components);
}

List<String> _sortedNames(Iterable<IdentityKey> keys) =>
    (<String>{for (final k in keys) '$k'}.toList()..sort());

List<List<String>> _depShape(Dependency<Object?> d) => <List<String>>[
  _sortedNames(d.requires),
  _sortedNames(d.conditionalRequires),
  _sortedNames(d.optional),
  _sortedNames(d.collectionKeys),
  _sortedNames(d.conditionalCollectionKeys),
  _sortedNames(d.optionalCollectionKeys),
];

void main() {
  group('Key algebra monoid, bimodule, naturality, and isUnder PBT', () {
    test('IdentityKey.root acts as two-sided identity', () {
      forAll<IdentityKey>(
        _genDiKey,
        (k) {
          if (k case final TypedIdentityKey<Object?> typed) {
            expect(identical(typed.under(IdentityKey.root), typed), isTrue);
            expect(identical(typed.scoped(IdentityKey.root), typed), isTrue);
            expect(typed.under(IdentityKey.root), typed);
            expect(typed.scoped(IdentityKey.root), typed);
          }
        },
        runs: 200,
        seed: 0x4B455910,
      );
    });

    test(
      'left/right actions satisfy associativity and bimodule commutation',
      () {
        forAll<(IdentityKey, IdentityKey, IdentityKey)>(
          Gen.combine3(_genDiKey, _genPrefix, _genPrefix),
          (t) {
            final (k, a, b) = t;
            if (k case final TypedIdentityKey<Object?> typed) {
              final leftAssoc = typed.under(a).under(b);
              final leftDirect = typed.under(b / a);
              expect(leftAssoc, leftDirect);
              expect(leftAssoc.hashCode, leftDirect.hashCode);
              expect(leftAssoc.runtimeType, typed.runtimeType);

              final rightAssoc = typed.scoped(a).scoped(b);
              final rightDirect = typed.scoped(a / b);
              expect(rightAssoc, rightDirect);
              expect(rightAssoc.hashCode, rightDirect.hashCode);
              expect(rightAssoc.runtimeType, typed.runtimeType);

              final bi1 = typed.under(a).scoped(b);
              final bi2 = typed.scoped(b).under(a);
              expect(bi1, bi2);
              expect(bi1.hashCode, bi2.hashCode);
              expect(bi1.runtimeType, typed.runtimeType);
            }
          },
          runs: 200,
          seed: 0x4B455911,
        );
      },
    );

    test('DiMapEntryKey satisfies naturality with under and scoped', () {
      final mapGen = Gen.oneOf<DiMapKey<int>>(<Gen<DiMapKey<int>>>[
        Gen.constantFrom<String>(_words).map((s) => DiMapKey<int>(name: s)),
        _genNonRootQualifier.map((q) => DiMapKey<int>.key(key: q)),
      ]);
      forAll<(DiMapKey<int>, String, IdentityKey, IdentityKey)>(
        Gen.combine4(
          mapGen,
          Gen.constantFrom<String>(_words),
          _genPrefix,
          _genPrefix,
        ),
        (t) {
          final (mapKey, id, p, q) = t;
          final entry = mapKey.entryKey(id);
          expect(entry.under(p), mapKey.under(p).entryKey(id));
          expect(entry.scoped(q), mapKey.scoped(q).entryKey(id));
          expect(
            entry.under(p).scoped(q),
            mapKey.under(p).scoped(q).entryKey(id),
          );
        },
        runs: 200,
        seed: 0x4B455912,
      );
    });

    test(
      'DiCollectionKey name and toString satisfy observational congruence',
      () {
        forAll<String>(
          Gen.constantFrom<String>(_words),
          (s) {
            final setNamed = DiSetKey<int>(name: s);
            final setErased = DiSetKey<int>.key(
              key: ValueIdentityKey<Object?>(s),
            );
            expect(setErased, setNamed);
            expect(setErased.hashCode, setNamed.hashCode);
            expect(setErased.name, s);
            expect('$setErased', '$setNamed');

            final mapNamed = DiMapKey<int>(name: s);
            final mapErased = DiMapKey<int>.key(
              key: ValueIdentityKey<Object?>(s),
            );
            expect(mapErased, mapNamed);
            expect(mapErased.hashCode, mapNamed.hashCode);
            expect(mapErased.name, s);
            expect('$mapErased', '$mapNamed');
          },
          runs: 100,
          seed: 0x4B455913,
        );
      },
    );

    test('DiIdentityKey.isUnder satisfies reflexivity, containment, and '
        'transitivity', () {
      forAll<(IdentityKey, IdentityKey, IdentityKey)>(
        Gen.combine3(_genDiKey, _genPrefix, _genPrefix),
        (t) {
          final (k, p, q) = t;
          // Reflexivity and root universality.
          expect(k.isUnder(k), isTrue);
          expect(k.isUnder(IdentityKey.root), isTrue);

          if (k case final TypedIdentityKey<Object?> typed) {
            expect(typed.under(p).isUnder(p), isTrue);
            expect(typed.under(q).under(p).isUnder(p), isTrue);
            expect(typed.under(p).isUnder(typed.under(p)), isTrue);
          }

          if (k case final DiMapEntryKey<Object?> entry) {
            expect(entry.isUnder(entry.mapKey), isTrue);
            if (entry.mapKey.isUnder(p)) {
              expect(entry.isUnder(p), isTrue);
            }
          }

          // Prefix transitivity across untyped prefixes: pq = q / p hasPrefix q.
          final pq = q / p;
          expect(pq.hasPrefix(q), isTrue);
          if (k.isUnder(pq)) {
            expect(k.isUnder(q), isTrue);
          }
        },
        runs: 250,
        seed: 0x4B455914,
      );
    });
  });

  group('Dependency and Component key lifting PBT', () {
    test(
      'Dependency.under/scoped satisfy identity, assoc, bimodule, and shape naturality',
      () {
        forAll<(Dependency<int>, IdentityKey, IdentityKey)>(
          Gen.combine3(_genDepTree(0), _genPrefix, _genPrefix),
          (t) {
            final (dep, a, b) = t;
            expect(identical(dep.under(IdentityKey.root), dep), isTrue);
            expect(identical(dep.scoped(IdentityKey.root), dep), isTrue);

            expect(
              _depShape(dep.under(a).under(b)),
              _depShape(dep.under(b / a)),
            );
            expect(
              _depShape(dep.scoped(a).scoped(b)),
              _depShape(dep.scoped(a / b)),
            );
            expect(
              _depShape(dep.under(a).scoped(b)),
              _depShape(dep.scoped(b).under(a)),
            );

            // Shape naturality under prefix action.
            final lifted = dep.under(a);
            expect(
              _sortedNames(lifted.requires),
              _sortedNames([
                for (final k in dep.requires)
                  (k as TypedIdentityKey<Object?>).under(a),
              ]),
            );
            expect(
              _sortedNames(lifted.optional),
              _sortedNames([
                for (final k in dep.optional)
                  (k as TypedIdentityKey<Object?>).under(a),
              ]),
            );
            expect(
              _sortedNames(lifted.collectionKeys),
              _sortedNames([for (final k in dep.collectionKeys) k.under(a)]),
            );
            expect(
              _sortedNames(lifted.optionalCollectionKeys),
              _sortedNames([
                for (final k in dep.optionalCollectionKeys) k.under(a),
              ]),
            );
          },
          runs: 150,
          seed: 0x4B455920,
        );
      },
    );

    test(
      'ReadAll/ReadAllMap under(where) stays eager under predicate mutation and mapN parity',
      () async {
        await forAllAsync<(List<bool>, int, int)>(
          Gen.combine3(
            Gen.list(Gen.boolean(), minLength: 3, maxLength: 3),
            Gen.integer(min: 1, max: 50),
            Gen.integer(min: 1, max: 50),
          ),
          (c) async {
            final (mask, vBase, vShift) = c;
            final k1 = _plainKey(0);
            final k2 = _plainKey(2);
            final k3 = _plainKey(4);
            final p = const ValueIdentityKey<String>('ns');
            final allowed = <IdentityKey>{
              if (mask[0]) k1,
              if (mask[1]) k2,
              if (mask[2]) k3,
            };

            final depReq3 = Dependency.require3<int, int, int>(
              key1: k1,
              key2: k2,
              key3: k3,
            ).under(p, where: allowed.contains);
            final depMapN = depReq3.mapN(
              (a, b, cVal) => a + b * 10 + cVal * 100,
            );
            final depMap = depReq3.map((r) => r.$1 + r.$2 * 10 + r.$3 * 100);
            final depDirect = Dependency3<int, int, int, int>(
              key1: k1,
              key2: k2,
              key3: k3,
              create: (a, b, cVal) => a + b * 10 + cVal * 100,
            ).under(p, where: allowed.contains);

            // Mutate the backing predicate set AFTER building dependencies.
            allowed.clear();

            final scope = Scope(
              module: Module(
                components: [
                  Component<int>.value(
                    value: mask[0] ? vBase : vBase + vShift,
                    key: mask[0] ? k1.under(p) : k1,
                  ),
                  Component<int>.value(
                    value: mask[1] ? vBase + 1 : vBase + 1 + vShift,
                    key: mask[1] ? k2.under(p) : k2,
                  ),
                  Component<int>.value(
                    value: mask[2] ? vBase + 2 : vBase + 2 + vShift,
                    key: mask[2] ? k3.under(p) : k3,
                  ),
                  Component<int>(
                    key: const TypedIdentityKey<int>.named('outMapN'),
                    dependency: depMapN,
                  ),
                  Component<int>(
                    key: const TypedIdentityKey<int>.named('outMap'),
                    dependency: depMap,
                  ),
                  Component<int>(
                    key: const TypedIdentityKey<int>.named('outDirect'),
                    dependency: depDirect,
                  ),
                ],
              ),
            );
            await scope.initialize();
            final rMapN = scope.get<int>(
              key: const TypedIdentityKey<int>.named('outMapN'),
            );
            final rMap = scope.get<int>(
              key: const TypedIdentityKey<int>.named('outMap'),
            );
            final rDirect = scope.get<int>(
              key: const TypedIdentityKey<int>.named('outDirect'),
            );
            expect(rMapN, rMap);
            expect(rDirect, rMap);
            await scope.dispose();
          },
          runs: 80,
          seed: 0x4B455921,
        );
      },
    );

    test(
      'Component.under/scoped preserve metadata across all constructors',
      () {
        forAll<(Dependency<int>, IdentityKey, IdentityKey, int)>(
          Gen.combine4(
            _genDepTree(0),
            _genPrefix,
            _genPrefix,
            Gen.integer(min: 0, max: 3),
          ),
          (t) {
            final (dep, a, b, kind) = t;
            final ComponentBase comp = switch (kind) {
              0 => Component<int>(
                key: _plainKey(0),
                dependency: dep,
                debugLabel: 'lbl',
              ),
              1 => Component<int>.value(
                value: 42,
                key: _plainKey(0),
                debugLabel: 'lbl',
              ),
              2 => Component<int>.into(
                key: _setKey(0),
                dependency: dep,
                debugLabel: 'lbl',
              ),
              _ => Component<int>.effect(dependency: dep, debugLabel: 'lbl'),
            };
            expect(identical(comp.under(IdentityKey.root), comp), isTrue);
            expect(identical(comp.scoped(IdentityKey.root), comp), isTrue);

            final viaChain = comp.under(a).under(b);
            final viaFused = comp.under(b / a);
            expect(viaChain.key, viaFused.key);
            expect(viaChain.contributesTo, viaFused.contributesTo);
            expect(viaChain.debugLabel, 'lbl');
            expect(_sortedNames(viaChain.reads), _sortedNames(viaFused.reads));
          },
          runs: 150,
          seed: 0x4B455922,
        );
      },
    );
  });

  group('Module lifting, homomorphism, localOnly, and prefix PBT', () {
    test(
      'Module.under/scoped satisfy identity, assoc, bimodule, and + homomorphism',
      () {
        forAll<(_ModuleDesc, _ModuleDesc, IdentityKey, IdentityKey)>(
          Gen.combine4(_genModuleDesc, _genModuleDesc, _genPrefix, _genPrefix),
          (t) {
            final (d1, d2, a, b) = t;
            final m1 = _materializeModule(d1);
            final m2 = _materializeModule(d2);

            expect(identical(m1.under(IdentityKey.root), m1), isTrue);
            expect(identical(m1.scoped(IdentityKey.root), m1), isTrue);
            expect(identical(m1.under(a, where: (_) => false), m1), isTrue);

            final left = m1.under(a).under(b);
            final right = m1.under(b / a);
            expect(_sortedNames(left.publishes), _sortedNames(right.publishes));
            expect(_sortedNames(left.requires), _sortedNames(right.requires));
            expect(_sortedNames(left.reads), _sortedNames(right.reads));
            expect(left.contributes, right.contributes);
            expect(left.origins, m1.origins);
            expect(left.debugLabel, m1.debugLabel);

            final bi1 = m1.under(a).scoped(b);
            final bi2 = m1.scoped(b).under(a);
            expect(_sortedNames(bi1.publishes), _sortedNames(bi2.publishes));
            expect(_sortedNames(bi1.reads), _sortedNames(bi2.reads));
            expect(bi1.contributes, bi2.contributes);

            final homLeft = (m1 + m2).under(a);
            final homRight = m1.under(a) + m2.under(a);
            expect(
              _sortedNames(homLeft.publishes),
              _sortedNames(homRight.publishes),
            );
            expect(
              _sortedNames(homLeft.requires),
              _sortedNames(homRight.requires),
            );
            expect(_sortedNames(homLeft.reads), _sortedNames(homRight.reads));
            expect(homLeft.contributes, homRight.contributes);
            expect(homLeft.origins, homRight.origins);
          },
          runs: 150,
          seed: 0x4B455930,
        );
      },
    );

    test(
      'Module.under(localOnly: true) preserves external and self-reads',
      () async {
        await forAllAsync<_ModuleDesc>(
          _genModuleDesc,
          (desc) async {
            final feature = _materializeModule(desc);
            final nsA = UniqueIdentityKey('tenantA');
            final nsB = UniqueIdentityKey('tenantB');

            final scopedA = feature.under(nsA, localOnly: true);
            final scopedB = feature.under(nsB, localOnly: true);

            // localOnly keeps external & self-read requirements unchanged.
            expect(
              _sortedNames(scopedA.requires),
              _sortedNames(feature.requires),
            );

            final parent = Scope(
              module: Module(
                components: [
                  Component<int>.value(value: 7, key: _extKey),
                  Component<int>.into(
                    key: _extSetKey,
                    dependency: Dependency(create: () => 11),
                  ),
                  // Supply ancestor values for self-reading members.
                  for (final m in desc.members)
                    if (m.pubKind == 0 && m.selfReads)
                      Component<int>.value(
                        value: 1000 + m.id,
                        key: _plainKey(m.id),
                      ),
                ],
              ),
            );
            await parent.initialize();

            final child = parent.child(module: scopedA + scopedB);
            await child.initialize();

            for (final m in desc.members) {
              if (m.pubKind == 0) {
                expect(
                  child.get<int>(key: _plainKey(m.id).under(nsA)),
                  greaterThan(0),
                );
                expect(
                  child.get<int>(key: _plainKey(m.id).under(nsB)),
                  greaterThan(0),
                );
              } else if (m.pubKind == 2) {
                expect(
                  child.get<int>(
                    key: _localMapKey.under(nsA).entryKey('e${m.id}'),
                  ),
                  greaterThan(0),
                );
              }
            }
            await child.dispose();
            await parent.dispose();
          },
          runs: 80,
          seed: 0x4B455931,
        );
      },
    );

    test('Module.wherePrefix and withoutPrefix partition members cleanly', () {
      forAll<(_ModuleDesc, _ModuleDesc, IdentityKey)>(
        Gen.combine3(_genModuleDesc, _genModuleDesc, _genPrefix),
        (t) {
          final (d1, d2, prefix) = t;
          final ns = const ValueIdentityKey<String>('isolated') / prefix;
          final m1 = _materializeModule(d1).under(ns);
          final m2 = _materializeModule(d2);
          final combined = Module.all(debugLabel: 'root', modules: [m1, m2]);

          final matched = combined.wherePrefix(ns);
          final unmatched = combined.withoutPrefix(ns);

          expect(
            matched.components.length + unmatched.components.length,
            combined.components.length,
          );
          expect(matched.debugLabel, 'root');
          expect(unmatched.debugLabel, 'root');

          // Every matched member is under `ns`; no effect is ever matched.
          for (final c in matched.components) {
            expect(c.key != null || c.contributesTo != null, isTrue);
            final underKey = c.key?.isUnder(ns) ?? false;
            final underSet = c.contributesTo?.isUnder(ns) ?? false;
            expect(underKey || underSet, isTrue);
          }

          // No unmatched member is under `ns`, and every effect stays there.
          for (final c in unmatched.components) {
            expect(c.key?.isUnder(ns) ?? false, isFalse);
            expect(c.contributesTo?.isUnder(ns) ?? false, isFalse);
          }
          final totalEffects = combined.components
              .where((c) => c.key == null && c.contributesTo == null)
              .length;
          final keptEffects = unmatched.components
              .where((c) => c.key == null && c.contributesTo == null)
              .length;
          expect(keptEffects, totalEffects);
        },
        runs: 150,
        seed: 0x4B455932,
      );
    });
  });
}
