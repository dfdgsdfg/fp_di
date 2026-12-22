// Strongly-typed URL schemas, Tagged* metadata, flat Records, .imap, and
// alias parsing.
//
//   dart run packages/fp_path/example/basic.dart
import 'package:fp_path/fp_path.dart';

extension type const ClubId(int value) {
  static ClubId? tryParse(int raw) => raw > 0 ? ClubId(raw) : null;
  static int unwrap(ClubId id) => id.value;
}

enum ViewMode { read, edit }

typedef ClubArgs = ({ClubId clubId, ViewMode mode, int? page});

const clubId = TaggedPathParam<ClubId, String>(
  name: 'clubId',
  codec: MappedPathCodec<int, ClubId>(
    source: PathCodecs.integer,
    decode: ClubId.tryParse,
    encode: ClubId.unwrap,
  ),
  metadata: 'analytics:club_id',
);

final viewMode = QueryParam<ViewMode>(
  name: 'mode',
  codec: PathCodecs.enumByName(ViewMode.values),
);

const pageQuery = OptionalQueryParam<int>(
  name: 'page',
  codec: PathCodecs.integer,
);

ClubArgs _toClubArgs((ClubId, ViewMode, int?) raw) =>
    (clubId: raw.$1, mode: raw.$2, page: raw.$3);

(ClubId, ViewMode, int?) _fromClubArgs(ClubArgs args) =>
    (args.clubId, args.mode, args.page);

void main() {
  final clubPattern = PatternPath.root
      .literal('clubs')
      .param(clubId)
      .withAliases([
        PatternPath.root.literal('legacy').literal('club').param(clubId),
      ])
      .query(viewMode)
      .optionalQuery(pageQuery)
      .imap<ClubArgs>(decode: _toClubArgs, encode: _fromClubArgs);

  print('template: $clubPattern (${clubId.metadata})');

  final CanonicalPath<ClubArgs> bound = clubPattern.toCanonical((
    clubId: const ClubId(42),
    mode: ViewMode.edit,
    page: 2,
  ));
  print('canonical: $bound');
  final clubsPrefix = (CanonicalPath.root / 'clubs').identityKey;
  print(
    'identityKey: ${bound.identityKey} '
    '(under /clubs: ${bound.identityKey.hasPrefix(clubsPrefix)}, '
    'suffix: ${bound.identityKey.stripPrefix(clubsPrefix)})',
  );

  final direct = clubPattern.parseUri(Uri.parse('/clubs/42?mode=read'))!;
  print('direct parse -> ${direct.params}');

  final parser = PatternPathParser([clubPattern]);
  final parsed = parser
      .toCanonicalPath(Uri.parse('/legacy/club/42?mode=read'))!
      .match(clubPattern)!;
  print(
    'parsed alias -> $parsed, '
    'clubId=${parsed.params.clubId}, '
    'mode=${parsed.params.mode}, '
    'page=${parsed.params.page}',
  );
}
