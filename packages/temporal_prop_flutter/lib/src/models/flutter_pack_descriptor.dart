import 'package:temporal_prop/temporal_prop.dart';

/// Descriptor for the Tier 2 Flutter temporal model pack bundled in
/// `package:temporal_prop_flutter/models.dart`.
const TemporalPackDescriptor temporalPropFlutterPack = TemporalPackDescriptor(
  id: 'temporal_prop_flutter.models',
  targetPackage: 'flutter',
  targetVersionConstraint: '>=3.38.1',
  tier: TemporalModuleTier.externalPack,
  modules: [
    TemporalModuleDescriptor(
      moduleName: 'widget',
      stateTypeName: 'FlutterWidgetState',
      profiles: ['mountDispose', 'frameAndApp'],
      invariantNames: ['noSyncEmitDuringBuild', 'noUpdateAfterDispose'],
    ),
    TemporalModuleDescriptor(
      moduleName: 'element',
      stateTypeName: 'ElementTreeState',
      profiles: ['mountUnmount', 'reparentAndInherited'],
      invariantNames: [
        'noUseAfterDeactivate',
        'noDuplicateDependencySubscription',
        'noSubscriptionLeakOnDispose',
      ],
      livenessNames: ['dirtyElementRebuilds'],
    ),
    TemporalModuleDescriptor(
      moduleName: 'scheduler',
      stateTypeName: 'FlutterFrameSchedulerState',
      profiles: ['framePhases', 'withTickers'],
      invariantNames: [
        'noSetStateInPersistentCallbacks',
        'noLeakedTickerOnDispose',
        'tickerMutedWhilePausedOrCovered',
      ],
      livenessNames: ['frameCompletesToIdle'],
    ),
    TemporalModuleDescriptor(
      moduleName: 'input',
      stateTypeName: 'GesturePointerFocusState',
      profiles: ['pointerLifecycle', 'pointerAndFocus'],
      invariantNames: [
        'noMissingPointerCancelOnCover',
        'noFocusRequestAfterDispose',
        'noActivePointerWhileCovered',
      ],
      livenessNames: ['activePointerTerminates'],
    ),
  ],
);
