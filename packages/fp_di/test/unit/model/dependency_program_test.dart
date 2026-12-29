// Pins the run of a `Dependency` step by step: the calls on the context, their
// order, and the number of microtasks that the run schedules before each call.
//
// A `Dependency` is a program of steps, and the `FutureOr` runner runs
// synchronous steps inline without scheduling extra microtasks, upgrading to
// async only when a step returns a `Future`. A zone that counts microtasks
// observes synchronous steps at tick `@0` and async suspensions incrementing by
// one turn.
import 'dart:async';
import 'dart:io';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/src/runtime/model/context.dart';
import 'package:fp_di/src/runtime/model/dependency_runner.dart'
    show runDependency;
import 'package:fp_di/src/runtime/model/lease.dart'
    show DisposeFunction, Lease, createLease;
import 'package:test/test.dart';

const _setKey = DiSetKey<int>(name: 'set');
const _mapKey = DiMapKey<int>(name: 'map');
const _a = TypedIdentityKey<int>.named('a');
const _b = TypedIdentityKey<String>.named('b');
const _c = TypedIdentityKey<double>.named('c');
const _unbound = TypedIdentityKey<int>.named('unbound');

/// A context that logs each call with the microtask count of the run so far.
final class _TraceContext implements DiContext {
  _TraceContext(this.log, this.ticks, {this.cancelOnRequire});

  final List<String> log;
  final int Function() ticks;
  final IdentityKey? cancelOnRequire;

  final CancelSource source = CancelSource();
  final List<DisposeFunction> releases = <DisposeFunction>[];

  static final Map<IdentityKey, Object?> values = <IdentityKey, Object?>{
    _a: 1,
    _b: 'two',
    _c: 3.0,
    for (var i = 0; i < 8; i++) TypedIdentityKey<int>.named('n$i'): i,
  };

  void _log(String text) => log.add('$text@${ticks()}');

  @override
  T require<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    _log('require $actual');
    if (actual == cancelOnRequire) source.cancel(const DisposedCancelReason());
    final value = values[actual];
    if (!values.containsKey(actual)) throw UnavailableKeyException(actual);
    return value as T;
  }

  @override
  T? maybeGet<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    _log('maybeGet $actual');
    return values[actual] as T?;
  }

  @override
  T publish<T>(T value, {required TypedIdentityKey<T> key}) =>
      throw StateError('not used');

  @override
  Set<T> readSet<T>(DiSetKey<T> key, {required bool strict}) {
    _log('readSet $key strict=$strict');
    return <T>{};
  }

  @override
  Map<String, T> readMap<T>(DiMapKey<T> key, {required bool strict}) {
    _log('readMap $key strict=$strict');
    return <String, T>{};
  }

  @override
  void contribute(Object? value) => throw StateError('not used');

  @override
  CancelToken get cancellation => source.token;

  @override
  CancelController createCancelController({CancelToken? parent}) =>
      CancelSource(parent: parent);

  @override
  bool get ownerDisposalRequested => false;

  @override
  bool get ownerReleasing => source.isCancelled;

  @override
  void checkpoint() {
    _log('checkpoint');
    if (source.isCancelled) throw ActivationCanceledException();
  }

  @override
  void checkBranchKeys(
    Set<IdentityKey> requires,
    Set<DiCollectionKey<Object?>> collectionKeys,
  ) {}

  @override
  ({bool present, Object? value}) snapshotOptional(IdentityKey key) =>
      values.containsKey(key)
      ? (present: true, value: values[key])
      : (present: false, value: null);

  @override
  ({Object value, bool complete}) snapshotConditionalCollection(
    DiCollectionKey<Object?> key,
  ) => (value: <Object?>{}, complete: true);

  @override
  FutureOr<A> acquire<A>(
    FutureOr<A> Function() create, {
    FutureOr<void> Function(A value)? dispose,
  }) {
    _log('acquire<$A>');
    final leaseOrFuture = createLease(create, dispose);
    if (leaseOrFuture is Future<Lease<A>>) {
      return leaseOrFuture.then((lease) {
        _log('acquired<$A>');
        releases.add(lease.dispose);
        return lease.value;
      });
    }
    _log('acquired<$A>');
    releases.add(leaseOrFuture.dispose);
    return leaseOrFuture.value;
  }
}

