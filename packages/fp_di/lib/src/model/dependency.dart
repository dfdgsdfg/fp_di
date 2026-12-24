import 'dart:async';

import 'package:fp_cancel/contract.dart';
import 'package:fp_key/contract.dart';

import 'choice.dart';
import 'key.dart';
import 'lazy.dart';

/// A component reads keys through a [Dependency] and builds its value from
/// them.
///
/// A [Dependency] states the keys that the component reads and how it creates
/// its value from them, with an optional `dispose`. It reads keys and never
/// publishes one; the `key` of `Component` adds the publication. Building a
/// [Dependency] does no work. Its shape is derived: [requires] holds the keys
/// that must resolve, and [optional] holds the keys that are read optionally.
/// [collectionKeys] and [optionalCollectionKeys] hold the collection keys that
/// are read strictly and optionally.
///
/// A [Dependency] holds a program, a tree of steps, and does not run it. The
/// runtime interprets the program in one place, and the shape is derived from
/// the same tree.
///
/// {@category Dependency}
final class Dependency<A> {
  Dependency._(this._step);

  /// Keys that must resolve before the component may activate.
  Set<IdentityKey> get requires => _step.requires;

  /// Keys required only on selected conditional branches (`select`, `branch`,
  /// `choose`, `when`, `orElse`).
  ///
  /// Never overlaps [requires]. Exempt from `UndeclaredKeyError` and
  /// `Module.requiring`, while included in `Component.reads` and
  /// `Module.reads`.
  Set<IdentityKey> get conditionalRequires => _step.conditionalRequires;

  /// Keys that are read optionally but still tracked for changes.
  Set<IdentityKey> get optional => _step.optional;

  /// Collection keys whose every contribution must resolve before the
  /// component may activate. They are never in [requires]: an empty collection
  /// is valid.
  Set<DiCollectionKey<Object?>> get collectionKeys => _step.collectionKeys;

  /// Conditional collection keys read strictly only on selected branches.
  ///
  /// Never overlaps [collectionKeys]. Included in `Component.reads` and
  /// `Module.reads`.
  Set<DiCollectionKey<Object?>> get conditionalCollectionKeys =>
      _step.conditionalCollectionKeys;

  /// Collection keys that are read optionally: only the active contributions
  /// are read, and the component never waits for one.
  Set<DiCollectionKey<Object?>> get optionalCollectionKeys =>
      _step.optionalCollectionKeys;

  final DependencyStep<A> _step;

  /// A [Dependency] that reads no key and creates its value with [create] on
  /// each activation.
  ///
  /// Without [dispose] the value needs no dispose; with [dispose] the
  /// component owns the value and disposes it at teardown. It never waits,
  /// because it reads no key. Use `Dependency1` to `Dependency8` to read keys.
  factory Dependency({
    required FutureOr<A> Function() create,
    FutureOr<void> Function(A value)? dispose,
  }) => Dependency<A>._(CreateStep<A>(create, dispose));

  /// Reads the [CancelToken] of the activation. It reads no key, so the
  /// shape is unchanged.
  ///
  /// Combine it with the reads of a step, so a long `create` can stop when the
  /// owner is disposed:
  /// `(Dependency.require<Api>(), Dependency.cancellation()).zip.mapN(...)`.
  /// The token stays valid as long as the activation: it is canceled when the
  /// disposal of the owner is requested and when the activation deactivates.
  static Dependency<CancelToken> cancellation() =>
      Dependency<CancelToken>._(CancellationStep());

  /// Reads [T]. The component waits while the key is unbound.
  ///
  /// This is the one-key form. Use [require2] to [require8] for several keys
  /// at once; there is no `require1`.
  static Dependency<T> require<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    return Dependency<T>._(ReadStep<T>(actual));
  }

  /// Reads [T] if it is bound, and reloads when that changes either way.
  static Dependency<T?> maybe<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    return Dependency<T?>._(MaybeStep<T>(actual));
  }

  /// Reads every contribution to the set [key], in declaration order,
  /// ancestors first. The component waits while one contribution does not
  /// resolve, and activates again when the contributions change. Equal values
  /// are one element. A set without contributions is empty. The returned set is
  /// unmodifiable.
  static Dependency<Set<T>> requireSet<T>({required DiSetKey<T> key}) =>
      Dependency<Set<T>>._(ReadSetStep<T>(key, strict: true));

  /// Reads the active contributions to the set [key] and never waits. The
  /// component activates again when a contributor activates or deactivates.
  /// The returned set is unmodifiable.
  static Dependency<Set<T>> maybeSet<T>({required DiSetKey<T> key}) =>
      Dependency<Set<T>>._(ReadSetStep<T>(key, strict: false));

  /// Reads the entry of every id of the map [key]. Each id selects the
  /// nearest active entry, as `Dependency.require` of `key.entryKey(id)` does.
  /// The component waits while one id does not resolve. The returned map is
  /// unmodifiable.
  static Dependency<Map<String, T>> requireMap<T>({required DiMapKey<T> key}) =>
      Dependency<Map<String, T>>._(ReadMapStep<T>(key, strict: true));

  /// Reads the entries of the ids of the map [key] that resolve, and never
  /// waits. The returned map is unmodifiable.
  static Dependency<Map<String, T>> maybeMap<T>({required DiMapKey<T> key}) =>
      Dependency<Map<String, T>>._(ReadMapStep<T>(key, strict: false));

  /// Reads two keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key2` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B)> require2<A, B>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    return Dependency<(A, B)>._(
      ReadAllStep<(A, B)>(<TypedIdentityKey<Object?>>[k1, k2], (keys, require) {
        return (
          require<A>(key: keys[0] as TypedIdentityKey<A>),
          require<B>(key: keys[1] as TypedIdentityKey<B>),
        );
      }),
    );
  }

  /// Reads three keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key3` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C)> require3<A, B, C>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    return Dependency<(A, B, C)>._(
      ReadAllStep<(A, B, C)>(<TypedIdentityKey<Object?>>[k1, k2, k3], (
        keys,
        require,
      ) {
        return (
          require<A>(key: keys[0] as TypedIdentityKey<A>),
          require<B>(key: keys[1] as TypedIdentityKey<B>),
          require<C>(key: keys[2] as TypedIdentityKey<C>),
        );
      }),
    );
  }

  /// Reads four keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key4` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C, D)> require4<A, B, C, D>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    final k4 = key4 ?? TypedIdentityKey<D>();
    return Dependency<(A, B, C, D)>._(
      ReadAllStep<(A, B, C, D)>(<TypedIdentityKey<Object?>>[k1, k2, k3, k4], (
        keys,
        require,
      ) {
        return (
          require<A>(key: keys[0] as TypedIdentityKey<A>),
          require<B>(key: keys[1] as TypedIdentityKey<B>),
          require<C>(key: keys[2] as TypedIdentityKey<C>),
          require<D>(key: keys[3] as TypedIdentityKey<D>),
        );
      }),
    );
  }

  /// Reads five keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key5` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C, D, E)> require5<A, B, C, D, E>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    final k4 = key4 ?? TypedIdentityKey<D>();
    final k5 = key5 ?? TypedIdentityKey<E>();
    return Dependency<(A, B, C, D, E)>._(
      ReadAllStep<(A, B, C, D, E)>(
        <TypedIdentityKey<Object?>>[k1, k2, k3, k4, k5],
        (keys, require) {
          return (
            require<A>(key: keys[0] as TypedIdentityKey<A>),
            require<B>(key: keys[1] as TypedIdentityKey<B>),
            require<C>(key: keys[2] as TypedIdentityKey<C>),
            require<D>(key: keys[3] as TypedIdentityKey<D>),
            require<E>(key: keys[4] as TypedIdentityKey<E>),
          );
        },
      ),
    );
  }

  /// Reads six keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key6` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C, D, E, F)> require6<A, B, C, D, E, F>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    final k4 = key4 ?? TypedIdentityKey<D>();
    final k5 = key5 ?? TypedIdentityKey<E>();
    final k6 = key6 ?? TypedIdentityKey<F>();
    return Dependency<(A, B, C, D, E, F)>._(
      ReadAllStep<(A, B, C, D, E, F)>(
        <TypedIdentityKey<Object?>>[k1, k2, k3, k4, k5, k6],
        (keys, require) {
          return (
            require<A>(key: keys[0] as TypedIdentityKey<A>),
            require<B>(key: keys[1] as TypedIdentityKey<B>),
            require<C>(key: keys[2] as TypedIdentityKey<C>),
            require<D>(key: keys[3] as TypedIdentityKey<D>),
            require<E>(key: keys[4] as TypedIdentityKey<E>),
            require<F>(key: keys[5] as TypedIdentityKey<F>),
          );
        },
      ),
    );
  }

  /// Reads seven keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key7` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C, D, E, F, G)> require7<A, B, C, D, E, F, G>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
    TypedIdentityKey<G>? key7,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    final k4 = key4 ?? TypedIdentityKey<D>();
    final k5 = key5 ?? TypedIdentityKey<E>();
    final k6 = key6 ?? TypedIdentityKey<F>();
    final k7 = key7 ?? TypedIdentityKey<G>();
    return Dependency<(A, B, C, D, E, F, G)>._(
      ReadAllStep<(A, B, C, D, E, F, G)>(
        <TypedIdentityKey<Object?>>[k1, k2, k3, k4, k5, k6, k7],
        (keys, require) {
          return (
            require<A>(key: keys[0] as TypedIdentityKey<A>),
            require<B>(key: keys[1] as TypedIdentityKey<B>),
            require<C>(key: keys[2] as TypedIdentityKey<C>),
            require<D>(key: keys[3] as TypedIdentityKey<D>),
            require<E>(key: keys[4] as TypedIdentityKey<E>),
            require<F>(key: keys[5] as TypedIdentityKey<F>),
            require<G>(key: keys[6] as TypedIdentityKey<G>),
          );
        },
      ),
    );
  }

  /// Reads eight keys and yields their values as a record, in order.
  ///
  /// Each key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to
  /// `key8` to
  /// select a named key. The component waits until every key resolves.
  static Dependency<(A, B, C, D, E, F, G, H)> require8<A, B, C, D, E, F, G, H>({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
    TypedIdentityKey<G>? key7,
    TypedIdentityKey<H>? key8,
  }) {
    final k1 = key1 ?? TypedIdentityKey<A>();
    final k2 = key2 ?? TypedIdentityKey<B>();
    final k3 = key3 ?? TypedIdentityKey<C>();
    final k4 = key4 ?? TypedIdentityKey<D>();
    final k5 = key5 ?? TypedIdentityKey<E>();
    final k6 = key6 ?? TypedIdentityKey<F>();
    final k7 = key7 ?? TypedIdentityKey<G>();
    final k8 = key8 ?? TypedIdentityKey<H>();
    return Dependency<(A, B, C, D, E, F, G, H)>._(
      ReadAllStep<(A, B, C, D, E, F, G, H)>(
        <TypedIdentityKey<Object?>>[k1, k2, k3, k4, k5, k6, k7, k8],
        (keys, require) {
          return (
            require<A>(key: keys[0] as TypedIdentityKey<A>),
            require<B>(key: keys[1] as TypedIdentityKey<B>),
            require<C>(key: keys[2] as TypedIdentityKey<C>),
            require<D>(key: keys[3] as TypedIdentityKey<D>),
            require<E>(key: keys[4] as TypedIdentityKey<E>),
            require<F>(key: keys[5] as TypedIdentityKey<F>),
            require<G>(key: keys[6] as TypedIdentityKey<G>),
            require<H>(key: keys[7] as TypedIdentityKey<H>),
          );
        },
      ),
    );
  }

  /// Creates the next value from this one. The shape is unchanged.
  ///
  /// [create] runs after the earlier steps, at activation, and may be
  /// asynchronous; the runtime checks the cancellation token before it runs.
  /// Without [dispose] it is a plain step, and whatever earlier steps own
  /// stays owned. With [dispose] the component owns the new value and
  /// disposes it before the earlier steps, as a later creation disposes
  /// first.
  Dependency<B> map<B>(
    FutureOr<B> Function(A value) create, {
    FutureOr<void> Function(B value)? dispose,
  }) => Dependency<B>._(MapStep<A, B>(_step, create, dispose));

  /// Creates the value on the first `Lazy.force`, not at activation.
  ///
  /// The keys are read at activation, so they stay tracked: a change of the
  /// members that publish them reactivates the owner. The steps run on the
  /// first `force`, against the values read at activation. What they create is
  /// disposed with the owner, only if it was created, and before the earlier
  /// creations of the same component. The shape is unchanged.
  Dependency<Lazy<A>> lazy() => Dependency<Lazy<A>>._(LazyStep<A>(_step));

  /// Transforms read keys matching [where] (all keys when omitted) by
  /// prepending [prefix] under `/`.
  Dependency<A> under(
    IdentityKey prefix, {
    bool Function(IdentityKey key)? where,
  }) {
    if (prefix is RootIdentityKey) return this;
    final next = _step._remapKeys(_KeyRemapper.under(prefix, where));
    return identical(next, _step) ? this : Dependency<A>._(next);
  }

  /// Transforms read keys matching [where] (all keys when omitted) by
  /// appending [qualifier] under `/`.
  Dependency<A> scoped(
    IdentityKey qualifier, {
    bool Function(IdentityKey key)? where,
  }) {
    if (qualifier is RootIdentityKey) return this;
    final next = _step._remapKeys(_KeyRemapper.scoped(qualifier, where));
    return identical(next, _step) ? this : Dependency<A>._(next);
  }

  @override
  String toString() => 'Dependency<$A>';
}

