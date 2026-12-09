import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

enum Mode { read, write }

void main() {
  final id = PathParam(name: 'id', codec: PathCodecs.integer);
  final mode = QueryParam(
    name: 'mode',
    codec: PathCodecs.enumByName(Mode.values),
  );
  final enabled = OptionalQueryParam(
    name: 'enabled',
    codec: PathCodecs.boolean,
  );
  final score = OptionalQueryParam(
    name: 'score',
    codec: PathCodecs.doubleValue,
  );
  final primary = (PatternPath.root / 'clubs' / id & mode & enabled & score)
      .withAliases([PatternPath.root / 'legacy' / id]);
  final static = PatternPath.root / 'clubs' / 'new';
  final parser = PatternPathParser([primary, static, PatternPath.root]);

  group('V-T-FP-PTH-002: parser and codecs', () {
    test('decodes typed slots and drops undeclared query values', () {
      final result = parser.toCanonicalPath(
        Uri.parse('/clubs/42?mode=write&enabled=false&score=1.5&extra=ignored'),
      )!;
      expect(result.boundPattern, same(primary));
      expect(result.pathOf(id), 42);
      expect(result.queryOf(mode), Mode.write);
      expect(result.queryOf(enabled), isFalse);
      expect(result.queryOf(score), 1.5);
      expect(result.rawQueryValue('extra'), isNull);
      expect(parser.toPatternPath(result.toUri()), same(primary));
    });

    test('aliases emit the primary URL and preserve typed bindings', () {
      final result = parser.toCanonicalPath(Uri.parse('/legacy/7?mode=read'))!;
      expect(result.boundPattern, same(primary));
      expect(result.toPattern(), same(primary));
      expect(result.pathOf(id), 7);
      expect(result.queryOf(mode), Mode.read);
      expect(result.toString(), '/clubs/7?mode=read');
      expect(parser.toCanonicalPath(result.toUri()), result);
    });

    test(
      'static routes precede dynamic siblings regardless of registration order',
      () {
        final name = PathParam(name: 'name', codec: PathCodecs.string);
        final dynamic = PatternPath.root / 'clubs' / name;
        for (final list in [
          [dynamic, static],
          [static, dynamic],
        ]) {
          expect(
            PatternPathParser(list).toPatternPath(Uri.parse('/clubs/new')),
            same(static),
          );
        }
        final deeper = PatternPath.root / 'clubs' / name / 'edit';
        final literal = PatternPath.root / 'clubs' / 'new' / name;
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
      }
      final throwing = PathParam<int>(
        name: 'value',
        codec: PathCodec(encode: (v) => '$v', decode: (s) => int.parse(s)),
      );
      final custom = PatternPathParser([PatternPath.root / throwing]);
      expect(custom.toCanonicalPath(Uri.parse('/wrong')), isNull);
    });

    test('rejects duplicate normalized primary and alias templates', () {
      final other = PathParam(name: 'other', codec: PathCodecs.string);
      expect(() => PatternPathParser([static, static]), throwsArgumentError);
      expect(
        () => PatternPathParser([primary, PatternPath.root / 'clubs' / other]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([primary, PatternPath.root / 'legacy' / other]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          static.withAliases([static]),
        ]),
        throwsArgumentError,
      );
      expect(
        () => PatternPathParser([
          static.withAliases([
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
          primary.toCanonical(
            path: [id.withValue(1)],
            query: [mode.withValue(Mode.read)],
          ),
        ),
        isTrue,
      );
      expect(parser.isRegistered(CanonicalPath.root / 'clubs' / 'new'), isTrue);
      expect(parser.isRegistered(PatternPath.root / 'unknown'), isFalse);
      expect(parser.isRegistered(CanonicalPath.root / 'unknown'), isFalse);
      expect(parser.toPatternPath(Uri.parse('/')), same(PatternPath.root));
      expect(
        parser.toPatternPath(Uri.parse('https://example.org/clubs/new/')),
        same(static),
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
        final positivePattern = PatternPath.root / 'items' / positiveParam;
        final positiveParser = PatternPathParser([positivePattern]);
        expect(positiveParser.toCanonicalPath(Uri.parse('/items/0')), isNull);
        final parsed = positiveParser.toCanonicalPath(Uri.parse('/items/12'))!;
        expect(parsed.pathOf(positiveParam), 12);
        expect(positive.decode('12'), 12);
        expect(positive.decode('0'), isNull);
      },
    );
  });
}

int? _positiveInt(int value) => value > 0 ? value : null;
int _identityInt(int value) => value;