/// Runs [dependency] in a zone that counts the microtasks it schedules.
Future<List<String>> _trace(
  Dependency<Object?> Function(List<String> log) build, {
  IdentityKey? cancelOnRequire,
  Future<void> Function(Object? value, List<String> log)? after,
}) async {
  final log = <String>[];
  var scheduled = 0;
  final done = Completer<void>();
  unawaited(
    runZoned(
      () async {
        final context = _TraceContext(
          log,
          () => scheduled,
          cancelOnRequire: cancelOnRequire,
        );
        try {
          final value = await runDependency<Object?>(build(log), context);
          final type = '${value.runtimeType}'.replaceAll(
            'LazyHolder<',
            'Lazy<',
          );
          log.add('value $type:${_show(value)}@$scheduled');
          if (after != null) await after(value, log);
        } on Object catch (error) {
          log.add('error ${error.runtimeType}@$scheduled');
        }
        for (final release in context.releases.reversed) {
          try {
            await release();
            log.add('released@$scheduled');
          } on Object catch (error) {
            log.add('release error ${error.runtimeType}@$scheduled');
          }
        }
        log.add('end@$scheduled');
        done.complete();
      },
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) {
          scheduled++;
          parent.scheduleMicrotask(zone, f);
        },
      ),
    ),
  );
  await done.future;
  return log;
}

String _show(Object? value) => switch (value) {
  Lazy() => 'Lazy',
  _ => '$value',
};

final class _Boom implements Exception {}