const Set<IdentityKey> _noKeys = <IdentityKey>{};

const Set<DiCollectionKey<Object?>> _noCollections =
    <DiCollectionKey<Object?>>{};

Set<DiCollectionKey<Object?>> _unionCollections(
  Set<DiCollectionKey<Object?>> a,
  Set<DiCollectionKey<Object?>> b,
) {
  if (b.isEmpty || identical(a, b)) return a;
  if (a.isEmpty) return b;
  return Set<DiCollectionKey<Object?>>.unmodifiable({...a, ...b});
}

Set<IdentityKey> _union(Set<IdentityKey> a, Set<IdentityKey> b) {
  if (b.isEmpty || identical(a, b)) return a;
  if (a.isEmpty) return b;
  return Set<IdentityKey>.unmodifiable(<IdentityKey>{...a, ...b});
}

Set<T> _difference<T>(Set<T> a, Set<T> b) {
  if (a.isEmpty || b.isEmpty) return a;
  var changed = false;
  for (final item in a) {
    if (b.contains(item)) {
      changed = true;
      break;
    }
  }
  if (!changed) return a;
  return Set<T>.unmodifiable(<T>{
    for (final item in a)
      if (!b.contains(item)) item,
  });
}

Set<T> _intersection<T>(Set<T> a, Set<T> b) {
  if (a.isEmpty || b.isEmpty) return <T>{};
  if (identical(a, b)) return a;
  return Set<T>.unmodifiable(<T>{
    for (final item in a)
      if (b.contains(item)) item,
  });
}

/// The program AST of [dependency]. Not part of the public API.
DependencyStep<A> dependencyStepOf<A>(Dependency<A> dependency) =>
    dependency._step;

/// Rejects collection keys in plain-key dependency reads.
void _rejectCollectionKey(TypedIdentityKey<Object?> key, String argument) {
  if (key is DiCollectionKey<Object?>) {
    throw ArgumentError.value(
      key,
      argument,
      'cannot read a collection key as a plain key. Use '
      'Dependency.requireSet/maybeSet for a DiSetKey or '
      'Dependency.requireMap/maybeMap for a DiMapKey.',
    );
  }
}

/// Key transformation applied across a [DependencyStep] tree.
final class _KeyRemapper {
  const _KeyRemapper.under(this._segment, this._where) : _isUnder = true;
  const _KeyRemapper.scoped(this._segment, this._where) : _isUnder = false;

  final IdentityKey _segment;
  final bool Function(IdentityKey key)? _where;
  final bool _isUnder;

  bool _matches(IdentityKey key) => _where == null || _where(key);

  TypedIdentityKey<T> typed<T>(TypedIdentityKey<T> key) => _matches(key)
      ? (_isUnder ? key.under(_segment) : key.scoped(_segment))
      : key;

  DiSetKey<T> setKey<T>(DiSetKey<T> key) => _matches(key)
      ? (_isUnder ? key.under(_segment) : key.scoped(_segment))
      : key;

  DiMapKey<T> mapKey<T>(DiMapKey<T> key) => _matches(key)
      ? (_isUnder ? key.under(_segment) : key.scoped(_segment))
      : key;
}

/// A step of the program of a [Dependency]. Not part of the public API.
///
/// A step that has children erases their value types to `Object?`. A step
/// keeps its own type parameters, and its methods put the values back in
/// their types, so the interpreter never builds a closure.
sealed class DependencyStep<A> {
  late final _Shape _shape = _deriveShape(this);

  /// Remaps key reads using [remap], preserving untouched subtrees.
  DependencyStep<A> _remapKeys(_KeyRemapper remap);

  /// Keys that must resolve before the step runs.
  Set<IdentityKey> get requires => _shape.requires;

  /// Keys required only on selected conditional branches.
  Set<IdentityKey> get conditionalRequires => _shape.conditionalRequires;

