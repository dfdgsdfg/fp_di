import 'dart:math';

import 'package:fp_path/fp_path.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';

enum _Mode { read, write, edit }

extension type const _PositiveId(int value) {
  static _PositiveId? tryParse(int raw) => raw > 0 ? _PositiveId(raw) : null;
  static int unwrap(_PositiveId id) => id.value;
}

const _seed = 0x6b001;
const _strings = ['/', '?', '#', '%', '+', ' ', '한글', '😀', 'a/b?c#%+ 한😀'];
final _enumCodec = PathCodecs.enumByName(_Mode.values);
const _positiveIdCodec = MappedPathCodec<int, _PositiveId>(
  source: PathCodecs.integer,
  decode: _PositiveId.tryParse,
  encode: _PositiveId.unwrap,
);

// Keep the reified slot type while selecting heterogeneous generated schemas.
void _typed(Random random, void Function<T>(PathCodec<T>, T) use) {
  switch (random.nextInt(6)) {
    case 0:
      use(PathCodecs.integer, random.nextInt(200001) - 100000);
    case 1:
      use(PathCodecs.string, _strings[random.nextInt(_strings.length)]);
    case 2:
      use(PathCodecs.boolean, random.nextBool());
    case 3:
      use(_enumCodec, _Mode.values[random.nextInt(_Mode.values.length)]);
    case 4:
      use(PathCodecs.doubleValue, (random.nextInt(20001) - 10000) / 4.0);
    case 5:
      use(_positiveIdCodec, _PositiveId(1 + random.nextInt(100000)));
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

Arbitrary<T> _anyOf<T>(List<Arbitrary<T>> arbs) =>
    oneOf(arbs).map((v) => v as T);

/// Dart's [Uri] UTF-8 codec strips a leading BOM (`U+FEFF`) and replaces
/// unpaired UTF-16 surrogates with `U+FFFD`, so arbitrary route strings must be
/// well-formed UTF-16 scalar sequences without a leading BOM to round-trip.
bool _isWellFormedUriText(String s) {
  if (s.startsWith('\uFEFF')) return false;
  for (var i = 0; i < s.length; i++) {
    final unit = s.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (i + 1 >= s.length) return false;
      final next = s.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return false;
      i++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

void _checkIdentityLaw<T>(PathCodec<T> codec, T value, String rawInput) {
  final idMapped = codec.imap<T>(decode: (x) => x, encode: (x) => x);
  expect(idMapped.encode(value), codec.encode(value));
  expect(
    idMapped.decode(codec.encode(value)),
    codec.decode(codec.encode(value)),
  );
  expect(idMapped.decode(rawInput), codec.decode(rawInput));
}

void main() {
  for (var trial = 0; trial < 240; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-DQL-001 path laws seed=$seed trial=$trial', () {
      final random = Random(seed);
      final segments = <Object>[];
      final path = <PathParamValue<Object?>>[];
      final query = <QuerySlotValue<Object?>>[];
      final readers = <void Function(CanonicalPath)>[];
      final queries = <QuerySlot<dynamic>>[];
      for (var i = 0, count = 1 + random.nextInt(4); i < count; i++) {
        if (random.nextInt(3) == 0) {
          segments.add('literal${random.nextInt(10)}');
        } else {
          _typed(random, <T>(codec, value) {
            final slot = PathParam<T>(name: 'p$i', codec: codec);
            segments.add(slot);
            path.add(slot.withValue(value));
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
          if (present) query.add(slot.withValue(value));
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
      expect(
        () => strict.toCanonical(path: [integer.withValue(1)]),
        throwsStateError,
      );
      expect(parser.toCanonicalPath(bound.toUri()), bound);
    });
  }

  group('V-T-VR-DQL-001 kiri_check codec & path laws', () {
    property('invariant functor identity law holds for built-in codecs', () {
      forAll(
        combine5(
          integer(min: -100000, max: 100000),
          string(minLength: 0, maxLength: 16),
          float(min: -10000, max: 10000, nan: false, infinity: false),
          boolean(),
          _anyOf<String>([
            string(minLength: 0, maxLength: 12),
            constantFrom(['0', '-7', '3.5', 'true', 'false', 'bad', '']),
          ]),
        ),
        ((int, String, double, bool, String) input) {
          final (i, s, d, b, raw) = input;
          _checkIdentityLaw(PathCodecs.integer, i, raw);
          _checkIdentityLaw(PathCodecs.string, s, raw);
          _checkIdentityLaw(PathCodecs.doubleValue, d, raw);
          _checkIdentityLaw(PathCodecs.boolean, b, raw);
        },
        maxExamples: 200,
      );
    });

    property(
      'invariant functor composition law holds for total and partial maps',
      () {
        int? f1Total(int x) => x + 1;
        int g1Total(int y) => y - 1;
        String f2Total(int y) => 'n:$y';
        int g2Total(String s) => int.parse(s.substring(2));

        // Partial maps reject non-positive and odd numbers respectively.
        int? f1Partial(int x) => x > 0 ? x * 2 : null;
        int g1Partial(int y) => y ~/ 2;
        _PositiveId? f2Partial(int y) => y % 4 == 0 ? _PositiveId(y) : null;
        int g2Partial(_PositiveId z) => z.value;

        final totalChained = PathCodecs.integer
            .imap<int>(decode: f1Total, encode: g1Total)
            .imap<String>(decode: f2Total, encode: g2Total);
        final totalComposed = PathCodecs.integer.imap<String>(
          decode: (x) {
            final y = f1Total(x);
            return y == null ? null : f2Total(y);
          },
          encode: (s) => g1Total(g2Total(s)),
        );

        final partialChained = PathCodecs.integer
            .imap<int>(decode: f1Partial, encode: g1Partial)
            .imap<_PositiveId>(decode: f2Partial, encode: g2Partial);
        final partialComposed = PathCodecs.integer.imap<_PositiveId>(
          decode: (x) {
            final y = f1Partial(x);
            return y == null ? null : f2Partial(y);
          },
          encode: (z) => g1Partial(g2Partial(z)),
        );

        forAll(
          combine2(
            integer(min: -500, max: 500),
            _anyOf<String>([
              integer(min: -100, max: 100).map((n) => '$n'),
              string(minLength: 0, maxLength: 8),
            ]),
          ),
          ((int, String) input) {
            final (n, raw) = input;
            final encodedTotal = totalChained.encode('n:$n');
            expect(encodedTotal, totalComposed.encode('n:$n'));
            expect(totalChained.decode(raw), totalComposed.decode(raw));
            expect(totalChained.decode('$n'), totalComposed.decode('$n'));

            final positive = n.abs() + 1;
            final idValue = _PositiveId(positive * 4);
            expect(
              partialChained.encode(idValue),
              partialComposed.encode(idValue),
            );
            expect(partialChained.decode(raw), partialComposed.decode(raw));
            expect(partialChained.decode('$n'), partialComposed.decode('$n'));
          },
          maxExamples: 200,
        );
      },
    );

    property(
      'codecs round-trip valid values and reject out-of-domain inputs',
      () {
        forAll(
          combine5(
            integer(min: -100000, max: 100000),
            string(minLength: 0, maxLength: 16),
            float(min: -10000, max: 10000, nan: false, infinity: false),
            boolean(),
            constantFrom(_Mode.values),
          ),
          ((int, String, double, bool, _Mode) input) {
            final (i, s, d, b, mode) = input;
            expect(PathCodecs.integer.decode(PathCodecs.integer.encode(i)), i);
            expect(PathCodecs.string.decode(PathCodecs.string.encode(s)), s);
            expect(
              PathCodecs.doubleValue.decode(PathCodecs.doubleValue.encode(d)),
              d,
            );
            expect(PathCodecs.boolean.decode(PathCodecs.boolean.encode(b)), b);
            expect(_enumCodec.decode(_enumCodec.encode(mode)), mode);

            final positive = _PositiveId(i.abs() + 1);
            expect(
              _positiveIdCodec.decode(_positiveIdCodec.encode(positive)),
              positive,
            );

            final nonPositive = -(i.abs());
            expect(_positiveIdCodec.decode('$nonPositive'), isNull);
            expect(PathCodecs.integer.decode('not-an-int'), isNull);
            expect(PathCodecs.doubleValue.decode('not-a-double'), isNull);
            expect(PathCodecs.boolean.decode('TRUE'), isNull);
            expect(_enumCodec.decode('unknown_mode'), isNull);
          },
          maxExamples: 200,
        );
      },
    );

    property(
      'shrinking route round-trip preserves typed values and aliases',
      () {
        const idParam = PathParam<_PositiveId>(
          name: 'id',
          codec: _positiveIdCodec,
        );
        const textParam = PathParam<String>(
          name: 'text',
          codec: PathCodecs.string,
        );
        const filterQuery = OptionalQueryParam<String>(
          name: 'q',
          codec: PathCodecs.string,
        );
        final modeQuery = QueryParam<_Mode>(name: 'mode', codec: _enumCodec);

        final alias = PatternPath.root / 'legacy' / idParam / textParam;
        final primary =
            (PatternPath.root / 'items' / idParam / textParam &
                    modeQuery &
                    filterQuery)
                .withAliases([alias]);
        final parser = PatternPathParser([primary]);

        final segmentString =
            _anyOf<String>([
              constantFrom(_strings),
              string(minLength: 1, maxLength: 12),
            ]).filter(
              (s) =>
                  s.isNotEmpty &&
                  s != '.' &&
                  s != '..' &&
                  _isWellFormedUriText(s),
            );
        final queryString = _anyOf<String>([
          constantFrom(_strings),
          string(minLength: 0, maxLength: 12),
        ]).filter(_isWellFormedUriText);

        forAll(
          combine4(
            integer(min: 1, max: 100000),
            segmentString,
            constantFrom(_Mode.values),
            _anyOf<String?>([null_(), queryString]),
          ),
          ((int rawId, String text, _Mode mode, String? filter) input) {
            final (rawId, text, mode, filter) = input;
            final idValue = _PositiveId(rawId);
            final queryValues = <QuerySlotValue<Object?>>[
              modeQuery.withValue(mode),
              if (filter != null) filterQuery.withValue(filter),
            ];
            final bound = primary.toCanonical(
              path: [idParam.withValue(idValue), textParam.withValue(text)],
              query: queryValues,
            );
            final parsed = parser.toCanonicalPath(bound.toUri());
            expect(parsed, bound);
            expect(parsed?.boundPattern, same(primary));
            expect(parsed?.pathOf(idParam), idValue);
            expect(parsed?.pathOf(textParam), text);
            expect(parsed?.queryOf(modeQuery), mode);
            expect(parsed?.queryOf(filterQuery), filter);

            final aliasedUri = alias
                .toCanonical(
                  path: [idParam.withValue(idValue), textParam.withValue(text)],
                )
                .toUri()
                .replace(
                  queryParameters: {
                    'mode': _enumCodec.encode(mode),
                    'q': ?filter,
                  },
                );
            final parsedAlias = parser.toCanonicalPath(aliasedUri);
            expect(parsedAlias, bound);
          },
          maxExamples: 200,
        );
      },
    );
  });
}