Future<Map<String, List<String>>> _scenarios() async {
  final out = <String, List<String>>{};
  Future<void> run(
    String name,
    Dependency<Object?> Function(List<String> log) build, {
    IdentityKey? cancelOnRequire,
    Future<void> Function(Object? value, List<String> log)? after,
  }) async => out[name] = await _trace(
    build,
    cancelOnRequire: cancelOnRequire,
    after: after,
  );

  await run('create', (l) => Dependency<int>(create: () => 7));
  await run('create async', (l) => Dependency<int>(create: () async => 7));
  await run(
    'create dispose',
    (l) =>
        Dependency<int>(create: () => 7, dispose: (v) => l.add('dispose $v')),
  );
  await run(
    'create dispose async',
    (l) => Dependency<int>(
      create: () async => 7,
      dispose: (v) async => l.add('dispose $v'),
    ),
  );
  await run(
    'create throws',
    (l) => Dependency<int>(create: () => throw _Boom()),
  );
  await run('cancellation', (l) => Dependency.cancellation());
  await run('require', (l) => Dependency.require<int>(key: _a));
  await run('require unbound', (l) => Dependency.require<int>(key: _unbound));
  await run('maybe', (l) => Dependency.maybe<int>(key: _a));
  await run('maybe unbound', (l) => Dependency.maybe<int>(key: _unbound));
  await run('requireSet', (l) => Dependency.requireSet<int>(key: _setKey));
  await run('maybeSet', (l) => Dependency.maybeSet<int>(key: _setKey));
  await run('requireMap', (l) => Dependency.requireMap<int>(key: _mapKey));
  await run('maybeMap', (l) => Dependency.maybeMap<int>(key: _mapKey));
  await run(
    'require2',
    (l) => Dependency.require2<int, String>(key1: _a, key2: _b),
  );
  await run(
    'require3',
    (l) =>
        Dependency.require3<int, String, double>(key1: _a, key2: _b, key3: _c),
  );
  const n = [
    TypedIdentityKey<int>.named('n0'),
    TypedIdentityKey<int>.named('n1'),
    TypedIdentityKey<int>.named('n2'),
    TypedIdentityKey<int>.named('n3'),
    TypedIdentityKey<int>.named('n4'),
    TypedIdentityKey<int>.named('n5'),
    TypedIdentityKey<int>.named('n6'),
    TypedIdentityKey<int>.named('n7'),
  ];
  await run(
    'require8',
    (l) => Dependency.require8<int, int, int, int, int, int, int, int>(
      key1: n[0],
      key2: n[1],
      key3: n[2],
      key4: n[3],
      key5: n[4],
      key6: n[5],
      key7: n[6],
      key8: n[7],
    ),
  );
  await run(
    'map',
    (l) => Dependency.require<int>(key: _a).map((v) {
      l.add('map $v');
      return v + 1;
    }),
  );
  await run(
    'map async',
    (l) => Dependency.require<int>(key: _a).map((v) async {
      l.add('map $v');
      return v + 1;
    }),
  );
  await run(
    'map dispose',
    (l) => Dependency.require<int>(key: _a).map((v) {
      l.add('map $v');
      return v + 1;
    }, dispose: (v) => l.add('dispose $v')),
  );
  await run(
    'map dispose async',
    (l) => Dependency.require<int>(key: _a).map((v) async {
      l.add('map $v');
      return v + 1;
    }, dispose: (v) async => l.add('dispose $v')),
  );
  await run(
    'map throws',
    (l) => Dependency.require<int>(key: _a).map<int>((v) => throw _Boom()),
  );
  await run(
    'map chain',
    (l) => Dependency.require<int>(key: _a)
        .map((v) => v + 1)
        .map((v) => v * 2, dispose: (v) => l.add('dispose $v'))
        .map((v) async => v - 1)
        .map((v) => '$v', dispose: (v) => l.add('dispose $v')),
  );
  await run(
    'map chain canceled',
    (l) => Dependency.require<int>(
      key: _a,
    ).map((v) => v + 1).map((v) => v * 2).map((v) => v - 1),
    cancelOnRequire: _a,
  );
  await run(
    'zip2',
    (l) => (
      Dependency.require<int>(key: _a),
      Dependency.require<String>(key: _b),
    ).zip,
  );
  await run(
    'zip2 canceled',
    (l) => (
      Dependency.require<int>(key: _a),
      Dependency.require<String>(key: _b),
    ).zip,
    cancelOnRequire: _a,
  );
  await run(
    'zip3 mapN',
    (l) => (
      Dependency.require<int>(key: _a),
      Dependency<String>(
        create: () => 'x',
        dispose: (v) => l.add('dispose $v'),
      ),
      Dependency.maybe<double>(key: _c),
    ).zip.mapN((x, y, z) => '$x$y$z', dispose: (v) => l.add('dispose $v')),
  );
  await run(
    'zip8 mapN',
    (l) => (
      Dependency.require<int>(key: n[0]),
      Dependency.require<int>(key: n[1]),
      Dependency.require<int>(key: n[2]),
      Dependency.require<int>(key: n[3]),
      Dependency.require<int>(key: n[4]),
      Dependency.require<int>(key: n[5]),
      Dependency.require<int>(key: n[6]),
      Dependency.require<int>(key: n[7]),
    ).zip.mapN((a, b, c, d, e, f, g, h) => a + b + c + d + e + f + g + h),
  );
  await run(
    'zip of collections',
    (l) => (
      Dependency.requireSet<int>(key: _setKey),
      Dependency.maybeMap<int>(key: _mapKey),
    ).zip,
  );
  await run(
    'Dependency1',
    (l) => Dependency1<int, String>(key1: _a, create: (a) => '$a'),
  );
  await run(
    'Dependency2 dispose',
    (l) => Dependency2<int, String, String>(
      key1: _a,
      key2: _b,
      create: (a, b) async => '$a$b',
      dispose: (v) => l.add('dispose $v'),
    ),
  );
  await run(
    'Dependency3',
    (l) => Dependency3<int, String, double, String>(
      key1: _a,
      key2: _b,
      key3: _c,
      create: (a, b, c) => '$a$b$c',
    ),
  );
  await run(
    'Dependency8',
    (l) => Dependency8<int, int, int, int, int, int, int, int, int>(
      key1: n[0],
      key2: n[1],
      key3: n[2],
      key4: n[3],
      key5: n[4],
      key6: n[5],
      key7: n[6],
      key8: n[7],
      create: (a, b, c, d, e, f, g, h) => a + h,
    ),
  );
  await run(
    'lazy not forced',
    (l) => Dependency.require<int>(key: _a).map((v) {
      l.add('lazy body $v');
      return v + 1;
    }).lazy(),
  );
  await run(
    'lazy forced',
    (l) => (
      Dependency.require<int>(key: _a),
      Dependency.maybe<String>(key: _b),
      Dependency.requireSet<int>(key: _setKey),
      Dependency.maybeMap<int>(key: _mapKey),
    ).zip.map((v) => v.$1 + 1, dispose: (v) => l.add('dispose $v')).lazy(),
    after: (value, log) async {
      final lazy = value! as Lazy<int>;
      log.add('force ${await lazy.force()}');
      log.add('force again ${await lazy.force()}');
    },
  );
  await run(
    'lazy forced throws',
    (l) => Dependency.require<int>(key: _a)
        .map((v) => v + 1, dispose: (v) => throw StateError('dispose failure'))
        .map<int>((v) => throw _Boom())
        .lazy(),
    after: (value, log) async {
      final lazy = value! as Lazy<int>;
      try {
        await lazy.force();
      } on Object catch (error) {
        log.add('force error ${error.runtimeType}');
        if (error is ActivationException) {
          log.add('rollback failures ${error.rollbackFailures.length}');
        }
      }
    },
  );
  await run(
    'lazy of lazy',
    (l) => Dependency.require<int>(key: _a).lazy().map((lz) => lz).lazy(),
    after: (value, log) async {
      final outer = value! as Lazy<Lazy<int>>;
      final inner = await outer.force();
      log.add('inner ${await inner.force()}');
    },
  );
  await run(
    'lazy with cancellation',
    (l) => (
      Dependency.cancellation(),
      Dependency.require<int>(key: _a),
    ).zip.map((v) => v.$2).lazy(),
    after: (value, log) async {
      final lazy = value! as Lazy<int>;
      log.add('force ${await lazy.force()}');
    },
  );
  return out;
}