  /// Keys read optionally by the step.
  Set<IdentityKey> get optional => _shape.optional;

  /// Strict collection keys read by the step.
  Set<DiCollectionKey<Object?>> get collectionKeys => _shape.collectionKeys;

  /// Strict collection keys read only on selected conditional branches.
  Set<DiCollectionKey<Object?>> get conditionalCollectionKeys =>
      _shape.conditionalCollectionKeys;

  /// Optional collection keys read by the step.
  Set<DiCollectionKey<Object?>> get optionalCollectionKeys =>
      _shape.optionalCollectionKeys;
}

/// The six sets of keys that a program reads.
final class _Shape {
  const _Shape(
    this.requires,
    this.conditionalRequires,
    this.optional,
    this.collectionKeys,
    this.conditionalCollectionKeys,
    this.optionalCollectionKeys,
  );

  final Set<IdentityKey> requires;
  final Set<IdentityKey> conditionalRequires;
  final Set<IdentityKey> optional;
  final Set<DiCollectionKey<Object?>> collectionKeys;
  final Set<DiCollectionKey<Object?>> conditionalCollectionKeys;
  final Set<DiCollectionKey<Object?>> optionalCollectionKeys;
}

const _Shape _noShape = _Shape(
  _noKeys,
  _noKeys,
  _noKeys,
  _noCollections,
  _noCollections,
  _noCollections,
);

/// Creates a value from no key, with an optional release. Not public API.
final class CreateStep<A> extends DependencyStep<A> {
  /// Creates a creation step.
  CreateStep(this.create, this.dispose);

  /// Factory callback producing the value.
  final FutureOr<A> Function() create;

  /// Optional cleanup callback.
  final FutureOr<void> Function(A value)? dispose;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Acquires the created value through [acquire] while keeping type [A].
  FutureOr<A> acquireWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
  ) => acquire<A>(create, dispose: dispose);

  @override
  DependencyStep<A> _remapKeys(_KeyRemapper remap) => this;
}

/// Reads the [CancelToken] of the activation. Not public API.
final class CancellationStep extends DependencyStep<CancelToken> {
  /// Creates a cancellation read step.
  CancellationStep();

  @override
  DependencyStep<CancelToken> _remapKeys(_KeyRemapper remap) => this;
}

/// Reads one key, and the activation waits while it is unbound. Not public API.
final class ReadStep<A> extends DependencyStep<A> {
  /// Creates a required read step.
  ReadStep(this.key) {
    _rejectCollectionKey(key, 'key');
  }

  /// Required key.
  final TypedIdentityKey<A> key;

  @override
  DependencyStep<A> _remapKeys(_KeyRemapper remap) {
    final next = remap.typed<A>(key);
    return identical(next, key) ? this : ReadStep<A>(next);
  }
}

/// Reads one key if it is bound. Not public API.
final class MaybeStep<A> extends DependencyStep<A?> {
  /// Creates an optional read step.
  MaybeStep(this.key) {
    _rejectCollectionKey(key, 'key');
  }

  /// Optional key.
  final TypedIdentityKey<A> key;

  /// Dispatches [maybeGet] preserving the generic parameter [A].
  A? readWith(T? Function<T>({TypedIdentityKey<T>? key}) maybeGet) =>
      maybeGet<A>(key: key);

  @override
  DependencyStep<A?> _remapKeys(_KeyRemapper remap) {
    final next = remap.typed<A>(key);
    return identical(next, key) ? this : MaybeStep<A>(next);
  }
}

/// Reads every contribution to a set key. Not public API.
final class ReadSetStep<A> extends DependencyStep<Set<A>> {
  /// Creates a set read step.
  ReadSetStep(this.key, {required this.strict});

  /// Target set key.
  final DiSetKey<A> key;

  /// Whether all contributions are required.
  final bool strict;

  /// Dispatches [readSet] preserving the generic parameter [A].
  Set<A> readWith(
    Set<T> Function<T>(DiSetKey<T> key, {required bool strict}) readSet,
  ) => readSet<A>(key, strict: strict);

  @override
  DependencyStep<Set<A>> _remapKeys(_KeyRemapper remap) {
    final next = remap.setKey<A>(key);
    return identical(next, key) ? this : ReadSetStep<A>(next, strict: strict);
  }
}

/// Reads every entry of a map key. Not public API.
final class ReadMapStep<A> extends DependencyStep<Map<String, A>> {
  /// Creates a map read step.
  ReadMapStep(this.key, {required this.strict});

  /// Target map key.
  final DiMapKey<A> key;

  /// Whether all entries are required.
  final bool strict;

  /// Dispatches [readMap] preserving the generic parameter [A].
  Map<String, A> readWith(
    Map<String, T> Function<T>(DiMapKey<T> key, {required bool strict}) readMap,
  ) => readMap<A>(key, strict: strict);

  @override
  DependencyStep<Map<String, A>> _remapKeys(_KeyRemapper remap) {
    final next = remap.mapKey<A>(key);
    return identical(next, key) ? this : ReadMapStep<A>(next, strict: strict);
  }
}

/// Reads [keys] in order and builds one value without allocating an
/// intermediate list. Not public API.
final class ReadAllStep<A> extends DependencyStep<A> {
  /// Creates a multi-key read step.
  ReadAllStep(this.keys, this.build) {
    for (final key in keys) {
      _rejectCollectionKey(key, 'key');
    }
  }

  /// Ordered required keys.
  final List<TypedIdentityKey<Object?>> keys;

  /// Builder reading each required key from [keys] in order.
  final A Function(
    List<TypedIdentityKey<Object?>> keys,
    T Function<T>({TypedIdentityKey<T>? key}) require,
  )
  build;

  @override
  DependencyStep<A> _remapKeys(_KeyRemapper remap) {
    var changed = false;
    final nextKeys = <TypedIdentityKey<Object?>>[
      for (final key in keys)
        () {
          final next = remap.typed<Object?>(key);
          if (!identical(next, key)) changed = true;
          return next;
        }(),
    ];
    return changed ? ReadAllStep<A>(nextKeys, build) : this;
  }
}

/// Fused multi-key read + creation/acquisition step, eliding intermediate
/// list and record allocations. Not public API.
final class ReadAllMapStep<R> extends DependencyStep<R> {
  /// Creates a fused multi-key read-and-build step.
  ReadAllMapStep(this.keys, this.runWith) {
    for (final key in keys) {
      _rejectCollectionKey(key, 'key');
    }
  }

  /// Ordered required keys.
  final List<TypedIdentityKey<Object?>> keys;

  /// Executes the reads over [keys], cancellation checkpoint, and acquisition.
  final FutureOr<R> Function(
    List<TypedIdentityKey<Object?>> keys,
    T Function<T>({TypedIdentityKey<T>? key}) require,
    void Function() checkpoint,
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
  )
  runWith;

  @override
  DependencyStep<R> _remapKeys(_KeyRemapper remap) {
    var changed = false;
    final nextKeys = <TypedIdentityKey<Object?>>[
      for (final key in keys)
        () {
          final next = remap.typed<Object?>(key);
          if (!identical(next, key)) changed = true;
          return next;
        }(),
    ];
    return changed ? ReadAllMapStep<R>(nextKeys, runWith) : this;
  }
}

/// Creates the next value from [source], with an optional release. Not public
/// API.
final class MapStep<X, A> extends DependencyStep<A> {
  /// Creates a mapped step.
  MapStep(this.source, this.create, this.dispose);

  /// Upstream step.
  final DependencyStep<X> source;

  /// Transformation callback.
  final FutureOr<A> Function(X value) create;

  /// Optional cleanup callback.
  final FutureOr<void> Function(A value)? dispose;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Applies [create] to an erased [value].
  FutureOr<A> apply(Object? value) => create(value as X);

  /// Acquires the mapped value through [acquire] while keeping types [X]
  /// and [A].
  FutureOr<A> acquireWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    Object? value,
  ) => acquire<A>(() => create(value as X), dispose: dispose);

  MapStep<X, A> _withSource(DependencyStep<Object?> next) =>
      MapStep<X, A>(next as DependencyStep<X>, create, dispose);

  @override
  DependencyStep<A> _remapKeys(_KeyRemapper remap) =>
      _remapLinearChain<A>(this, remap);
}

/// Runs [left], then [right], and pairs their values. Not public API.
final class ZipStep<A, B> extends DependencyStep<(A, B)> {
  /// Creates a zip step.
  ZipStep(this.left, this.right);

  /// Left step.
  final DependencyStep<A> left;

  /// Right step.
  final DependencyStep<B> right;

  @override
  DependencyStep<(A, B)> _remapKeys(_KeyRemapper remap) {
    final nextLeft = left._remapKeys(remap);
    final nextRight = right._remapKeys(remap);
    return identical(nextLeft, left) && identical(nextRight, right)
        ? this
        : ZipStep<A, B>(nextLeft, nextRight);
  }
}

