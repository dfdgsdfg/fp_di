import 'package:fp_path/fp_path.dart';
import 'package:test/test.dart';

void main() {
  group('RouteablePath.identityKey', () {
    test('separates PatternPath root namespace from CanonicalPath.root', () {
      expect(CanonicalPath.root.identityKey, IdentityKey.root);
      expect(
        PatternPath.root.identityKey,
        const TypedIdentityKey<PatternPath<Object?>>(),
      );
      expect(
        PatternPath.root.identityKey,
        isNot(equals(CanonicalPath.root.identityKey)),
      );
    });

    test('preserves free-monoid structure and prefix stripping', () {
      final base = CanonicalPath.root / 'users';
      final detail = base / '42';
      final filtered = detail.withQuery('tab', 'posts');

      expect(
        detail.identityKey,
        const ValueIdentityKey<String>('users') /
            const ValueIdentityKey<String>('42'),
      );
      expect(detail.identityKey.hasPrefix(base.identityKey), isTrue);
      expect(
        detail.identityKey.stripPrefix(base.identityKey),
        const ValueIdentityKey<String>('42'),
      );
      expect(filtered.identityKey.hasPrefix(detail.identityKey), isTrue);
      expect(
        filtered.identityKey.stripPrefix(detail.identityKey),
        const ValueIdentityKey<(String, String)>(('tab', 'posts')),
      );
    });

    test('normalizes query order independently of insertion order', () {
      final first = (CanonicalPath.root / 'search')
          .withQuery('b', '2')
          .withQuery('a', '1');
      final second = (CanonicalPath.root / 'search')
          .withQuery('a', '1')
          .withQuery('b', '2');

      expect(first.identityKey, second.identityKey);
      expect(identical(first.identityKey, first.identityKey), isTrue);

      const qA = QueryParam<String>(name: 'a', codec: PathCodecs.string);
      const qB = QueryParam<String>(name: 'b', codec: PathCodecs.string);
      final p1 = (PatternPath.root / 'search').query(qB).query(qA);
      final p2 = (PatternPath.root / 'search').query(qA).query(qB);
      expect(p1.identityKey, p2.identityKey);
      expect(p1.identityKey.hashCode, p2.identityKey.hashCode);
      expect(identical(p1.identityKey, p1.identityKey), isTrue);
    });

    test(
      'separates patterns, typed params, segments, and query entries cleanly',
      () {
        const idInt = PathParam<int>(name: 'id', codec: PathCodecs.integer);
        const idString = PathParam<String>(
          name: 'id',
          codec: PathCodecs.string,
        );
        final patternInt = PatternPath.root.literal('users').param(idInt);
        final patternString = PatternPath.root.literal('users').param(idString);
        final literalOnly = CanonicalPath.root / 'users';
        final patternLiteral = PatternPath.root / 'users';
        final queryAsSegment = CanonicalPath.root / 'a';
        final queryAsEntry = CanonicalPath.root.withQuery('a', '');

        expect(
          patternInt.identityKey,
          isNot(equals(patternString.identityKey)),
        );
        expect(
          literalOnly.identityKey,
          isNot(equals(patternLiteral.identityKey)),
        );
        expect(
          queryAsSegment.identityKey,
          isNot(equals(queryAsEntry.identityKey)),
        );
        expect(
          patternInt.identityKey.hasPrefix(
            (PatternPath.root / 'users').identityKey,
          ),
          isTrue,
        );
      },
    );
  });
}