void _expectShape(
  Dependency<Object?> dependency, {
  Set<IdentityKey> requires = const {},
  Set<IdentityKey> optional = const {},
  Set<IdentityKey> collections = const {},
  Set<IdentityKey> optionalCollections = const {},
}) {
  expect(dependency.requires, requires);
  expect(dependency.optional, optional);
  expect(dependency.collectionKeys, collections);
  expect(dependency.optionalCollectionKeys, optionalCollections);
}

void main() {
  group('the shape derived from the program', () {
    const keys = [
      TypedIdentityKey<int>.named('n0'),
      TypedIdentityKey<int>.named('n1'),
      TypedIdentityKey<int>.named('n2'),
      TypedIdentityKey<int>.named('n3'),
      TypedIdentityKey<int>.named('n4'),
      TypedIdentityKey<int>.named('n5'),
      TypedIdentityKey<int>.named('n6'),
      TypedIdentityKey<int>.named('n7'),
    ];

    test('a leaf reads what its constructor names', () {
      _expectShape(Dependency<int>(create: () => 1));
      _expectShape(Dependency<int>(create: () => 1, dispose: (_) {}));
      _expectShape(Dependency.cancellation());
      _expectShape(Dependency.require<int>(key: _a), requires: {_a});
      _expectShape(Dependency.maybe<int>(key: _a), optional: {_a});
      _expectShape(
        Dependency.requireSet<int>(key: _setKey),
        collections: {_setKey},
      );
      _expectShape(
        Dependency.maybeSet<int>(key: _setKey),
        optionalCollections: {_setKey},
      );
      _expectShape(
        Dependency.requireMap<int>(key: _mapKey),
        collections: {_mapKey},
      );
      _expectShape(
        Dependency.maybeMap<int>(key: _mapKey),
        optionalCollections: {_mapKey},
      );
    });

    test('require2 to require8 read their keys', () {
      _expectShape(
        Dependency.require2<int, String>(key1: _a, key2: _b),
        requires: {_a, _b},
      );
      _expectShape(
        Dependency.require3<int, String, double>(key1: _a, key2: _b, key3: _c),
        requires: {_a, _b, _c},
      );
      _expectShape(
        Dependency.require8<int, int, int, int, int, int, int, int>(
          key1: keys[0],
          key2: keys[1],
          key3: keys[2],
          key4: keys[3],
          key5: keys[4],
          key6: keys[5],
          key7: keys[6],
          key8: keys[7],
        ),
        requires: {...keys},
      );
      // Equal keys are one key.
      _expectShape(
        Dependency.require2<int, int>(key1: _a, key2: _a),
        requires: {_a},
      );
    });

    test('map, mapN, and lazy keep the shape', () {
      final base = Dependency.require<int>(key: _a);
      _expectShape(base.map((v) => v), requires: {_a});
      _expectShape(base.map((v) => v, dispose: (_) {}), requires: {_a});
      _expectShape(base.lazy(), requires: {_a});
      _expectShape(base.map((v) => v).lazy().map((v) => v), requires: {_a});
      _expectShape(
        (base, base).zip.mapN((x, y) => x + y).lazy(),
        requires: {_a},
      );
    });

    test('zip is the union of the shapes', () {
      final mixed = (
        Dependency.require<int>(key: _a),
        Dependency.maybe<String>(key: _b),
        Dependency.requireSet<int>(key: _setKey),
        Dependency.maybeMap<int>(key: _mapKey),
        Dependency.cancellation(),
        Dependency.require<double>(key: _c),
        Dependency<int>(create: () => 1),
        Dependency.require<int>(key: _a),
      ).zip;
      _expectShape(
        mixed,
        requires: {_a, _c},
        optional: {_b},
        collections: {_setKey},
        optionalCollections: {_mapKey},
      );
      _expectShape(
        (
          Dependency.require<int>(key: _a),
          Dependency.require<int>(key: _a),
        ).zip,
        requires: {_a},
      );
    });

    test('Dependency1 to Dependency8 read their keys', () {
      _expectShape(
        Dependency1<int, int>(key1: _a, create: (a) => a),
        requires: {_a},
      );
      _expectShape(
        Dependency3<int, String, double, int>(
          key1: _a,
          key2: _b,
          key3: _c,
          create: (a, b, c) => a,
        ),
        requires: {_a, _b, _c},
      );
      _expectShape(
        Dependency8<int, int, int, int, int, int, int, int, int>(
          key1: keys[0],
          key2: keys[1],
          key3: keys[2],
          key4: keys[3],
          key5: keys[4],
          key6: keys[5],
          key7: keys[6],
          key8: keys[7],
          create: (a, b, c, d, e, f, g, h) => a,
        ),
        requires: {...keys},
      );
    });

    test('a default key is the key of the type', () {
      _expectShape(
        Dependency.require<Duration>(),
        requires: {const TypedIdentityKey<Duration>()},
      );
      _expectShape(
        Dependency.maybe<Duration>(),
        optional: {const TypedIdentityKey<Duration>()},
      );
    });
  });

  test('every combinator runs the recorded history', () async {
    final scenarios = await _scenarios();
    final actual = StringBuffer();
    for (final entry in scenarios.entries) {
      actual.writeln('# ${entry.key}');
      entry.value.forEach(actual.writeln);
    }
    final dump = Platform.environment['DEPENDENCY_PROGRAM_DUMP'];
    if (dump != null) File(dump).writeAsStringSync(actual.toString());
    expect(actual.toString(), _golden);
  });
}

