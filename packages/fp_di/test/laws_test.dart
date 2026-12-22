// Property-based law tests for the algebra of `fp_di`.
//
// These are the laws that the README section "Laws" states. Each law holds as
// stated here. The shape laws (1-5) and the module laws (6-13) are pure: they
// read only the derived shape of a `Dependency`, a `Component`, or a
// `Module`, and run no scope. The value laws (14-18) run a `Scope`. They hold
// for the published value of an activation that no cancellation interrupts.
//
// A `map` step is a cancellation checkpoint. When a cancellation arrives
// between two steps, `d.map((x) => x)` stops where `d` completes, so
// `d.map(id)` is not the same as `d`. The value laws state their condition
// ("no cancellation") and no test here cancels an activation.
//
// `temporal_prop` generates the cases and shrinks a failing case to a minimal
// counterexample. `forAllAsync` runs an async body, so every law, value laws
// included, uses `test` and `forAllAsync`.
import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Key universe

const int _keyCount = 6;

/// The keys `k0` ... `k5`, all of one type.
final List<TypedIdentityKey<int>> _keys = <TypedIdentityKey<int>>[
  for (var i = 0; i < _keyCount; i++) TypedIdentityKey<int>.named('k$i'),
];

/// The collection keys `s0` and `s1`.
final List<DiSetKey<int>> _sets = <DiSetKey<int>>[
  DiSetKey<int>(name: 's0'),
  DiSetKey<int>(name: 's1'),
];

/// The key that a value law reads the result from.
final TypedIdentityKey<int> _outKey = TypedIdentityKey<int>.named('out');

// ---------------------------------------------------------------------------
// Dependency descriptors

/// One step of a generated dependency: `(kind, index)`.
///
/// Kinds: 0 requires `k[index]`, 1 reads `k[index]` optionally, 2 requires
/// `s[index % 2]`, 3 reads `s[index % 2]` optionally, 4 is a `map` step.
typedef Atom = (int, int);

/// A generated dependency: `(atoms, published key or -1)`.
typedef MemberSpec = (List<Atom>, int);

/// A generated module: `(members, label index or -1)`.
typedef ModuleSpec = (List<MemberSpec>, int);

