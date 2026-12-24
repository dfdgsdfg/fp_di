A key is the identity of a value in a scope. A `TypedIdentityKey<T>` (from
`fp_key`) has at most one publisher in a scope. A collection key collects the
elements that several components contribute.

- `TypedIdentityKey<T>()` names the one value of type `T`. Use
  `TypedIdentityKey<T>.named('name')` or wrap any `IdentityKey` qualifier
  (scoped, nominal, or value) for additional bindings of the same type.
- `DiSetKey<T>` and `DiMapKey<T>` are collection keys extending
  `TypedIdentityKey`. Components contribute elements, and a reader gets the set
  or the map of the scope and its ancestors.
- `DiMapEntryKey<T>` is a `TypedIdentityKey<T>` for one entry of a map, from
  `DiMapKey.entryKey(id)`.
- `IdentityKey` is the supertype of every key, so a set of keys of different
  types has this element type.

## Collection keys in the shape

A collection read is not a requirement: an empty set is a valid set, and an
ancestor scope can add contributions that a module does not see. So a
collection read joins `reads`, never `requires`, and a module never subtracts
it:

```text
collectionKeys(Dependency.requireSet(K))       = {K}
optionalCollectionKeys(Dependency.maybeSet(K)) = {K}
reads(c) = requires(c) ∪ optional(c) ∪ collectionKeys(c) ∪ optionalCollectionKeys(c)

reads(m) = ⋃i ( (requires(ci) ∪ optional(ci)) \ ⋃j≠i publishes(cj) )
           ∪ ⋃i ( collectionKeys(ci) ∪ optionalCollectionKeys(ci) )
```

The map forms, `requireMap` and `maybeMap`, follow the same rules. A
contribution to a set publishes no key: `Component.into(K, d)` has
`contributesTo = {K}` and `publishes = ∅`. A module counts its contributors in
`contributes`:

```text
contributes(m) = { K ↦ |{ i : K ∈ contributesTo(ci) }| }
```

An entry of a map is different: it has a key of its own, `DiMapKey.entryKey(id)`,
so it is a publication, and a member can require one entry.

## Environments and keys

`Scope()` creates a root scope with its own runtime. An application needs one
root; each test can create its own, so no state leaks between tests. `child()`
creates a child scope whose lookup falls back to its parent. A binding in the
child shadows the parent binding, the parent cannot see child bindings, and
siblings cannot see each other. Bindings use `TypedIdentityKey<T>()` by
default; `TypedIdentityKey<T>.named('name')` (or any non-root `IdentityKey`)
supports multiple values of the same type.

For multi-instance or feature-namespaced bindings, use `/` with `.typed<T>()`,
`.scoped(qualifier)`, or `.under(prefix)` to preserve `<T>`:

```dart
const payments = ValueIdentityKey('payments');
const primary = ValueIdentityKey('primary');

final endpointKey = (payments / primary).typed<HttpClient>();
// Equivalent:
// const TypedIdentityKey<HttpClient>().scoped(payments).scoped(primary)
// const TypedIdentityKey<HttpClient>.named('primary').under(payments)

final appModule = baseModule +
    httpClientModule.under(payments, localOnly: true) +
    httpClientModule.under(analytics, localOnly: true);
```

- `Dependency`, `Component`, and `Module` lift `.under(prefix, where:)` and
  `.scoped(qualifier, where:)` across plain, optional, selective, and
  collection keys.
- Pass `localOnly: true` on `Module.under` or `Module.scoped` so each feature
  instance prefixes its own bindings while keeping shared ancestor reads.
- `Module.wherePrefix(prefix)` and `Module.withoutPrefix(prefix)` filter a
  module by namespace using `IdentityKey.isUnder(prefix)`.

**Name a key of a core value type.** Dart erases an extension type to its
representation type at run time, so `TypedIdentityKey<PoolSize>()` of an
extension type over `int` is `TypedIdentityKey<int>()`. Two such types would
collide, and one alone would serve every reader of `int`. A `Component`
therefore rejects a key without a qualifier of `bool`, `int`, `double`, `num`,
`String`, `BigInt`, `DateTime`, `Duration`, `Uri`, `Symbol`, `RegExp`, or
`Object`, nullable or not, in its key and in its reads. Give the extension type
its key once, as `PoolSize.key`, and read it with
`Dependency.require<PoolSize>(key: PoolSize.key)`.

The check covers these scalar value types only. An extension type over a
class, a generic type, or a collection type still erases to that type, and
the `Component` does not reject its key. For example,
`extension type UserIds(List<String> ids)` erases to `List<String>`, so
`TypedIdentityKey<UserIds>()` equals `TypedIdentityKey<List<String>>()`. A
child binding of one then shadows the parent binding of the other. Such a key
MUST carry a qualifier (such as `.named('UserIds')`), or use a wrapper class.

