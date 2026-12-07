import 'dart:math';

import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

enum _Mode { read, write, edit }

const _seed = 0x6b001;
const _strings = ['/', '?', '#', '%', '+', ' ', '한글', '😀', 'a/b?c#%+ 한😀'];
final _enumCodec = PathCodecs.enumByName(_Mode.values);

// Keep the reified slot type while selecting heterogeneous generated schemas.
void _typed(Random random, void Function<T>(PathCodec<T>, T) use) {
  switch (random.nextInt(4)) {
    case 0:
      use(PathCodecs.integer, random.nextInt(200001) - 100000);
    case 1:
      use(PathCodecs.string, _strings[random.nextInt(_strings.length)]);
    case 2:
      use(PathCodecs.boolean, random.nextBool());
    case 3:
      use(_enumCodec, _Mode.values[random.nextInt(_Mode.values.length)]);
  }
}

void _equalityLaw(Object a, Object b, Object c) {
  expect(a, a);
  expect(a == b, isTrue);
  expect(b == a, isTrue);
  expect(b == c, isTrue);
  expect(a == c, isTrue);
  expect({a.hashCode, b.hashCode, c.hashCode}, hasLength(1));
}

void main() {
  for (var trial = 0; trial < 240; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-QL-001 path laws seed=$seed trial=$trial', () {
      final random = Random(seed);
      final segments = <Object>[];
      final path = <String, Object>{};
      final query = <String, Object>{};
      final readers = <void Function(CanonicalPath)>[];
      final queries = <QuerySlot<dynamic>>[];
      for (var i = 0, count = 1 + random.nextInt(4); i < count; i++) {
        if (random.nextInt(3) == 0) {
          segments.add('literal${random.nextInt(10)}');
        } else {
          _typed(random, <T>(codec, value) {
            final slot = PathParam<T>(name: 'p$i', codec: codec);
            segments.add(slot);
            path[slot.name] = value as Object;
            readers.add((bound) => expect(bound.pathOf(slot), value));
          });
        }
      }
      for (var i = 0, count = random.nextInt(4); i < count; i++) {
        _typed(random, <T>(codec, value) {
          final required = random.nextBool();
          final QuerySlot<T> slot = required
              ? QueryParam<T>(name: 'q$i', codec: codec)
              : OptionalQueryParam<T>(name: 'q$i', codec: codec);
          queries.add(slot);
          final present = required || random.nextBool();
          if (present) query[slot.name] = value as Object;
          readers.add(
            (bound) => expect(bound.queryOf(slot), present ? value : null),
          );
        });
      }
      PatternPath schema({bool alias = false}) {
        var result = PatternPath.root;
        if (alias) result = result / 'legacy';
        for (final segment in segments) {
          result = result / segment;
        }
        for (final slot in queries) {
          result = result & slot;
        }
        return result;
      }

      final alias = schema(alias: true);
      final primary = schema().withAliases([alias]);
      final parser = PatternPathParser([primary]);
      final bound = primary.toCanonical(path: path, query: query);
      final parsed = parser.toCanonicalPath(Uri.parse(bound.toString()))!;
      expect(parsed.boundPattern, same(primary));
      for (final read in readers) {
        read(parsed);
      }
      final aliased = parser.toCanonicalPath(
        alias.toCanonical(path: path, query: query).toUri(),
      )!;
      expect(aliased.boundPattern, same(primary));
      expect(aliased.toString(), bound.toString());
      for (final read in readers) {
        read(aliased);
      }
      _equalityLaw(
        primary,
        schema().withAliases([alias]),
        schema().withAliases([alias]),
      );
      _equalityLaw(
        bound,
        parsed,
        primary.toCanonical(path: path, query: query),
      );

      final slot = PathParam(name: 'sibling', codec: PathCodecs.string);
      final prefix = PatternPath.root / 'group${random.nextInt(20)}';
      final literal = prefix / 'new';
      final parameterized = prefix / slot;
      final registrations = [literal, parameterized]..shuffle(random);
      expect(
        PatternPathParser(
          registrations,
        ).toPatternPath(Uri.parse(literal.toUri().toString())),
        same(literal),
      );
      expect(
        PatternPathParser(
          registrations.reversed.toList(),
        ).toPatternPath(literal.toUri()),
        same(literal),
      );

      // Invalid inputs leave the generated schema and valid binding intact.
      final integer = PathParam(name: 'number', codec: PathCodecs.integer);
      final required = QueryParam(name: 'required', codec: PathCodecs.boolean);
      final strict = PatternPath.root / integer & required;
      expect(
        PatternPathParser([
          strict,
        ]).toCanonicalPath(Uri.parse('/invalid?required=true')),
        isNull,
      );
      expect(() => strict.toCanonical(path: {'number': 1}), throwsStateError);
      expect(parser.toCanonicalPath(bound.toUri()), bound);
    });
  }
}
