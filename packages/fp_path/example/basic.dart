// Typed URL schemas, const MappedPathCodec, .withValue, and alias parsing.
//
//   dart run packages/fp_path/example/basic.dart
import 'package:fp_path/fp_path.dart';

extension type const ClubId(int value) {
  static ClubId? tryParse(int raw) => raw > 0 ? ClubId(raw) : null;
  static int unwrap(ClubId id) => id.value;
}

enum ViewMode { read, edit }

const clubId = PathParam<ClubId>(
  name: 'clubId',
  codec: MappedPathCodec<int, ClubId>(
    source: PathCodecs.integer,
    decode: ClubId.tryParse,
    encode: ClubId.unwrap,
  ),
);

final viewMode = QueryParam<ViewMode>(
  name: 'mode',
  codec: PathCodecs.enumByName(ViewMode.values),
);

const pageQuery = OptionalQueryParam<int>(
  name: 'page',
  codec: PathCodecs.integer,
);

void main() {
  final clubPattern =
      (PatternPath.root / 'clubs' / clubId & viewMode & pageQuery).withAliases([
        PatternPath.root / 'legacy' / 'club' / clubId,
      ]);

  print('template: $clubPattern');

  final bound = clubPattern.toCanonical(
    path: [clubId.withValue(const ClubId(42))],
    query: [viewMode.withValue(ViewMode.edit), pageQuery.withValue(2)],
  );
  print('canonical: $bound');

  final parser = PatternPathParser([clubPattern]);
  final parsed = parser.toCanonicalPath(
    Uri.parse('/legacy/club/42?mode=read'),
  )!;
  print(
    'parsed alias -> ${parsed.toString()}, '
    'clubId=${parsed.pathOf(clubId)}, '
    'mode=${parsed.queryOf(viewMode)}',
  );
}
