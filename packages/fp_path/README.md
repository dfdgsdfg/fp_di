# fp_path - Algebraic typed URL routing for Dart

**Strongly-typed route schemas. Flat Dart 3 Records. Sealed schemas and concrete URLs.**

`fp_path` splits route definitions (`PatternPath<P>`) from concrete bound URLs
(`CanonicalPath<P>`) under a sealed `RouteablePath<P>` ADT. You declare path
segments and query slots once, derive custom domain codecs with `MappedPathCodec`
or `.imap`, compose flat Dart 3 Record payloads with `.param`, `.query`, and
`.optionalQuery`, project into domain records with `.imap<R>`, and parse incoming
URIs through `PatternPath.parseUri` or `PatternPathParser`.

```dart
import 'package:fp_path/fp_path.dart';

const clubId = PathParam<int>(name: 'clubId', codec: PathCodecs.integer);
const page = OptionalQueryParam<int>(name: 'page', codec: PathCodecs.integer);

final clubPattern = PatternPath.root
    .literal('clubs')
    .param(clubId)
    .withAliases([
      PatternPath.root.literal('legacy').literal('club').param(clubId),
    ])
    .optionalQuery(page);

final CanonicalPath<(int, int?)> bound = clubPattern.toCanonical((42, 2));
// CanonicalPath('/clubs/42?page=2'), bound.params == (42, 2)

final parser = PatternPathParser([clubPattern]);
final parsed = parser
    .toCanonicalPath(Uri.parse('/legacy/club/42?page=2'))!
    .match(clubPattern)!;
// parsed.boundPattern == clubPattern
// parsed.params == (42, 2)
```

The core package depends only on `fp_key` (`^0.1.1`, pure Dart, re-exporting
`package:fp_key/contract.dart`), exposes cached `RouteablePath.identityKey`
(`PatternPath` uses a typed schema namespace disjoint from `CanonicalPath`
even at `'/'`), and does not import Flutter.

## Why fp_path

- **Schemas and concrete URLs never mix.** `RouteablePath<P>` is a sealed class
  with two subtypes: `PatternPath<P>` (schema template) and `CanonicalPath<P>`
  (concrete bound URL). Templates and concrete URLs never compare equal.
- **Compile-time complete binding.** `PatternPath<P>.toCanonical(P)` takes the
  exact payload `P` (or zero arguments on `PatternPath<()>`), preventing
  missing required slots, duplicates, and foreign slot mixing at compile time.
- **Parameterized patterns cannot call `toUri()`.** Only `PatternPath<()>`
  exposes `toUri()`, so forgetting to bind parameters fails at compile time.
- **`const` slots, typed metadata, and codecs.** `PathParam<T>`,
  `QueryParam<T>`, `OptionalQueryParam<T>`, `Tagged*<T, M>`, built-in
  `PathCodecs`, and `MappedPathCodec` support `const` top-level declarations.
- **Invariant codec and payload derivation.** `MappedPathCodec<S, T>` and
  `PathCodecAlgebra.imap` derive validated slot codecs, while
  `PatternPath<P>.imap<R>` projects entire route payloads into domain models.
- **Deterministic precedence and alias normalization.** `PatternPathParser` and
  `PatternPath.parseUri` match static segments ahead of parameter segments and
  resolve aliases back to the primary `PatternPath<P>` with reified `CanonicalPath<P>`.

## Slots and codecs

A slot declares a named parameter and the `PathCodec<T>` that converts between
URL text and Dart values. Use `TaggedPathParam<T, M>`, `TaggedQueryParam<T, M>`,
or `TaggedOptionalQueryParam<T, M>` when attaching typed metadata:

```dart
extension type const ClubId(int value) {
  static ClubId? tryParse(int raw) => raw > 0 ? ClubId(raw) : null;
  static int unwrap(ClubId id) => id.value;
}

enum ViewMode { read, edit }

// Partial codec with typed String metadata: decodes positive ints only.
const clubId = TaggedPathParam<ClubId, String>(
  name: 'clubId',
  codec: MappedPathCodec<int, ClubId>(
    source: PathCodecs.integer,
    decode: ClubId.tryParse,
    encode: ClubId.unwrap,
  ),
  metadata: 'analytics:club_id',
);

// Runtime derivation with .imap works on any PathCodec<S>.
final viewMode = QueryParam<ViewMode>(
  name: 'mode',
  codec: PathCodecs.enumByName(ViewMode.values),
);
const pageQuery = OptionalQueryParam<int>(
  name: 'page',
  codec: PathCodecs.integer,
);
```

