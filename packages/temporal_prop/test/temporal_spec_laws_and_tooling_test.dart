import 'dart:convert';

import 'package:temporal_prop/packs.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop/tooling.dart';
import 'package:test/test.dart';

typedef _Spec = TemporalSpec<int, String, String, void, void>;

void main() {
  group('Algebraic TemporalSpec bridge and tooling integration', () {
    test(
      'ModelChecker verifies contramap + prefixed + when specs end-to-end',
      () {
        final reusableCounter =
            _Spec.invariant(
              'nonNegative',
              holds: (s) => !s.hasState || s.state! >= 0,
            ) +
            _Spec.leadsTo(
              'busySettles',
              trigger: (s) => s.status.isBusy,
              target: (s) => s.status.isIdle,
            );

        final appSpec = reusableCounter
            .contramapState<({bool active, int count, bool busy})>(
              (m) => m.count,
            )
            .prefixed('counter.')
            .when((s) => s.state?.active ?? false, label: 'active');

        TemporalSnapshot<
          ({bool active, int count, bool busy}),
          String,
          String,
          void,
          void
        >
        projectModel(
          ({bool active, int count, bool busy}) s, {
          ({bool active, int count, bool busy})? prevState,
          String? actionName,
        }) => TemporalSnapshot(
          stepIndex: prevState == null ? 0 : 1,
          kind: prevState == null
              ? TemporalStepKind.create
              : TemporalStepKind.transition,
          prevState: prevState,
          state: s,
          hasState: true,
          event: actionName,
          status: s.busy
              ? TemporalTransitionStatus.busy
              : TemporalTransitionStatus.idle,
        );

        final passingModel =
            TemporalModel<({bool active, int count, bool busy})>(
              name: 'PassingApp',
              initialStates: const [(active: false, count: -1, busy: false)],
              actions: [
                ModelAction.deterministic(
                  name: 'Activate',
                  guard: (s) => !s.active,
                  step: (s) => (active: true, count: 0, busy: true),
                ),
                ModelAction.deterministic(
                  name: 'Settle',
                  guard: (s) => s.busy,
                  step: (s) =>
                      (active: s.active, count: s.count + 1, busy: false),
                ),
              ],
              fairness: [FairnessConstraint.weakFair('Settle')],
            ).withSpec(appSpec, project: projectModel);

        final passRes = const ModelChecker().verify(passingModel);
        expect(passRes.passed, isTrue, reason: passRes.formatReport());

        final failingModel =
            TemporalModel<({bool active, int count, bool busy})>(
              name: 'FailingApp',
              initialStates: const [(active: true, count: 0, busy: false)],
              actions: [
                ModelAction.deterministic(
                  name: 'Corrupt',
                  guard: (s) => s.count >= 0,
                  step: (_) => (active: true, count: -2, busy: false),
                ),
              ],
            ).withSpec(appSpec, project: projectModel);

        final failRes = const ModelChecker().verify(failingModel);
        expect(failRes.passed, isFalse);
        expect(failRes.violatedProperty, 'counter.nonNegative');
      },
    );

    test('tooling exports composed, prefixed, and guarded specs cleanly', () {
      final spec =
          (_Spec.invariant(
                    'nonNeg',
                    holds: (s) => !s.hasState || s.state! >= 0,
                  ) +
                  _Spec.eventually('done', (s) => s.state == 10))
              .contramapState<({int count})>((s) => s.count, debugLabel: 'Sub')
              .prefixed('sub.')
              .when((s) => s.hasState, label: 'hasState');

      final summary = inspectTemporalSpec(spec);
      expect(summary['label'], 'sub.Sub');
      expect(summary['propertyCount'], 2);

      final mermaid = temporalSpecToMermaid(spec);
      expect(mermaid, contains('sub.nonNeg'));
      expect(mermaid, contains('sub.done'));
      expect(mermaid, contains('hasState'));
    });
  });

  group('package:temporal_prop/tooling.dart inspection without running VM', () {
    test('exports TemporalSpec to JSON and Mermaid', () {
      final spec = _Spec.all([
        _Spec.invariant(
          'nonNegative',
          holds: (x) => !x.hasState || x.state! >= 0,
        ),
        _Spec.leadsTo(
          'busyResolves',
          trigger: (x) => x.status.isBusy,
          target: (x) => x.status.isIdle,
          allowDispose: true,
        ),
      ], debugLabel: 'CounterSpec');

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
