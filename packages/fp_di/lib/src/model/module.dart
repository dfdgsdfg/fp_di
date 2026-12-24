import 'package:fp_key/contract.dart';
import 'component.dart';
import 'key.dart';

/// An immutable list of components that a scope declares.
///
/// A package exports a module and the application composes modules. Each
/// member stays its own node: it has its own dormancy and its own
/// reconciliation. A member that waits for a key does not block its siblings.
///
/// The members are plain values. The application chooses them with ordinary
/// Dart conditionals; `fp_di` has no notion of a profile.
///
/// Declare a module as the contents of a scope with `Scope(module: module)`
/// or `scope.child(module: module)`, then call `initialize`. It activates
/// members that do not depend on each other at the same time. A member starts
/// after every member that publishes a key it needs. The keys are the only
/// order: when a member needs the effect of another member, the other member
/// publishes a token key and the member requires it.
///
/// A module is a value. [replacing], [without], and [where] return a new
/// module and keep the declaration order of every remaining member, so a test
/// or a feature flag edits the module before a scope exists. [publishes],
/// [requires], and [reads] are its derived shape.
///
/// [withoutRequiring] removes the members that a variant cannot activate,
/// because they require a key that the variant does not publish. [requiring]
/// returns those members.
///
/// A composed module remembers the label of the module that listed each
/// member, as [origins]. Only diagnostics and the shape export read it.
///
/// {@category Declaration}
/// {@category Guides}
/// {@category Riverpod}
final class Module {
  /// A module of [components], listed in declaration order.
  ///
  /// Members that do not need each other's keys activate concurrently.
  /// [debugLabel] labels the module in diagnostics.
  Module({required Iterable<ComponentBase> components, String? debugLabel})
    : this._listed(List<ComponentBase>.unmodifiable(components), debugLabel);

  Module._listed(this.components, this.debugLabel)
    : origins = List<String?>.unmodifiable(
        List<String?>.filled(components.length, debugLabel),
      );

  Module._({
    required Iterable<ComponentBase> components,
    required Iterable<String?> origins,
    required this.debugLabel,
  }) : components = List<ComponentBase>.unmodifiable(components),
       origins = List<String?>.unmodifiable(origins);

  /// The concatenation of [modules], keeping their order.
  ///
  /// [debugLabel] labels the result; the labels of [modules] are not its
  /// label. Each member keeps its origin, so [origins] still names the module
  /// that listed it.
  factory Module.all({required Iterable<Module> modules, String? debugLabel}) {
    final parts = List<Module>.of(modules);
    return Module._(
      components: <ComponentBase>[
        for (final module in parts) ...module.components,
      ],
      origins: <String?>[for (final module in parts) ...module.origins],
      debugLabel: debugLabel,
    );
  }

  /// The members, in declaration order.
  final List<ComponentBase> components;

  /// An optional label for diagnostics.
  final String? debugLabel;

  /// The origin of each member, by index: the [debugLabel] of the module
  /// whose constructor listed the member, or null when that module has no
  /// label.
  ///
  /// [Module.all] and `+` keep the origin of each member, also when
  /// [Module.all] gets a label. An edit keeps the origin of each position: a
  /// member that [replacing] or [overriddenBy] puts in takes the origin of
  /// the member that it replaces. The unnamed constructor gives every member
  /// the label of the new module, so `Module(components: other.components)`
  /// does not keep the origins of `other`; use [Module.all] to label a
  /// composed module.
  final List<String?> origins;

  /// The keys that the members publish.
  late final Set<IdentityKey> publishes = Set<IdentityKey>.unmodifiable(
    <IdentityKey>{for (final member in components) ?member.key},
  );

  /// The required keys that no other member publishes.
  ///
  /// A scope that declares this module needs an ancestor that declares these
  /// keys; otherwise `Scope.initialize` throws `UndeclaredKeyError`.
  /// A member that injects a key it publishes itself still needs another
  /// member to publish it, so its own publication does not count.
  late final Set<IdentityKey> requires = _external((member) => member.requires);

