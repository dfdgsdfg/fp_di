import 'package:fp_key/contract.dart';

import 'dependency.dart';
import 'key.dart';

/// The supertype of every [Component], whatever its type argument is.
///
/// A list of components, such as the `components` of a `Module`, has this
/// element type. A generic element type would become the inference context of
/// each `Component(...)` in the list and fix its type argument to `Object?`;
/// this type has no type argument, so Dart infers each component's type from
/// its own `dependency` and `key`. Provider's `SingleChildWidget` does the same
/// for `MultiProvider`. [Component] is the only subtype.
///
/// {@category Declaration}
sealed class ComponentBase {
  const ComponentBase();

  /// Keys that must resolve before this component may activate.
  Set<IdentityKey> get requires;

  /// Keys required only on selected conditional branches.
  Set<IdentityKey> get conditionalRequires;

  /// Keys this component reads optionally but still tracks for changes.
  Set<IdentityKey> get optional;

  /// Collection keys whose every member must resolve before this component
  /// may activate.
  Set<DiCollectionKey<Object?>> get collectionKeys;

  /// Collection keys read strictly only on selected conditional branches.
  Set<DiCollectionKey<Object?>> get conditionalCollectionKeys;

  /// Collection keys this component reads optionally.
  Set<DiCollectionKey<Object?>> get optionalCollectionKeys;

  /// The key this component publishes into its owner scope, if any.
  IdentityKey? get key;

  /// The set key this component contributes its value to, if any. A
  /// contribution publishes no key.
  DiSetKey<Object?>? get contributesTo;

  /// All keys that this component reads: required, optional, and collection
  /// keys. A change of the member that publishes one of them, or of the
  /// members of a collection, activates this component again.
  Set<IdentityKey> get reads;

  /// The label for lifecycle diagnostics: [debugLabel] if set, otherwise the
  /// published key, otherwise the type.
  String get label;

  /// The label that the constructor set, if any.
  String? get debugLabel;

  /// Transforms keys matching [where] (all keys when omitted) by prepending
  /// [prefix] under `/`.
  ComponentBase under(
    IdentityKey prefix, {
    bool Function(IdentityKey key)? where,
  });

  /// Transforms keys matching [where] (all keys when omitted) by appending
  /// [qualifier] under `/`.
  ComponentBase scoped(
    IdentityKey qualifier, {
    bool Function(IdentityKey key)? where,
  });
}

/// A component is a [Dependency] plus the key it publishes.
///
/// A component is a value, not a callback: its **shape** — what it requires,
/// what it reads optionally, and what it publishes — is available before
/// anything runs. The runtime uses that shape to decide whether the component
/// may activate at all, so a component whose requirements are absent waits
/// instead of failing.
///
/// The dependency states everything except publication. A [Dependency] that
/// reads no key, `Dependency(create: ...)`, makes a component that never waits.
/// One that reads keys makes a component that waits until they resolve and
/// activates again when the members that publish them change. A component
/// publishes `TypedIdentityKey<A>()` of its type argument, or the `key`
/// argument when
/// one is given. [Component.effect] publishes nothing. `initialize` creates
/// one node of the `Scope` for each component.
///
/// Like a `Provider<T>`, the type argument states what the component publishes:
/// `Component<Db>(dependency: Dependency<Db>(create: PgDb.new))` publishes
/// `TypedIdentityKey<Db>()`. Write the type argument: without it, Dart infers
/// the type of
/// the implementation, and the component publishes that type instead. The
/// constructor checks that the type of a key is exactly [A], so a key of an
/// unrelated type fails when the component is built, even when inference
/// widens [A].
///
/// {@category Declaration}
final class Component<A> extends ComponentBase {
  Component._(
    this._dependency,
    this.key,
    this.debugLabel, {
    this.contributesTo,
  });

