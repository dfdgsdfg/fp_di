import 'package:fpdart/fpdart.dart';

import 'cause.dart';
import 'dependency.dart';
import 'failure.dart';
import 'key.dart';

/// A [Dependency] and the key that publishes its value.
///
/// A component is the layer of this package, like a `ZLayer` of ZIO. It has
/// one output key, and its inputs are the keys that its [Dependency] reads.
/// A `Scope` takes a list of components. The scope derives the wiring from
/// the keys, so the package has no operator that composes components. The
/// scope creates the value of a component when the scope runs.
final class Component<A> {
  /// Creates a component that publishes the value of [dependency].
  ///
  /// The key is `DiKey<A>()` when [key] is `null`. The [debugLabel] names the
  /// component in a failure.
  Component({
    required Dependency<A> dependency,
    DiKey<A>? key,
    String? debugLabel,
  }) : this._(dependency, key ?? DiKey<A>(), debugLabel);

  /// Creates a component that publishes a [value] that exists already.
  ///
  /// The component reads nothing and owns nothing.
  Component.value({required A value, DiKey<A>? key, String? debugLabel})
    : this._(Dependency<A>.of(value), key ?? DiKey<A>(), debugLabel);

  /// Creates a component that publishes no key.
  ///
  /// The component runs for its effect. It reads the keys of [dependency], so
  /// it runs after the components that publish them. It owns its values like
  /// any component, and a scope releases it before the components that it
  /// reads. Nobody can read the value, and the component cannot be
  /// overridden. Two effects of one type can exist in one list.
  ///
  /// The [debugLabel] names the component in a failure.
  Component.effect({required Dependency<A> dependency, String? debugLabel})
    : this._(dependency, effectKey<A>(debugLabel), debugLabel, isEffect: true);

  /// Creates a component that contributes its value to the set [key].
  ///
  /// The component publishes no plain key, so nothing reads it by a key and an
  /// override cannot replace it. Each declaration of the component is one
  /// contribution: a scope that declares it twice has two contributions, and
  /// equal values give one element of the set. A reader of the set sees the
  /// value in the order of the declarations. The component is not an effect:
  /// it can be a reader of the same set, and it does not count as a member of
  /// the set that it reads.
  Component.into({
    required DiSetKey<A> key,
    required Dependency<A> dependency,
    String? debugLabel,
  }) : this._(
         dependency,
         effectKey<A>(debugLabel),
         debugLabel,
         contributesTo: key,
       );

  Component._(
    this._dependency,
    this.key,
    this._debugLabel, {
    this.isEffect = false,
    this.contributesTo,
  }) : invalidReason = isEffect
           ? null
           : _invalidReason<A>(contributesTo ?? key, contributesTo != null);

  final Dependency<A> _dependency;
  final String? _debugLabel;

  /// The key under which the component publishes its value.
  ///
  /// An effect component has a key that equals only itself.
  final DiKey<A> key;

  /// Whether the component is an effect: it publishes no key.
  final bool isEffect;

  /// The set that the component contributes to, or `null`.
  ///
  /// A contribution publishes no plain key.
  final DiSetKey<Object?>? contributesTo;

  /// Why the declaration does not fit, or `null` when it fits.
  ///
  /// The constructors never throw. `Scope.run` fails with an
  /// [InvalidComponentFailure] for a component that has a reason. There are
  /// two reasons. The type argument is `void`, `dynamic`, or `Null`, so no
  /// other component can read the value: use [Component.effect]. Or the type
  /// of the key is not the type argument, which Dart accepts when it infers
  /// the type argument from the dependency.
  final String? invalidReason;

  /// Whether the component publishes [key]: it is neither an effect nor a
  /// contribution.
  bool get hasKey => !isEffect && contributesTo == null;

  /// The keys that the component must read.
  Set<DiKey<Object?>> get requires => _dependency.requires;

  /// The keys that the component reads when a scope publishes them.
  Set<DiKey<Object?>> get optional => _dependency.optional;

  /// The collection keys that the component reads strictly.
  Set<DiCollectionKey<Object?>> get collectionKeys =>
      _dependency.collectionKeys;

  /// The collection keys that the component reads without a wait.
  Set<DiCollectionKey<Object?>> get optionalCollectionKeys =>
      _dependency.optionalCollectionKeys;

  /// Every key that the component reads: the required keys, the optional keys,
  /// and the collection keys of both kinds.
  Set<DiKeyBase> get reads => Set.unmodifiable({
    ...requires,
    ...optional,
    ...collectionKeys,
    ...optionalCollectionKeys,
  });

  /// The name of the component in a failure.
  ///
  /// The label is the debug label, or the key when the component has no debug
  /// label. The label of a contribution names its set.
  String get label =>
      _debugLabel ??
      (contributesTo == null
          ? key.toString()
          : 'Component<$A> into $contributesTo');

  /// The debug label of the component, or `null`.
  String? get debugLabel => _debugLabel;
}

Type _typeOf<X>() => X;

/// The type arguments whose default key no component can read.
final Set<Type> _publishesNothing = {
  _typeOf<void>(),
  _typeOf<dynamic>(),
  _typeOf<Null>(),
};

String? _invalidReason<A>(DiKeyBase key, bool contribution) {
  if (!contribution && _publishesNothing.contains(A)) {
    return 'Component<$A> has no value that another component can read. '
        'Use Component.effect(dependency: ...) for a component that only '
        'has effects, or state the type argument: Component<T>(...)';
  }
  if (key.type != A) {
    return 'the key has the type ${key.type}, but the type argument of the '
        'component is $A. State the type argument: '
        'Component<${key.type}>(...)';
  }
  return null;
}

/// Runs the steps of [component] in [context] and gives its value.
///
/// The task never throws. A failed task has not released the values that the
/// steps registered in the finalizers of the context. The runtime releases
/// them.
TaskEither<Cause<DiFailure>, Object?> runComponent(
  Component<Object?> component,
  StepContext context,
) => runDependency(component._dependency, context);
