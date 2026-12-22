import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

extension type const _ClubId(int value) {
  static _ClubId? tryParse(int raw) => raw > 0 ? _ClubId(raw) : null;
  static int unwrap(_ClubId id) => id.value;
}

typedef _ClubArgs = ({int id, String mode, int? page});

_ClubArgs _decodeClub((int, String, int?) raw) =>
    (id: raw.$1, mode: raw.$2, page: raw.$3);

(int, String, int?) _encodeClub(_ClubArgs args) =>
    (args.id, args.mode, args.page);

({int from, int to})? _decodeRange((int, int) raw) =>
    raw.$1 <= raw.$2 ? (from: raw.$1, to: raw.$2) : null;

(int, int) _encodeRange(({int from, int to}) range) => (range.from, range.to);

int? _positiveInt(int value) => value > 0 ? value : null;
int _identityInt(int value) => value;

void main() {
  const id = TaggedPathParam<int, String>(
    name: 'id',
    codec: PathCodecs.integer,
    metadata: 'identity',
  );
  const mode = QueryParam<String>(name: 'mode', codec: PathCodecs.string);
  const page = OptionalQueryParam<int>(name: 'page', codec: PathCodecs.integer);
  final pattern = PatternPath.root
      .literal('clubs')
      .param(id)
      .query(mode)
      .optionalQuery(page);

  group('V-T-FP-PTH-001: DSL, const slots, flat Records, and imap', () {
    test(
      'typed binding, optional null omission, params, and match narrowing',
      () {
        final CanonicalPath<(int, String, int?)> bound = pattern.toCanonical((
          5,
          'view',
          null,
        ));
        expect(bound.toString(), '/clubs/5?mode=view');
        expect(bound.params, (5, 'view', null));
        expect(bound.rawPathValue('id'), '5');
        expect(bound.rawQueryValue('mode'), 'view');
        expect(bound.rawQueryValue('page'), isNull);
        expect(bound.toPattern(), same(pattern));
        expect(bound.boundPattern, same(pattern));
        expect(id.metadata, 'identity');

        final AnyCanonicalPath erased = bound;
        final narrowed = erased.match(pattern);
        expect(narrowed, same(bound));
        expect(narrowed?.params.$1, 5);
        expect(narrowed?.params.$2, 'view');
        expect(narrowed?.params.$3, isNull);

        const wrongPattern = PathParam<String>(
          name: 'id',
          codec: PathCodecs.string,
        );
        expect(
          erased.match(PatternPath.root.literal('clubs').param(wrongPattern)),
          isNull,
        );

        final withPage = pattern.toCanonical((5, 'view', 2));
        expect(withPage.toString(), '/clubs/5?mode=view&page=2');
        expect(withPage.params, (5, 'view', 2));
      },
    );

    test('Tagged* metadata subtypes are const and preserve equality', () {
      const plainPath = PathParam<int>(name: 'id', codec: PathCodecs.integer);
      const taggedPathA = TaggedPathParam<int, String>(
        name: 'id',
        codec: PathCodecs.integer,
        metadata: 'identity',
      );
      const taggedPathB = TaggedPathParam<int, String>(
        name: 'id',
        codec: PathCodecs.integer,
        metadata: 'other',
      );
      const taggedQuery = TaggedQueryParam<String, int>(
        name: 'mode',
        codec: PathCodecs.string,
        metadata: 1,
      );
      const taggedOptional = TaggedOptionalQueryParam<int, bool>(
        name: 'page',
        codec: PathCodecs.integer,
        metadata: true,
      );

      expect(taggedPathA, id);
      expect(taggedPathA.hashCode, id.hashCode);
      expect(taggedPathA == taggedPathB, isFalse);
      expect(taggedPathA == plainPath, isFalse);
      expect(taggedQuery.metadata, 1);
      expect(taggedQuery.isRequired, isTrue);
      expect(taggedOptional.metadata, isTrue);
      expect(taggedOptional.isRequired, isFalse);

      final taggedRoute = PatternPath.root
          .param(taggedPathA)
          .query(taggedQuery)
          .optionalQuery(taggedOptional);
      final bound = taggedRoute.toCanonical((9, 'edit', null));
      expect(bound.params, (9, 'edit', null));
    });

    test('flat Record accumulation covers arities 0..8 and 9+ fallback', () {
      const p1 = PathParam<int>(name: 'p1', codec: PathCodecs.integer);
      const p2 = PathParam<String>(name: 'p2', codec: PathCodecs.string);
      const p3 = PathParam<bool>(name: 'p3', codec: PathCodecs.boolean);
      const p4 = PathParam<double>(name: 'p4', codec: PathCodecs.doubleValue);
      const q5 = QueryParam<int>(name: 'q5', codec: PathCodecs.integer);
      const q6 = OptionalQueryParam<String>(
        name: 'q6',
        codec: PathCodecs.string,
      );
      const q7 = QueryParam<bool>(name: 'q7', codec: PathCodecs.boolean);
      const q8 = OptionalQueryParam<int>(name: 'q8', codec: PathCodecs.integer);
      const q9 = QueryParam<String>(name: 'q9', codec: PathCodecs.string);

      final r0 = PatternPath.root / 'zero';
      final CanonicalPath<()> c0 = r0.toCanonical();
      expect(c0.params, ());
      expect(r0.toUri().toString(), '/zero');

      final PatternPath<int> r1 = PatternPath.root.param(p1);
      expect(r1.toCanonical(1).params, 1);

      final PatternPath<(int, String)> r2 = r1.param(p2);
      expect(r2.toCanonical((1, 'a')).params, (1, 'a'));

      final PatternPath<(int, String, bool)> r3 = r2.param(p3);
      expect(r3.toCanonical((1, 'a', true)).params, (1, 'a', true));

      final PatternPath<(int, String, bool, double)> r4 = r3.param(p4);
      expect(r4.toCanonical((1, 'a', true, 1.5)).params, (1, 'a', true, 1.5));

      final PatternPath<(int, String, bool, double, int)> r5 = r4.query(q5);
      expect(r5.toCanonical((1, 'a', true, 1.5, 5)).params, (
        1,
        'a',
        true,
        1.5,
        5,
      ));

      final PatternPath<(int, String, bool, double, int, String?)> r6 = r5
          .optionalQuery(q6);
      expect(r6.toCanonical((1, 'a', true, 1.5, 5, null)).params, (
        1,
        'a',
        true,
        1.5,
        5,
        null,
      ));

      final PatternPath<(int, String, bool, double, int, String?, bool)> r7 = r6
          .query(q7);
      expect(r7.toCanonical((1, 'a', true, 1.5, 5, 'six', false)).params, (
        1,
        'a',
        true,
        1.5,
        5,
        'six',
        false,
      ));

      final PatternPath<(int, String, bool, double, int, String?, bool, int?)>
      r8 = r7.optionalQuery(q8);
      final b8 = r8.toCanonical((1, 'a', true, 1.5, 5, null, false, 8));
      expect(b8.params, (1, 'a', true, 1.5, 5, null, false, 8));
      expect(r8.parseUri(b8.toUri()), b8);

      final PatternPath<
        ((int, String, bool, double, int, String?, bool, int?), String)
      >
      r9 = r8.query(q9);
      final b9 = r9.toCanonical((
        (1, 'a', true, 1.5, 5, null, false, 8),
        'nine',
      ));
      expect(b9.params.$2, 'nine');
      expect(r9.parseUri(b9.toUri()), b9);
    });

    test('PatternPath.imap and post-imap slot chaining work and validate', () {
      final projected = pattern.imap<_ClubArgs>(
        decode: _decodeClub,
        encode: _encodeClub,
      );
      final bound = projected.toCanonical((id: 7, mode: 'edit', page: 3));
      expect(bound.toString(), '/clubs/7?mode=edit&page=3');
      expect(bound.params, (id: 7, mode: 'edit', page: 3));
      expect(projected.parseUri(bound.toUri()), bound);

      // Post-imap chaining uses _Extend / _Append codecs without breaking ==.
      const extra = OptionalQueryParam<String>(
        name: 'extra',
        codec: PathCodecs.string,
      );
      final extended = projected.optionalQuery(extra);
      final boundExtended = extended.toCanonical((
        (id: 7, mode: 'edit', page: null),
        'ok',
      ));
      expect(extended.parseUri(boundExtended.toUri()), boundExtended);

      // Cross-slot invariant via partial imap rejects invalid URI decode.
      const from = QueryParam<int>(name: 'from', codec: PathCodecs.integer);
      const to = QueryParam<int>(name: 'to', codec: PathCodecs.integer);
      final rangePattern = (PatternPath.root / 'range')
          .query(from)
          .query(to)
          .imap<({int from, int to})>(
            decode: _decodeRange,
            encode: _encodeRange,
          );
      expect(rangePattern.parseUri(Uri.parse('/range?from=1&to=5'))?.params, (
        from: 1,
        to: 5,
      ));
      expect(rangePattern.parseUri(Uri.parse('/range?from=9&to=5')), isNull);
    });

    test(
      'MappedPathCodec and PathCodecAlgebra.imap support const derivation',
      () {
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

        final clubSchema = PatternPath.root.literal('clubs').param(clubParam);
        final canonical = clubSchema.toCanonical(const _ClubId(9));
        expect(canonical.toString(), '/clubs/9');
        expect(canonical.params, const _ClubId(9));
      },
    );

    test('aliases propagate downstream segments, slots, and imap', () {
      final pathOnly = PatternPath.root.literal('clubs').param(id).withAliases([
        PatternPath.root.literal('legacy').literal('club').param(id),
      ]);
      final full = pathOnly
          .literal('detail')
          .query(mode)
          .optionalQuery(page)
          .imap<_ClubArgs>(decode: _decodeClub, encode: _encodeClub);

      expect(full.aliases, hasLength(1));
      expect(
        full.aliases.single.toString(),
        '/legacy/club/:id/detail?mode&page?',
      );
      final parsed = full.parseUri(
        Uri.parse('/legacy/club/12/detail?mode=read&page=4'),
      )!;
      expect(parsed.boundPattern, same(full));
      expect(parsed.toString(), '/clubs/12/detail?mode=read&page=4');
      expect(parsed.params, (id: 12, mode: 'read', page: 4));

      // Post-imap chained pattern after unit imap preserves structural codecs.
      final mappedUnit = PatternPath.root
          .param(id)
          .imap<()>(decode: (n) => n > 0 ? () : null, encode: (_) => 1)
          .param(modeParam);
      expect(mappedUnit.parseUri(Uri.parse('/1/ok'))?.params, 'ok');
      expect(mappedUnit.parseUri(Uri.parse('/0/ok')), isNull);
    });

    test(
      'encode failures throw StateError and static schemas bind cleanly',
      () {
        final broken = PathParam<int>(
          name: 'bad',
          codec: PathCodec(
            encode: (_) => throw FormatException('bad'),
            decode: int.tryParse,
          ),
        );
        expect(
          () => PatternPath.root.param(broken).toCanonical(1),
          throwsStateError,
        );

        final throwingProjection = (PatternPath.root / 'x')
            .param(id)
            .imap<int>(
              decode: _positiveInt,
              encode: (_) => throw StateError('bad projection'),
            );
        expect(() => throwingProjection.toCanonical(1), throwsStateError);

        final a = PatternPath.root / 'clubs';
        final b = PatternPath.root / 'clubs';
        final canonical = a.toCanonical();
        expect(a, b);
        expect(a.hashCode, b.hashCode);
        final Object patternObj = a;
        final Object canonicalObj = canonical;
        expect(patternObj == canonicalObj, isFalse);
        expect(canonicalObj == patternObj, isFalse);
        expect(a.toUri().toString(), '/clubs');
        expect(canonical, b.toCanonical());
        expect(canonical.hashCode, b.toCanonical().hashCode);

        expect(
          PatternPath.root.param(id).query(mode),
          PatternPath.root
              .param(
                const TaggedPathParam<int, String>(
                  name: 'id',
                  codec: PathCodecs.integer,
                  metadata: 'identity',
                ),
              )
              .query(
                const QueryParam<String>(
                  name: 'mode',
                  codec: PathCodecs.string,
                ),
              ),
        );
        expect(
          (PatternPath.root / 'clubs')
              .optionalQuery(page)
              .toCanonical(null)
              .toUri()
              .toString(),
          '/clubs',
        );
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

    test(
      'composition validates segments, duplicate names, and immutability',
      () {
        expect(() => PatternPath.root / '', throwsArgumentError);
        expect(() => PatternPath.root / '  ', throwsArgumentError);
        expect(() => PatternPath.root / 'a/b', throwsArgumentError);
        expect(() => PatternPath.root.literal('a/b'), throwsArgumentError);
        expect(() => PatternPath.root.param(id).param(id), throwsArgumentError);
        expect(
          () => PatternPath.root.query(mode).query(mode),
          throwsArgumentError,
        );
        expect(
          () => PatternPath.root
              .query(mode)
              .optionalQuery(
                const OptionalQueryParam<String>(
                  name: 'mode',
                  codec: PathCodecs.string,
                ),
              ),
          throwsArgumentError,
        );
        expect(() => CanonicalPath.root / 'a/b', throwsArgumentError);
        expect((PatternPath.root / ' clubs ').toUri().path, '/clubs');
        expect(PatternPath.root.segments, isEmpty);
        expect(PatternPath.root.querySlots, isEmpty);
        expect(() => pattern.segments.clear(), throwsUnsupportedError);
        expect(() => pattern.querySlots.clear(), throwsUnsupportedError);

        final aliases = [
          PatternPath.root
              .literal('legacy')
              .param(id)
              .query(mode)
              .optionalQuery(page),
        ];
        final aliased = pattern.withAliases(aliases);
        aliases.clear();
        expect(aliased.aliases, hasLength(1));
        expect(() => aliased.aliases.clear(), throwsUnsupportedError);

        final bound = pattern.toCanonical((1, 'read', null));
        expect(() => bound.segments.clear(), throwsUnsupportedError);
        expect(() => bound.query.clear(), throwsUnsupportedError);

        // Static routes still respect structural equality across imap/types.
        final pInt = PatternPath.root.param(
          const PathParam<int>(name: 'x', codec: PathCodecs.integer),
        );
        final pAny = pInt.imap<Object?>(
          decode: _identityInt,
          encode: (v) => v as int,
        );
        expect(pInt == pAny, isFalse);
        expect(pAny == pInt, isFalse);
      },
    );
  });

  group('V-T-FP-PTH-003: encoding and literal paths', () {
    test('reserved, Unicode, and percent values survive URI parsing', () {
      const text = PathParam<String>(name: 'text', codec: PathCodecs.string);
      const search = QueryParam<String>(
        name: 'search',
        codec: PathCodecs.string,
      );
      final schema = PatternPath.root.literal('문서').param(text).query(search);
      final parser = PatternPathParser([schema]);
      const pathValue = 'a/b ?#%+ 한글';
      const queryValue = 'x=y&z +/%#? 한글';
      final original = schema.toCanonical((pathValue, queryValue));
      expect(original.toString(), contains('%2F'));
      expect(original.toString(), contains('%25'));
      final parsed = parser
          .toCanonicalPath(Uri.parse(original.toString()))!
          .match(schema)!;
      expect(parsed.params, (pathValue, queryValue));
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
        expect(literal.params, ());
        expect(literal.toPattern(), PatternPath.root / 'clubs' / '5');

        final boundStatic = (PatternPath.root / 'clubs').toCanonical();
        expect(boundStatic.hasNamedParams, isTrue);
        expect(boundStatic.boundPattern, PatternPath.root / 'clubs');
        // EmptyCanonicalPath mutations drop boundPattern to stay literal-only.
        final mutated = (boundStatic / '5').withQuery('k', 'v');
        expect(mutated.hasNamedParams, isFalse);
        expect(mutated.boundPattern, isNull);

        expect(CanonicalPath.root.toUri().toString(), '/');
        expect(PatternPath.root.toUri().toString(), '/');
      },
    );

    test('pathTemplate omits query slots, ParamSegment rejects empty values, '
        'and withAliases appends + flattens nested aliases', () {
      expect(PatternPath.root.pathTemplate, '/');
      expect(pattern.pathTemplate, '/clubs/:id');
      expect(pattern.toString(), '/clubs/:id?mode&page?');

      // Empty ParamSegment values are rejected cleanly at root or leaf.
      const slug = PathParam<String>(name: 'slug', codec: PathCodecs.string);
      final rootParam = PatternPath.root.param(slug);
      final itemParam = PatternPath.root.literal('items').param(slug);
      expect(() => rootParam.toCanonical(''), throwsStateError);
      expect(() => itemParam.toCanonical(''), throwsStateError);
      expect(itemParam.parseUri(Uri.parse('/items/')), isNull);
      expect(
        PatternPathParser([itemParam]).toCanonicalPath(Uri.parse('/items/')),
        isNull,
      );

      // Query parameters still accept empty strings when allowed by codec.
      const emptyOk = QueryParam<String>(name: 'q', codec: PathCodecs.string);
      final searchPattern = (PatternPath.root / 'search').query(emptyOk);
      final emptyQuery = searchPattern.toCanonical('');
      expect(searchPattern.parseUri(emptyQuery.toUri()), emptyQuery);

      // withAliases appends instead of overwriting and flattens nesting.
      final v1 = PatternPath.root.literal('v1').literal('item').param(id);
      final v2 = PatternPath.root
          .literal('v2')
          .literal('item')
          .param(id)
          .withAliases([v1]);
      final v3 = PatternPath.root.literal('v3').literal('item').param(id);
      final items = PatternPath.root
          .literal('items')
          .param(id)
          .withAliases([v2])
          .withAliases([v3]);
      final multiParser = PatternPathParser([items]);
      expect(
        multiParser
            .toCanonicalPath(Uri.parse('/v1/item/7'))!
            .match(items)!
            .params,
        7,
      );
      expect(
        multiParser
            .toCanonicalPath(Uri.parse('/v2/item/8'))!
            .match(items)!
            .params,
        8,
      );
      expect(
        multiParser
            .toCanonicalPath(Uri.parse('/v3/item/9'))!
            .match(items)!
            .params,
        9,
      );
      expect(items.parseUri(Uri.parse('/v1/item/7'))!.params, 7);
    });
  });
}

const modeParam = PathParam<String>(name: 'm', codec: PathCodecs.string);