Built-in codecs on `PathCodecs`:

| Codec | Type | Decode behavior |
|---|---|---|
| `PathCodecs.string` | `String` | Identity string codec (empty values allowed in query slots; rejected in `ParamSegment`) |
| `PathCodecs.nonEmptyString` | `String` | Accepts non-empty strings only (decodes `''` to `null`; throws on encoding `''`) |
| `PathCodecs.integer` | `int` | `int.tryParse` (decimal integers only) |
| `PathCodecs.doubleValue` | `double` | `double.tryParse` |
| `PathCodecs.boolean` | `bool` | Accepts `'true'` and `'false'` only |
| `PathCodecs.enumByName(values)` | `E extends Enum` | Exact match against `value.name` with structural codec equality |

## Building and reading paths

Build `PatternPath<()>` static schemas with `/` or `.literal`, accumulate slots
with `.param`, `.query`, and `.optionalQuery` (flat Records up to 8 slots, nested
tuples beyond 8), and project payloads with `.imap<R>`. `PatternPath.pathTemplate`
renders only segments (`/clubs/:clubId`) for analytics screen names, while
`PatternPath.toString()` includes declared query slots (`/clubs/:clubId?mode&page?`):

> **Equality note on `.imap`:** `PatternPath.==` compares codec and projection
> functions by identity. Reuse `static final` patterns or pass top-level /
> `static` tear-offs into `.imap(...)` and `MappedPathCodec` so `==` and
> `CanonicalPath.match` hold reliably.

```dart
typedef ClubArgs = ({ClubId clubId, ViewMode mode, int? page});

ClubArgs _toArgs((ClubId, ViewMode, int?) r) =>
    (clubId: r.$1, mode: r.$2, page: r.$3);
(ClubId, ViewMode, int?) _fromArgs(ClubArgs a) => (a.clubId, a.mode, a.page);

final club = PatternPath.root
    .literal('clubs')
    .param(clubId)
    .query(viewMode)
    .optionalQuery(pageQuery)
    .imap<ClubArgs>(decode: _toArgs, encode: _fromArgs);

// Compile-time checked payload binding.
final url = club.toCanonical((
  clubId: const ClubId(42),
  mode: ViewMode.edit,
  page: null,
));

final id = url.params.clubId;    // ClubId(42)
final mode = url.params.mode;    // ViewMode.edit
final page = url.params.page;    // null (optional and omitted in URI)
final uri = url.toUri();         // Uri('/clubs/42?mode=edit')
```

Error contracts:

- `PatternPath` rejects duplicate parameter names or duplicate query slot names
  with `ArgumentError`.
- `toCanonical` throws `StateError` if a slot codec or `.imap` encoder throws.
- `CanonicalPath.match(pattern)` narrows `AnyCanonicalPath` to
  `CanonicalPath<R>?` safely without casts.

## Parsing and aliases

`PatternPath.parseUri` and `PatternPathParser` resolve inbound URIs into the
normalized primary `CanonicalPath<P>`:

- **Static-first precedence.** Static literal segments match before parameter
  segments when both could match a URI, regardless of list order.
- **Alias normalization.** When an alias URI matches, parsing decodes
  parameters from the incoming URI and produces a reified `CanonicalPath<P>`
  whose `boundPattern` and rendered segments belong to the primary pattern.
- **Fail-fast declarations.** `PatternPath.withAliases(List<PatternPath<P>>)`
  enforces payload type parity at compile time and propagates downstream
  combinators. `PatternPathParser` throws `ArgumentError` on duplicate route
  templates (including across aliases).

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_path/example)
runs directly on the Dart VM with zero Flutter dependencies:

| Example | Shows |
|---|---|
| [`basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_path/example/basic.dart) | `TaggedPathParam`, `MappedPathCodec`, `.withAliases`, `.imap`, `parseUri`, and `PatternPathParser` + `.match` |

```sh
dart run example/basic.dart
```

## Learn more

- The [core specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/path/core/spec.md)
  states the ADT rules, precedence, and error contracts.

## Agent Skills

`fp_path` ships a Dart `package:skills`-compliant Agent Skill under `skills/`:

- [`fp-path-routing`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_path/skills/fp-path-routing/SKILL.md) — sealed `PatternPath`/`CanonicalPath` schemas, `const` slots, codecs, `.imap`, `identityKey` projection, and alias-normalized parsing

Install bundled skills into your workspace with:

```sh
dart run skills@ get
```

## Installation

```sh
dart pub add fp_path
```
