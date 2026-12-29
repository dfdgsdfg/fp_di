// Property-based law tests for the algebra of `fp_di_fpdart`.
//
// The shape laws (1-5) and the group laws (6-13) are pure: they read only the
// derived shape of a `Dependency`, a `Component`, or a list of components, and
// run no scope. The value laws (14-18) run a `Scope`. They hold for the
// published value of an activation that no cancellation interrupts. The holds
// laws (19) run trees of scopes.
//
// A `map` step is a cancellation checkpoint. When a cancellation arrives
// between two steps, `d.map((x) => x)` stops where `d` completes, so
// `d.map(id)` is not the same as `d`. The value laws state their condition
// ("no cancellation") and no test here cancels an activation.
//
// The group laws 9 and 10 of fp_di state that `+` of a `Module` is
// associative and has an identity, with the origins of the members. A list
// has no origin and its concatenation is the list concatenation of Dart, so
// the laws 9 and 10 have no counterpart here.
import 'dart:async';

import 'package:fp_di_fpdart/fp_di_fpdart.dart';
import 'package:fpdart/fpdart.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../support/support.dart';

// ---------------------------------------------------------------------------
// Key universe

const int _keyCount = 6;

/// The keys `k0` ... `k5`, all of one type.
final List<DiKey<int>> _keys = <DiKey<int>>[
  for (var i = 0; i < _keyCount; i++) DiKey<int>(name: 'k$i'),
];

/// The collection keys `s0` and `s1`.
final List<DiSetKey<int>> _sets = <DiSetKey<int>>[
  DiSetKey<int>(name: 's0'),
  DiSetKey<int>(name: 's1'),
];

/// The key that a value law reads the result from.
final DiKey<int> _outKey = DiKey<int>(name: 'out');

// ---------------------------------------------------------------------------
// Dependency descriptors

/// One step of a generated dependency: `(kind, index)`.
///
/// Kinds: 0 requires `k[index]`, 1 reads `k[index]` optionally, 2 requires
/// `s[index % 2]`, 3 reads `s[index % 2]` optionally, 4 is a `map` step.
typedef Atom = (int, int);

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
        Dependency.option<int>(key: _keys[i]),
      ).zip.map<int>((r) => r.$1 + r.$2.getOrElse(() => 0)),
      2 => (
        d,
        Dependency.requireSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      3 => (
        d,
        Dependency.optionSet<int>(key: _sets[i % 2]),
      ).zip.map<int>((r) => r.$1 + r.$2.length),
      _ => d.map<int>((x) => x + 1),
    };
  }
  return d;
}

// ---------------------------------------------------------------------------
// Shape helpers

/// The sorted names of [keys]. Each key prints its type and its name.
List<String> _names(Iterable<DiKeyBase> keys) =>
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

// ---------------------------------------------------------------------------
// Generators

final Gen<Atom> _atom = Gen.combine2(
  Gen.integer(min: 0, max: 4),
  Gen.integer(min: 0, max: _keyCount - 1),
);

final Gen<List<Atom>> _atoms = Gen.list(_atom, maxLength: 6);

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
  final key = DiKey<T>(name: 'out');
  final scope = Scope(
    components: <Component<Object?>>[
      for (final entry in published.entries)
        Component<int>.value(value: entry.value, key: _keys[entry.key]),
      Component<T>(dependency: d, key: key),
    ],
  );
  final T value;
  try {
    rightOf(await scope.run());
    value = rightOf(scope.get<T>(key: key));
  } finally {
    await scope.dispose();
  }
  return value;
}

// ---------------------------------------------------------------------------
// Chains for the release laws