  /// A component that builds its value from [dependency] on activation.
  ///
  /// The [dependency] reads its keys and creates the value on each activation,
  /// never when the component is built, and what it owns is disposed at
  /// teardown. The shape comes from [dependency]: its `requires` and
  /// `optional`. The component publishes its value under [key], or under
  /// `TypedIdentityKey<A>()` without one. A member whose value no other member
  /// reads is
  /// a [Component.effect]. [debugLabel] labels the component in diagnostics;
  /// without it the label is the key.
  ///
  /// Throws an [ArgumentError] when [A] is `void`, `dynamic`, or `Null`, when
  /// the type of [key] is not exactly [A], or when the published key or a key
  /// that [dependency] reads is a [TypedIdentityKey] without a name of a core
  /// value type
  /// ([TypedIdentityKey.needsName]). A key whose type is `Future<...>` or
  /// `FutureOr<...>` of `dart:async` is rejected at activation with
  /// `UnreachableKeyError` ([TypedIdentityKey.isUnreachable]).
  factory Component({
    required Dependency<A> dependency,
    TypedIdentityKey<A>? key,
    String? debugLabel,
  }) {
    if (_publishesNothing.contains(A)) {
      throw ArgumentError(
        'Component<$A> has no value that another member can read. Use '
        'Component.effect(dependency: ...) for a member that only has '
        'effects, or state the type argument: Component<T>(...)',
      );
    }
    key ??= TypedIdentityKey<A>();
    if (key is DiCollectionKey) {
      throw ArgumentError.value(
        key,
        'key',
        'cannot publish a collection key directly. Use Component.into for a '
            'DiSetKey or mapKey.entryKey(id) for a DiMapKey.',
      );
    }
    if (key.valueType != A) {
      throw ArgumentError.value(
        key,
        'key',
        'has type ${key.valueType}, but the type argument of the component is '
            '$A. State the type argument: Component<${key.valueType}>(...)',
      );
    }
    _checkNamed(key, 'key');
    _checkReads(dependency);
    return Component<A>._(dependency, key, debugLabel);
  }

  /// A member that runs [dependency] for its effects and publishes nothing.
  ///
  /// It keeps the reads of [dependency], so it waits for its keys, activates
  /// again when their publishers change, and disposes what it owns at
  /// teardown, like any component. No other member can read its value. A
  /// member that must wait for the effect reads a token type that another
  /// component publishes. `replacing`, `without`, and `overriddenBy` cannot
  /// select an effect; `where` can.
  ///
  /// Throws an [ArgumentError] when [dependency] reads a [TypedIdentityKey]
  /// without a
  /// name of a core value type.
  factory Component.effect({
    required Dependency<A> dependency,
    String? debugLabel,
  }) {
    _checkReads(dependency);
    return Component<A>._(dependency, null, debugLabel);
  }

  /// A component of [value], which exists before activation.
  ///
  /// Every activation and every scope share that one object, and nothing
  /// disposes it. Use it for configuration and for values that another owner
  /// closes, for example
  /// `Component<Config>.value(value: config)`. Build a value
  /// that needs a dispose with
  /// `Dependency(create: ..., dispose: ...)`. [key] follows the rules of the
  /// unnamed constructor, so without one the component publishes
  /// `TypedIdentityKey<A>()`.
  factory Component.value({
    required A value,
    TypedIdentityKey<A>? key,
    String? debugLabel,
  }) => Component<A>(
    dependency: Dependency<A>(create: () => value),
    key: key,
    debugLabel: debugLabel,
  );

  /// A component that contributes the value of [dependency] to the set
  /// [key], for a reader of `Dependency.requireSet(key: ...)` or
  /// `Dependency.maybeSet(key: ...)`.
  ///
  /// It publishes no key, so another member cannot require it, and
  /// `replacing`, `without`, and `overriddenBy` cannot select it; `where` can.
  /// A member that another member reads, or that a test replaces by its id,
  /// belongs in a [DiMapKey] instead.
  ///
  /// Throws an [ArgumentError] when the element type of [key] is not exactly
  /// [A], or when [dependency] reads a [TypedIdentityKey] without a name of a
  /// core value
  /// type.
  factory Component.into({
    required DiSetKey<A> key,
    required Dependency<A> dependency,
    String? debugLabel,
  }) {
    if (key.type != A) {
      throw ArgumentError.value(
        key,
        'key',
        'has element type ${key.type}, but the type argument of the '
            'component is $A. State the type argument: '
            'Component<${key.type}>.into(...)',
      );
    }
    _checkReads(dependency);
    return Component<A>._(dependency, null, debugLabel, contributesTo: key);
  }

  final Dependency<A> _dependency;

  @override
  Set<IdentityKey> get requires => _dependency.requires;

  @override
  Set<IdentityKey> get conditionalRequires => _dependency.conditionalRequires;

  @override
  Set<IdentityKey> get optional => _dependency.optional;

  @override
  Set<DiCollectionKey<Object?>> get collectionKeys =>
      _dependency.collectionKeys;

  @override
  Set<DiCollectionKey<Object?>> get conditionalCollectionKeys =>
      _dependency.conditionalCollectionKeys;

  @override
  Set<DiCollectionKey<Object?>> get optionalCollectionKeys =>
      _dependency.optionalCollectionKeys;

  @override
  final TypedIdentityKey<A>? key;