const String _golden = r'''
# create
checkpoint@0
value int:7@1
end@1
# create async
checkpoint@0
value int:7@1
end@1
# create dispose
checkpoint@0
acquire<int>@0
acquired<int>@0
value int:7@1
dispose 7
released@2
end@2
# create dispose async
checkpoint@0
acquire<int>@0
acquired<int>@1
value int:7@1
dispose 7
released@2
end@2
# create throws
checkpoint@0
error _Boom@0
end@0
# cancellation
value _ControllerTokenView:Instance of '_ControllerTokenView'@1
end@1
# require
require TypedIdentityKey<int>(a)@0
value int:1@1
end@1
# require unbound
require TypedIdentityKey<int>(unbound)@0
error UnavailableKeyException@0
end@0
# maybe
maybeGet TypedIdentityKey<int>(a)@0
value int:1@1
end@1
# maybe unbound
maybeGet TypedIdentityKey<int>(unbound)@0
value Null:null@1
end@1
# requireSet
readSet DiSetKey<int>(set) strict=true@0
value _Set<int>:{}@1
end@1
# maybeSet
readSet DiSetKey<int>(set) strict=false@0
value _Set<int>:{}@1
end@1
# requireMap
readMap DiMapKey<int>(map) strict=true@0
value _Map<String, int>:{}@1
end@1
# maybeMap
readMap DiMapKey<int>(map) strict=false@0
value _Map<String, int>:{}@1
end@1
# require2
require TypedIdentityKey<int>(a)@0
require TypedIdentityKey<String>(b)@0
value (int, String):(1, two)@1
end@1
# require3
require TypedIdentityKey<int>(a)@0
require TypedIdentityKey<String>(b)@0
require TypedIdentityKey<double>(c)@0
value (int, String, double):(1, two, 3.0)@1
end@1
# require8
require TypedIdentityKey<int>(n0)@0
require TypedIdentityKey<int>(n1)@0
require TypedIdentityKey<int>(n2)@0
require TypedIdentityKey<int>(n3)@0
require TypedIdentityKey<int>(n4)@0
require TypedIdentityKey<int>(n5)@0
require TypedIdentityKey<int>(n6)@0
require TypedIdentityKey<int>(n7)@0
value (int, int, int, int, int, int, int, int):(0, 1, 2, 3, 4, 5, 6, 7)@1
end@1
# map
require TypedIdentityKey<int>(a)@0
checkpoint@0
map 1
value int:2@1
end@1
# map async
require TypedIdentityKey<int>(a)@0
checkpoint@0
map 1
value int:2@1
end@1
# map dispose
require TypedIdentityKey<int>(a)@0
checkpoint@0
acquire<Object?>@0
map 1
acquired<Object?>@0
value int:2@1
dispose 2
released@2
end@2
# map dispose async
require TypedIdentityKey<int>(a)@0
checkpoint@0
acquire<Object?>@0
map 1
acquired<Object?>@1
value int:2@1
dispose 2
released@2
end@2
# map throws
require TypedIdentityKey<int>(a)@0
checkpoint@0
error _Boom@0
end@0
# map chain
require TypedIdentityKey<int>(a)@0
checkpoint@0
checkpoint@0
acquire<int>@0
acquired<int>@0
checkpoint@0
checkpoint@1
acquire<Object?>@1
acquired<Object?>@1
value String:3@2
dispose 3
released@3
dispose 4
released@4
end@4
# map chain canceled
require TypedIdentityKey<int>(a)@0
checkpoint@0
error ActivationCanceledException@0
end@0
# zip2
require TypedIdentityKey<int>(a)@0
checkpoint@0
require TypedIdentityKey<String>(b)@0
value (int, String):(1, two)@1
end@1
# zip2 canceled
require TypedIdentityKey<int>(a)@0
checkpoint@0
error ActivationCanceledException@0
end@0
# zip3 mapN
require TypedIdentityKey<int>(a)@0
checkpoint@0
checkpoint@0
acquire<String>@0
acquired<String>@0
checkpoint@0
maybeGet TypedIdentityKey<double>(c)@0
checkpoint@0
acquire<Object?>@0
acquired<Object?>@0
value String:1x3.0@1
dispose 1x3.0
released@2
dispose x
released@3
end@3
# zip8 mapN
require TypedIdentityKey<int>(n0)@0
checkpoint@0
require TypedIdentityKey<int>(n1)@0
checkpoint@0
require TypedIdentityKey<int>(n2)@0
checkpoint@0
require TypedIdentityKey<int>(n3)@0
checkpoint@0
require TypedIdentityKey<int>(n4)@0
checkpoint@0
require TypedIdentityKey<int>(n5)@0
checkpoint@0
require TypedIdentityKey<int>(n6)@0
checkpoint@0
require TypedIdentityKey<int>(n7)@0
checkpoint@0
value int:28@1
end@1
# zip of collections
readSet DiSetKey<int>(set) strict=true@0
checkpoint@0
readMap DiMapKey<int>(map) strict=false@0
value (_Set<int>, _Map<String, int>):({}, {})@1
end@1
# Dependency1
require TypedIdentityKey<int>(a)@0
checkpoint@0
value String:1@1
end@1
# Dependency2 dispose
require TypedIdentityKey<int>(a)@0
require TypedIdentityKey<String>(b)@0
checkpoint@0
acquire<String>@0
acquired<String>@1
value String:1two@1
dispose 1two
released@2
end@2
# Dependency3
require TypedIdentityKey<int>(a)@0
require TypedIdentityKey<String>(b)@0
require TypedIdentityKey<double>(c)@0
checkpoint@0
value String:1two3.0@1
end@1
# Dependency8
require TypedIdentityKey<int>(n0)@0
require TypedIdentityKey<int>(n1)@0
require TypedIdentityKey<int>(n2)@0
require TypedIdentityKey<int>(n3)@0
require TypedIdentityKey<int>(n4)@0
require TypedIdentityKey<int>(n5)@0
require TypedIdentityKey<int>(n6)@0
require TypedIdentityKey<int>(n7)@0
checkpoint@0
value int:7@1
end@1
# lazy not forced
require TypedIdentityKey<int>(a)@0
acquire<Lazy<int>>@0
acquired<Lazy<int>>@0
value Lazy<int>:Lazy@1
released@2
end@2
# lazy forced
require TypedIdentityKey<int>(a)@0
maybeGet TypedIdentityKey<String>(b)@0
readSet DiSetKey<int>(set) strict=true@0
readMap DiMapKey<int>(map) strict=false@0
acquire<Lazy<int>>@0
acquired<Lazy<int>>@0
value Lazy<int>:Lazy@1
force 2
force again 2
dispose 2
released@5
end@5
# lazy forced throws
require TypedIdentityKey<int>(a)@0
acquire<Lazy<int>>@0
acquired<Lazy<int>>@0
value Lazy<int>:Lazy@1
force error ActivationException
rollback failures 1
released@3
end@3
# lazy of lazy
require TypedIdentityKey<int>(a)@0
acquire<Lazy<Lazy<int>>>@0
acquired<Lazy<Lazy<int>>>@0
value Lazy<Lazy<int>>:Lazy@1
inner 1
released@6
end@6
# lazy with cancellation
require TypedIdentityKey<int>(a)@0
acquire<Lazy<int>>@0
acquired<Lazy<int>>@0
value Lazy<int>:Lazy@1
force 1
released@4
end@4
''';