  /// Every key that a member reads, required or optional, that no other
  /// member publishes.
  ///
  /// It contains [requires], like `Component.reads` contains
  /// `Component.requires`. The keys in [reads] but not in [requires] are read
  /// optionally.
  ///
  /// A collection key that a member reads is always in [reads] and never in
  /// [requires]: an ancestor can add members, and an empty collection is
  /// valid.
  late final Set<IdentityKey> reads = _external((member) => member.reads);

  /// The set keys that members contribute to, each with its number of
  /// contributors, in declaration order.
  ///
  /// A test compares it across the variants of an application, because the
  /// runtime does not detect a contribution to a wrong key. Map entries are
  /// published keys, so they are in [publishes].
  late final Map<DiSetKey<Object?>, int> contributes = () {
    final counts = <DiSetKey<Object?>, int>{};
    for (final member in components) {
      final key = member.contributesTo;
      if (key != null) counts[key] = (counts[key] ?? 0) + 1;
    }
    return Map<DiSetKey<Object?>, int>.unmodifiable(counts);
  }();

  Set<IdentityKey> _external(
    Set<IdentityKey> Function(ComponentBase member) select,
  ) {
    final result = <IdentityKey>{};
    for (final member in components) {
      for (final key in select(member)) {
        if (!publishedByOtherMember(this, member, key)) result.add(key);
      }
    }
    return Set<IdentityKey>.unmodifiable(result);
  }