/// Fused 2-way zip + mapN step, eliding the intermediate record tuple. Not
/// public API.
final class ZipMap2Step<A, B, R> extends DependencyStep<R> {
  /// Creates a fused 2-way zip-and-map step.
  ZipMap2Step(this.left, this.right, this.create, this.dispose);

  /// Left step.
  final DependencyStep<A> left;

  /// Right step.
  final DependencyStep<B> right;

  /// Transformation callback.
  final FutureOr<R> Function(A, B) create;

  /// Optional cleanup callback.
  final FutureOr<void> Function(R value)? dispose;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Applies [create] directly to erased [leftValue] and [rightValue].
  FutureOr<R> apply(Object? leftValue, Object? rightValue) =>
      create(leftValue as A, rightValue as B);

  /// Acquires the combined value through [acquire] while keeping types
  /// [A], [B], and [R].
  FutureOr<R> acquireWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    Object? leftValue,
    Object? rightValue,
  ) => acquire<R>(
    () => create(leftValue as A, rightValue as B),
    dispose: dispose,
  );

  @override
  DependencyStep<R> _remapKeys(_KeyRemapper remap) {
    final nextLeft = left._remapKeys(remap);
    final nextRight = right._remapKeys(remap);
    return identical(nextLeft, left) && identical(nextRight, right)
        ? this
        : ZipMap2Step<A, B, R>(nextLeft, nextRight, create, dispose);
  }
}

/// Flat N-way zip step (when [isFused] is false) or fused N-way zip + mapN
/// step (when [isFused] is true), avoiding nested tuple and flattening steps.
/// Not public API.
final class ZipAllStep<R> extends DependencyStep<R> {
  /// Creates a flat or fused N-way zip step.
  ZipAllStep(this.steps, this.build, {this.dispose, required this.isFused});

  /// Ordered input steps (3 to 8 elements).
  final List<DependencyStep<Object?>> steps;

  /// Builds the record (raw zip) or mapped result (fused zip.mapN).
  final FutureOr<R> Function(List<Object?> values) build;

  /// Optional cleanup callback (only non-null when [isFused] is true).
  final FutureOr<void> Function(R value)? dispose;

  /// Whether [build] is a fused user `mapN` transformation rather than raw
  /// record assembly. Prevents a subsequent `.mapN` from overwriting an
  /// earlier `.mapN` step whose return type is a record.
  final bool isFused;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Acquires [build] through [acquire] while keeping type [R].
  FutureOr<R> acquireWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    List<Object?> values,
  ) => acquire<R>(() => build(values), dispose: dispose);

  @override
  DependencyStep<R> _remapKeys(_KeyRemapper remap) {
    var changed = false;
    final nextSteps = <DependencyStep<Object?>>[
      for (final step in steps)
        () {
          final next = step._remapKeys(remap);
          if (!identical(next, step)) changed = true;
          return next;
        }(),
    ];
    return changed
        ? ZipAllStep<R>(nextSteps, build, dispose: dispose, isFused: isFused)
        : this;
  }
}

/// Reads the keys of [source] at activation and runs [source] on the first
/// `Lazy.force`. Not public API.
final class LazyStep<A> extends DependencyStep<Lazy<A>> {
  /// Creates a lazy step.
  LazyStep(this.source);

  /// Deferred inner step.
  final DependencyStep<A> source;

  /// Starts the lazy holder via [start] preserving the generic parameter [A].
  FutureOr<Lazy<A>> startWith(
    FutureOr<Lazy<T>> Function<T>(DependencyStep<T> source) start,
  ) => start<A>(source);

  LazyStep<A> _withSource(DependencyStep<Object?> next) =>
      LazyStep<A>(next as DependencyStep<A>);

  @override
  DependencyStep<Lazy<A>> _remapKeys(_KeyRemapper remap) =>
      _remapLinearChain<Lazy<A>>(this, remap);
}

/// Unwinds linear `MapStep`/`LazyStep` chains iteratively before remapping
/// the base step so deep chains do not overflow the stack.
DependencyStep<A> _remapLinearChain<A>(
  DependencyStep<A> root,
  _KeyRemapper remap,
) {
  final chain = <DependencyStep<Object?>>[];
  DependencyStep<Object?> current = root;
  while (true) {
    if (current is MapStep<Object?, Object?>) {
      chain.add(current);
      current = current.source;
    } else if (current is LazyStep<Object?>) {
      chain.add(current);
      current = current.source;
    } else {
      break;
    }
  }
  var next = current._remapKeys(remap);
  if (identical(next, current)) return root;
  for (var i = chain.length - 1; i >= 0; i--) {
    next = switch (chain[i]) {
      final MapStep<Object?, Object?> m => m._withSource(next),
      final LazyStep<Object?> l => l._withSource(next),
      _ => next,
    };
  }
  return next as DependencyStep<A>;
}

/// Conditionally transforms a [DiLeft] value with [onLeft], short-circuiting
/// on [DiRight]. Not public API.
final class SelectStep<A, B> extends DependencyStep<B> {
  /// Creates a selective left-application step.
  SelectStep(
    this.source,
    DependencyStep<FutureOr<B> Function(A value)> leftStep,
    this.dispose,
  ) : onLeft = leftStep;

  /// Discriminant step producing [DiChoice].
  final DependencyStep<DiChoice<A, B>> source;

  /// Branch program producing the function applied to [DiLeft.value].
  final DependencyStep<Object?> onLeft;

  /// Optional cleanup callback attached only when [DiLeft] executes.
  final FutureOr<void> Function(B value)? dispose;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Runs [source] via [runStep] preserving type [DiChoice<A, B>].
  FutureOr<DiChoice<Object?, Object?>> runSource(
    FutureOr<T> Function<T>(DependencyStep<T> step) runStep,
  ) => runStep<DiChoice<A, B>>(source);

  /// Runs [onLeft] via [runStep] keeping its typed function signature.
  FutureOr<Object?> runOnLeft(
    FutureOr<T> Function<T>(DependencyStep<T> step) runStep,
  ) => runStep<FutureOr<B> Function(A value)>(
    onLeft as DependencyStep<FutureOr<B> Function(A value)>,
  );

  /// Invokes [fn] on [value] in original static types.
  FutureOr<B> apply(Object? fn, Object? value) =>
      (fn as FutureOr<B> Function(A))(value as A);

  /// Acquires `fn(value)` through [acquire] keeping type [B].
  FutureOr<B> acquireWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    Object? fn,
    Object? value,
  ) => acquire<B>(
    () => (fn as FutureOr<B> Function(A))(value as A),
    dispose: dispose,
  );

  @override
  DependencyStep<B> _remapKeys(_KeyRemapper remap) {
    final nextSource = source._remapKeys(remap);
    final typedLeft = onLeft as DependencyStep<FutureOr<B> Function(A value)>;
    final nextLeft = typedLeft._remapKeys(remap);
    return identical(nextSource, source) && identical(nextLeft, onLeft)
        ? this
        : SelectStep<A, B>(nextSource, nextLeft, dispose);
  }
}

/// Conditionally evaluates [onLeft] or [onRight] according to [source]. Not
/// public API.
final class BranchStep<A, B, C> extends DependencyStep<C> {
  /// Creates a two-way selective branch step.
  BranchStep(
    this.source,
    DependencyStep<FutureOr<C> Function(A value)> leftStep,
    DependencyStep<FutureOr<C> Function(B value)> rightStep,
    this.dispose,
  ) : onLeft = leftStep,
      onRight = rightStep;

  /// Discriminant step producing [DiChoice].
  final DependencyStep<DiChoice<A, B>> source;

  /// Left branch program.
  final DependencyStep<Object?> onLeft;

  /// Right branch program.
  final DependencyStep<Object?> onRight;

  /// Optional cleanup callback attached once to the selected result.
  final FutureOr<void> Function(C value)? dispose;

  /// Whether [dispose] is set.
  bool get hasDispose => dispose != null;

  /// Runs [source] via [runStep] preserving type [DiChoice<A, B>].
  FutureOr<DiChoice<Object?, Object?>> runSource(
    FutureOr<T> Function<T>(DependencyStep<T> step) runStep,
  ) => runStep<DiChoice<A, B>>(source);

  /// Runs [onLeft] via [runStep] keeping its typed function signature.
  FutureOr<Object?> runOnLeft(
    FutureOr<T> Function<T>(DependencyStep<T> step) runStep,
  ) => runStep<FutureOr<C> Function(A value)>(
    onLeft as DependencyStep<FutureOr<C> Function(A value)>,
  );

