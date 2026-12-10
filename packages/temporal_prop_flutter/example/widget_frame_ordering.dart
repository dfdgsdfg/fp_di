import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/models.dart';

void main() {
  final suite = const ModelChecker().verifySuite<ComposedState>(
    'FlutterOrderingSuite',
    [
      ModelScenario.pass(
        name: 'ElementReparentAndInheritedPass',
        buildModel: () => ComposedSystem.compose(
          name: 'ElementLifecycle',
          modules: [
            ElementTreeLifecycleModel(
              profile: ElementProfile.reparentAndInherited,
            ),
          ],
        ),
      ),
      ModelScenario.negative(
        name: 'ElementUseAfterDeactivateBug',
        buildModel: () => ComposedSystem.compose(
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
        ),
        expectation: ModelExpectation.violatesInvariant(
          'element.noUseAfterDeactivate',
        ),
      ),
      ModelScenario.pass(
        name: 'FrameSchedulerWithTickersPass',
        buildModel: () => ComposedSystem.compose(
          name: 'FrameScheduler',
          modules: [
            FlutterFrameSchedulerModel(profile: SchedulerProfile.withTickers),
          ],
        ),
      ),
      ModelScenario.negative(
        name: 'FrameSetStateDuringBuildBug',
        buildModel: () => ComposedSystem.compose(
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
        ),
        expectation: ModelExpectation.violatesInvariant(
          'scheduler.noSetStateInPersistentCallbacks',
        ),
      ),
      ModelScenario.pass(
        name: 'GesturePointerAndFocusPass',
        buildModel: () => ComposedSystem.compose(
          name: 'GesturePointerFocus',
          modules: [
            GesturePointerFocusModel(profile: InputProfile.pointerAndFocus),
          ],
        ),
      ),
      ModelScenario.negative(
        name: 'GestureMissingCancelOnCoverBug',
        buildModel: () => ComposedSystem.compose(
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
        ),
        expectation: ModelExpectation.violatesInvariant(
          'input.noMissingPointerCancelOnCover',
        ),
      ),
    ],
  );
  suite.assertAllMatched();
  print(suite.formatSummary().trimRight());
  for (final outcome in suite.outcomes) {
    if (!outcome.result.passed) {
      print('Shortest counterexample for ${outcome.scenarioName}:');
      for (final step in outcome.result.counterexample) {
        print('  $step');
      }
    }
  }
}
