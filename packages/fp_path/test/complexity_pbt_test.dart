import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

void main() {
  group('Track 2 fp_path deterministic complexity PBT', () {
    test('static prefix pruning prevents non-matching route codec decodes', () {
      final specGen = Gen.integer(min: 3, max: 10).flatMap((routeCount) {
        return Gen.combine4(
          Gen.list<String>(
            Gen.slug(minLength: 2, maxLength: 12),
            minLength: routeCount,
            maxLength: routeCount,
          ).where((prefixes) => prefixes.toSet().length == routeCount),
          Gen.integer(min: 0, max: routeCount - 1),
          Gen.integer(min: -10000, max: 10000),
          Gen.slug(minLength: 1, maxLength: 10),
        );
      });

      forAll(
        specGen,
        (spec) {
          final prefixes = spec.$1;
          final targetIndex = spec.$2;
          final paramVal = spec.$3;
          final missSegment = 'miss_${spec.$4}';
          final decodeCounts = List<int>.filled(prefixes.length, 0);

          final routes = <PatternPath<int>>[
            for (var i = 0; i < prefixes.length; i++)
              PatternPath.root
                  .literal(prefixes[i])
                  .param(
                    PathParam<int>(
                      name: 'id_$i',
                      codec: MappedPathCodec<int, int>(
                        source: PathCodecs.integer,
                        decode: (raw) {
                          decodeCounts[i]++;
                          return raw;
                        },
                        encode: (v) => v,
                      ),
                    ),
                  ),
          ];
          final parser = PatternPathParser(routes);

          final validUri = routes[targetIndex].toCanonical(paramVal).toUri();
          final matched = parser.toCanonicalPath(validUri);
          expect(matched, isNotNull);
          expect(matched!.boundPattern, same(routes[targetIndex]));
          expect(decodeCounts[targetIndex], 1);
          for (var i = 0; i < decodeCounts.length; i++) {
            if (i != targetIndex) {
              expect(decodeCounts[i], 0);
            }
          }

          // Unmatched prefix performs zero codec decodes across all routes.
          decodeCounts.fillRange(0, decodeCounts.length, 0);
          final missUri = Uri(pathSegments: [missSegment, '$paramVal']);
          expect(parser.toCanonicalPath(missUri), isNull);
          for (final c in decodeCounts) {
            expect(c, 0);
          }
        },
        runs: 150,
        seed: 0xFA001,
      );
    });

    test(
      'imap codec chain invokes each encoder and decoder strictly once per op',
      () {
        final chainGen = Gen.combine3(
          Gen.integer(min: 1, max: 6),
          Gen.integer(min: -50000, max: 50000),
          Gen.slug(minLength: 1, maxLength: 16),
        );

        forAll(
          chainGen,
          (input) {
            final depth = input.$1;
            final intVal = input.$2;
            final slugVal = input.$3;

            var intEncodeCalls = 0;
            var intDecodeCalls = 0;
            PathCodec<int> intCodec = PathCodecs.integer;
            for (var i = 0; i < depth; i++) {
              intCodec = intCodec.imap<int>(
                decode: (v) {
                  intDecodeCalls++;
                  return v;
                },
                encode: (v) {
                  intEncodeCalls++;
                  return v;
                },
              );
            }

            final encodedInt = intCodec.encode(intVal);
            expect(intEncodeCalls, depth);
            expect(intCodec.decode(encodedInt), intVal);
            expect(intDecodeCalls, depth);

            var strEncodeCalls = 0;
            var strDecodeCalls = 0;
            PathCodec<String> strCodec = PathCodecs.string;
            for (var i = 0; i < depth; i++) {
              strCodec = strCodec.imap<String>(
                decode: (s) {
                  strDecodeCalls++;
                  return s;
                },
                encode: (s) {
                  strEncodeCalls++;
                  return s;
                },
              );
            }

            final encodedStr = strCodec.encode(slugVal);
            expect(strEncodeCalls, depth);
            expect(strCodec.decode(encodedStr), slugVal);
            expect(strDecodeCalls, depth);
          },
          runs: 150,
          seed: 0xFA002,
        );
      },
    );
  });
}