  /// Runs [onRight] via [runStep] keeping its typed function signature.
  FutureOr<Object?> runOnRight(
    FutureOr<T> Function<T>(DependencyStep<T> step) runStep,
  ) => runStep<FutureOr<C> Function(B value)>(
    onRight as DependencyStep<FutureOr<C> Function(B value)>,
  );

  /// Invokes left [fn] on [value].
  FutureOr<C> applyLeft(Object? fn, Object? value) =>
      (fn as FutureOr<C> Function(A))(value as A);

  /// Invokes right [fn] on [value].
  FutureOr<C> applyRight(Object? fn, Object? value) =>
      (fn as FutureOr<C> Function(B))(value as B);

  /// Acquires left `fn(value)` through [acquire].
  FutureOr<C> acquireLeftWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    Object? fn,
    Object? value,
  ) => acquire<C>(
    () => (fn as FutureOr<C> Function(A))(value as A),
    dispose: dispose,
  );

  /// Acquires right `fn(value)` through [acquire].
  FutureOr<C> acquireRightWith(
    FutureOr<T> Function<T>(
      FutureOr<T> Function() create, {
      FutureOr<void> Function(T value)? dispose,
    })
    acquire,
    Object? fn,
    Object? value,
  ) => acquire<C>(
    () => (fn as FutureOr<C> Function(B))(value as B),
    dispose: dispose,
  );

  @override
  DependencyStep<C> _remapKeys(_KeyRemapper remap) {
    final nextSource = source._remapKeys(remap);
    final typedLeft = onLeft as DependencyStep<FutureOr<C> Function(A value)>;
    final typedRight = onRight as DependencyStep<FutureOr<C> Function(B value)>;
    final nextLeft = typedLeft._remapKeys(remap);
    final nextRight = typedRight._remapKeys(remap);
    return identical(nextSource, source) &&
            identical(nextLeft, onLeft) &&
            identical(nextRight, onRight)
        ? this
        : BranchStep<A, B, C>(nextSource, nextLeft, nextRight, dispose);
  }
}

/// The reads interpreter: the shape of [step], from its own data and the
/// memo of its children.
_Shape _deriveShape(DependencyStep<Object?> root) {
  var step = root;
  while (true) {
    if (step is MapStep<Object?, Object?>) {
      step = step.source;
    } else if (step is LazyStep<Object?>) {
      step = step.source;
    } else {
      break;
    }
  }
  return switch (step) {
    CreateStep<Object?>() || CancellationStep() => _noShape,
    final ReadStep<Object?> n => _Shape(
      Set<IdentityKey>.unmodifiable(<IdentityKey>{n.key}),
      _noKeys,
      _noKeys,
      _noCollections,
      _noCollections,
      _noCollections,
    ),
    final MaybeStep<Object?> n => _Shape(
      _noKeys,
      _noKeys,
      Set<IdentityKey>.unmodifiable(<IdentityKey>{n.key}),
      _noCollections,
      _noCollections,
      _noCollections,
    ),
    final ReadSetStep<Object?> n => _collectionShape(n.key, n.strict),
    final ReadMapStep<Object?> n => _collectionShape(n.key, n.strict),
    final ReadAllStep<Object?> n => _Shape(
      Set<IdentityKey>.unmodifiable(n.keys),
      _noKeys,
      _noKeys,
      _noCollections,
      _noCollections,
      _noCollections,
    ),
    final ReadAllMapStep<Object?> n => _Shape(
      Set<IdentityKey>.unmodifiable(n.keys),
      _noKeys,
      _noKeys,
      _noCollections,
      _noCollections,
      _noCollections,
    ),
    final ZipStep<Object?, Object?> n => _collectZipShape(n.left, n.right),
    final ZipMap2Step<Object?, Object?, Object?> n => _collectZipShape(
      n.left,
      n.right,
    ),
    final ZipAllStep<Object?> n => _zipAllShape(n.steps),
    final SelectStep<Object?, Object?> n => _selectShape(
      n.source._shape,
      n.onLeft._shape,
    ),
    final BranchStep<Object?, Object?, Object?> n => _branchShape(
      n.source._shape,
      n.onLeft._shape,
      n.onRight._shape,
    ),
    MapStep<Object?, Object?>() || LazyStep<Object?>() => _noShape,
  };
}

_Shape _collectZipShape(
  DependencyStep<Object?> left,
  DependencyStep<Object?> right,
) {
  final stack = <DependencyStep<Object?>>[right, left];
  final leaves = <DependencyStep<Object?>>[];
  while (stack.isNotEmpty) {
    var current = stack.removeLast();
    while (true) {
      if (current is MapStep<Object?, Object?>) {
        current = current.source;
      } else if (current is LazyStep<Object?>) {
        current = current.source;
      } else {
        break;
      }
    }
    switch (current) {
      case final ZipStep<Object?, Object?> z:
        stack
          ..add(z.right)
          ..add(z.left);
      case final ZipMap2Step<Object?, Object?, Object?> z:
        stack
          ..add(z.right)
          ..add(z.left);
      case final ZipAllStep<Object?> z:
        final steps = z.steps;
        for (var i = steps.length - 1; i >= 0; i--) {
          stack.add(steps[i]);
        }
      default:
        leaves.add(current);
    }
  }
  return _zipAllShape(leaves);
}

Set<T>? _addShapeKey<T>(Set<T> single, Set<T>? buf, T key) {
  if (buf != null) {
    buf.add(key);
    return buf;
  }
  if (single.isEmpty) return <T>{key};
  if (single.contains(key)) return null;
  return <T>{...single, key};
}

_Shape _zipAllShape(List<DependencyStep<Object?>> steps) {
  Set<IdentityKey> requires = _noKeys;
  Set<IdentityKey> condRequires = _noKeys;
  Set<IdentityKey> optional = _noKeys;
  Set<DiCollectionKey<Object?>> collections = _noCollections;
  Set<DiCollectionKey<Object?>> condCollections = _noCollections;
  Set<DiCollectionKey<Object?>> optCollections = _noCollections;
  Set<IdentityKey>? reqBuf;
  Set<IdentityKey>? condReqBuf;
  Set<IdentityKey>? optBuf;
  Set<DiCollectionKey<Object?>>? colBuf;
  Set<DiCollectionKey<Object?>>? condColBuf;
  Set<DiCollectionKey<Object?>>? optColBuf;

  for (var i = 0; i < steps.length; i++) {
    var step = steps[i];
    while (true) {
      if (step is MapStep<Object?, Object?>) {
        step = step.source;
      } else if (step is LazyStep<Object?>) {
        step = step.source;
      } else {
        break;
      }
    }
    switch (step) {
      case CreateStep<Object?>() || CancellationStep():
        continue;
      case final ReadStep<Object?> n:
        reqBuf = _addShapeKey(requires, reqBuf, n.key);
        continue;
      case final MaybeStep<Object?> n:
        optBuf = _addShapeKey(optional, optBuf, n.key);
        continue;
      case final ReadSetStep<Object?> n:
        if (n.strict) {
          colBuf = _addShapeKey(collections, colBuf, n.key);
        } else {
          optColBuf = _addShapeKey(optCollections, optColBuf, n.key);
        }
        continue;
      case final ReadMapStep<Object?> n:
        if (n.strict) {
          colBuf = _addShapeKey(collections, colBuf, n.key);
        } else {
          optColBuf = _addShapeKey(optCollections, optColBuf, n.key);
        }
        continue;
      case final ReadAllStep<Object?> n:
        for (final key in n.keys) {
          reqBuf = _addShapeKey(requires, reqBuf, key);
        }
        continue;
      case final ReadAllMapStep<Object?> n:
        for (final key in n.keys) {
          reqBuf = _addShapeKey(requires, reqBuf, key);
        }
        continue;
      default:
        break;
    }

    final s = step._shape;
    if (s.requires.isNotEmpty) {
      if (reqBuf != null) {
        reqBuf.addAll(s.requires);
      } else if (requires.isEmpty) {
        requires = s.requires;
      } else if (!identical(requires, s.requires)) {
        reqBuf = <IdentityKey>{...requires, ...s.requires};
      }
    }
    if (s.conditionalRequires.isNotEmpty) {
      if (condReqBuf != null) {
        condReqBuf.addAll(s.conditionalRequires);
      } else if (condRequires.isEmpty) {
        condRequires = s.conditionalRequires;
      } else if (!identical(condRequires, s.conditionalRequires)) {
        condReqBuf = <IdentityKey>{...condRequires, ...s.conditionalRequires};
      }
    }
    if (s.optional.isNotEmpty) {
      if (optBuf != null) {
        optBuf.addAll(s.optional);
      } else if (optional.isEmpty) {
        optional = s.optional;
      } else if (!identical(optional, s.optional)) {
        optBuf = <IdentityKey>{...optional, ...s.optional};
      }
    }
    if (s.collectionKeys.isNotEmpty) {
      if (colBuf != null) {
        colBuf.addAll(s.collectionKeys);
      } else if (collections.isEmpty) {
        collections = s.collectionKeys;
      } else if (!identical(collections, s.collectionKeys)) {
        colBuf = <DiCollectionKey<Object?>>{
          ...collections,
          ...s.collectionKeys,
        };
      }
    }
    if (s.conditionalCollectionKeys.isNotEmpty) {
      if (condColBuf != null) {
        condColBuf.addAll(s.conditionalCollectionKeys);
      } else if (condCollections.isEmpty) {
        condCollections = s.conditionalCollectionKeys;
      } else if (!identical(condCollections, s.conditionalCollectionKeys)) {
        condColBuf = <DiCollectionKey<Object?>>{
          ...condCollections,
          ...s.conditionalCollectionKeys,
        };
      }
    }
    if (s.optionalCollectionKeys.isNotEmpty) {
      if (optColBuf != null) {
        optColBuf.addAll(s.optionalCollectionKeys);
      } else if (optCollections.isEmpty) {
        optCollections = s.optionalCollectionKeys;
      } else if (!identical(optCollections, s.optionalCollectionKeys)) {
        optColBuf = <DiCollectionKey<Object?>>{
          ...optCollections,
          ...s.optionalCollectionKeys,
        };
      }
    }
  }
  final resolvedRequires = reqBuf != null
      ? Set<IdentityKey>.unmodifiable(reqBuf)
      : requires;
  final resolvedCondRequires = condReqBuf != null
      ? Set<IdentityKey>.unmodifiable(condReqBuf)
      : condRequires;
  final resolvedCollections = colBuf != null
      ? Set<DiCollectionKey<Object?>>.unmodifiable(colBuf)
      : collections;
  final resolvedCondCollections = condColBuf != null
      ? Set<DiCollectionKey<Object?>>.unmodifiable(condColBuf)
      : condCollections;
  return _Shape(
    resolvedRequires,
    _difference(resolvedCondRequires, resolvedRequires),
    optBuf != null ? Set<IdentityKey>.unmodifiable(optBuf) : optional,
    resolvedCollections,
    _difference(resolvedCondCollections, resolvedCollections),
    optColBuf != null
        ? Set<DiCollectionKey<Object?>>.unmodifiable(optColBuf)
        : optCollections,
  );
}