final List<DiKey<int>> _chainKeys = <DiKey<int>>[
  for (var i = 0; i < 8; i++) DiKey<int>(name: 'c$i'),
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
List<Component<Object?>> _componentChain(
  int n,
  List<bool> hasDispose,
  int? failAt,
  List<int> created,
  List<int> disposed,
) => <Component<Object?>>[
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
];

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
      // from: laws_test.dart: 1a shape of (d1, d2).zip is the union of the two
      // shapes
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
      // from: laws_test.dart: 1b shape of (d1, d2, d3).zip is the union of the
      // three shapes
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
      // from: laws_test.dart: 2 map, map with dispose, and lazy keep the shape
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
      // from: laws_test.dart: 3 zip reassociation keeps the shape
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
      // from: laws_test.dart: 4 generated dependency has exactly the requires
      // and optional it was built from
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
      // from: laws_test.dart: 5 component reports the shape of its dependency,
      // its key, and its reads
      '5 component reports the shape of its dependency, its key, and its '
      'reads',
      Gen.combine2(_atoms, Gen.integer(min: -1, max: _keyCount - 1)),
      (c) {
        final d = _build(c.$1);
        final keyIndex = c.$2;
        final Component<Object?> component = keyIndex < 0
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
          expect(component.hasKey, isFalse);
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

    test('without a key, a component of a core-free type publishes '
        'DiKey<T>()', () {
      // from: laws_test.dart: 5 without a key, a component of a core-free type
      // publishes DiKey<T>()
      final component = Component<_Tag>(
        dependency: Dependency<int>(create: () => 1).map<_Tag>(_Tag.new),
      );
      expect(component.key, equals(DiKey<_Tag>()));
    });

    test('without a key, a component of a core type needs a name', () async {
      // from: laws_test.dart: 5 without a key, a component of a core type
      // needs a name
      final scope = Scope(
        components: [
          Component<int>(dependency: Dependency<int>(create: () => 1)),
        ],
      );
      expect(await failureOfRun(scope), isA<UnnamedKeyFailure>());
    });
  });

  group('value laws (no cancellation)', () {
    _law<ValueCase>(
      // from: laws_test.dart: 4v generated dependency computes the value it
      // was built from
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
      // from: laws_test.dart: 14 functor identity: d.map(id) has the value of
      // d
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
      // from: laws_test.dart: 15 functor composition: d.map(f).map(g) is
      // d.map(g after f)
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
      // from: laws_test.dart: 16 zip reassociation: ((a, b), c) and (a, (b,
      // c)) hold the same values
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
      // from: laws_test.dart: 17a reverse release: a chain of components
      // disposes in reverse creation order
      '17a reverse release: a chain of components disposes in reverse '
      'creation order',
      Gen.combine2(_chainLength, _chainFlags),
      (c) async {
        final (n, hasDispose) = c;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          components: _componentChain(n, hasDispose, null, created, disposed),
        );
        rightOf(await scope.run());
        expect(created, orderedEquals(<int>[for (var i = 0; i < n; i++) i]));
        expect(disposed, isEmpty);
        rightOf(await scope.dispose());
        expect(disposed, orderedEquals(_reverseReleases(n, hasDispose)));
      },
      examples: 50,
    );

    _law<(int, List<bool>)>(
      // from: laws_test.dart: 17b reverse release: a chain of steps in one
      // dependency disposes in reverse creation order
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
      // from: laws_test.dart: 18a rollback: a failing member of a component
      // chain rolls back the earlier members in reverse before initialize
      // throws
      '18a rollback: a failing member of a component chain rolls back the '
      'earlier members in reverse before initialize throws',
      Gen.combine3(_chainLength, _chainFlags, Gen.integer(min: 0, max: 7)),
      (c) async {
        final (n, hasDispose, raw) = c;
        final j = raw % n;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          components: _componentChain(n, hasDispose, j, created, disposed),
        );
        expect(
          leftOf(await scope.run()).failures.first,
          isA<ActivationFailure>(),
        );
        expect(created, orderedEquals(<int>[for (var i = 0; i <= j; i++) i]));
        // The failed run rolled the scope back before it returned.
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
        rightOf(await scope.dispose());
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
      },
      examples: 50,
    );

    _law<(int, List<bool>, int)>(
      // from: laws_test.dart: 18b rollback: a failing step inside one
      // dependency releases the earlier steps in reverse order
      '18b rollback: a failing step inside one dependency releases the '
      'earlier steps in reverse order',
      Gen.combine3(_chainLength, _chainFlags, Gen.integer(min: 0, max: 7)),
      (c) async {
        final (n, hasDispose, raw) = c;
        final j = raw % n;
        final created = <int>[];
        final disposed = <int>[];
        final scope = Scope(
          components: <Component<Object?>>[
            Component<int>(
              dependency: _innerChain(n, hasDispose, j, created, disposed),
              key: _outKey,
            ),
          ],
        );
        expect(
          leftOf(await scope.run()).failures.first,
          isA<ActivationFailure>(),
        );
        expect(created, orderedEquals(<int>[for (var i = 0; i <= j; i++) i]));
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
        rightOf(await scope.dispose());
        expect(disposed, orderedEquals(_reverseReleases(j, hasDispose)));
      },
      examples: 50,
    );
  });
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
    components: <Component<Object?>>[
      Component<int>(
        dependency: _innerChain(n, hasDispose, failAt, created, disposed),
        key: _outKey,
      ),
    ],
  );
  rightOf(await scope.run());
  await scope.dispose();
}
