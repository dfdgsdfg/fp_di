import 'dart:math';

import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/gen.dart';
import 'package:test/test.dart';

void main() {
  group('path cost', () {
    const bound = Duration(seconds: 1);

    test('parser.gen_40_routes_2000_mixed_lookups within 1 s', () {
      const routeCount = 40;
      const iterations = 2000;
      final rng = Random(0xF0FA01);

      final slugGen = Gen.slug(minLength: 2, maxLength: 10);
      final idGen = Gen.integer(min: 1, max: 100000);
      final uuidGen = Gen.uuid();
      final uriGen = Gen.uri();

      const idParam = PathParam<int>(name: 'id', codec: PathCodecs.integer);
      const slugParam = PathParam<String>(
        name: 'slug',
        codec: PathCodecs.string,
      );
      const queryParam = OptionalQueryParam<String>(
        name: 'q',
        codec: PathCodecs.string,
      );

      final routes = <PatternPath<Object?>>[];
      final bindFns = <CanonicalPath<Object?> Function(int idx)>[];
      for (var i = 0; i < routeCount; i++) {
        final prefix = '${slugGen.generate(rng, size: 24).value}-$i';
        final base = PatternPath.root.literal(prefix);
        switch (i % 3) {
          case 0:
            final route = base.param(idParam);
            routes.add(route);
            bindFns.add(
              (_) => route.toCanonical(idGen.generate(rng, size: 48).value),
            );
          case 1:
            final route = base
                .param(slugParam)
                .optionalQuery(queryParam)
                .withAliases([
                  PatternPath.root
                      .literal('alt-$i')
                      .param(slugParam)
                      .optionalQuery(queryParam),
                ]);
            routes.add(route);
            bindFns.add(
              (idx) => route.toCanonical((
                uuidGen.generate(rng, size: 32).value,
                idx.isEven ? slugGen.generate(rng, size: 24).value : null,
              )),
            );
          default:
            final route = base.param(slugParam).param(idParam);
            routes.add(route);
            bindFns.add(
              (_) => route.toCanonical((
                slugGen.generate(rng, size: 24).value,
                idGen.generate(rng, size: 48).value,
              )),
            );
        }
      }
      final parser = PatternPathParser(routes);

      final validBindings = List<CanonicalPath<Object?>>.generate(
        256,
        (idx) => bindFns[idx % routeCount](idx),
        growable: false,
      );

      final missUris = List<Uri>.generate(64, (_) {
        final u = uriGen.generate(rng, size: 32).value;
        return Uri(
          pathSegments: ['unknown', ...u.pathSegments],
          queryParameters: u.hasQuery ? u.queryParameters : null,
        );
      }, growable: false);

      for (var i = 0; i < 200; i++) {
        if ((i & 7) == 0) {
          parser.toCanonicalPath(missUris[(i >> 3) & 63]);
        } else {
          parser.toCanonicalPath(validBindings[i & 255].toUri());
        }
      }

      var matched = 0;
      var missed = 0;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        if ((i & 7) == 0) {
          if (parser.toCanonicalPath(missUris[(i >> 3) & 63]) == null) {
            missed++;
          }
        } else {
          final boundPath = validBindings[i & 255];
          if (parser.toCanonicalPath(boundPath.toUri()) == boundPath) {
            matched++;
          }
        }
      }
      sw.stop();

      print(
        'parser.gen_40_routes_2000_mixed_lookups: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(matched + missed, iterations);
      expect(sw.elapsed, lessThan(bound));
    });

    test('codec.gen_imap_depth_4_10000_roundtrips within 1 s', () {
      const iterations = 10000;
      final rng = Random(0xF0FA02);
      final pairGen = Gen.combine2(
        Gen.integer(min: -50000, max: 50000),
        Gen.slug(minLength: 1, maxLength: 16),
      );
      final samples = List<(int, String)>.generate(
        256,
        (_) => pairGen.generate(rng, size: 48).value,
        growable: false,
      );

      var intCodec = PathCodecs.integer;
      var strCodec = PathCodecs.string;
      for (var d = 0; d < 4; d++) {
        intCodec = intCodec.imap<int>(decode: (v) => v, encode: (v) => v);
        strCodec = strCodec.imap<String>(decode: (s) => s, encode: (s) => s);
      }

      for (var i = 0; i < 200; i++) {
        final sample = samples[i & 255];
        intCodec.decode(intCodec.encode(sample.$1));
        strCodec.decode(strCodec.encode(sample.$2));
      }

      var verified = 0;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        final sample = samples[i & 255];
        if (intCodec.decode(intCodec.encode(sample.$1)) == sample.$1 &&
            strCodec.decode(strCodec.encode(sample.$2)) == sample.$2) {
          verified++;
        }
      }
      sw.stop();

      print(
        'codec.gen_imap_depth_4_10000_roundtrips: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(verified, iterations);
      expect(sw.elapsed, lessThan(bound));
    });
  });
}