## Collections

Several features can contribute elements of one interface to one value, for
example the scopes that an app starts. A collection key collects them. A
lookup by type does not: a member is an element only when it contributes.

| Key | Contribution | Read | Value |
|---|---|---|---|
| `DiSetKey<T>(name: ...)` | `Component<T>.into(key: ..., dependency: ...)`, anonymous | `Dependency.requireSet(key: ...)`, `Dependency.maybeSet(key: ...)` | `Set<T>` |
| `DiMapKey<T>(name: ...)` | `Component<T>(key: map.entryKey(id), ...)`, an ordinary publication | `Dependency.requireMap(key: ...)`, `Dependency.maybeMap(key: ...)` | `Map<String, T>` |

```dart
const startScopes = DiMapKey<AppScope>(name: 'start');
const foregroundScopes = DiSetKey<AppScope>(name: 'foreground');

final deviceModule = Module(components: [
  Component<AppScope>(key: startScopes.entryKey('connectivity'), dependency: ...),
  Component<AppScope>(key: startScopes.entryKey('lifecycle'), dependency: ...),
]);
Module engagementModule(Platform platform) => Module(components: [
  if (platform == Platform.mobile)
    Component<AppScope>.into(key: foregroundScopes, dependency: ...),
]);

final startObserver = Component<ScopeObserver>(
  dependency: Dependency.requireMap(key: startScopes)
      .map((scopes) => ScopeObserver(scopes.values.toList())),
);
```

- **Membership.** A reader sees the contributions of its scope and its
  ancestors, ancestors first, in declaration order. A parent does not see a
  child. A contribution of an ancestor that is not initialized yet counts. A
  contribution whose contributor is disposed by itself leaves the collection,
  and its readers activate again. A reader does not see its own contribution.
- **Strict and optional.** `requireSet` and `requireMap` wait while a
  contribution does not resolve, as `require` waits for a key. `maybeSet` and `maybeMap`
  read the active contributions and never wait. Both activate again when a
  contribution changes. An empty collection is an empty value, never `UndeclaredKeyError`.
- **Set.** Equal values of two contributors are one element, at the position
  of the first. A set contribution has no key. `replacing`, `without`, and
  `overriddenBy` do not select it, and `where` does.
- **Map.** An entry key is a `TypedIdentityKey<T>`, so another member reads one
  entry with `Dependency.require(key: map.entryKey(id))`, and `overriddenBy`
  replaces one entry in a test. An id selects the nearest active entry, as that
  `require` does, and keeps the position of its first declaration. Two entries
  of one id in one scope throw `DuplicateKeyError`.
- **Identity.** The kind, the element type, and the qualifier identify a
  collection key. Use `DiSetKey.key(key: ...)` or `DiMapKey.key(key: ...)` for
  any `IdentityKey` qualifier, or `under` and `scoped` to transform collection
  and `DiMapEntryKey` keys cleanly. An entry key is a `DiMapEntryKey`, a
  `TypedIdentityKey` that carries its map key and its id
  (`mapKey / ValueIdentityKey<String>(id)`), so it equals no plain
  `TypedIdentityKey` and no entry of another map.
- **Shape.** A collection key is in `reads` and never in `requires`.
  `Module.contributes` counts the set contributions per key; compare it across
  the variants, because the runtime does not detect a contribution to a wrong
  key. Declare each collection key once, as a constant that contributors
  import.

Use a map when an element needs an identity, to be read or replaced, and a
set for leaves that nothing refers to.
`example/collections.dart` runs both kinds with a
platform-only element, a fake entry, a child scope that adds an entry, and a
disposed contribution.

### Typed map entry ids

Dart erases an `extension type` to `String` at run time, so `DiMapKey.entryKey`
cannot reject a raw `String` at run time. Keep the `DiMapKey` private and wrap
its entry keys and reads with an opaque `extension type` (or an `enum` via
`.name`). Because `RouteMap` is an `extension type` over `Map<String, AppScope>`,
wrapping the map adds no runtime allocation or copy:

```dart
extension type const RouteId._(String _raw) {
  static const home = RouteId._('home');
  static const search = RouteId._('search');
}

extension type const RouteMap(Map<String, AppScope> _raw) {
  AppScope? operator [](RouteId id) => _raw[id._raw];
  Iterable<RouteId> get keys => _raw.keys.map(RouteId._);
  Iterable<AppScope> get values => _raw.values;
}

const _routes = DiMapKey<AppScope>(name: 'routes');

DiMapEntryKey<AppScope> routeKey(RouteId id) => _routes.entryKey(id._raw);

Dependency<RouteMap> requireRoutes() =>
    Dependency.requireMap<AppScope>(key: _routes).map(RouteMap.new);
```

An `enum` that passes `id.name` to `_routes.entryKey(id.name)` follows the same
pattern.