  /// The number of members that publish each key. A module may hold two
  /// publishers of a key until `Scope.initialize` rejects it.
  late final Map<IdentityKey, int> _publisherCounts = () {
    final counts = <IdentityKey, int>{};
    for (final member in components) {
      if (member.key case final key?) counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }();

  /// A module in which [component] takes the place of the one member that
  /// publishes [key].
  ///
  /// Both [key] and [component] share the type argument [T], and explicit
  /// `replacing<T>` calls check that [component] has the same type as [key].
  /// Because Dart generics are covariant, an unannotated call with mismatched
  /// types widens [T] to a common supertype at compile time and fails at run
  /// time.
  ///
  /// The replacement keeps the position of that member.
  /// Throws an [ArgumentError] when [key] is a [DiCollectionKey], when no
  /// member or more than one member publishes [key], or when [component] does
  /// not publish [key] (such as a name mismatch, a `Component.effect`, a
  /// `Component.into`, or a widened type mismatch).
  Module replacing<T>({
    required TypedIdentityKey<T> key,
    required Component<T> component,
  }) {
    if (key is DiCollectionKey<Object?>) {
      throw ArgumentError.value(
        key,
        'key',
        'cannot replace a collection key directly. Use where() or replace a '
            'DiMapKey entry key.',
      );
    }
    if (component.key != key) {
      throw ArgumentError.value(
        component,
        'component',
        'does not publish $key',
      );
    }
    final index = _indexOf(key);
    return Module._(
      components: <ComponentBase>[
        for (var i = 0; i < components.length; i++)
          i == index ? component : components[i],
      ],
      origins: origins,
      debugLabel: debugLabel,
    );
  }

  /// A module in which each member of [overrides] takes the place of the
  /// member that publishes the same key.
  ///
  /// Use it to swap a set of real members for fakes in a test, or for a
  /// variant of the application. Each replacement keeps the position of the
  /// member it replaces, and the other members stay. [overrides] may only
  /// replace: a fake whose key no member publishes is a mistake, such as a
  /// wrong key or a member that moved, so it is rejected instead of added.
  ///
  /// Throws an [ArgumentError] when a member of [overrides] has no key, when
  /// no member or more than one member publishes its key, or when two
  /// members of [overrides] publish the same key.
  Module overriddenBy(Module overrides) {
    final replacements = <int, ComponentBase>{};
    for (final override in overrides.components) {
      final key = override.key;
      if (key == null) {
        throw ArgumentError.value(
          override,
          'overrides',
          'has a member without a key, which cannot replace a member',
        );
      }
      final matches = <int>[
        for (var i = 0; i < components.length; i++)
          if (components[i].key == key) i,
      ];
      if (matches.length != 1) {
        throw ArgumentError.value(
          key,
          'overrides',
          matches.isEmpty
              ? 'no member of $this publishes it, so there is nothing to '
                    'override'
              : '${matches.length} members of $this publish it',
        );
      }
      if (replacements.containsKey(matches.single)) {
        throw ArgumentError.value(
          key,
          'overrides',
          'more than one override publishes it',
        );
      }
      replacements[matches.single] = override;
    }
    return Module._(
      components: <ComponentBase>[
        for (var i = 0; i < components.length; i++)
          replacements[i] ?? components[i],
      ],
      origins: origins,
      debugLabel: debugLabel,
    );
  }

  /// A module without the one member that publishes [key].
  ///
  /// Throws an [ArgumentError] when [key] is a [DiCollectionKey], or when no
  /// member or more than one member publishes [key].
  Module without<T>({required TypedIdentityKey<T> key}) {
    if (key is DiCollectionKey<Object?>) {
      throw ArgumentError.value(
        key,
        'key',
        'cannot remove a collection key directly. Use where() or remove a '
            'DiMapKey entry key.',
      );
    }
    final index = _indexOf(key);
    var position = 0;
    return where((_) => position++ != index);
  }

  /// A module of the members for which [test] returns true.
  Module where(bool Function(ComponentBase member) test) {
    final kept = <int>[
      for (var i = 0; i < components.length; i++)
        if (test(components[i])) i,
    ];
    return Module._(
      components: <ComponentBase>[for (final i in kept) components[i]],
      origins: <String?>[for (final i in kept) origins[i]],
      debugLabel: debugLabel,
    );
  }

  /// A module of the members that require a key of [keys], directly or
  /// through another member of the result.
  ///
  /// An application variant can have no publisher for a key, for example a
  /// service of one platform. `Scope.initialize` throws an
  /// `UndeclaredKeyError` for a member that requires such a key, and then
  /// for each member that requires the key of a removed member. This edit
  /// names all of those members, and [withoutRequiring] removes them:
  ///
  /// ```dart
  /// final absent = {const TypedIdentityKey<Camera>()};
  /// final root = Scope(module: all.withoutRequiring(keys: absent));
  /// // A test compares the removed members with an expected list.
  /// final removed = all.requiring(keys: absent).components;
  /// ```
  ///
  /// A member is in the result when its `requires` holds a key of [keys], or
  /// the key that another member of the result publishes. An optional read
  /// and a collection read do not put a member in the result: the first
  /// gets `null`, and the second gets a collection without the removed
  /// contribution. A member that publishes a key of [keys] is not in the
  /// result for that reason, and each member that requires that key is.
  ///
  /// [ancestorKeys] holds the keys that an ancestor scope also publishes. A
  /// member of the result that publishes such a key does not take the
  /// readers of that key with it, because they read the value of the
  /// ancestor. [ancestorKeys] does not take a key out of [keys].
  ///
  /// The result keeps the declaration order, the origin of each member, and
  /// the [debugLabel], as [where] does. The call does not throw: a key that
  /// no member requires changes nothing.
  Module requiring({
    required Iterable<IdentityKey> keys,
    Iterable<IdentityKey> ancestorKeys = const <IdentityKey>[],
  }) => _selected(_requiring(keys, ancestorKeys), true);

  /// A module without the members that [requiring] returns for the same
  /// arguments.
  ///
  /// No member of the result requires a key of [keys]. Each key in
  /// [requires] of the result is in [requires] of this module or in
  /// [ancestorKeys], so the removal adds no required key that the caller did
  /// not name.
  ///
  /// For the module of a child scope, pass the keys that the parent lost and
  /// the keys that the parent still publishes:
  ///
  /// ```dart
  /// final removed = all.requiring(keys: absent);
  /// final sessionModule = session.withoutRequiring(
  ///   keys: {...absent, ...removed.publishes},
  ///   ancestorKeys: all.withoutRequiring(keys: absent).publishes,
  /// );
  /// ```
  Module withoutRequiring({
    required Iterable<IdentityKey> keys,
    Iterable<IdentityKey> ancestorKeys = const <IdentityKey>[],
  }) => _selected(_requiring(keys, ancestorKeys), false);

  /// For each position, whether the member requires a key of [keys] or the
  /// key of another selected member that [ancestorKeys] does not hold.
  ///
  /// An index gives the members that require each key, and the search reads
  /// each absent key one time. The time is therefore near-linear in the
  /// members plus their required keys, in every declaration order.
  List<bool> _requiring(
    Iterable<IdentityKey> keys,
    Iterable<IdentityKey> ancestorKeys,
  ) {
    final readers = <IdentityKey, List<int>>{};
    for (var i = 0; i < components.length; i++) {
      for (final key in components[i].requires) {
        (readers[key] ??= <int>[]).add(i);
      }
    }
    final ancestors = Set<IdentityKey>.of(ancestorKeys);
    final absent = <IdentityKey>{};
    final pending = <IdentityKey>[];
    for (final key in keys) {
      if (absent.add(key)) pending.add(key);
    }
    final selected = List<bool>.filled(components.length, false);
    while (pending.isNotEmpty) {
      final key = pending.removeLast();
      for (final i in readers[key] ?? const <int>[]) {
        if (selected[i]) continue;
        selected[i] = true;
        final published = components[i].key;
        if (published == null || ancestors.contains(published)) continue;
        if (absent.add(published)) pending.add(published);
      }
    }
    return selected;
  }

  /// The members whose position in [selected] holds [value], with their
  /// origins.
  Module _selected(List<bool> selected, bool value) {
    final kept = <int>[
      for (var i = 0; i < components.length; i++)
        if (selected[i] == value) i,
    ];
    return Module._(
      components: <ComponentBase>[for (final i in kept) components[i]],
      origins: <String?>[for (final i in kept) origins[i]],
      debugLabel: debugLabel,
    );
  }

  int _indexOf(IdentityKey key) {
    final matches = <int>[
      for (var i = 0; i < components.length; i++)
        if (components[i].key == key) i,
    ];
    if (matches.length != 1) {
      throw ArgumentError.value(
        key,
        'key',
        matches.isEmpty
            ? 'no member publishes it'
            : '${matches.length} members publish it',
      );
    }
    return matches.single;
  }

  /// Returns a module whose members' keys matching [where] (all keys when
  /// omitted) have [prefix] prepended under `/`.
  ///
  /// When [localOnly] is `true`, remaps each member's published or contributed
  /// key together with reads of keys provided by other members of this module,
  /// preserving reads of external or ancestor keys (including a component's
  /// read of an ancestor binding for its own published key).
  ///
  /// The free-monoid, bimodule, and `+` homomorphism laws hold unconditionally
  /// for `localOnly: false` with `where == null`. Apply `localOnly: true` once
  /// on a composed module with a prefix disjoint from external reads. Because
  /// [where] tests each key independently, use `where: (k) => !k.isUnder(map)`
  /// to exclude a `DiMapKey` together with all of its `DiMapEntryKey`s.
  /// Keeps declaration order, member `origins`, and `debugLabel`.
  Module under(
    IdentityKey prefix, {
    bool localOnly = false,
    bool Function(IdentityKey key)? where,
  }) => _remap(prefix, isUnder: true, localOnly: localOnly, where: where);

  /// Returns a module whose members' keys matching [where] (all keys when
  /// omitted) have [qualifier] appended under `/`.
  ///
  /// When [localOnly] is `true`, remaps each member's published or contributed
  /// key together with reads of keys provided by other members of this module,
  /// preserving reads of external or ancestor keys (including a component's
  /// read of an ancestor binding for its own published key).
  ///
  /// The free-monoid, bimodule, and `+` homomorphism laws hold unconditionally
  /// for `localOnly: false` with `where == null`. Apply `localOnly: true` once
  /// on a composed module with a qualifier disjoint from external reads.
  /// Because [where] tests each key independently, use
  /// `where: (k) => !k.isUnder(map)` to exclude a `DiMapKey` together with all
  /// of its `DiMapEntryKey`s.
  /// Keeps declaration order, member `origins`, and `debugLabel`.
  Module scoped(
    IdentityKey qualifier, {
    bool localOnly = false,
    bool Function(IdentityKey key)? where,
  }) => _remap(qualifier, isUnder: false, localOnly: localOnly, where: where);

  Module _remap(
    IdentityKey segment, {
    required bool isUnder,
    required bool localOnly,
    required bool Function(IdentityKey key)? where,
  }) {
    if (segment is RootIdentityKey || components.isEmpty) return this;
    final Map<DiMapKey<Object?>, int>? mapEntryCounts;
    if (localOnly) {
      final counts = <DiMapKey<Object?>, int>{};
      for (final key in publishes) {
        if (key is DiMapEntryKey<Object?>) {
          counts[key.mapKey] = (counts[key.mapKey] ?? 0) + 1;
        }
      }
      mapEntryCounts = counts;
    } else {
      mapEntryCounts = null;
    }

    var changed = false;
    final nextComponents = <ComponentBase>[
      for (final member in components)
        () {
          final bool Function(IdentityKey key)? readFilter;
          if (!localOnly) {
            readFilter = where;
          } else {
            bool isOtherMemberRead(IdentityKey readKey) => switch (readKey) {
              final DiSetKey<Object?> set =>
                (contributes[set] ?? 0) > (member.contributesTo == set ? 1 : 0),
              final DiMapKey<Object?> map =>
                (mapEntryCounts![map] ?? 0) >
                    (member.key is DiMapEntryKey<Object?> &&
                            (member.key! as DiMapEntryKey<Object?>).mapKey ==
                                map
                        ? 1
                        : 0),
              _ => publishedByOtherMember(this, member, readKey),
            };
            readFilter = where == null
                ? isOtherMemberRead
                : (k) => isOtherMemberRead(k) && where(k);
          }
          final next = remapComponent(
            member,
            segment: segment,
            isUnder: isUnder,
            wherePublished: where,
            whereRead: readFilter,
          );
          if (!identical(next, member)) changed = true;
          return next;
        }(),
    ];
    if (!changed) return this;
    return Module._(
      components: nextComponents,
      origins: origins,
      debugLabel: debugLabel,
    );
  }

  /// A module of the members whose published key or set contribution lives
  /// under [prefix] (`DiIdentityKey.isUnder`).
  ///
  /// Members with neither a published key nor a set contribution, such as
  /// `Component.effect`, are not matched.
  Module wherePrefix(IdentityKey prefix) => where(
    (member) =>
        (member.key?.isUnder(prefix) ?? false) ||
        (member.contributesTo?.isUnder(prefix) ?? false),
  );

  /// A module without the members that [wherePrefix] matches for [prefix].
  ///
  /// `Component.effect` members have no key, so they stay in the result unless
  /// paired with [withoutRequiring], which removes effects that require removed
  /// keys while leaving effects with only optional, collection, or no reads.
  Module withoutPrefix(IdentityKey prefix) => where(
    (member) =>
        !(member.key?.isUnder(prefix) ?? false) &&
        !(member.contributesTo?.isUnder(prefix) ?? false),
  );

  /// The concatenation of this module and [other]. The result is unnamed.
  Module operator +(Module other) => Module.all(modules: <Module>[this, other]);

  @override
  String toString() => debugLabel == null
      ? 'Module(${components.length})'
      : 'Module($debugLabel)';
}

/// Whether a member of [module] other than [member] publishes [key]. Not
/// exported: `Scope.initialize` reads it to find undeclared keys.
bool publishedByOtherMember(
  Module module,
  ComponentBase member,
  IdentityKey key,
) => (module._publisherCounts[key] ?? 0) > (member.key == key ? 1 : 0);