_Shape _collectionShape(DiCollectionKey<Object?> key, bool strict) => strict
    ? _Shape(
        _noKeys,
        _noKeys,
        _noKeys,
        Set<DiCollectionKey<Object?>>.unmodifiable({key}),
        _noCollections,
        _noCollections,
      )
    : _Shape(
        _noKeys,
        _noKeys,
        _noKeys,
        _noCollections,
        _noCollections,
        Set<DiCollectionKey<Object?>>.unmodifiable({key}),
      );

_Shape _selectShape(_Shape source, _Shape onLeft) {
  final requires = source.requires;
  final collections = source.collectionKeys;
  final allCondReq = _union(
    source.conditionalRequires,
    _union(onLeft.requires, onLeft.conditionalRequires),
  );
  final allCondCol = _unionCollections(
    source.conditionalCollectionKeys,
    _unionCollections(onLeft.collectionKeys, onLeft.conditionalCollectionKeys),
  );
  return _Shape(
    requires,
    _difference(allCondReq, requires),
    _union(source.optional, onLeft.optional),
    collections,
    _difference(allCondCol, collections),
    _unionCollections(
      source.optionalCollectionKeys,
      onLeft.optionalCollectionKeys,
    ),
  );
}

_Shape _branchShape(_Shape source, _Shape onLeft, _Shape onRight) {
  final requires = _union(
    source.requires,
    _intersection(onLeft.requires, onRight.requires),
  );
  final allBranchReq = _union(
    _union(onLeft.requires, onRight.requires),
    _union(onLeft.conditionalRequires, onRight.conditionalRequires),
  );
  final collections = _unionCollections(
    source.collectionKeys,
    _intersection(onLeft.collectionKeys, onRight.collectionKeys),
  );
  final allBranchCol = _unionCollections(
    _unionCollections(onLeft.collectionKeys, onRight.collectionKeys),
    _unionCollections(
      onLeft.conditionalCollectionKeys,
      onRight.conditionalCollectionKeys,
    ),
  );
  return _Shape(
    requires,
    _difference(_union(source.conditionalRequires, allBranchReq), requires),
    _union(source.optional, _union(onLeft.optional, onRight.optional)),
    collections,
    _difference(
      _unionCollections(source.conditionalCollectionKeys, allBranchCol),
      collections,
    ),
    _unionCollections(
      source.optionalCollectionKeys,
      _unionCollections(
        onLeft.optionalCollectionKeys,
        onRight.optionalCollectionKeys,
      ),
    ),
  );
}

Dependency<(A, B)> _zip2<A, B>(Dependency<A> left, Dependency<B> right) =>
    Dependency<(A, B)>._(ZipStep<A, B>(left._step, right._step));

/// Applies a function to the values of a `Dependency.require2` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord2<A, B> on Dependency<(A, B)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipStep<A, B> z => Dependency<R>._(
      ZipMap2Step<A, B, R>(z.left, z.right, create, dispose),
    ),
    final ReadAllStep<(A, B)> r => _readMapN2<A, B, R>(r.keys, create, dispose),
    _ => map((v) => create(v.$1, v.$2), dispose: dispose),
  };
}

/// Applies a function to the values of a `Dependency.require3` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord3<A, B, C> on Dependency<(A, B, C)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C)> z when !z.isFused => Dependency<R>._(
      ZipAllStep<R>(
        z.steps,
        (v) => create(v[0] as A, v[1] as B, v[2] as C),
        dispose: dispose,
        isFused: true,
      ),
    ),
    final ReadAllStep<(A, B, C)> r => _readMapN3<A, B, C, R>(
      r.keys,
      create,
      dispose,
    ),
    _ => map((v) => create(v.$1, v.$2, v.$3), dispose: dispose),
  };
}

/// Applies a function to the values of a `Dependency.require4` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord4<A, B, C, D> on Dependency<(A, B, C, D)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C, D) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C, D)> z when !z.isFused => Dependency<R>._(
      ZipAllStep<R>(
        z.steps,
        (v) => create(v[0] as A, v[1] as B, v[2] as C, v[3] as D),
        dispose: dispose,
        isFused: true,
      ),
    ),
    final ReadAllStep<(A, B, C, D)> r => _readMapN4<A, B, C, D, R>(
      r.keys,
      create,
      dispose,
    ),
    _ => map((v) => create(v.$1, v.$2, v.$3, v.$4), dispose: dispose),
  };
}

/// Applies a function to the values of a `Dependency.require5` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord5<A, B, C, D, E> on Dependency<(A, B, C, D, E)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C, D, E) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C, D, E)> z when !z.isFused => Dependency<R>._(
      ZipAllStep<R>(
        z.steps,
        (v) => create(v[0] as A, v[1] as B, v[2] as C, v[3] as D, v[4] as E),
        dispose: dispose,
        isFused: true,
      ),
    ),
    final ReadAllStep<(A, B, C, D, E)> r => _readMapN5<A, B, C, D, E, R>(
      r.keys,
      create,
      dispose,
    ),
    _ => map((v) => create(v.$1, v.$2, v.$3, v.$4, v.$5), dispose: dispose),
  };
}

/// Applies a function to the values of a `Dependency.require6` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord6<A, B, C, D, E, F>
    on Dependency<(A, B, C, D, E, F)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C, D, E, F) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C, D, E, F)> z when !z.isFused => Dependency<R>._(
      ZipAllStep<R>(
        z.steps,
        (v) => create(
          v[0] as A,
          v[1] as B,
          v[2] as C,
          v[3] as D,
          v[4] as E,
          v[5] as F,
        ),
        dispose: dispose,
        isFused: true,
      ),
    ),
    final ReadAllStep<(A, B, C, D, E, F)> r => _readMapN6<A, B, C, D, E, F, R>(
      r.keys,
      create,
      dispose,
    ),
    _ => map(
      (v) => create(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6),
      dispose: dispose,
    ),
  };
}

/// Applies a function to the values of a `Dependency.require7` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord7<A, B, C, D, E, F, G>
    on Dependency<(A, B, C, D, E, F, G)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C, D, E, F, G) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C, D, E, F, G)> z when !z.isFused =>
      Dependency<R>._(
        ZipAllStep<R>(
          z.steps,
          (v) => create(
            v[0] as A,
            v[1] as B,
            v[2] as C,
            v[3] as D,
            v[4] as E,
            v[5] as F,
            v[6] as G,
          ),
          dispose: dispose,
          isFused: true,
        ),
      ),
    final ReadAllStep<(A, B, C, D, E, F, G)> r =>
      _readMapN7<A, B, C, D, E, F, G, R>(r.keys, create, dispose),
    _ => map(
      (v) => create(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7),
      dispose: dispose,
    ),
  };
}

