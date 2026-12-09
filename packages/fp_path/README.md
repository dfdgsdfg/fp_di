# fp_path - Algebraic typed URL routing for Dart

**Typed route schemas. Total and partial codecs. Sealed schemas and concrete URLs.**

`fp_path` splits route definitions (`PatternPath`) from concrete bound URLs
(`CanonicalPath`) under a sealed `RouteablePath` ADT. You declare path segments
and query slots once, derive custom domain codecs with `MappedPathCodec` or
`.imap`, bind values in a type-safe list with `.withValue`, and parse incoming
URIs through `PatternPathParser`.

```dart
import 'package:fp_path/fp_path.dart';

const clubId = PathParam<int>(name: 'clubId', codec: PathCodecs.integer);
const page = OptionalQueryParam<int>(name: 'page', codec: PathCodecs.integer);

final clubPattern = (PatternPath.root / 'clubs' / clubId & page).withAliases([
  PatternPath.root / 'legacy' / 'club' / clubId,
]);

final bound = clubPattern.toCanonical(
  path: [clubId.withValue(42)],
  query: [page.withValue(2)],
); // CanonicalPath('/clubs/42?page=2')

final parser = PatternPathParser([clubPattern]);
final parsed = parser.toCanonicalPath(Uri.parse('/legacy/club/42?page=2'))!;
// parsed.boundPattern == clubPattern
// parsed.pathOf(clubId) == 42
// parsed.queryOf(page) == 2
```

The core package has zero dependencies and does not import Flutter.

## Why fp_path

- **Schemas and concrete URLs never mix.** `RouteablePath` is a sealed class
  with two subtypes: `PatternPath` (schema template) and `CanonicalPath`
  (concrete bound URL). Templates and concrete URLs never compare equal.
- **Type-safe binding at compile time.** `toCanonical` takes
  `Iterable<PathParamValue<Object?>>` and `Iterable<QuerySlotValue<Object?>>`
  created via `slot.withValue(T)`, instead of untyped `Map<String, dynamic>`
  bags.
- **`const` slots and codecs.** Built-in slots (`PathParam`, `QueryParam`,
  `OptionalQueryParam`), built-in codecs (`PathCodecs`), and `MappedPathCodec`
  support `const` top-level route declarations.
- **Invariant codec derivation.** `MappedPathCodec<S, T>` and `.imap` derive
  validated domain-type codecs without parsing strings by hand.
- **Deterministic precedence and alias normalization.** `PatternPathParser`
  matches static segments ahead of parameter segments and resolves aliases back
  to the primary `PatternPath`.

## Slots and codecs

A slot declares a named parameter and the `PathCodec<T>` that converts between
URL text and Dart values:

```dart
extension type const ClubId(int value) {
  static ClubId? tryParse(int raw) => raw > 0 ? ClubId(raw) : null;
  static int unwrap(ClubId id) => id.value;
}

enum ViewMode { read, edit }

// Partial codec: decodes positive ints only.
const clubId = PathParam<ClubId>(
  name: 'clubId',
  codec: MappedPathCodec<int, ClubId>(
    source: PathCodecs.integer,
    decode: ClubId.tryParse,
    encode: ClubId.unwrap,
  ),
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
| `PathCodecs.string` | `String` | Non-empty string (empty rejected) |
| `PathCodecs.integer` | `int` | `int.tryParse` (decimal integers only) |
| `PathCodecs.doubleValue` | `double` | Finite values only (`NaN` and infinities rejected) |
| `PathCodecs.boolean` | `bool` | Accepts `'true'` and `'false'` only |
| `PathCodecs.enumByName(values)` | `E extends Enum` | Exact match against `value.name` |

## Building and reading paths

Build `PatternPath` schemas with `/` for segments and `&` for query slots.
`PatternPath.toString()` renders the route template, such as
`/clubs/:clubId?mode&page?`:

```dart
final club = PatternPath.root / 'clubs' / clubId & viewMode & pageQuery;

// Bind values with `.withValue`.
final url = club.toCanonical(
  path: [clubId.withValue(const ClubId(42))],
  query: [viewMode.withValue(ViewMode.edit)],
);

final id = url.pathOf(clubId);         // ClubId(42)
final mode = url.queryOf(viewMode);    // ViewMode.edit
final page = url.queryOf(pageQuery);   // null (optional and omitted)
final uri = url.toUri();               // Uri('/clubs/42?mode=edit')
```

Error contracts:

- `PatternPath` rejects duplicate parameter names or duplicate query slot names
  with `ArgumentError`.
- `toCanonical` throws `ArgumentError` on duplicate slot bindings and
  `StateError` on missing required slots or encode failures.
- `pathOf` and `queryOf` throw `StateError` when a slot is unbound or a required
  query slot has no value.

## Parsing and aliases

`PatternPathParser` accepts primary `PatternPath` schemas and resolves inbound
URIs into the normalized primary `CanonicalPath`:

- **Static-first precedence.** Static literal segments match before parameter
  segments when both could match a URI, regardless of list order.
- **Alias normalization.** When an alias URI matches, `toCanonicalPath` decodes
  parameters from the incoming URI and produces a `CanonicalPath` whose
  `boundPattern` and rendered segments belong to the primary pattern.
- **Fail-fast declarations.** `PatternPathParser` throws `ArgumentError` on
  duplicate route templates (including across aliases). In debug builds,
  `withAliases` and `PatternPathParser` assert that every alias declares every
  `PathParam` of the primary pattern.

## Examples

Each script in [`example/`](https://github.com/dfdgsdfg/fp_di/tree/main/packages/fp_path/example)
runs directly on the Dart VM with zero Flutter dependencies:

| Example | Shows |
|---|---|
| [`basic.dart`](https://github.com/dfdgsdfg/fp_di/blob/main/packages/fp_path/example/basic.dart) | `const` slots, `MappedPathCodec`, `PatternPath.toString()`, `.withAliases`, `.withValue`, and `PatternPathParser` round-trip |

```sh
dart run example/basic.dart
```

## Learn more

- The [core specification](https://github.com/dfdgsdfg/fp_di/blob/main/specs/path/core/spec.md)
  states the ADT rules, precedence, and error contracts.

## Installation

```sh
dart pub add fp_path
```
