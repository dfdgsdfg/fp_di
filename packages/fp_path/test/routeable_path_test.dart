import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

void main() {
  final id = pathParam(
    name: 'id',
    codec: PathCodecs.integer,
    metadata: 'identity',
  );
  final mode = queryParam(name: 'mode', codec: PathCodecs.string);
  final page = optionalQueryParam(name: 'page', codec: PathCodecs.integer);
  final pattern = PatternPath.root / 'clubs' / id & mode & page;

  group('V-T-FP-PTH-001: DSL and eager binding', () {
    test(
      'required values, optional omission, extra keys, and typed readers',
      () {
        final bound = pattern.toCanonical(
          path: {'id': 5, 'ignored': 'value'},
          query: {'mode': 'view', 'ignored': 'value'},
        );
        expect(bound.toString(), '/clubs/5?mode=view');
        expect(bound.pathOf(id), 5);
        expect(bound.queryOf(mode), 'view');
        expect(bound.queryOf(page), isNull);
        expect(bound.rawPathValue('id'), '5');
        expect(bound.rawQueryValue('mode'), 'view');
        expect(bound.rawPathValue('ignored'), isNull);
        expect(bound.rawQueryValue('ignored'), isNull);
        expect(bound.toPattern(), same(pattern));
        expect(bound.boundPattern, same(pattern));
        expect(id.metadata, 'identity');
        expect(
          pattern
              .toCanonical(path: {'id': 5}, query: {'mode': 'view', 'page': 2})
              .queryOf(page),
          2,
        );
      },
    );

    test('missing and mistyped required slots fail eagerly', () {
      expect(() => pattern.toCanonical(), throwsStateError);
      expect(() => pattern.toCanonical(path: {'id': 5}), throwsStateError);
      expect(
        () => pattern.toCanonical(path: {'id': null}, query: {'mode': 'view'}),
        throwsStateError,
      );
      expect(
        () =>
            pattern.toCanonical(path: {'id': 'wrong'}, query: {'mode': 'view'}),
        throwsStateError,
      );
      expect(
        () => pattern.toCanonical(path: {'id': 5}, query: {'mode': 2}),
        throwsStateError,
      );
      expect(pattern.toUri, throwsStateError);
      expect((PatternPath.root / id).toUri, throwsStateError);
      expect((PatternPath.root & mode).toUri, throwsStateError);
      final broken = PathParam<int>(
        name: 'bad',
        codec: PathCodec(
          encode: (_) => throw FormatException('bad'),
          decode: int.tryParse,
        ),
      );
      expect(
        () => (PatternPath.root / broken).toCanonical(path: {'bad': 1}),
        throwsStateError,
      );
    });

    test(
      'static schemas bind and subtypes have strict structural equality',
      () {
        final a = PatternPath.root / 'clubs';
        final b = PatternPath.root / 'clubs';
        final canonical = a.toCanonical();
        expect(a, b);
        expect(a.hashCode, b.hashCode);
        expect(a == canonical, isFalse);
        expect(canonical == a, isFalse);
        expect(a.toUri().toString(), '/clubs');
        expect(canonical, b.toCanonical());
        expect(canonical.hashCode, b.toCanonical().hashCode);
        expect(
          PatternPath.root / id & mode,
          PatternPath.root /
                  pathParam<int>(
                    name: 'id',
                    codec: PathCodecs.integer,
                    metadata: 'identity',
                  ) &
              queryParam<String>(name: 'mode', codec: PathCodecs.string),
        );
        expect((a & page).toUri().toString(), '/clubs');
        final one = CanonicalPath.root / 'a';
        expect(
          one.withQuery('z', '1').withQuery('a', '2'),
          one.withQuery('a', '2').withQuery('z', '1'),
        );
        expect(
          one.withQuery('z', '1').withQuery('a', '2').hashCode,
          one.withQuery('a', '2').withQuery('z', '1').hashCode,
        );
        expect(
          one.withQuery('z', '1').withQuery('a', '2').toString(),
          '/a?a=2&z=1',
        );
      },
    );

    test('composition validates segments and keeps schemas immutable', () {
      expect(() => PatternPath.root / '', throwsArgumentError);
      expect(() => PatternPath.root / '  ', throwsArgumentError);
      expect(() => PatternPath.root / 'a/b', throwsArgumentError);
      expect(() => PatternPath.root / 7, throwsArgumentError);
      expect(() => PatternPath.root / id / id, throwsArgumentError);
      expect(() => PatternPath.root & mode & mode, throwsArgumentError);
      expect(() => CanonicalPath.root / 'a/b', throwsArgumentError);
      expect((PatternPath.root / ' clubs ').toUri().path, '/clubs');
      expect(PatternPath.root.segments, isEmpty);
      expect(PatternPath.root.querySlots, isEmpty);
      expect(() => pattern.segments.clear(), throwsUnsupportedError);
      expect(() => pattern.querySlots.clear(), throwsUnsupportedError);
      final aliases = [PatternPath.root / 'legacy'];
      final aliased = pattern.withAliases(aliases);
      aliases.clear();
      expect(aliased.aliases, hasLength(1));
      expect(() => aliased.aliases.clear(), throwsUnsupportedError);
      final bound = pattern.toCanonical(
        path: {'id': 1},
        query: {'mode': 'read'},
      );
      expect(() => bound.segments.clear(), throwsUnsupportedError);
      expect(() => bound.query.clear(), throwsUnsupportedError);
    });
  });

  group('V-T-FP-PTH-003: encoding and literal paths', () {
    test('reserved, Unicode, and percent values survive URI parsing', () {
      final text = pathParam(name: 'text', codec: PathCodecs.string);
      final search = queryParam(name: 'search', codec: PathCodecs.string);
      final schema = PatternPath.root / '문서' / text & search;
      final parser = PatternPathParser([schema]);
      const pathValue = 'a/b ?#%+ 한글';
      const queryValue = 'x=y&z +/%#? 한글';
      final original = schema.toCanonical(
        path: {'text': pathValue},
        query: {'search': queryValue},
      );
      expect(original.toString(), contains('%2F'));
      expect(original.toString(), contains('%25'));
      final parsed = parser.toCanonicalPath(Uri.parse(original.toString()))!;
      expect(parsed.pathOf(text), pathValue);
      expect(parsed.queryOf(search), queryValue);
      expect(parsed, original);
      expect(parsed.toString(), original.toString());
      expect(parsed.hasNamedParams, isTrue);
      expect(parsed.toPattern(), same(schema));
    });

    test(
      'literal fixtures and bound static schemas remain distinguishable',
      () {
        final literal = (CanonicalPath.root / 'clubs' / '5').withQuery(
          'x',
          'a b',
        );
        expect(literal.hasNamedParams, isFalse);
        expect(literal.boundPattern, isNull);
        expect(literal.pathOf(id), isNull);
        expect(literal.queryOf(mode), isNull);
        expect(literal.toPattern(), PatternPath.root / 'clubs' / '5');
        expect(
          (PatternPath.root / 'clubs').toCanonical().hasNamedParams,
          isTrue,
        );
        expect(CanonicalPath.root.toUri().toString(), '/');
        expect(PatternPath.root.toUri().toString(), '/');
      },
    );
  });
}