  @override
  final DiSetKey<A>? contributesTo;

  @override
  late final Set<IdentityKey> reads =
      conditionalRequires.isEmpty &&
          collectionKeys.isEmpty &&
          conditionalCollectionKeys.isEmpty &&
          optionalCollectionKeys.isEmpty
      ? (optional.isEmpty
            ? requires
            : requires.isEmpty
            ? optional
            : Set<IdentityKey>.unmodifiable(<IdentityKey>{
                ...requires,
                ...optional,
              }))
      : Set<IdentityKey>.unmodifiable(<IdentityKey>{
          ...requires,
          ...conditionalRequires,
          ...optional,
          ...collectionKeys,
          ...conditionalCollectionKeys,
          ...optionalCollectionKeys,
        });

  @override
  final String? debugLabel;

  @override
  String get label =>
      debugLabel ??
      (key != null
          ? '$key'
          : contributesTo != null
          ? 'Component<$A> into $contributesTo'
          : 'Component<$A>');

  @override
  Component<A> under(
    IdentityKey prefix, {
    bool Function(IdentityKey key)? where,
  }) => _remap(prefix, isUnder: true, wherePublished: where, whereRead: where);

  @override
  Component<A> scoped(
    IdentityKey qualifier, {
    bool Function(IdentityKey key)? where,
  }) => _remap(
    qualifier,
    isUnder: false,
    wherePublished: where,
    whereRead: where,
  );

  Component<A> _remap(
    IdentityKey segment, {
    required bool isUnder,
    required bool Function(IdentityKey key)? wherePublished,
    required bool Function(IdentityKey key)? whereRead,
  }) {
    if (segment is RootIdentityKey) return this;
    final nextKey =
        key != null && (wherePublished == null || wherePublished(key!))
        ? (isUnder ? key!.under(segment) : key!.scoped(segment))
        : key;
    final nextContributesTo =
        contributesTo != null &&
            (wherePublished == null || wherePublished(contributesTo!))
        ? (isUnder
              ? contributesTo!.under(segment)
              : contributesTo!.scoped(segment))
        : contributesTo;
    final nextDep = isUnder
        ? _dependency.under(segment, where: whereRead)
        : _dependency.scoped(segment, where: whereRead);
    if (identical(nextKey, key) &&
        identical(nextContributesTo, contributesTo) &&
        identical(nextDep, _dependency)) {
      return this;
    }
    return Component<A>._(
      nextDep,
      nextKey,
      debugLabel,
      contributesTo: nextContributesTo,
    );
  }

  @override
  String toString() => 'Component($label)';
}

/// The [Dependency] wrapped by [component]. Not part of the public API.
Dependency<A> dependencyOf<A>(Component<A> component) => component._dependency;

/// Remaps [component] keys with independent publication and read filters.
/// Not part of the public API.
ComponentBase remapComponent(
  ComponentBase component, {
  required IdentityKey segment,
  required bool isUnder,
  required bool Function(IdentityKey key)? wherePublished,
  required bool Function(IdentityKey key)? whereRead,
}) => switch (component) {
  final Component<Object?> typed => typed._remap(
    segment,
    isUnder: isUnder,
    wherePublished: wherePublished,
    whereRead: whereRead,
  ),
};

/// Rejects a [TypedIdentityKey] without a qualifier of a core value type
/// (R-UC-RT-LC-025).
void _checkNamed(IdentityKey? key, String argument) {
  if (key is! TypedIdentityKey<Object?> || !key.needsName) return;
  throw ArgumentError.value(
    key,
    argument,
    'has no name, and ${key.valueType} is a core value type. An extension type '
    'over ${key.valueType} erases to it at run time, so the key needs a name: '
    "TypedIdentityKey<${key.valueType}>.named('port'), or an extension type "
    'with its own key: extension type Port(${key.valueType} value) { static '
    "const key = TypedIdentityKey<Port>.named('Port'); }",
  );
}

/// Rejects the reads of [dependency] that [_checkNamed] rejects.
void _checkReads(Dependency<Object?> dependency) {
  for (final read in dependency.requires) {
    _checkNamed(read, 'dependency');
  }
  for (final read in dependency.conditionalRequires) {
    _checkNamed(read, 'dependency');
  }
  for (final read in dependency.optional) {
    _checkNamed(read, 'dependency');
  }
}

Type _typeOf<X>() => X;

/// The types whose default key no member can use (R-UC-RT-LC-026).
final Set<Type> _publishesNothing = {
  _typeOf<void>(),
  _typeOf<dynamic>(),
  _typeOf<Null>(),
};
