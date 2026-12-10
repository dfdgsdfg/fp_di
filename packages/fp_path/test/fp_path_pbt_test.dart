import 'dart:math';

import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

enum _Mode { read, write, edit }

extension type const _PositiveId(int value) {
  static _PositiveId? tryParse(int raw) => raw > 0 ? _PositiveId(raw) : null;
  static int unwrap(_PositiveId id) => id.value;
}

typedef _RouteArgs = ({
  _PositiveId id,
  String text,
  _Mode mode,
  String? filter,
});

_RouteArgs _toRouteArgs((_PositiveId, String, _Mode, String?) raw) =>
    (id: raw.$1, text: raw.$2, mode: raw.$3, filter: raw.$4);

(_PositiveId, String, _Mode, String?) _fromRouteArgs(_RouteArgs args) =>
    (args.id, args.text, args.mode, args.filter);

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

Gen<T> _anyOf<T>(List<Gen<T>> gens) => Gen.oneOf(gens);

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

void _extendRandomSchema<P>(
  Random random,
  PatternPath<P> primary,
  PatternPath<P> twin,
  PatternPath<P> alias,
  P params,
  int remainingSegments,
  int remainingQueries,
  int index,
  void Function<Q>(
    PatternPath<Q> primary,
    PatternPath<Q> twin,
    PatternPath<Q> alias,
    Q params,
  )
  onBuilt,
) {
  if (remainingSegments > 0) {
    if (random.nextInt(3) == 0) {
      final lit = 'literal${random.nextInt(10)}';
      _extendRandomSchema<P>(
        random,
        primary.literal(lit),
        twin.literal(lit),
        alias.literal(lit),
        params,
        remainingSegments - 1,
        remainingQueries,
        index + 1,
        onBuilt,
      );
    } else {
      _typed(random, <T>(codec, value) {
        final slot = PathParam<T>(name: 'p$index', codec: codec);
        _extendRandomSchema<(P, T)>(
          random,
          primary.param(slot),
          twin.param(slot),
          alias.param(slot),
          (params, value),
          remainingSegments - 1,
          remainingQueries,
          index + 1,
          onBuilt,
        );
      });
    }
    return;
  }
  if (remainingQueries > 0) {
    _typed(random, <T>(codec, value) {
      final required = random.nextBool();
      final name = 'q$index';
      if (required) {
        final slot = QueryParam<T>(name: name, codec: codec);
        _extendRandomSchema<(P, T)>(
          random,
          primary.query(slot),
          twin.query(slot),
          alias.query(slot),
          (params, value),
          0,
          remainingQueries - 1,
          index + 1,
          onBuilt,
        );
      } else {
        final slot = OptionalQueryParam<T>(name: name, codec: codec);
        final present = random.nextBool();
        _extendRandomSchema<(P, T?)>(
          random,
          primary.optionalQuery(slot),
          twin.optionalQuery(slot),
          alias.optionalQuery(slot),
          (params, present ? value : null),
          0,
          remainingQueries - 1,
          index + 1,
          onBuilt,
        );
      }
    });
    return;
  }
  onBuilt<P>(primary, twin, alias, params);
}

void _startRandomSchema(
  Random random,
  int totalSegments,
  int totalQueries,
  void Function<Q>(
    PatternPath<Q> primary,
    PatternPath<Q> twin,
    PatternPath<Q> alias,
    Q params,
  )
  onBuilt,
) {
  final rootAlias = PatternPath.root.literal('legacy');
  // Start with a typed slot when available to exercise PatternPath0 -> 1 too.
  if (totalSegments > 0 && random.nextInt(3) != 0) {
    _typed(random, <T>(codec, value) {
      final slot = PathParam<T>(name: 'p0', codec: codec);
      _extendRandomSchema<T>(
        random,
        PatternPath.root.param(slot),
        PatternPath.root.param(slot),
        rootAlias.param(slot),
        value,
        totalSegments - 1,
        totalQueries,
        1,
        onBuilt,
      );
    });
    return;
  }
  _extendRandomSchema<()>(
    random,
    PatternPath.root,
    PatternPath.root,
    rootAlias,
    (),
    totalSegments,
    totalQueries,
    0,
    onBuilt,
  );
}

