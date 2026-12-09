import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

extension type const _ClubId(int value) {
  static _ClubId? tryParse(int raw) => raw > 0 ? _ClubId(raw) : null;
  static int unwrap(_ClubId id) => id.value;
}

void main() {
  const id = PathParam<int>(
    name: 'id',
    codec: PathCodecs.integer,
    metadata: 'identity',
  );
  const mode = QueryParam<String>(name: 'mode', codec: PathCodecs.string);
  const page = OptionalQueryParam<int>(name: 'page', codec: PathCodecs.integer);
  const extraPath = PathParam<String>(name: 'extra', codec: PathCodecs.string);
  const extraQuery = QueryParam<String>(
    name: 'extra',
    codec: PathCodecs.string,
  );
  final pattern = PatternPath.root / 'clubs' / id & mode & page;

  group('V-T-FP-PTH-001: DSL, const slots, and type-safe binding', () {
    test(
      'required values, optional omission, extra slots, and typed readers',
      () {
        const idValue = PathParamValue(id, 5);
        const modeValue = QuerySlotValue(mode, 'view');
        expect(idValue, id.withValue(5));
        expect(idValue.hashCode, id.withValue(5).hashCode);
        expect(modeValue, mode.withValue('view'));
        expect(modeValue.hashCode, mode.withValue('view').hashCode);

        final bound = pattern.toCanonical(
          path: [idValue, extraPath.withValue('ignored')],
          query: [modeValue, extraQuery.withValue('ignored')],
        );
        expect(bound.toString(), '/clubs/5?mode=view');
        expect(bound.pathOf(id), 5);
        expect(bound.queryOf(mode), 'view');
        expect(bound.queryOf(page), isNull);
        expect(bound.rawPathValue('id'), '5');
        expect(bound.rawQueryValue('mode'), 'view');
        expect(bound.rawPathValue('extra'), isNull);
        expect(bound.rawQueryValue('extra'), isNull);
        expect(bound.toPattern(), same(pattern));
        expect(bound.boundPattern, same(pattern));
        expect(id.metadata, 'identity');
        expect(
          pattern
              .toCanonical(
                path: [id.withValue(5)],
                query: [mode.withValue('view'), page.withValue(2)],
              )
              .queryOf(page),
          2,
        );
      },
    );

    test('missing, duplicate, and mismatched slots fail eagerly', () {
      const wrongTypedId = PathParam<String>(
        name: 'id',
        codec: PathCodecs.string,
      );
      const wrongTypedMode = QueryParam<int>(
        name: 'mode',
        codec: PathCodecs.integer,
      );

      expect(() => pattern.toCanonical(), throwsStateError);
      expect(
        () => pattern.toCanonical(path: [id.withValue(5)]),
        throwsStateError,
      );
      expect(
        () => pattern.toCanonical(
          path: [wrongTypedId.withValue('5')],
          query: [mode.withValue('view')],
        ),
        throwsStateError,
      );
      expect(
        () => pattern.toCanonical(
          path: [id.withValue(5)],
          query: [wrongTypedMode.withValue(2)],
        ),
        throwsStateError,
      );
      expect(
        () => pattern.toCanonical(
          path: [id.withValue(5), id.withValue(6)],
          query: [mode.withValue('view')],
        ),
        throwsArgumentError,
      );
      expect(
        () => pattern.toCanonical(
          path: [id.withValue(5)],
          query: [mode.withValue('a'), mode.withValue('b')],
        ),
        throwsArgumentError,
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
        () => (PatternPath.root / broken).toCanonical(
          path: [broken.withValue(1)],
        ),
        throwsStateError,
      );
    });

    test('MappedPathCodec and imap support const and chained derivation', () {
      const clubCodec = MappedPathCodec<int, _ClubId>(
        source: PathCodecs.integer,
        decode: _ClubId.tryParse,
        encode: _ClubId.unwrap,
      );
      const clubParam = PathParam<_ClubId>(name: 'clubId', codec: clubCodec);
      final chainedCodec = PathCodecs.integer.imap<_ClubId>(
        decode: _ClubId.tryParse,
        encode: _ClubId.unwrap,
      );

      expect(clubCodec.decode('42'), const _ClubId(42));
      expect(clubCodec.decode('0'), isNull);
      expect(clubCodec.decode('abc'), isNull);
      expect(clubCodec.encode(const _ClubId(42)), '42');
      expect(clubCodec, chainedCodec);
      expect(clubCodec.hashCode, chainedCodec.hashCode);

      final clubSchema = PatternPath.root / 'clubs' / clubParam;
      final canonical = clubSchema.toCanonical(
        path: [clubParam.withValue(const _ClubId(9))],
      );
      expect(canonical.toString(), '/clubs/9');
      expect(canonical.pathOf(clubParam), const _ClubId(9));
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
                  const PathParam<int>(
                    name: 'id',
                    codec: PathCodecs.integer,
                    metadata: 'identity',
                  ) &
              const QueryParam<String>(name: 'mode', codec: PathCodecs.string),
        );
        expect((a & page).toUri().toString(), '/clubs');
        expect(PatternPath.root.toString(), '/');
        expect(a.toString(), '/clubs');
        expect(pattern.toString(), '/clubs/:id?mode&page?');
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

    test('composition validates segments, aliases, and immutability', () {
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

      var assertsEnabled = false;
      assert(assertsEnabled = true);
      if (assertsEnabled) {
        expect(
          () => pattern.withAliases([PatternPath.root / 'legacy']),
          throwsA(isA<AssertionError>()),
        );
        const wrongId = PathParam<String>(name: 'id', codec: PathCodecs.string);
        expect(
          () => pattern.withAliases([PatternPath.root / 'legacy' / wrongId]),
          throwsA(isA<AssertionError>()),
        );
      }

      final aliases = [PatternPath.root / 'legacy' / id];
      final aliased = pattern.withAliases(aliases);
      aliases.clear();
      expect(aliased.aliases, hasLength(1));
      expect(() => aliased.aliases.clear(), throwsUnsupportedError);
      final bound = pattern.toCanonical(
        path: [id.withValue(1)],
        query: [mode.withValue('read')],
      );
      expect(() => bound.segments.clear(), throwsUnsupportedError);
      expect(() => bound.query.clear(), throwsUnsupportedError);
    });
  });

  group('V-T-FP-PTH-003: encoding and literal paths', () {
    test('reserved, Unicode, and percent values survive URI parsing', () {
      const text = PathParam<String>(name: 'text', codec: PathCodecs.string);
      const search = QueryParam<String>(
        name: 'search',
        codec: PathCodecs.string,
      );
      final schema = PatternPath.root / '문서' / text & search;
      final parser = PatternPathParser([schema]);
      const pathValue = 'a/b ?#%+ 한글';
      const queryValue = 'x=y&z +/%#? 한글';
      final original = schema.toCanonical(
        path: [text.withValue(pathValue)],
        query: [search.withValue(queryValue)],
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
