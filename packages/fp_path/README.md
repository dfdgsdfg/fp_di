# fp_path

Zero-dependency pure-Dart typed URL algebra (`RouteablePath`): sealed separation
of route schemas (`PatternPath`) from concrete bound URLs (`CanonicalPath`),
`const` typed slots and codecs (`PathCodec`, `MappedPathCodec`, `.imap`),
type-safe slot bindings (`.withValue`), and alias-normalizing URI parsing.

## Features

- **Sealed `RouteablePath` ADT**: `PatternPath` (schema) and `CanonicalPath`
  (bound URL) are distinct subtypes so templates and concrete URLs never
  compare equal.
- **Composable DSL**: build path segments with `/` and query slots with `&`,
  plus human-readable `PatternPath.toString()` templates (e.g.
  `/clubs/:clubId?mode&page?`).
- **`const` slots and algebraic codecs**: `PathCodecs.string`,
  `PathCodecs.integer`, `PathCodecs.doubleValue`, `PathCodecs.boolean`,
  `PathCodecs.enumByName`, `const MappedPathCodec<S, T>`, and `.imap` chaining.
- **Type-safe eager binding**: `pattern.toCanonical(path: [slot.withValue(...)], query: [...])`
  validates types at compile time, rejects duplicate bindings with
  `ArgumentError`, and fails fast with `StateError` on missing required slots.
- **Alias normalization & precedence**: `PatternPathParser` matches static
  segments ahead of parameter segments, normalizes legacy aliases back to the
  primary `PatternPath`, and asserts alias parameter completeness in debug
  builds.

## Quick Start

```dart
import 'package:fp_path/fp_path.dart';

const clubId = PathParam<int>(name: 'clubId', codec: PathCodecs.integer);
const page = OptionalQueryParam<int>(name: 'page', codec: PathCodecs.integer);

final pattern = (PatternPath.root / 'clubs' / clubId & page).withAliases([
  PatternPath.root / 'legacy' / clubId,
]);

final bound = pattern.toCanonical(
  path: [clubId.withValue(42)],
  query: [page.withValue(2)],
); // CanonicalPath('/clubs/42?page=2')

final parser = PatternPathParser([pattern]);
final parsed = parser.toCanonicalPath(Uri.parse('/legacy/42?page=2'))!;
// parsed.boundPattern == pattern, parsed.pathOf(clubId) == 42
```

## Examples

Each script in [`example/`](example/) runs directly on the Dart VM with zero
Flutter dependencies:

| Example | Shows |
|---|---|
| [`basic.dart`](example/basic.dart) | `const` slots, `MappedPathCodec`, `PatternPath.toString()`, `.withAliases`, `.withValue`, and `PatternPathParser` round-trip |

```sh
dart run packages/fp_path/example/basic.dart
```

See [specs/path/core/spec.md](../../specs/path/core/spec.md) for contracts and
architecture.
