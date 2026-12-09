import 'dart:convert';

import 'package:temporal_prop/packs.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop/tooling.dart';
import 'package:test/test.dart';

typedef _Spec = TemporalSpec<int, String, String, void, void>;

void main() {
  group('TemporalSpec algebraic laws (fp_di-style first-class values)', () {
    final specA = _Spec.build((s) {
      s.invariant('nonNegative', holds: (x) => !x.hasState || x.state! >= 0);
    }, debugLabel: 'A');

    final specB = _Spec.build((s) {
      s.transition('monotonic', (prev, next, _) => next >= prev);
    }, debugLabel: 'B');

    final specC = _Spec.build((s) {
      s.leadsTo(
        'busyResolves',
        trigger: (x) => x.status.isBusy,
        target: (x) => x.status.isIdle,
      );
    }, debugLabel: 'C');

    test('identity: empty + A == A and A + empty == A', () {
      const empty = _Spec.empty();
      expect((empty + specA).propertyNames, specA.propertyNames);
      expect((specA + empty).propertyNames, specA.propertyNames);
    });

    test('associativity: (A + B) + C == A + (B + C)', () {
      final left = (specA + specB) + specC;
      final right = specA + (specB + specC);
      expect(
        left.properties.map((p) => p.name).toList(),
        right.properties.map((p) => p.name).toList(),
      );
    });

    test('rejects duplicate property names early on +', () {
      expect(() => specA + specA, throwsArgumentError);
    });

    test('without removes properties while preserving order', () {
      final combined = specA + specB + specC;
      final edited = combined.without({'monotonic'});
      expect(edited.properties.map((p) => p.name).toList(), [
        'nonNegative',
        'busyResolves',
      ]);
    });

    test(
      'overriddenBy replaces existing property in-place and rejects unknown',
      () {
        final combined = specA + specB + specC;
        final strongerA = _Spec.build((s) {
          s.invariant(
            'nonNegative',
            holds: (x) => !x.hasState || x.state! >= 1,
          );
        });

        final replaced = combined.overriddenBy(strongerA);
        expect(replaced.properties.map((p) => p.name).toList(), [
          'nonNegative',
          'monotonic',
          'busyResolves',
        ]);

        final unknownOverride = _Spec.build((s) {
          s.invariant('typoName', holds: (_) => true);
        });
        expect(
          () => combined.overriddenBy(unknownOverride),
          throwsArgumentError,
        );
      },
    );
  });

  group('package:temporal_prop/tooling.dart inspection without running VM', () {
    test('exports TemporalSpec to JSON and Mermaid', () {
      final spec = _Spec.build((s) {
        s.invariant('nonNegative', holds: (x) => !x.hasState || x.state! >= 0);
        s.leadsTo(
          'busyResolves',
          trigger: (x) => x.status.isBusy,
          target: (x) => x.status.isIdle,
          allowDispose: true,
        );
      }, debugLabel: 'CounterSpec');

      final jsonStr = temporalSpecToJson(spec);
      final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect(parsed['label'], 'CounterSpec');
      expect(parsed['propertyCount'], 2);

      final mermaid = temporalSpecToMermaid(spec);
      expect(mermaid, contains('flowchart TD'));
      expect(mermaid, contains('CounterSpec'));
      expect(mermaid, contains('busyResolves'));
    });

    test(
      'exports TemporalModel reachable graph to Mermaid stateDiagram-v2',
      () {
        final model = TemporalModel<String>(
          name: 'SimpleToggle',
          initialStates: const ['off'],
          actions: [
            ModelAction.deterministic(
              name: 'turnOn',
              guard: (s) => s == 'off',
              step: (_) => 'on',
            ),
            ModelAction.deterministic(
              name: 'turnOff',
              guard: (s) => s == 'on',
              step: (_) => 'off',
            ),
          ],
        );

        final diagram = temporalModelToMermaid(model);
        expect(diagram, contains('stateDiagram-v2'));
        expect(diagram, contains('[*] --> S0'));
        expect(diagram, contains('turnOn'));
        expect(diagram, contains('turnOff'));
      },
    );

    test(
      'exports TemporalPackDescriptor metadata to JSON and Mermaid catalog',
      () {
        const packs = [
          temporalPropStdlibPack,
          temporalPropNetworkPack,
          temporalPropMediaPack,
        ];

        final inspected = inspectTemporalPack(temporalPropStdlibPack);
        expect(inspected['id'], 'temporal_prop.stdlib');
        expect(inspected['tier'], 'coreStdlib');

        final decoded =
            jsonDecode(temporalPackToJson(temporalPropNetworkPack))
                as Map<String, Object?>;
        expect(decoded['id'], 'temporal_prop.network');
        expect(decoded['targetPackage'], 'http_cache_protocol');
        final modules = decoded['modules']! as List<Object?>;
        expect(modules, hasLength(1));

        final catalogMermaid = temporalPacksToMermaid(packs);
        expect(catalogMermaid, contains('flowchart LR'));
        expect(catalogMermaid, contains('temporal_prop.stdlib (coreStdlib)'));
        expect(
          catalogMermaid,
          contains('temporal_prop.network (externalPack)'),
        );
        expect(catalogMermaid, contains('temporal_prop.media (externalPack)'));
        expect(catalogMermaid, contains('stream'));
      },
    );
  });
}