/// Applies a function to the values of a `Dependency.require8` or `zip` record.
///
/// {@category Dependency}
extension DependencyOfRecord8<A, B, C, D, E, F, G, H>
    on Dependency<(A, B, C, D, E, F, G, H)> {
  /// Like [Dependency.map], with the record spread into positional arguments,
  /// so a constructor tear-off works.
  Dependency<R> mapN<R>(
    FutureOr<R> Function(A, B, C, D, E, F, G, H) create, {
    FutureOr<void> Function(R value)? dispose,
  }) => switch (_step) {
    final ZipAllStep<(A, B, C, D, E, F, G, H)> z when !z.isFused =>
      Dependency<R>._(
        ZipAllStep<R>(
          z.steps,
          (v) => create(
            v[0] as A,
            v[1] as B,
            v[2] as C,
            v[3] as D,
            v[4] as E,
            v[5] as F,
            v[6] as G,
            v[7] as H,
          ),
          dispose: dispose,
          isFused: true,
        ),
      ),
    final ReadAllStep<(A, B, C, D, E, F, G, H)> r =>
      _readMapN8<A, B, C, D, E, F, G, H, R>(r.keys, create, dispose),
    _ => map(
      (v) => create(v.$1, v.$2, v.$3, v.$4, v.$5, v.$6, v.$7, v.$8),
      dispose: dispose,
    ),
  };
}

/// Combines a record of two [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord2<A, B> on (Dependency<A>, Dependency<B>) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B)> get zip => _zip2($1, $2);
}

/// Combines a record of three [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord3<A, B, C>
    on (Dependency<A>, Dependency<B>, Dependency<C>) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C)> get zip => Dependency<(A, B, C)>._(
    ZipAllStep<(A, B, C)>(
      <DependencyStep<Object?>>[$1._step, $2._step, $3._step],
      (v) => (v[0] as A, v[1] as B, v[2] as C),
      isFused: false,
    ),
  );
}

/// Combines a record of four [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord4<A, B, C, D>
    on (Dependency<A>, Dependency<B>, Dependency<C>, Dependency<D>) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C, D)> get zip => Dependency<(A, B, C, D)>._(
    ZipAllStep<(A, B, C, D)>(
      <DependencyStep<Object?>>[$1._step, $2._step, $3._step, $4._step],
      (v) => (v[0] as A, v[1] as B, v[2] as C, v[3] as D),
      isFused: false,
    ),
  );
}

/// Combines a record of five [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord5<A, B, C, D, E>
    on
        (
          Dependency<A>,
          Dependency<B>,
          Dependency<C>,
          Dependency<D>,
          Dependency<E>,
        ) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C, D, E)> get zip => Dependency<(A, B, C, D, E)>._(
    ZipAllStep<(A, B, C, D, E)>(
      <DependencyStep<Object?>>[
        $1._step,
        $2._step,
        $3._step,
        $4._step,
        $5._step,
      ],
      (v) => (v[0] as A, v[1] as B, v[2] as C, v[3] as D, v[4] as E),
      isFused: false,
    ),
  );
}

/// Combines a record of six [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord6<A, B, C, D, E, F>
    on
        (
          Dependency<A>,
          Dependency<B>,
          Dependency<C>,
          Dependency<D>,
          Dependency<E>,
          Dependency<F>,
        ) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C, D, E, F)> get zip => Dependency<(A, B, C, D, E, F)>._(
    ZipAllStep<(A, B, C, D, E, F)>(
      <DependencyStep<Object?>>[
        $1._step,
        $2._step,
        $3._step,
        $4._step,
        $5._step,
        $6._step,
      ],
      (v) => (v[0] as A, v[1] as B, v[2] as C, v[3] as D, v[4] as E, v[5] as F),
      isFused: false,
    ),
  );
}

/// Combines a record of seven [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord7<A, B, C, D, E, F, G>
    on
        (
          Dependency<A>,
          Dependency<B>,
          Dependency<C>,
          Dependency<D>,
          Dependency<E>,
          Dependency<F>,
          Dependency<G>,
        ) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C, D, E, F, G)> get zip =>
      Dependency<(A, B, C, D, E, F, G)>._(
        ZipAllStep<(A, B, C, D, E, F, G)>(
          <DependencyStep<Object?>>[
            $1._step,
            $2._step,
            $3._step,
            $4._step,
            $5._step,
            $6._step,
            $7._step,
          ],
          (v) => (
            v[0] as A,
            v[1] as B,
            v[2] as C,
            v[3] as D,
            v[4] as E,
            v[5] as F,
            v[6] as G,
          ),
          isFused: false,
        ),
      );
}

/// Combines a record of eight [Dependency] values into one [Dependency] of a
/// record.
///
/// {@category Dependency}
extension DependencyRecord8<A, B, C, D, E, F, G, H>
    on
        (
          Dependency<A>,
          Dependency<B>,
          Dependency<C>,
          Dependency<D>,
          Dependency<E>,
          Dependency<F>,
          Dependency<G>,
          Dependency<H>,
        ) {
  /// The values of every [Dependency], in record order.
  ///
  /// The shape is the union of the shapes. The [Dependency] values run left to
  /// right, and their values are disposed right to left.
  Dependency<(A, B, C, D, E, F, G, H)> get zip =>
      Dependency<(A, B, C, D, E, F, G, H)>._(
        ZipAllStep<(A, B, C, D, E, F, G, H)>(
          <DependencyStep<Object?>>[
            $1._step,
            $2._step,
            $3._step,
            $4._step,
            $5._step,
            $6._step,
            $7._step,
            $8._step,
          ],
          (v) => (
            v[0] as A,
            v[1] as B,
            v[2] as C,
            v[3] as D,
            v[4] as E,
            v[5] as F,
            v[6] as G,
            v[7] as H,
          ),
          isFused: false,
        ),
      );
}

Dependency<R> _readMapN2<A, B, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    checkpoint();
    return dispose == null
        ? create(a, b)
        : acquire<R>(() => create(a, b), dispose: dispose);
  }),
);

Dependency<R> _readMapN3<A, B, C, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    checkpoint();
    return dispose == null
        ? create(a, b, c)
        : acquire<R>(() => create(a, b, c), dispose: dispose);
  }),
);

Dependency<R> _readMapN4<A, B, C, D, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C, D) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    final d = require<D>(key: resolved[3] as TypedIdentityKey<D>);
    checkpoint();
    return dispose == null
        ? create(a, b, c, d)
        : acquire<R>(() => create(a, b, c, d), dispose: dispose);
  }),
);

Dependency<R> _readMapN5<A, B, C, D, E, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C, D, E) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    final d = require<D>(key: resolved[3] as TypedIdentityKey<D>);
    final e = require<E>(key: resolved[4] as TypedIdentityKey<E>);
    checkpoint();
    return dispose == null
        ? create(a, b, c, d, e)
        : acquire<R>(() => create(a, b, c, d, e), dispose: dispose);
  }),
);

Dependency<R> _readMapN6<A, B, C, D, E, F, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C, D, E, F) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    final d = require<D>(key: resolved[3] as TypedIdentityKey<D>);
    final e = require<E>(key: resolved[4] as TypedIdentityKey<E>);
    final f = require<F>(key: resolved[5] as TypedIdentityKey<F>);
    checkpoint();
    return dispose == null
        ? create(a, b, c, d, e, f)
        : acquire<R>(() => create(a, b, c, d, e, f), dispose: dispose);
  }),
);

Dependency<R> _readMapN7<A, B, C, D, E, F, G, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C, D, E, F, G) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    final d = require<D>(key: resolved[3] as TypedIdentityKey<D>);
    final e = require<E>(key: resolved[4] as TypedIdentityKey<E>);
    final f = require<F>(key: resolved[5] as TypedIdentityKey<F>);
    final g = require<G>(key: resolved[6] as TypedIdentityKey<G>);
    checkpoint();
    return dispose == null
        ? create(a, b, c, d, e, f, g)
        : acquire<R>(() => create(a, b, c, d, e, f, g), dispose: dispose);
  }),
);