Dependency<int> _build(List<Atom> atoms) {
  var d = Dependency<int>(create: () => 0);
  for (final (kind, i) in atoms) {
    d = switch (kind) {
      0 => (
        d,
        Dependency.require<int>(key: _keys[i]),
      ).zip.map<int>((r) => r.$1 + r.$2),
      1 => (
        d,
        Dependency.maybe<int>(key: _keys[i]),
      ).zip.map<int>((r) => r.$1 + (r.$2 ?? 0)),
      2 => (
        d,
        Dependency.requireSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      3 => (
        d,
        Dependency.maybeSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      _ => d.map<int>((x) => x + 1),
    };
  }
  return d;
}

ComponentBase _member(MemberSpec spec) {
  final d = _build(spec.$1);
  final key = spec.$2;
  return key < 0
      ? Component<int>.effect(dependency: d)
      : Component<int>(dependency: d, key: _keys[key]);
}

Module _module(ModuleSpec spec) => Module(
  components: <ComponentBase>[for (final m in spec.$1) _member(m)],
  debugLabel: spec.$2 < 0 ? null : 'm${spec.$2}',
);

// ---------------------------------------------------------------------------
// Shape helpers

/// The sorted names of [keys]. Each key prints its type and its name.
List<String> _names(Iterable<IdentityKey> keys) =>
    (<String>{for (final key in keys) '$key'}.toList()..sort());

/// The four key sets of [d]: requires, optional, collection, optional
/// collection.
List<List<String>> _shape(Dependency<Object?> d) => <List<String>>[
  _names(d.requires),
  _names(d.optional),
  _names(d.collectionKeys),
  _names(d.optionalCollectionKeys),
];

/// The shape that [atoms] state, computed without a `Dependency`.
List<List<String>> _oracleShape(List<Atom> atoms) => <List<String>>[
  _names([
    for (final (kind, i) in atoms)
      if (kind == 0) _keys[i],
  ]),
  _names([
    for (final (kind, i) in atoms)
      if (kind == 1) _keys[i],
  ]),
  _names([
    for (final (kind, i) in atoms)
      if (kind == 2) _sets[i % 2],
  ]),
  _names([
    for (final (kind, i) in atoms)
      if (kind == 3) _sets[i % 2],
  ]),
];

/// The union of shapes, one key set at a time.
List<List<String>> _unionShape(Iterable<List<List<String>>> shapes) =>
    <List<String>>[
      for (var part = 0; part < 4; part++)
        (<String>{for (final shape in shapes) ...shape[part]}.toList()..sort()),
    ];

/// The names in [a] that [b] does not hold.
List<String> _missing(Iterable<IdentityKey> a, Iterable<IdentityKey> b) {
  final held = _names(b).toSet();
  return _names(a).where((name) => !held.contains(name)).toList();
}

// ---------------------------------------------------------------------------
// Generators

final Gen<Atom> _atom = Gen.combine2(
  Gen.integer(min: 0, max: 4),
  Gen.integer(min: 0, max: _keyCount - 1),
);

final Gen<List<Atom>> _atoms = Gen.list(_atom, maxLength: 6);

final Gen<MemberSpec> _memberSpec = Gen.combine2(
  Gen.list(_atom, maxLength: 4),
  Gen.integer(min: -1, max: _keyCount - 1),
);

final Gen<ModuleSpec> _moduleSpec = Gen.combine2(
  Gen.list(_memberSpec, maxLength: 6),
  Gen.integer(min: -1, max: 2),
);

final Gen<Set<int>> _keyIndexes = Gen.set(
  Gen.integer(min: 0, max: _keyCount - 1),
  maxLength: _keyCount,
);

// ---------------------------------------------------------------------------
// Law runner

final Map<String, int> _runs = <String, int>{};

/// Registers one law as a property test with [examples] cases.
void _law<T>(
  String name,
  Gen<T> arbitrary,
  FutureOr<void> Function(T example) check, {
  int examples = 200,
}) {
  test(name, () async {
    await forAllAsync<T>(arbitrary, (T example) async {
      _runs[name] = (_runs[name] ?? 0) + 1;
      await check(example);
    }, runs: examples);
  });
}

// ---------------------------------------------------------------------------
// Scope helpers for the value laws

/// A generated value case: the atoms plus the published values.
///
/// `values[i]` is the value of `k[i]`. `flags[i]` publishes `k[i]` even when
/// no atom requires it. A required key is always published.
typedef ValueCase = (List<Atom>, List<int>, List<bool>);

/// Atoms without collection reads: only kinds 0, 1, and 4.
final Gen<List<Atom>> _valueAtoms = Gen.list(
  Gen.combine2(
    Gen.constantFrom<int>(<int>[0, 1, 4]),
    Gen.integer(min: 0, max: _keyCount - 1),
  ),
  maxLength: 6,
);

final Gen<List<int>> _values = Gen.list(
  Gen.integer(min: -50, max: 50),
  minLength: _keyCount,
  maxLength: _keyCount,
);

final Gen<List<bool>> _flags = Gen.list(
  Gen.boolean(),
  minLength: _keyCount,
  maxLength: _keyCount,
);

/// The published values for the atom lists: every required key, and the
/// flagged keys.
Map<int, int> _published(
  Iterable<List<Atom>> atomLists,
  List<int> values,
  List<bool> flags,
) {
  final required = <int>{
    for (final atoms in atomLists)
      for (final (kind, i) in atoms)
        if (kind == 0) i,
  };
  return <int, int>{
    for (var i = 0; i < _keyCount; i++)
      if (flags[i] || required.contains(i)) i: values[i],
  };
}

/// The value of the atoms, computed without a `Dependency`.
int _oracleValue(List<Atom> atoms, Map<int, int> published) {
  var acc = 0;
  for (final (kind, i) in atoms) {
    acc = switch (kind) {
      0 => acc + published[i]!,
      1 => acc + (published[i] ?? 0),
      _ => acc + 1,
    };
  }
  return acc;
}

/// Runs [d] in a scope next to the value components in [published], and
/// returns the value that the component of [d] publishes.
Future<T> _valueOf<T>(Dependency<T> d, Map<int, int> published) async {
  final key = TypedIdentityKey<T>.named('out');
  final scope = Scope(
    module: Module(
      components: <ComponentBase>[
        for (final entry in published.entries)
          Component<int>.value(value: entry.value, key: _keys[entry.key]),
        Component<T>(dependency: d, key: key),
      ],
    ),
  );
  try {
    await scope.initialize();
    return scope.get<T>(key: key);
  } finally {
    await scope.dispose();
  }
}

// ---------------------------------------------------------------------------
// Chains for the release laws

final List<TypedIdentityKey<int>> _chainKeys = <TypedIdentityKey<int>>[
  for (var i = 0; i < 8; i++) TypedIdentityKey<int>.named('c$i'),
];

/// One step of a chain: it logs its creation, and fails when [failAt] is
/// its index.
int _step(int index, int? failAt, List<int> created, int input) {
  created.add(index);
  if (failAt == index) throw StateError('step $index fails');
  return input + 1;
}

FutureOr<void> Function(int)? _release(
  int index,
  List<bool> hasDispose,
  List<int> disposed,
) => hasDispose[index] ? (_) => disposed.add(index) : null;

/// A chain of [n] steps inside one dependency: each step is a `map` of the
/// step before.
Dependency<int> _innerChain(
  int n,
  List<bool> hasDispose,
  int? failAt,
  List<int> created,
  List<int> disposed,
) {
  var d = Dependency<int>(
    create: () => _step(0, failAt, created, -1),
    dispose: _release(0, hasDispose, disposed),
  );
  for (var i = 1; i < n; i++) {
    d = d.map<int>(
      (x) => _step(i, failAt, created, x),
      dispose: _release(i, hasDispose, disposed),
    );
  }
  return d;
}

/// A chain of [n] components: step `i` reads the key of step `i - 1`.
Module _componentChain(
  int n,
  List<bool> hasDispose,
  int? failAt,
  List<int> created,
  List<int> disposed,
) => Module(
  components: <ComponentBase>[
    Component<int>(
      dependency: Dependency<int>(
        create: () => _step(0, failAt, created, -1),
        dispose: _release(0, hasDispose, disposed),
      ),
      key: _chainKeys[0],
    ),
    for (var i = 1; i < n; i++)
      Component<int>(
        dependency: Dependency.require<int>(key: _chainKeys[i - 1]).map<int>(
          (x) => _step(i, failAt, created, x),
          dispose: _release(i, hasDispose, disposed),
        ),
        key: _chainKeys[i],
      ),
  ],
);

/// The indexes below [bound] that own a dispose function, newest first.
List<int> _reverseReleases(int bound, List<bool> hasDispose) => <int>[
  for (var i = bound - 1; i >= 0; i--)
    if (hasDispose[i]) i,
];

final Gen<int> _chainLength = Gen.integer(min: 1, max: 8);

final Gen<List<bool>> _chainFlags = Gen.list(
  Gen.boolean(),
  minLength: 8,
  maxLength: 8,
);

// ---------------------------------------------------------------------------
// Trees of scopes for the laws of the holds

/// A generated tree: `(size, parents, readsParent, failing)`.
///
/// The scope `i` below the root has the parent `parents[i - 1] % i`. Each
/// scope holds two members, `s{i}a` and `s{i}b`. `b` reads the `a` of its
/// scope, and also the `b` of the parent scope when `readsParent[i]` is true,
/// so the release order of the tree is not flat. When `failing` is not
/// negative, the member `failing % (2 * size)` throws from its dispose
/// function after it logs its release.
typedef TreeSpec = (int, List<int>, List<bool>, int);

/// A generated disposal with holds: `(tree, target, holds)`.
///
/// `holds` is `(holds, order, waitFirst)`. A hold is `(scope, labelled)`.
/// `order` ranks the closes of the holds, and `waitFirst` makes a law call
/// `dispose()` before it calls `dispose(ignoreHolds: true)`.
typedef HoldCase = (TreeSpec, int, (List<(int, bool)>, List<int>, bool));

final Gen<TreeSpec> _treeSpec = Gen.combine4(
  Gen.integer(min: 1, max: 4),
  Gen.list(Gen.integer(min: 0, max: 2), minLength: 3, maxLength: 3),
  Gen.list(Gen.boolean(), minLength: 4, maxLength: 4),
  Gen.integer(min: -3, max: 7),
);

final Gen<HoldCase> _holdCase = Gen.combine3(
  _treeSpec,
  Gen.integer(min: 0, max: 3),
  Gen.combine3(
    Gen.list(
      Gen.combine2(Gen.integer(min: 0, max: 3), Gen.boolean()),
      minLength: 1,
      maxLength: 5,
    ),
    Gen.list(Gen.integer(min: 0, max: 9), minLength: 5, maxLength: 5),
    Gen.boolean(),
  ),
);

/// A scope tree that logs the release of its members.
final class _HoldTree {
  _HoldTree(this.size, this.parents, this.scopes, this.log);

  final int size;

  /// The parent index of each scope, -1 for the root.
  final List<int> parents;
  final List<Scope> scopes;
  final List<String> log;

  /// Whether scope [i] is [ancestor] or one of its descendants.
  bool inSubtree(int i, int ancestor) {
    for (var at = i; at >= 0; at = parents[at]) {
      if (at == ancestor) return true;
    }
    return false;
  }
}

Future<_HoldTree> _holdTree(TreeSpec spec) async {
  final (size, rawParents, readsParent, failing) = spec;
  final log = <String>[];
  final parents = <int>[
    -1,
    for (var i = 1; i < size; i++) rawParents[i - 1] % i,
  ];
  final failIndex = failing < 0 ? -1 : failing % (2 * size);
  final keysA = <TypedIdentityKey<String>>[
    for (var i = 0; i < size; i++) TypedIdentityKey<String>.named('s${i}a'),
  ];
  final keysB = <TypedIdentityKey<String>>[
    for (var i = 0; i < size; i++) TypedIdentityKey<String>.named('s${i}b'),
  ];
  void Function(String) release(int member, String name) => (_) {
    log.add(name);
    if (member == failIndex) throw StateError('$name fails');
  };

  Module moduleOf(int i) {
    final parent = parents[i];
    return Module(
      components: <ComponentBase>[
        Component<String>(
          dependency: Dependency<String>(
            create: () => 's${i}a',
            dispose: release(2 * i, 's${i}a'),
          ),
          key: keysA[i],
        ),
        Component<String>(
          dependency: parent >= 0 && readsParent[i]
              ? Dependency2<String, String, String>(
                  key1: keysA[i],
                  key2: keysB[parent],
                  create: (a, b) => '$a.$b',
                  dispose: release(2 * i + 1, 's${i}b'),
                )
              : Dependency1<String, String>(
                  key1: keysA[i],
                  create: (a) => '$a.b',
                  dispose: release(2 * i + 1, 's${i}b'),
                ),
          key: keysB[i],
        ),
      ],
    );
  }

  final scopes = <Scope>[];
  for (var i = 0; i < size; i++) {
    final scope = i == 0
        ? Scope(module: moduleOf(0))
        : scopes[parents[i]].child(module: moduleOf(i));
    scopes.add(await scope.initialize());
  }
  return _HoldTree(size, parents, scopes, log);
}

/// One `dispose` call: how often it completed, and with which result.
final class _Call {
  _Call(Future<void> future) {
    future.then<void>(
      (_) {
        completions++;
        outcome = 'ok';
      },
      onError: (Object e) {
        completions++;
        outcome = '${e.runtimeType}';
      },
    );
  }

  int completions = 0;
  String? outcome;
}

/// The release trace and the result of the same disposal without a hold.
Future<(List<String>, String)> _withoutHolds(TreeSpec spec, int target) async {
  final tree = await _holdTree(spec);
  final call = _Call(tree.scopes[target].dispose());
  await _settle(tree.scopes[target].dispose());
  await pumpEventQueue();
  expect(call.completions, 1);
  final trace = List<String>.of(tree.log);
  await _settle(tree.scopes[0].dispose());
  return (trace, call.outcome!);
}

/// Takes the holds of [holds] in order, and returns them by index.
List<DisposeHold> _takeHolds(_HoldTree tree, List<(int, bool)> holds) => [
  for (var h = 0; h < holds.length; h++)
    tree.scopes[holds[h].$1 % tree.size].disposeHold(
      debugLabel: holds[h].$2 ? 'hold$h' : null,
    ),
];

/// The indexes of the holds in the generated close order. The rank decides,
/// and the index breaks a tie.
List<int> _closeOrder(int count, List<int> ranks) =>
    (<int>[for (var h = 0; h < count; h++) h]..sort((a, b) {
      final byRank = ranks[a].compareTo(ranks[b]);
      return byRank != 0 ? byRank : a.compareTo(b);
    }));

const Duration _holdTimeout = Duration(seconds: 5);

/// Waits for [future] up to the time limit, and drops its error: a law
/// compares the result through a [_Call].
Future<void> _settle(Future<void> future) => future
    .timeout(_holdTimeout)
    .then<void>(
      (_) {},
      onError: (Object e) {
        if (e is TimeoutException) throw e;
      },
    );

/// The parent index of scope [i] in the tree of [spec].
int _parentOf(TreeSpec spec, int i) => spec.$2[i - 1] % i;

// ---------------------------------------------------------------------------

/// A value type with a core-free key, to test the default key.
final class _Tag {
  const _Tag(this.value);
  final int value;
}

void main() {
  tearDownAll(() {
    final names = _runs.keys.toList()..sort();
    print(
      'laws: examples per law: '
      '${[for (final name in names) '$name=${_runs[name]}'].join('; ')}',
    );
  });

  group('shape laws', () {
    _law<(List<Atom>, List<Atom>)>(
      '1a shape of (d1, d2).zip is the union of the two shapes',
      Gen.combine2(_atoms, _atoms),
      (c) {
        final d1 = _build(c.$1);
        final d2 = _build(c.$2);
        expect(
          _shape((d1, d2).zip),
          equals(_unionShape([_shape(d1), _shape(d2)])),
        );
      },
    );

    _law<(List<Atom>, List<Atom>, List<Atom>)>(
      '1b shape of (d1, d2, d3).zip is the union of the three shapes',
      Gen.combine3(_atoms, _atoms, _atoms),
      (c) {
        final d1 = _build(c.$1);
        final d2 = _build(c.$2);
        final d3 = _build(c.$3);
        expect(
          _shape((d1, d2, d3).zip),
          equals(_unionShape([_shape(d1), _shape(d2), _shape(d3)])),
        );
      },
    );

    _law<(List<Atom>, int, int)>(
      '2 map, map with dispose, and lazy keep the shape',
      Gen.combine3(
        _atoms,
        Gen.integer(min: -9, max: 9),
        Gen.integer(min: -9, max: 9),
      ),
      (c) {
        final d = _build(c.$1);
        final a = c.$2;
        final b = c.$3;
        final shape = _shape(d);
        expect(_shape(d.map<int>((x) => x * a + b)), equals(shape));
        expect(
          _shape(d.map<int>((x) => x * a + b, dispose: (_) {})),
          equals(shape),
        );
        expect(_shape(d.lazy()), equals(shape));
      },
    );

    _law<(List<Atom>, List<Atom>, List<Atom>)>(
      '3 zip reassociation keeps the shape',
      Gen.combine3(_atoms, _atoms, _atoms),
      (c) {
        final a = _build(c.$1);
        final b = _build(c.$2);
        final x = _build(c.$3);
        expect(
          _shape(((a, b).zip, x).zip),
          equals(_shape((a, (b, x).zip).zip)),
        );
      },
    );

    _law<List<Atom>>(
      '4 generated dependency has exactly the requires and optional it '
      'was built from',
      _atoms,
      (atoms) {
        expect(_shape(_build(atoms)), equals(_oracleShape(atoms)));
      },
    );
  });

  group('component laws', () {
    _law<(List<Atom>, int)>(
      '5 component reports the shape of its dependency, its key, and its '
      'reads',
      Gen.combine2(_atoms, Gen.integer(min: -1, max: _keyCount - 1)),
      (c) {
        final d = _build(c.$1);
        final keyIndex = c.$2;
        final ComponentBase component = keyIndex < 0
            ? Component<int>.effect(dependency: d)
            : Component<int>(dependency: d, key: _keys[keyIndex]);
        expect(_names(component.requires), equals(_names(d.requires)));
        expect(_names(component.optional), equals(_names(d.optional)));
        expect(
          _names(component.collectionKeys),
          equals(_names(d.collectionKeys)),
        );
        expect(
          _names(component.optionalCollectionKeys),
          equals(_names(d.optionalCollectionKeys)),
        );
        if (keyIndex < 0) {
          expect(component.key, isNull);
        } else {
          expect(component.key, equals(_keys[keyIndex]));
        }
        expect(
          _names(component.reads),
          equals(
            (<String>{for (final part in _oracleShape(c.$1)) ...part}.toList()
              ..sort()),
          ),
        );
      },
    );

    test('5 without a key, a component of a core-free type publishes '
        'TypedIdentityKey<T>()', () {
      final component = Component<_Tag>(
        dependency: Dependency<int>(create: () => 1).map<_Tag>(_Tag.new),
      );
      expect(component.key, equals(TypedIdentityKey<_Tag>()));
    });

    test('5 without a key, a component of a core type needs a name', () {
      expect(
        () => Component<int>(dependency: Dependency<int>(create: () => 1)),
        throwsArgumentError,
      );
    });
  });

  group('module laws', () {
    _law<ModuleSpec>(
      '6 publishes(m) is the union of the member keys',
      _moduleSpec,
      (spec) {
        final m = _module(spec);
        final expected = <IdentityKey>{
          for (final member in spec.$1)
            if (member.$2 >= 0) _keys[member.$2],
        };
        expect(_names(m.publishes), equals(_names(expected)));
      },
    );

    _law<ModuleSpec>(
      '7 requires(m) is the union of the member requires that no other '
      'member publishes',
      _moduleSpec,
      (spec) {
        final m = _module(spec);
        final expected = <IdentityKey>{};
        for (var i = 0; i < spec.$1.length; i++) {
          for (final (kind, index) in spec.$1[i].$1) {
            if (kind != 0) continue;
            var publishedElsewhere = false;
            for (var j = 0; j < spec.$1.length; j++) {
              if (j != i && spec.$1[j].$2 == index) publishedElsewhere = true;
            }
            if (!publishedElsewhere) expected.add(_keys[index]);
          }
        }
        expect(_names(m.requires), equals(_names(expected)));
      },
    );

    _law<ModuleSpec>('8 requires(m) is a subset of reads(m)', _moduleSpec, (
      spec,
    ) {
      final m = _module(spec);
      expect(_missing(m.requires, m.reads), isEmpty);
    });

    _law<(ModuleSpec, ModuleSpec, ModuleSpec)>(
      '9 + is associative on components and origins, and Module.all agrees',
      Gen.combine3(_moduleSpec, _moduleSpec, _moduleSpec),
      (c) {
        final m1 = _module(c.$1);
        final m2 = _module(c.$2);
        final m3 = _module(c.$3);
        final left = (m1 + m2) + m3;
        final right = m1 + (m2 + m3);
        final all = Module.all(modules: <Module>[m1, m2, m3]);
        final flat = <ComponentBase>[
          ...m1.components,
          ...m2.components,
          ...m3.components,
        ];
        final origins = <String?>[...m1.origins, ...m2.origins, ...m3.origins];
        for (final m in <Module>[left, right, all]) {
          expect(m.components, orderedEquals(flat));
          expect(m.origins, equals(origins));
        }
      },
    );

    _law<ModuleSpec>('10 the empty module is an identity of +', _moduleSpec, (
      spec,
    ) {
      final m = _module(spec);
      final empty = Module(components: <ComponentBase>[]);
      for (final sum in <Module>[empty + m, m + empty]) {
        expect(sum.components, orderedEquals(m.components));
        expect(sum.origins, equals(m.origins));
      }
    });

    _law<(ModuleSpec, ModuleSpec)>(
      '11 publishes(m1 + m2) is publishes(m1) union publishes(m2)',
      Gen.combine2(_moduleSpec, _moduleSpec),
      (c) {
        final m1 = _module(c.$1);
        final m2 = _module(c.$2);
        expect(
          _names((m1 + m2).publishes),
          equals(_names(<IdentityKey>{...m1.publishes, ...m2.publishes})),
        );
      },
    );

    _law<(ModuleSpec, ModuleSpec)>(
      '12 requires(m1 + m2) is a subset of requires(m1) union requires(m2)',
      Gen.combine2(_moduleSpec, _moduleSpec),
      (c) {
        final m1 = _module(c.$1);
        final m2 = _module(c.$2);
        expect(
          _missing((m1 + m2).requires, <IdentityKey>{
            ...m1.requires,
            ...m2.requires,
          }),
          isEmpty,
        );
      },
    );

    _law<(ModuleSpec, Set<int>, Set<int>)>(
      '13 requiring and withoutRequiring partition the members in '
      'declaration order',
      Gen.combine3(_moduleSpec, _keyIndexes, _keyIndexes),
      (c) {
        final m = _module(c.$1);
        final keys = <IdentityKey>[for (final i in c.$2) _keys[i]];
        final ancestors = <IdentityKey>[for (final i in c.$3) _keys[i]];
        final membersBefore = List<ComponentBase>.of(m.components);
        final originsBefore = List<String?>.of(m.origins);
        final requiresBefore = _names(m.requires);

        final with_ = m.requiring(keys: keys, ancestorKeys: ancestors);
        final without = m.withoutRequiring(keys: keys, ancestorKeys: ancestors);

        List<int> indexes(Module part) => <int>[
          for (final member in part.components)
            m.components.indexWhere((x) => identical(x, member)),
        ];
        final inWith = indexes(with_);
        final inWithout = indexes(without);
        expect(inWith, orderedEquals(<int>[...inWith]..sort()));
        expect(inWithout, orderedEquals(<int>[...inWithout]..sort()));
        expect(inWith, isNot(contains(-1)));
        expect(inWithout, isNot(contains(-1)));
        expect(
          <int>[...inWith, ...inWithout]..sort(),
          orderedEquals(<int>[for (var i = 0; i < m.components.length; i++) i]),
        );
        expect(
          with_.origins,
          equals(<String?>[for (final i in inWith) m.origins[i]]),
        );
        expect(
          without.origins,
          equals(<String?>[for (final i in inWithout) m.origins[i]]),
        );

        final keyNames = _names(keys).toSet();
        for (final member in without.components) {
          expect(
            _names(member.requires).where(keyNames.contains),
            isEmpty,
            reason: 'a member of withoutRequiring reads a key of K',
          );
        }
        expect(
          _missing(without.requires, <IdentityKey>{
            ...m.requires,
            ...ancestors,
          }),
          isEmpty,
        );

        expect(m.components, orderedEquals(membersBefore));
        expect(m.origins, equals(originsBefore));
        expect(_names(m.requires), equals(requiresBefore));
      },
    );
  });

  group('value laws (no cancellation)', () {
    _law<ValueCase>(
      '4v generated dependency computes the value it was built from',
      Gen.combine3(_valueAtoms, _values, _flags),
      (c) async {
        final published = _published([c.$1], c.$2, c.$3);
        expect(
          await _valueOf<int>(_build(c.$1), published),
          equals(_oracleValue(c.$1, published)),
        );
      },
      examples: 50,
    );

    _law<ValueCase>(
      '14 functor identity: d.map(id) has the value of d',
      Gen.combine3(_valueAtoms, _values, _flags),
      (c) async {
        final published = _published([c.$1], c.$2, c.$3);
        final d = _build(c.$1);
        expect(
          await _valueOf<int>(d.map<int>((x) => x), published),
          equals(await _valueOf<int>(d, published)),
        );
      },
      examples: 50,
    );

    _law<(ValueCase, (int, int), (int, int))>(
      '15 functor composition: d.map(f).map(g) is d.map(g after f)',
      Gen.combine3(
        Gen.combine3(_valueAtoms, _values, _flags),
        Gen.combine2(
          Gen.integer(min: -9, max: 9),
          Gen.integer(min: -9, max: 9),
        ),
        Gen.combine2(
          Gen.integer(min: -9, max: 9),
          Gen.integer(min: -9, max: 9),
        ),
      ),
      (c) async {
        final (value, (a, b), (p, q)) = c;
        final published = _published([value.$1], value.$2, value.$3);
        final d = _build(value.$1);
        int f(int x) => x * a + b;
        int g(int x) => x * p + q;
        expect(
          await _valueOf<int>(d.map<int>(f).map<int>(g), published),
          equals(await _valueOf<int>(d.map<int>((x) => g(f(x))), published)),
        );
      },
      examples: 50,
    );

    _law<(List<Atom>, List<Atom>, List<Atom>, List<int>, List<bool>)>(
      '16 zip reassociation: ((a, b), c) and (a, (b, c)) hold the same '
      'values',
      Gen.combine5(_valueAtoms, _valueAtoms, _valueAtoms, _values, _flags),
      (c) async {
        final (a, b, x, values, flags) = c;
        final published = _published([a, b, x], values, flags);
        final da = _build(a);
        final db = _build(b);
        final dx = _build(x);
        final left = await _valueOf<((int, int), int)>(
          ((da, db).zip, dx).zip,
          published,
        );
        final right = await _valueOf<(int, (int, int))>(
          (da, (db, dx).zip).zip,
          published,
        );
        expect((
          left.$1.$1,
          left.$1.$2,
          left.$2,
        ), equals((right.$1, right.$2.$1, right.$2.$2)));
        expect(left.$1.$1, equals(_oracleValue(a, published)));
        expect(left.$1.$2, equals(_oracleValue(b, published)));
        expect(left.$2, equals(_oracleValue(x, published)));
      },
      examples: 50,
    );

    _law<(int, List<bool>)>(
      '17a reverse release: a chain of components disposes in reverse '
      'creation order',
      Gen.combine2(_chainLength, _chainFlags),
      (c) async {
        final (n, hasDispose) = c;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          module: _componentChain(n, hasDispose, null, created, disposed),
        );
        await scope.initialize();
        expect(created, orderedEquals(<int>[for (var i = 0; i < n; i++) i]));
        expect(disposed, isEmpty);
        await scope.dispose();
        expect(disposed, orderedEquals(_reverseReleases(n, hasDispose)));
      },
      examples: 50,
    );

    _law<(int, List<bool>)>(
      '17b reverse release: a chain of steps in one dependency disposes in '
      'reverse creation order',
      Gen.combine2(_chainLength, _chainFlags),
      (c) async {
        final (n, hasDispose) = c;
        final created = <int>[];
        final disposed = <int>[];
        await _valueOfChain(n, hasDispose, null, created, disposed);
        expect(created, orderedEquals(<int>[for (var i = 0; i < n; i++) i]));
        expect(disposed, orderedEquals(_reverseReleases(n, hasDispose)));
      },
      examples: 50,
    );

    _law<(int, List<bool>, int)>(
      '18a rollback: a failing member of a component chain rolls back the '
      'earlier members in reverse before initialize throws',
      Gen.combine3(_chainLength, _chainFlags, Gen.integer(min: 0, max: 7)),
      (c) async {
        final (n, hasDispose, raw) = c;
        final j = raw % n;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          module: _componentChain(n, hasDispose, j, created, disposed),
        );
        await expectLater(
          scope.initialize(),
          throwsA(isA<ActivationException>()),
        );
        expect(created, orderedEquals(<int>[for (var i = 0; i <= j; i++) i]));
        // The failed initialize rolled the scope back before it threw.
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
        await scope.dispose();
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
      },
      examples: 50,
    );

    _law<(int, List<bool>, int)>(
      '18b rollback: a failing step inside one dependency releases the '
      'earlier steps in reverse order',
      Gen.combine3(_chainLength, _chainFlags, Gen.integer(min: 0, max: 7)),
      (c) async {
        final (n, hasDispose, raw) = c;
        final j = raw % n;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          module: Module(
            components: <ComponentBase>[
              Component<int>(
                dependency: _innerChain(n, hasDispose, j, created, disposed),
                key: _outKey,
              ),
            ],
          ),
        );
        await expectLater(
          scope.initialize(),
          throwsA(isA<ActivationException>()),
        );
        expect(created, orderedEquals(<int>[for (var i = 0; i <= j; i++) i]));
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
        await scope.dispose();
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
      },
      examples: 50,
    );
  });
  group('holds laws (V-T-RT-LC-042)', () {
    _law<HoldCase>(
      '19a close order and delay: every close order gives the trace of the '
      'disposal without holds, and each waiting call completes once',
      _holdCase,
      (c) async {
        final (spec, rawTarget, (holds, ranks, _)) = c;
        final target = rawTarget % spec.$1;
        final (trace, outcome) = await _withoutHolds(spec, target);

        final tree = await _holdTree(spec);
        final taken = _takeHolds(tree, holds);
        final open = <int>{
          for (var h = 0; h < holds.length; h++)
            if (tree.inSubtree(holds[h].$1 % tree.size, target)) h,
        };
        expect(tree.scopes[target].openHolds, hasLength(open.length));
        final calls = <_Call>[
          _Call(tree.scopes[target].dispose()),
          _Call(tree.scopes[target].dispose()),
          // A call of a descendant joins the disposal of the target.
          for (var i = target + 1; i < tree.size; i++)
            if (tree.inSubtree(i, target)) _Call(tree.scopes[i].dispose()),
        ];

        for (final h in _closeOrder(holds.length, ranks)) {
          taken[h].close();
          taken[h].close();
          open.remove(h);
          await pumpEventQueue();
          expect(
            tree.scopes[target].openHolds,
            hasLength(open.length),
            reason: 'the holds of the subtree only shrink',
          );
          if (open.isNotEmpty) {
            expect(tree.log, isEmpty, reason: 'a hold is open: no release');
            expect(
              calls.map((call) => call.completions),
              everyElement(0),
              reason: 'a hold is open: no waiting call completes',
            );
          }
        }

        await _settle(tree.scopes[target].dispose());
        await pumpEventQueue();
        expect(tree.log, orderedEquals(trace));
        for (final call in calls) {
          expect(call.completions, 1);
          expect(call.outcome, outcome);
        }
        await _settle(tree.scopes[0].dispose());
      },
      examples: 50,
    );

    _law<HoldCase>(
      '19b absorption: dispose(ignoreHolds: true) releases while holds are '
      'open, and a waiting call completes with it',
      _holdCase,
      (c) async {
        final (spec, rawTarget, (holds, _, waitFirst)) = c;
        final target = rawTarget % spec.$1;
        final (trace, outcome) = await _withoutHolds(spec, target);

        final tree = await _holdTree(spec);
        final taken = _takeHolds(tree, holds);
        final waiting = waitFirst ? _Call(tree.scopes[target].dispose()) : null;
        final ignoring = _Call(tree.scopes[target].dispose(ignoreHolds: true));
        await _settle(tree.scopes[target].dispose());
        await pumpEventQueue();
        // No hold closed, and the disposal completed.
        expect(tree.log, orderedEquals(trace));
        expect(ignoring.completions, 1);
        expect(ignoring.outcome, outcome);
        if (waiting != null) {
          expect(waiting.completions, 1);
          expect(waiting.outcome, outcome);
        }
        // A close after the disposal changes nothing, and never throws.
        for (final hold in taken) {
          hold.close();
        }
        await pumpEventQueue();
        expect(tree.log, orderedEquals(trace));
        await _settle(tree.scopes[0].dispose());
      },
      examples: 50,
    );

    _law<(TreeSpec, int, bool, bool)>(
      '19c union: the holds of a child delay the disposal of its parent',
      Gen.combine4(
        _treeSpec,
        Gen.integer(min: 0, max: 2),
        Gen.boolean(),
        Gen.boolean(),
      ),
      (c) async {
        final (spec, rawChild, labelled, two) = c;
        // A tree of one scope has no child: the disposal of the root then
        // waits for a hold of the root itself.
        final child = spec.$1 > 1 ? 1 + rawChild % (spec.$1 - 1) : 0;
        final parent = spec.$1 > 1 ? _parentOf(spec, child) : 0;
        final (trace, outcome) = await _withoutHolds(spec, parent);

        final tree = await _holdTree(spec);
        final held = <DisposeHold>[
          tree.scopes[child].disposeHold(debugLabel: labelled ? 'page' : null),
          if (two) tree.scopes[child].disposeHold(),
        ];
        expect(tree.scopes[parent].openHolds, hasLength(held.length));
        final call = _Call(tree.scopes[parent].dispose());
        await pumpEventQueue();
        expect(tree.log, isEmpty);
        expect(call.completions, 0);
        for (var h = 0; h < held.length; h++) {
          held[h].close();
          await pumpEventQueue();
          if (h < held.length - 1) {
            expect(tree.log, isEmpty, reason: 'a hold of the child is open');
            expect(call.completions, 0);
          }
        }
        await _settle(tree.scopes[parent].dispose());
        await pumpEventQueue();
        expect(tree.log, orderedEquals(trace));
        expect(call.completions, 1);
        expect(call.outcome, outcome);
        await _settle(tree.scopes[0].dispose());
      },
      examples: 50,
    );

    _law<HoldCase>(
      '19d no hold opens after the request: disposeHold throws '
      'DisposedScopeError in the subtree',
      _holdCase,
      (c) async {
        final (spec, rawTarget, (holds, ranks, _)) = c;
        final target = rawTarget % spec.$1;
        final tree = await _holdTree(spec);
        final taken = _takeHolds(tree, holds);
        final open = <int>{
          for (var h = 0; h < holds.length; h++)
            if (tree.inSubtree(holds[h].$1 % tree.size, target)) h,
        };
        final call = _Call(tree.scopes[target].dispose());
        final outside = <DisposeHold>[];
        for (var i = 0; i < tree.size; i++) {
          if (tree.inSubtree(i, target)) {
            expect(
              () => tree.scopes[i].disposeHold(),
              throwsA(isA<DisposedScopeError>()),
            );
            expect(
              () => tree.scopes[i].disposeHold(debugLabel: 'late'),
              throwsA(isA<DisposedScopeError>()),
            );
          } else {
            // A scope outside the subtree still takes a hold.
            outside.add(tree.scopes[i].disposeHold());
          }
        }
        // The rejected calls left no hold behind.
        expect(tree.scopes[target].openHolds, hasLength(open.length));
        await pumpEventQueue();
        expect(call.completions, open.isEmpty ? anyOf(0, 1) : 0);

        for (final h in _closeOrder(holds.length, ranks)) {
          taken[h].close();
        }
        await _settle(tree.scopes[target].dispose());
        // After the disposal, the request of the scope still stands.
        expect(
          () => tree.scopes[target].disposeHold(),
          throwsA(isA<DisposedScopeError>()),
        );
        expect(call.completions, 1);
        for (final hold in outside) {
          hold.close();
        }
        await _settle(tree.scopes[0].dispose());
      },
      examples: 50,
    );
  });

  group('selective laws (V-T-RT-LC-046)', () {
    _law<(bool, int, int, int)>(
      '20 selective identity',
      Gen.combine4(
        Gen.boolean(),
        Gen.integer(min: -100, max: 100),
        Gen.integer(min: -100, max: 100),
        Gen.integer(min: 1, max: 20),
      ),
      (c) async {
        final (isLeft, x, y, k) = c;
        int f(int a) => a * 3 + k;
        final disc = Dependency<DiChoice<int, int>>(
          create: () => isLeft ? DiLeft<int, int>(x) : DiRight<int, int>(y),
        );
        final lhs = disc.select(
          Dependency<FutureOr<int> Function(int)>(create: () => f),
        );
        final rhs = disc.map<int>(
          (e) => switch (e) {
            DiLeft(:final value) => f(value),
            DiRight(:final value) => value,
          },
        );
        expect(lhs.requires, rhs.requires);
        expect(lhs.conditionalRequires, rhs.conditionalRequires);

        final s1 = Scope(
          module: Module(
            components: [Component<int>(dependency: lhs, key: _outKey)],
          ),
        );
        final s2 = Scope(
          module: Module(
            components: [Component<int>(dependency: rhs, key: _outKey)],
          ),
        );
        await s1.initialize();
        await s2.initialize();
        expect(s1.get<int>(key: _outKey), s2.get<int>(key: _outKey));
        await s1.dispose();
        await s2.dispose();
      },
      examples: 50,
    );

    _law<int>(
      '21 selective right short-circuit skips onLeft create and dispose',
      Gen.integer(min: -100, max: 100),
      (b) async {
        var creates = 0;
        var disposes = 0;
        final dep =
            Dependency<DiChoice<int, int>>(
              create: () => DiRight<int, int>(b),
            ).select(
              Dependency<FutureOr<int> Function(int)>(
                create: () {
                  creates++;
                  return (int x) => x + 1;
                },
                dispose: (_) => disposes++,
              ),
              dispose: (_) => disposes++,
            );
        final scope = Scope(
          module: Module(
            components: [Component<int>(dependency: dep, key: _outKey)],
          ),
        );
        await scope.initialize();
        expect(scope.get<int>(key: _outKey), b);
        await scope.dispose();
        expect(creates, 0);
        expect(disposes, 0);
      },
      examples: 50,
    );

    _law<(int, int)>(
      '22 selective left application evaluates fnDep and applies it',
      Gen.combine2(
        Gen.integer(min: -50, max: 50),
        Gen.integer(min: -50, max: 50),
      ),
      (c) async {
        final (a, offset) = c;
        var runs = 0;
        final dep =
            Dependency<DiChoice<int, int>>(
              create: () => DiLeft<int, int>(a),
            ).select(
              Dependency<FutureOr<int> Function(int)>(
                create: () {
                  runs++;
                  return (int v) => v + offset;
                },
              ),
            );
        final scope = Scope(
          module: Module(
            components: [Component<int>(dependency: dep, key: _outKey)],
          ),
        );
        await scope.initialize();
        expect(scope.get<int>(key: _outKey), a + offset);
        expect(runs, 1);
        await scope.dispose();
      },
      examples: 50,
    );

    _law<(bool, int, int, int)>(
      '23 selective branch functoriality',
      Gen.combine4(
        Gen.boolean(),
        Gen.integer(min: -50, max: 50),
        Gen.integer(min: 1, max: 10),
        Gen.integer(min: 1, max: 10),
      ),
      (c) async {
        final (isLeft, v, dl, dr) = c;
        int mapL(int a) => a + dl;
        int mapR(int b) => b - dr;
        final disc = Dependency<DiChoice<int, int>>(
          create: () => isLeft ? DiLeft<int, int>(v) : DiRight<int, int>(v),
        );
        final leftFn = Dependency<FutureOr<int> Function(int)>(
          create: () =>
              (int a) => a * 2,
        );
        final rightFn = Dependency<FutureOr<int> Function(int)>(
          create: () =>
              (int b) => b * 5,
        );
        final lhs = disc
            .map<DiChoice<int, int>>(
              (e) => switch (e) {
                DiLeft(:final value) => DiLeft<int, int>(mapL(value)),
                DiRight(:final value) => DiRight<int, int>(mapR(value)),
              },
            )
            .branch<int>(onLeft: leftFn, onRight: rightFn);
        final rhs = disc.branch<int>(
          onLeft: leftFn.map<FutureOr<int> Function(int)>(
            (g) =>
                (int a) => g(mapL(a)),
          ),
          onRight: rightFn.map<FutureOr<int> Function(int)>(
            (g) =>
                (int b) => g(mapR(b)),
          ),
        );

        final s1 = Scope(
          module: Module(
            components: [Component<int>(dependency: lhs, key: _outKey)],
          ),
        );
        final s2 = Scope(
          module: Module(
            components: [Component<int>(dependency: rhs, key: _outKey)],
          ),
        );
        await s1.initialize();
        await s2.initialize();
        expect(s1.get<int>(key: _outKey), s2.get<int>(key: _outKey));
        await s1.dispose();
        await s2.dispose();
      },
      examples: 50,
    );

    _law<(bool, bool, int, int, int)>(
      '24 selective associativity',
      Gen.combine5(
        Gen.boolean(),
        Gen.boolean(),
        Gen.integer(min: -50, max: 50),
        Gen.integer(min: -50, max: 50),
        Gen.integer(min: -50, max: 50),
      ),
      (c) async {
        final (xLeft, yLeft, a, b, cv) = c;
        final lhsLog = <String>[];
        final rhsLog = <String>[];

        Dependency<int> buildSide(bool isLhs) {
          final log = isLhs ? lhsLog : rhsLog;
          final x = Dependency<DiChoice<int, int>>(
            create: () {
              log.add('x');
              return xLeft ? DiLeft<int, int>(a) : DiRight<int, int>(b);
            },
          );
          final y = Dependency<DiChoice<int, FutureOr<int> Function(int)>>(
            create: () {
              log.add('y');
              return yLeft
                  ? DiLeft<int, FutureOr<int> Function(int)>(cv)
                  : DiRight<int, FutureOr<int> Function(int)>((v) => v + 100);
            },
          );
          final z =
              Dependency<FutureOr<FutureOr<int> Function(int)> Function(int)>(
                create: () {
                  log.add('z');
                  return (int cc) =>
                      (int aa) => cc * 10 + aa;
                },
              );
          if (isLhs) return x.select(y.select(z));

          final xAssoc = x.map<DiChoice<int, DiChoice<(int, int), int>>>(
            (e) => switch (e) {
              DiRight(:final value) => DiRight<int, DiChoice<(int, int), int>>(
                DiRight<(int, int), int>(value),
              ),
              DiLeft(:final value) => DiLeft<int, DiChoice<(int, int), int>>(
                value,
              ),
            },
          );
          final yAssoc = y
              .map<FutureOr<DiChoice<(int, int), int>> Function(int)>(
                (e) =>
                    (int aa) => switch (e) {
                      DiRight(:final value) => _mapRightPair(value(aa)),
                      DiLeft(:final value) => DiLeft<(int, int), int>((
                        value,
                        aa,
                      )),
                    },
              );
          final zAssoc = z.map<FutureOr<int> Function((int, int))>(
            (fn) =>
                ((int, int) ca) async => await (await fn(ca.$1))(ca.$2),
          );
          return xAssoc.select(yAssoc).select(zAssoc);
        }

        final s1 = Scope(
          module: Module(
            components: [
              Component<int>(dependency: buildSide(true), key: _outKey),
            ],
          ),
        );
        final s2 = Scope(
          module: Module(
            components: [
              Component<int>(dependency: buildSide(false), key: _outKey),
            ],
          ),
        );
        await s1.initialize();
        await s2.initialize();
        expect(s1.get<int>(key: _outKey), s2.get<int>(key: _outKey));
        expect(lhsLog, rhsLog);
        await s1.dispose();
        await s2.dispose();
      },
      examples: 50,
    );

    _law<(bool, int?, int, int)>(
      '25 ergonomic reductions match select/branch',
      Gen.combine4(
        Gen.boolean(),
        Gen.integer(min: -20, max: 20).nullable(),
        Gen.integer(min: -20, max: 20),
        Gen.integer(min: -20, max: 20),
      ),
      (c) async {
        final (flag, optInt, v1, v2) = c;
        final boolDep = Dependency<bool>(create: () => flag);
        final onTrue = Dependency<int>(create: () => v1);
        final onFalse = Dependency<int>(create: () => v2);
        final nullableDep = Dependency<int?>(create: () => optInt);

        final chooseDep = boolDep.choose<int>(onTrue: onTrue, onFalse: onFalse);
        final branchDep = boolDep
            .map<DiChoice<void, void>>(
              (f) => f
                  ? const DiLeft<void, void>(null)
                  : const DiRight<void, void>(null),
            )
            .branch<int>(
              onLeft: onTrue.map(
                (r) =>
                    (_) => r,
              ),
              onRight: onFalse.map(
                (r) =>
                    (_) => r,
              ),
            );
        final whenDep = boolDep.when<int>(onTrue);
        final orElseDep = nullableDep.orElse(onFalse);

        final scope = Scope(
          module: Module(
            components: [
              Component<int>(dependency: chooseDep, key: _keys[0]),
              Component<int>(dependency: branchDep, key: _keys[1]),
              Component<int?>(
                dependency: whenDep,
                key: TypedIdentityKey<int?>.named('w'),
              ),
              Component<int>(dependency: orElseDep, key: _keys[2]),
            ],
          ),
        );
        await scope.initialize();
        expect(scope.get<int>(key: _keys[0]), scope.get<int>(key: _keys[1]));
        expect(
          scope.get<int?>(key: const TypedIdentityKey<int?>.named('w')),
          flag ? v1 : null,
        );
        expect(scope.get<int>(key: _keys[2]), optInt ?? v2);
        await scope.dispose();
      },
      examples: 50,
    );

    _law<_SelTree>(
      '26 Under/Over shape soundness holds on generated selective trees',
      _selTreeGen(0),
      (tree) async {
        final recorded = <IdentityKey>{};
        Dependency<int> build(_SelTree node) => switch (node) {
          _SelReq(:final keyIndex) =>
            Dependency.require<int>(key: _keys[keyIndex]).map((v) {
              recorded.add(_keys[keyIndex]);
              return v;
            }),
          _SelMaybe(:final keyIndex) =>
            Dependency.maybe<int>(key: _keys[keyIndex]).map((v) {
              recorded.add(_keys[keyIndex]);
              return v ?? 0;
            }),
          _SelSet(:final setIndex, :final strict) =>
            (strict
                    ? Dependency.requireSet<int>(key: _sets[setIndex])
                    : Dependency.maybeSet<int>(key: _sets[setIndex]))
                .map((s) {
                  recorded.add(_sets[setIndex]);
                  return s.length;
                }),
          _SelBranch(
            :final pickLeft,
            :final discKeyIndex,
            :final left,
            :final right,
          ) =>
            Dependency.require<int>(key: _keys[discKeyIndex])
                .map((v) {
                  recorded.add(_keys[discKeyIndex]);
                  return pickLeft ? DiLeft<int, int>(v) : DiRight<int, int>(v);
                })
                .branch<int>(
                  onLeft: build(left).map(
                    (res) =>
                        (int x) => x + res,
                  ),
                  onRight: build(right).map(
                    (res) =>
                        (int x) => x + res,
                  ),
                ),
          _SelZip(:final left, :final right) => (
            build(left),
            build(right),
          ).zip.mapN((a, b) => a + b),
        };

        final dep = build(tree);
        final comp = Component<int>(dependency: dep, key: _outKey);

        expect(
          comp.requires.intersection(comp.conditionalRequires),
          isEmpty,
          reason: 'requires and conditionalRequires must be disjoint',
        );
        expect(
          comp.collectionKeys.intersection(comp.conditionalCollectionKeys),
          isEmpty,
          reason:
              'collectionKeys and conditionalCollectionKeys must be disjoint',
        );

        final scope = Scope(
          module: Module(
            components: [
              for (var i = 0; i < _keyCount; i++)
                Component<int>.value(value: i + 1, key: _keys[i]),
              Component<int>.into(
                key: _sets[0],
                dependency: Dependency<int>(create: () => 1),
              ),
              Component<int>.into(
                key: _sets[1],
                dependency: Dependency<int>(create: () => 2),
              ),
              comp,
            ],
          ),
        );
        await scope.initialize();
        expect(scope.node<int>(key: _outKey).isActive, isTrue);

        // Every Under key was read; every read key is in Over (`comp.reads`).
        expect(
          recorded.containsAll(comp.requires),
          isTrue,
          reason: 'Under plain keys must be read',
        );
        expect(
          recorded.containsAll(comp.collectionKeys),
          isTrue,
          reason: 'Under collection keys must be read',
        );
        expect(
          comp.reads.containsAll(recorded),
          isTrue,
          reason: 'ActualReads must stay within Over',
        );
        await scope.dispose();
      },
      examples: 100,
    );
  });
}

