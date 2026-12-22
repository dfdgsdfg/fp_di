import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

enum Mode { read, write }

typedef _ClubArgs = ({int id, Mode mode, bool? enabled, double? score});

_ClubArgs _toArgs((int, Mode, bool?, double?) raw) =>
    (id: raw.$1, mode: raw.$2, enabled: raw.$3, score: raw.$4);

(int, Mode, bool?, double?) _fromArgs(_ClubArgs args) =>
    (args.id, args.mode, args.enabled, args.score);

int? _positiveInt(int value) => value > 0 ? value : null;
int _identityInt(int value) => value;

void main() {
  const id = PathParam<int>(name: 'id', codec: PathCodecs.integer);
  final mode = QueryParam<Mode>(
    name: 'mode',
    codec: PathCodecs.enumByName(Mode.values),
  );
  const enabled = OptionalQueryParam<bool>(
    name: 'enabled',
    codec: PathCodecs.boolean,
  );
  const score = OptionalQueryParam<double>(
    name: 'score',
    codec: PathCodecs.doubleValue,
  );
  final primary = PatternPath.root
      .literal('clubs')
      .param(id)
      .withAliases([PatternPath.root.literal('legacy').param(id)])
      .query(mode)
      .optionalQuery(enabled)
      .optionalQuery(score)
      .imap<_ClubArgs>(decode: _toArgs, encode: _fromArgs);
  final staticRoute = PatternPath.root / 'clubs' / 'new';
  final parser = PatternPathParser([primary, staticRoute, PatternPath.root]);

  group('V-T-FP-PTH-002: parser and codecs', () {
    test(
      'decodes typed slots into reified CanonicalPath<P> and drops extra query',
      () {
        final raw = parser.toCanonicalPath(
          Uri.parse(
            '/clubs/42?mode=write&enabled=false&score=1.5&extra=ignored',
          ),
        )!;
        expect(raw, isA<CanonicalPath<_ClubArgs>>());
        expect(raw.boundPattern, same(primary));
        final matched = raw.match(primary)!;
        expect(matched.params, (
          id: 42,
          mode: Mode.write,
          enabled: false,
          score: 1.5,
        ));
        expect(raw.rawQueryValue('extra'), isNull);
        expect(parser.toPatternPath(raw.toUri()), same(primary));

        final direct = primary.parseUri(
          Uri.parse('/clubs/42?mode=write&enabled=false&score=1.5'),
        )!;
        expect(direct, matched);
      },
    );

    test('aliases emit the primary URL and preserve reified bindings', () {
      final result = parser.toCanonicalPath(Uri.parse('/legacy/7?mode=read'))!;
      expect(result, isA<CanonicalPath<_ClubArgs>>());
      expect(result.boundPattern, same(primary));
      expect(result.toPattern(), same(primary));
      final matched = result.match(primary)!;
      expect(matched.params, (
        id: 7,
        mode: Mode.read,
        enabled: null,
        score: null,
      ));
      expect(result.toString(), '/clubs/7?mode=read');
      expect(parser.toCanonicalPath(result.toUri()), result);
    });

    test(
      'static routes precede dynamic siblings regardless of registration order',
      () {
        const name = PathParam<String>(name: 'name', codec: PathCodecs.string);
        final dynamicRoute = PatternPath.root.literal('clubs').param(name);
        for (final list in [
          [dynamicRoute, staticRoute],
          [staticRoute, dynamicRoute],
        ]) {
          expect(
            PatternPathParser(list).toPatternPath(Uri.parse('/clubs/new')),
            same(staticRoute),
          );
        }
        final deeper = PatternPath.root
            .literal('clubs')
            .param(name)
            .literal('edit');
        final literal = PatternPath.root
            .literal('clubs')
            .literal('new')
            .param(name);
        expect(
          PatternPathParser([
            deeper,
            literal,
          ]).toPatternPath(Uri.parse('/clubs/new/edit')),
          same(literal),
        );
      },
    );

    test('invalid codecs, missing slots, and unknown paths fail cleanly', () {
      for (final url in [
        '/clubs/wrong?mode=read',
        '/clubs/1',
        '/clubs/1?mode=invalid',
        '/clubs/1?mode=read&enabled=perhaps',
        '/clubs/1?mode=read&score=wrong',
        '/unknown',
        '/clubs/1/extra?mode=read',
        '/legacy/wrong?mode=read',
      ]) {
        expect(parser.toCanonicalPath(Uri.parse(url)), isNull, reason: url);
        expect(parser.toPatternPath(Uri.parse(url)), isNull, reason: url);
        expect(primary.parseUri(Uri.parse(url)), isNull, reason: url);
      }
      final throwing = PathParam<int>(
        name: 'value',
        codec: PathCodec(encode: (v) => '$v', decode: (s) => int.parse(s)),
      );
      final customPattern = PatternPath.root.param(throwing);
      final custom = PatternPathParser([customPattern]);
      expect(custom.toCanonicalPath(Uri.parse('/wrong')), isNull);
      expect(customPattern.parseUri(Uri.parse('/wrong')), isNull);
    });

    test('rejects duplicate normalized primary and alias templates', () {
      const other = PathParam<String>(name: 'other', codec: PathCodecs.string);
      final simpleClub = PatternPath.root
          .literal('clubs')
          .param(id)
          .withAliases([PatternPath.root.literal('legacy').param(id)]);
      expect(
        () => PatternPathParser([staticRoute, staticRoute]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          simpleClub,
          PatternPath.root.literal('clubs').param(other),
        ]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          simpleClub,
          PatternPath.root.literal('legacy').param(other),
        ]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          staticRoute.withAliases([staticRoute]),
        ]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          staticRoute.withAliases([
            PatternPath.root / 'old',
            PatternPath.root / 'old',
          ]),
        ]),
        throwsArgumentError,
      );
    });

    test('registration handles primary patterns, aliases, bound paths, '
        'and fixtures', () {
      expect(parser.isRegistered(primary), isTrue);
      expect(parser.isRegistered(primary.aliases.single), isTrue);
      expect(
        parser.isRegistered(
          primary.toCanonical((
            id: 1,
            mode: Mode.read,
            enabled: null,
            score: null,
          )),
        ),
        isTrue,
      );
      expect(parser.isRegistered(CanonicalPath.root / 'clubs' / 'new'), isTrue);
      expect(parser.isRegistered(PatternPath.root / 'unknown'), isFalse);
      expect(parser.isRegistered(CanonicalPath.root / 'unknown'), isFalse);
      expect(parser.toPatternPath(Uri.parse('/')), same(PatternPath.root));
      expect(
        parser.toPatternPath(Uri.parse('https://example.org/clubs/new/')),
        same(staticRoute),
      );
    });

    test(
      'built-in codecs and enum snapshots have explicit invalid results',
      () {
        expect(PathCodecs.string.decode(''), '');
        expect(PathCodecs.integer.decode('no'), isNull);
        expect(PathCodecs.doubleValue.decode('no'), isNull);
        expect(PathCodecs.boolean.decode('TRUE'), isNull);
        expect(PathCodecs.boolean.decode('true'), isTrue);
        expect(PathCodecs.boolean.encode(false), 'false');
        final values = Mode.values.toList();
        final codec = PathCodecs.enumByName(values);
        values.clear();
        expect(codec.decode('read'), Mode.read);
        expect(codec.encode(Mode.write), 'write');
        expect(codec.decode('invalid'), isNull);

        final positive = PathCodecs.integer.imap<int>(
          decode: (n) => n > 0 ? n : null,
          encode: (n) => n,
        );
        const positiveParam = PathParam<int>(
          name: 'n',
          codec: MappedPathCodec<int, int>(
            source: PathCodecs.integer,
            decode: _positiveInt,
            encode: _identityInt,
          ),
        );
        final positivePattern = PatternPath.root
            .literal('items')
            .param(positiveParam);
        final positiveParser = PatternPathParser([positivePattern]);
        expect(positiveParser.toCanonicalPath(Uri.parse('/items/0')), isNull);
        final parsed = positiveParser
            .toCanonicalPath(Uri.parse('/items/12'))!
            .match(positivePattern)!;
        expect(parsed.params, 12);
        expect(positive.decode('12'), 12);
        expect(positive.decode('0'), isNull);
      },
    );

    test('PathCodecs.enumByName supports structural equality across calls and '
        'nonEmptyString rejects empty strings', () {
      final enumA = PathCodecs.enumByName(Mode.values);
      final enumB = PathCodecs.enumByName(Mode.values);
      expect(enumA, enumB);
      expect(enumA.hashCode, enumB.hashCode);

      final p1 = PatternPath.root
          .literal('docs')
          .param(
            PathParam<Mode>(
              name: 'mode',
              codec: PathCodecs.enumByName(Mode.values),
            ),
          );
      final p2 = PatternPath.root
          .literal('docs')
          .param(
            PathParam<Mode>(
              name: 'mode',
              codec: PathCodecs.enumByName(Mode.values),
            ),
          );
      expect(p1, p2);
      expect(p1.hashCode, p2.hashCode);
      final parsed = PatternPathParser([
        p1,
      ]).toCanonicalPath(Uri.parse('/docs/write'))!.match(p2)!;
      expect(parsed.params, Mode.write);

      expect(PathCodecs.nonEmptyString.decode('ok'), 'ok');
      expect(PathCodecs.nonEmptyString.decode(''), isNull);
      expect(PathCodecs.nonEmptyString.encode('ok'), 'ok');
      expect(() => PathCodecs.nonEmptyString.encode(''), throwsArgumentError);
    });
  });
}