Dependency<R> _readMapN8<A, B, C, D, E, F, G, H, R>(
  List<TypedIdentityKey<Object?>> keys,
  FutureOr<R> Function(A, B, C, D, E, F, G, H) create,
  FutureOr<void> Function(R value)? dispose,
) => Dependency<R>._(
  ReadAllMapStep<R>(keys, (resolved, require, checkpoint, acquire) {
    final a = require<A>(key: resolved[0] as TypedIdentityKey<A>);
    final b = require<B>(key: resolved[1] as TypedIdentityKey<B>);
    final c = require<C>(key: resolved[2] as TypedIdentityKey<C>);
    final d = require<D>(key: resolved[3] as TypedIdentityKey<D>);
    final e = require<E>(key: resolved[4] as TypedIdentityKey<E>);
    final f = require<F>(key: resolved[5] as TypedIdentityKey<F>);
    final g = require<G>(key: resolved[6] as TypedIdentityKey<G>);
    final h = require<H>(key: resolved[7] as TypedIdentityKey<H>);
    checkpoint();
    return dispose == null
        ? create(a, b, c, d, e, f, g, h)
        : acquire<R>(() => create(a, b, c, d, e, f, g, h), dispose: dispose);
  }),
);

/// A [Dependency] that reads one key and builds its value from
/// it, like Provider's `ProxyProvider`.
///
/// [create] receives the value. Without [dispose] it is a plain step, as
/// [Dependency.map] is; with [dispose] the value is owned and disposed before
/// the values it reads, as [Dependency.map] with a `dispose` is. Each key
/// defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to select a
/// named key. A
/// constructor tear-off works, and its parameter types give the type arguments.
///
/// {@category Dependency}
final class Dependency1<A, R> extends Dependency<R> {
  /// Reads the key and builds the value with [create].
  Dependency1({
    TypedIdentityKey<A>? key1,
    required FutureOr<R> Function(A) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         Dependency.require<A>(key: key1).map<R>(create, dispose: dispose),
       );

  Dependency1._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads two keys and builds its value from
/// them, like Provider's `ProxyProvider2`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key2`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency2<A, B, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency2({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    required FutureOr<R> Function(A, B) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN2<A, B, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency2._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads three keys and builds its value from
/// them, like Provider's `ProxyProvider3`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key3`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency3<A, B, C, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency3({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    required FutureOr<R> Function(A, B, C) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN3<A, B, C, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency3._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads four keys and builds its value from
/// them, like Provider's `ProxyProvider4`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key4`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency4<A, B, C, D, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency4({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    required FutureOr<R> Function(A, B, C, D) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN4<A, B, C, D, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
             key4 ?? TypedIdentityKey<D>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency4._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads five keys and builds its value from
/// them, like Provider's `ProxyProvider5`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key5`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency5<A, B, C, D, E, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency5({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    required FutureOr<R> Function(A, B, C, D, E) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN5<A, B, C, D, E, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
             key4 ?? TypedIdentityKey<D>(),
             key5 ?? TypedIdentityKey<E>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency5._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads six keys and builds its value from
/// them, like Provider's `ProxyProvider6`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key6`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency6<A, B, C, D, E, F, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency6({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
    required FutureOr<R> Function(A, B, C, D, E, F) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN6<A, B, C, D, E, F, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
             key4 ?? TypedIdentityKey<D>(),
             key5 ?? TypedIdentityKey<E>(),
             key6 ?? TypedIdentityKey<F>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency6._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads seven keys and builds its value from
/// them, like Provider's `ProxyProvider7`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key7`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency7<A, B, C, D, E, F, G, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency7({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
    TypedIdentityKey<G>? key7,
    required FutureOr<R> Function(A, B, C, D, E, F, G) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN7<A, B, C, D, E, F, G, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
             key4 ?? TypedIdentityKey<D>(),
             key5 ?? TypedIdentityKey<E>(),
             key6 ?? TypedIdentityKey<F>(),
             key7 ?? TypedIdentityKey<G>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency7._from(Dependency<R> built) : super._(built._step);
}

/// A [Dependency] that reads eight keys and builds its value from
/// them, like Provider's `ProxyProvider8`.
///
/// [create] receives the values in key order. Without [dispose] it is a plain
/// step, as [Dependency.map] is; with [dispose] the value is owned and disposed
/// before the values it reads, as [Dependency.map] with a `dispose` is. Each
/// key defaults to `TypedIdentityKey<T>()` for its type; pass `key1` to `key8`
/// to select a
/// named key. A constructor tear-off works, and its parameter types give the
/// type arguments.
///
/// {@category Dependency}
final class Dependency8<A, B, C, D, E, F, G, H, R> extends Dependency<R> {
  /// Reads the keys and builds the value with [create].
  Dependency8({
    TypedIdentityKey<A>? key1,
    TypedIdentityKey<B>? key2,
    TypedIdentityKey<C>? key3,
    TypedIdentityKey<D>? key4,
    TypedIdentityKey<E>? key5,
    TypedIdentityKey<F>? key6,
    TypedIdentityKey<G>? key7,
    TypedIdentityKey<H>? key8,
    required FutureOr<R> Function(A, B, C, D, E, F, G, H) create,
    FutureOr<void> Function(R value)? dispose,
  }) : this._from(
         _readMapN8<A, B, C, D, E, F, G, H, R>(
           <TypedIdentityKey<Object?>>[
             key1 ?? TypedIdentityKey<A>(),
             key2 ?? TypedIdentityKey<B>(),
             key3 ?? TypedIdentityKey<C>(),
             key4 ?? TypedIdentityKey<D>(),
             key5 ?? TypedIdentityKey<E>(),
             key6 ?? TypedIdentityKey<F>(),
             key7 ?? TypedIdentityKey<G>(),
             key8 ?? TypedIdentityKey<H>(),
           ],
           create,
           dispose,
         ),
       );

  Dependency8._from(Dependency<R> built) : super._(built._step);
}

/// Serves the values read at activation and runs `Dependency` programs.
/// Kept separated from pure `Dependency` declaration ASTs in runtime/model/.

/// Selective Applicative combinators over a [DiChoice] discriminant.
///
/// {@category Dependency}
extension DependencyChoice<A, B> on Dependency<DiChoice<A, B>> {
  /// Runs [onLeft] when this discriminant produces [DiLeft], applying the
  /// resulting function to the left payload and registering [dispose] (if any).
  ///
  /// When this discriminant produces [DiRight], its value is returned directly,
  /// [onLeft] is skipped, and [dispose] is NOT called for that [DiRight] value.
  Dependency<B> select(
    Dependency<FutureOr<B> Function(A value)> onLeft, {
    FutureOr<void> Function(B value)? dispose,
  }) => Dependency<B>._(SelectStep<A, B>(_step, onLeft._step, dispose));

  /// Runs [onLeft] on [DiLeft] or [onRight] on [DiRight], attaching [dispose]
  /// (if any) once to whichever branch runs.
  Dependency<C> branch<C>({
    required Dependency<FutureOr<C> Function(A value)> onLeft,
    required Dependency<FutureOr<C> Function(B value)> onRight,
    FutureOr<void> Function(C value)? dispose,
  }) => Dependency<C>._(
    BranchStep<A, B, C>(_step, onLeft._step, onRight._step, dispose),
  );
}

/// Selective combinators over a `bool` discriminant [Dependency].
///
/// {@category Dependency}
extension DependencyBool on Dependency<bool> {
  /// Selects [onTrue] when this dependency produces `true`, or [onFalse] when
  /// it produces `false`, running and releasing only the chosen branch.
  Dependency<R> choose<R>({
    required Dependency<R> onTrue,
    required Dependency<R> onFalse,
  }) =>
      map<DiChoice<void, void>>(
        (flag) => flag
            ? const DiLeft<void, void>(null)
            : const DiRight<void, void>(null),
      ).branch<R>(
        onLeft: onTrue.map<FutureOr<R> Function(void)>(
          (r) =>
              (_) => r,
        ),
        onRight: onFalse.map<FutureOr<R> Function(void)>(
          (r) =>
              (_) => r,
        ),
      );

  /// Runs [onTrue] when this dependency produces `true`, or yields `null`
  /// without running [onTrue] when it produces `false`.
  Dependency<R?> when<R>(Dependency<R> onTrue) =>
      map<DiChoice<void, R?>>(
        (flag) => flag ? DiLeft<void, R?>(null) : DiRight<void, R?>(null),
      ).select(
        onTrue.map<FutureOr<R?> Function(void)>(
          (r) =>
              (_) => r,
        ),
      );
}

/// Selective fallback combinator over a nullable [Dependency].
///
/// {@category Dependency}
extension DependencyNullable<A extends Object> on Dependency<A?> {
  /// Yields the non-null discriminant value directly without running
  /// [fallback], or runs [fallback] when the discriminant yields `null`.
  Dependency<A> orElse(Dependency<A> fallback) =>
      map<DiChoice<void, A>>(
        (value) =>
            value == null ? DiLeft<void, A>(null) : DiRight<void, A>(value),
      ).select(
        fallback.map<FutureOr<A> Function(void)>(
          (r) =>
              (_) => r,
        ),
      );
}