void main() {
  for (var trial = 0; trial < 240; trial++) {
    final seed = _seed + trial;
    test('V-T-VR-DQL-001 path laws seed=$seed trial=$trial', () {
      final random = Random(seed);
      final segmentCount = 1 + random.nextInt(4);
      final queryCount = random.nextInt(4);
      _startRandomSchema(random, segmentCount, queryCount, <Q>(
        basePrimary,
        baseTwin,
        alias,
        expectedParams,
      ) {
        final primary = basePrimary.withAliases([alias]);
        final parser = PatternPathParser([primary]);
        final bound = primary.toCanonical(expectedParams);
        final parsed = parser.toCanonicalPath(Uri.parse(bound.toString()))!;
        expect(parsed, isA<CanonicalPath<Q>>());
        expect(parsed.boundPattern, same(primary));
        expect(parsed.match(primary)?.params, expectedParams);
        expect(primary.parseUri(bound.toUri()), bound);

        final aliased = parser.toCanonicalPath(
          alias.toCanonical(expectedParams).toUri(),
        )!;
        expect(aliased, isA<CanonicalPath<Q>>());
        expect(aliased.boundPattern, same(primary));
        expect(aliased.toString(), bound.toString());
        expect(aliased.match(primary)?.params, expectedParams);

        _equalityLaw(
          primary,
          baseTwin.withAliases([alias]),
          baseTwin.withAliases([alias]),
        );
        _equalityLaw(bound, parsed, primary.toCanonical(expectedParams));

        const slot = PathParam<String>(
          name: 'sibling',
          codec: PathCodecs.string,
        );
        final prefix = PatternPath.root / 'group${random.nextInt(20)}';
        final literal = prefix / 'new';
        final parameterized = prefix.param(slot);
        final registrations = <AnyPatternPath>[literal, parameterized]
          ..shuffle(random);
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
        const integer = PathParam<int>(
          name: 'number',
          codec: PathCodecs.integer,
        );
        const required = QueryParam<bool>(
          name: 'required',
          codec: PathCodecs.boolean,
        );
        final strict = PatternPath.root.param(integer).query(required);
        expect(
          PatternPathParser([
            strict,
          ]).toCanonicalPath(Uri.parse('/invalid?required=true')),
          isNull,
        );
        expect(strict.parseUri(Uri.parse('/1')), isNull);
        expect(parser.toCanonicalPath(bound.toUri()), bound);
      });
    });
  }

  group('V-T-VR-DQL-001 temporal_prop codec & path laws', () {
    test('invariant functor identity law holds for built-in codecs', () {
      forAll(
        Gen.combine5(
          Gen.integer(min: -100000, max: 100000),
          Gen.string(minLength: 0, maxLength: 16),
          Gen.doubleValue(min: -10000, max: 10000),
          Gen.boolean(),
          _anyOf<String>([
            Gen.string(minLength: 0, maxLength: 12),
            Gen.constantFrom(['0', '-7', '3.5', 'true', 'false', 'bad', '']),
          ]),
        ),
        ((int, String, double, bool, String) input) {
          final (i, s, d, b, raw) = input;
          _checkIdentityLaw(PathCodecs.integer, i, raw);
          _checkIdentityLaw(PathCodecs.string, s, raw);
          _checkIdentityLaw(PathCodecs.doubleValue, d, raw);
          _checkIdentityLaw(PathCodecs.boolean, b, raw);
        },
        runs: 200,
      );
    });

    test(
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
          Gen.combine2(
            Gen.integer(min: -500, max: 500),
            _anyOf<String>([
              Gen.integer(min: -100, max: 100).map((n) => '$n'),
              Gen.string(minLength: 0, maxLength: 8),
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
          runs: 200,
        );
      },
    );

    test('codecs round-trip valid values and reject out-of-domain inputs', () {
      forAll(
        Gen.combine5(
          Gen.integer(min: -100000, max: 100000),
          Gen.string(minLength: 0, maxLength: 16),
          Gen.doubleValue(min: -10000, max: 10000),
          Gen.boolean(),
          Gen.constantFrom(_Mode.values),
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
        runs: 200,
      );
    });

    test('shrinking route round-trip preserves typed values and aliases', () {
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

      final aliasBase = PatternPath.root
          .literal('legacy')
          .param(idParam)
          .param(textParam);
      final primary = PatternPath.root
          .literal('items')
          .param(idParam)
          .param(textParam)
          .withAliases([aliasBase])
          .query(modeQuery)
          .optionalQuery(filterQuery)
          .imap<_RouteArgs>(decode: _toRouteArgs, encode: _fromRouteArgs);
      final parser = PatternPathParser([primary]);

      final segmentString =
          _anyOf<String>([
            Gen.constantFrom(_strings),
            Gen.string(minLength: 1, maxLength: 12),
          ]).where(
            (s) =>
                s.isNotEmpty &&
                s != '.' &&
                s != '..' &&
                _isWellFormedUriText(s),
          );
      final queryString = _anyOf<String>([
        Gen.constantFrom(_strings),
        Gen.string(minLength: 0, maxLength: 12),
      ]).where(_isWellFormedUriText);

      forAll(
        Gen.combine4(
          Gen.integer(min: 1, max: 100000),
          segmentString,
          Gen.constantFrom(_Mode.values),
          _anyOf<String?>([Gen.constant<String?>(null), queryString]),
        ),
        ((int rawId, String text, _Mode mode, String? filter) input) {
          final (rawId, text, mode, filter) = input;
          final idValue = _PositiveId(rawId);
          final args = (id: idValue, text: text, mode: mode, filter: filter);
          final bound = primary.toCanonical(args);
          final parsed = parser.toCanonicalPath(bound.toUri());
          expect(parsed, bound);
          expect(parsed?.boundPattern, same(primary));
          expect(parsed?.match(primary)?.params, args);

          final aliasedUri = aliasBase
              .toCanonical((idValue, text))
              .toUri()
              .replace(
                queryParameters: {
                  'mode': _enumCodec.encode(mode),
                  'q': ?filter,
                },
              );
          final parsedAlias = parser.toCanonicalPath(aliasedUri);
          expect(parsedAlias, bound);
          expect(parsedAlias?.match(primary)?.params, args);
        },
        runs: 200,
      );
    });
  });
}
