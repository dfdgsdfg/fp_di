import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop/tooling.dart';
import 'package:temporal_prop_flutter/models.dart';

void main() {
  group('Flutter pure-Dart models in temporal_prop_flutter/models.dart', () {
    test('ElementTreeLifecycleModel passes safety and liveness under both '
        'profiles', () {
      for (final profile in ElementProfile.values) {
        final model = ComposedSystem.compose(
          name: 'Element_${profile.name}',
          modules: [ElementTreeLifecycleModel(profile: profile)],
        );
        final result = const ModelChecker().verify(model);
        expect(
          result.passed,
          isTrue,
          reason: '${model.name}: ${result.formatReport()}',
        );
        expect(result.truncated, isFalse);
      }
    });

    test('ElementTreeLifecycleModel catches negative controls', () {
      final deactivateUse = ComposedSystem.compose(
        name: 'ElementUseAfterDeactivate',
        modules: [ElementTreeLifecycleModel()],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyUseWhileDeactivated',
            guard: (cs) =>
                cs.stateOf<ElementTreeState>('element').phase ==
                ElementLifecyclePhase.deactivated,
            step: (cs) => cs.withModule(
              'element',
              cs.stateOf<ElementTreeState>('element').recordUse(),
            ),
          ),
        ],
      );
      final r1 = const ModelChecker().verify(deactivateUse);
      expect(r1.passed, isFalse);
      expect(r1.violatedProperty, 'element.noUseAfterDeactivate');

      final dupSub = ComposedSystem.compose(
        name: 'ElementDupDepSub',
        modules: [
          ElementTreeLifecycleModel(
            profile: ElementProfile.reparentAndInherited,
          ),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyResubscribeInDidChangeDeps',
            guard: (cs) =>
                cs.stateOf<ElementTreeState>('element').phase ==
                ElementLifecyclePhase.active,
            step: (cs) => cs.withModule(
              'element',
              cs
                  .stateOf<ElementTreeState>('element')
                  .recordDependencySubscribe(deduplicate: false),
            ),
          ),
        ],
      );
      final r2 = const ModelChecker().verify(dupSub);
      expect(r2.passed, isFalse);
      expect(r2.violatedProperty, 'element.noDuplicateDependencySubscription');
    });

    test('FlutterFrameSchedulerModel passes safety and liveness under both '
        'profiles', () {
      for (final profile in SchedulerProfile.values) {
        final model = ComposedSystem.compose(
          name: 'Scheduler_${profile.name}',
          modules: [FlutterFrameSchedulerModel(profile: profile)],
        );
        final result = const ModelChecker().verify(model);
        expect(
          result.passed,
          isTrue,
          reason: '${model.name}: ${result.formatReport()}',
        );
        expect(result.truncated, isFalse);
      }
    });

    test('FlutterFrameSchedulerModel catches persistent setState and leaked '
        'Ticker', () {
      final persistentSetState = ComposedSystem.compose(
        name: 'SchedulerPersistentSetState',
        modules: [FlutterFrameSchedulerModel()],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggySetStateDuringBuild',
            guard: (cs) =>
                cs.stateOf<FlutterFrameSchedulerState>('scheduler').phase ==
                FrameSchedulerPhase.persistentCallbacks,
            step: (cs) => cs.withModule(
              'scheduler',
              cs
                  .stateOf<FlutterFrameSchedulerState>('scheduler')
                  .recordSetState(),
            ),
          ),
        ],
      );
      final r1 = const ModelChecker().verify(persistentSetState);
      expect(r1.passed, isFalse);
      expect(r1.violatedProperty, 'scheduler.noSetStateInPersistentCallbacks');

      final leakedTicker = ComposedSystem.compose(
        name: 'SchedulerLeakedTicker',
        modules: [
          FlutterFrameSchedulerModel(profile: SchedulerProfile.withTickers),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyDisposeWithoutStoppingTicker',
            guard: (cs) {
              final s = cs.stateOf<FlutterFrameSchedulerState>('scheduler');
              return !s.hostDisposed && s.tickerPhase == TickerPhase.active;
            },
            step: (cs) => cs.withModule(
              'scheduler',
              cs
                  .stateOf<FlutterFrameSchedulerState>('scheduler')
                  .copyWith(hostDisposed: true),
            ),
          ),
        ],
      );
      final r2 = const ModelChecker().verify(leakedTicker);
      expect(r2.passed, isFalse);
      expect(r2.violatedProperty, 'scheduler.noLeakedTickerOnDispose');
    });

    test('GesturePointerFocusModel passes safety and liveness under both '
        'profiles', () {
      for (final profile in InputProfile.values) {
        final model = ComposedSystem.compose(
          name: 'Input_${profile.name}',
          modules: [GesturePointerFocusModel(profile: profile)],
        );
        final result = const ModelChecker().verify(model);
        expect(
          result.passed,
          isTrue,
          reason: '${model.name}: ${result.formatReport()}',
        );
        expect(result.truncated, isFalse);
      }
    });

    test('GesturePointerFocusModel catches missing pointer cancel and post-'
        'dispose focus request', () {
      final missingCancel = ComposedSystem.compose(
        name: 'InputMissingCancel',
        modules: [GesturePointerFocusModel()],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyCoverWithoutCancel',
            guard: (cs) {
              final s = cs.stateOf<GesturePointerFocusState>('input');
              return !s.routeCovered &&
                  s.pointerPhase != PointerLifecyclePhase.idle;
            },
            step: (cs) => cs.withModule(
              'input',
              cs
                  .stateOf<GesturePointerFocusState>('input')
                  .recordRouteCover(emitCancel: false),
            ),
          ),
        ],
      );
      final r1 = const ModelChecker().verify(missingCancel);
      expect(r1.passed, isFalse);
      expect(r1.violatedProperty, 'input.noMissingPointerCancelOnCover');

      final focusAfterDispose = ComposedSystem.compose(
        name: 'InputFocusAfterDispose',
        modules: [
          GesturePointerFocusModel(profile: InputProfile.pointerAndFocus),
        ],
        syncActions: [
          ModelAction<ComposedState>.deterministic(
            name: 'buggyRequestFocusAfterDispose',
            guard: (cs) =>
                cs.stateOf<GesturePointerFocusState>('input').focusDisposed,
            step: (cs) => cs.withModule(
              'input',
              cs
                  .stateOf<GesturePointerFocusState>('input')
                  .recordFocusRequest(),
            ),
          ),
        ],
      );
      final r2 = const ModelChecker().verify(focusAfterDispose);
      expect(r2.passed, isFalse);
      expect(r2.violatedProperty, 'input.noFocusRequestAfterDispose');
    });

    test('composes FlutterWidgetModel alongside FlutterFrameSchedulerModel and '
        'exports temporalPropFlutterPack', () {
      final composed = ComposedSystem.compose(
        name: 'FlutterWidgetAndScheduler',
        modules: [
          FlutterWidgetModel(profile: WidgetProfile.mountDispose),
          FlutterFrameSchedulerModel(profile: SchedulerProfile.withTickers),
        ],
      );
      expect(const ModelChecker().verify(composed).passed, isTrue);

      final decoded =
          jsonDecode(temporalPackToJson(temporalPropFlutterPack))
              as Map<String, Object?>;
      expect(decoded['id'], 'temporal_prop_flutter.models');
      expect(decoded['targetPackage'], 'flutter');
      final modules = decoded['modules']! as List<Object?>;
      expect(modules, hasLength(4));

      final mermaid = temporalPacksToMermaid(const [temporalPropFlutterPack]);
      expect(mermaid, contains('temporal_prop_flutter.models'));
      expect(mermaid, contains('element'));
      expect(mermaid, contains('scheduler'));
      expect(mermaid, contains('input'));
    });
  });
}