FutureOr<DiChoice<(int, int), int>> _mapRightPair(FutureOr<int> value) async =>
    DiRight<(int, int), int>(await value);

sealed class _SelTree {
  const _SelTree();
}

final class _SelReq extends _SelTree {
  const _SelReq(this.keyIndex);
  final int keyIndex;
}

final class _SelMaybe extends _SelTree {
  const _SelMaybe(this.keyIndex);
  final int keyIndex;
}

final class _SelSet extends _SelTree {
  const _SelSet(this.setIndex, this.strict);
  final int setIndex;
  final bool strict;
}

final class _SelBranch extends _SelTree {
  const _SelBranch(this.pickLeft, this.discKeyIndex, this.left, this.right);
  final bool pickLeft;
  final int discKeyIndex;
  final _SelTree left;
  final _SelTree right;
}

final class _SelZip extends _SelTree {
  const _SelZip(this.left, this.right);
  final _SelTree left;
  final _SelTree right;
}

Gen<_SelTree> _selTreeGen(int depth) {
  final leaf = Gen.oneOf<_SelTree>([
    Gen.integer(min: 0, max: _keyCount - 1).map(_SelReq.new),
    Gen.integer(min: 0, max: _keyCount - 1).map(_SelMaybe.new),
    Gen.combine2(
      Gen.integer(min: 0, max: 1),
      Gen.boolean(),
    ).map((p) => _SelSet(p.$1, p.$2)),
  ]);
  if (depth >= 2) return leaf;
  return Gen.oneOf<_SelTree>([
    leaf,
    Gen.combine4(
      Gen.boolean(),
      Gen.integer(min: 0, max: _keyCount - 1),
      _selTreeGen(depth + 1),
      _selTreeGen(depth + 1),
    ).map((p) => _SelBranch(p.$1, p.$2, p.$3, p.$4)),
    Gen.combine2(
      _selTreeGen(depth + 1),
      _selTreeGen(depth + 1),
    ).map((p) => _SelZip(p.$1, p.$2)),
  ]);
}

/// Runs the inner chain to the end, then disposes the scope.
Future<void> _valueOfChain(
  int n,
  List<bool> hasDispose,
  int? failAt,
  List<int> created,
  List<int> disposed,
) async {
  final scope = Scope(
    module: Module(
      components: <ComponentBase>[
        Component<int>(
          dependency: _innerChain(n, hasDispose, failAt, created, disposed),
          key: _outKey,
        ),
      ],
    ),
  );
  await scope.initialize();
  await scope.dispose();
}
