import 'package:temporal_prop/temporal_prop.dart';

/// Abstraction profile for [ElementTreeLifecycleModel].
enum ElementProfile {
  /// Mount, rebuild, dirty marking, deactivate, and unmount only.
  mountUnmount,

  /// Adds `GlobalKey` `activate` reparenting and `InheritedWidget` updates.
  reparentAndInherited,
}

/// Lifecycle phase of a Flutter `Element` in the widget tree.
enum ElementLifecyclePhase {
  /// Element is not yet mounted into the tree.
  unmounted,

  /// Element is active and participating in builds.
  active,

  /// Element is temporarily deactivated (eligible for `activate` or unmount).
  deactivated,

  /// Element has been unmounted and permanently disposed.
  disposed,
}

/// Immutable state of a Flutter `Element` lifecycle and dependency tracking.
final class ElementTreeState {
  /// Current `Element` lifecycle phase.
  final ElementLifecyclePhase phase;

  /// Whether this element is marked dirty for rebuild.
  final bool dirty;

  /// Monotonic version of an upstream `InheritedWidget` dependency.
  final int dependencyVersion;

  /// Dependency version currently subscribed by this element.
  final int subscribedVersion;

  /// Number of active dependency/stream subscriptions held by this element.
  final int activeDependencySubscriptions;

  /// Safety latch tripped if state mutation occurs while deactivated.
  final bool usedAfterDeactivate;

  /// Creates an immutable [ElementTreeState].
  const ElementTreeState({
    this.phase = ElementLifecyclePhase.unmounted,
    this.dirty = false,
    this.dependencyVersion = 1,
    this.subscribedVersion = 0,
    this.activeDependencySubscriptions = 0,
    this.usedAfterDeactivate = false,
  });

  /// Returns a copy of this state with the given fields replaced.
  ElementTreeState copyWith({
    ElementLifecyclePhase? phase,
    bool? dirty,
    int? dependencyVersion,
    int? subscribedVersion,
    int? activeDependencySubscriptions,
    bool? usedAfterDeactivate,
  }) => ElementTreeState(
    phase: phase ?? this.phase,
    dirty: dirty ?? this.dirty,
    dependencyVersion: dependencyVersion ?? this.dependencyVersion,
    subscribedVersion: subscribedVersion ?? this.subscribedVersion,
    activeDependencySubscriptions:
        activeDependencySubscriptions ?? this.activeDependencySubscriptions,
    usedAfterDeactivate: usedAfterDeactivate ?? this.usedAfterDeactivate,
  );

  /// Records a dependency subscription attempt (deduplicated when [deduplicate]
  /// is `true`).
  ElementTreeState recordDependencySubscribe({bool deduplicate = true}) {
    if (deduplicate && activeDependencySubscriptions > 0) {
      return copyWith(subscribedVersion: dependencyVersion);
    }
    return copyWith(
      subscribedVersion: dependencyVersion,
      activeDependencySubscriptions: activeDependencySubscriptions + 1,
    );
  }

  /// Records a state update or build use, latching [usedAfterDeactivate] if
  /// not active.
  ElementTreeState recordUse() => copyWith(
    usedAfterDeactivate:
        usedAfterDeactivate || phase != ElementLifecyclePhase.active,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ElementTreeState &&
          phase == other.phase &&
          dirty == other.dirty &&
          dependencyVersion == other.dependencyVersion &&
          subscribedVersion == other.subscribedVersion &&
          activeDependencySubscriptions ==
              other.activeDependencySubscriptions &&
          usedAfterDeactivate == other.usedAfterDeactivate;

  @override
  int get hashCode => Object.hash(
    phase,
    dirty,
    dependencyVersion,
    subscribedVersion,
    activeDependencySubscriptions,
    usedAfterDeactivate,
  );

  @override
  String toString() =>
      'Element(${phase.name}, dirty=$dirty, depV=$dependencyVersion, '
      'subV=$subscribedVersion, subs=$activeDependencySubscriptions'
      '${usedAfterDeactivate ? ', USE_AFTER_DEACTIVATE!' : ''})';
}

/// Tier 2 model of Flutter `Element` tree mount, `didChangeDependencies`,
/// `deactivate`/`activate` reparenting, and `unmount` lifecycles.
final class ElementTreeLifecycleModel extends TemporalModule<ElementTreeState> {
  @override
  final String name;

  /// Abstraction level controlling reparenting and inherited dependency steps.
  final ElementProfile profile;

  /// Maximum dependency version increments explored in
  /// [ElementProfile.reparentAndInherited].
  final int maxDependencyVersion;

  /// Creates an [ElementTreeLifecycleModel].
  ElementTreeLifecycleModel({
    this.name = 'element',
    this.profile = ElementProfile.mountUnmount,
    this.maxDependencyVersion = 2,
  }) : assert(maxDependencyVersion >= 1);

  @override
  Iterable<ElementTreeState> initialStates() => const [
    ElementTreeState(
      phase: ElementLifecyclePhase.active,
      dirty: true,
      dependencyVersion: 1,
      subscribedVersion: 1,
      activeDependencySubscriptions: 1,
    ),
  ];

  @override
  List<ModelAction<ElementTreeState>> get actions => [
    ModelAction<ElementTreeState>.deterministic(
      name: 'rebuild',
      guard: (s) => s.phase == ElementLifecyclePhase.active && s.dirty,
      step: (s) =>
          s.copyWith(dirty: false, subscribedVersion: s.dependencyVersion),
    ),
    ModelAction<ElementTreeState>.deterministic(
      name: 'markNeedsBuild',
      guard: (s) => s.phase == ElementLifecyclePhase.active && !s.dirty,
      step: (s) => s.copyWith(dirty: true),
    ),
    ModelAction<ElementTreeState>.deterministic(
      name: 'deactivate',
      guard: (s) => s.phase == ElementLifecyclePhase.active,
      step: (s) =>
          s.copyWith(phase: ElementLifecyclePhase.deactivated, dirty: false),
    ),
    if (profile == ElementProfile.reparentAndInherited) ...[
      ModelAction<ElementTreeState>.deterministic(
        name: 'activate',
        guard: (s) => s.phase == ElementLifecyclePhase.deactivated,
        step: (s) =>
            s.copyWith(phase: ElementLifecyclePhase.active, dirty: true),
      ),
      ModelAction<ElementTreeState>.deterministic(
        name: 'inheritedChanged',
        guard: (s) =>
            s.phase == ElementLifecyclePhase.active &&
            s.dependencyVersion < maxDependencyVersion,
        step: (s) =>
            s.copyWith(dependencyVersion: s.dependencyVersion + 1, dirty: true),
      ),
    ],
    ModelAction<ElementTreeState>.deterministic(
      name: 'unmount',
      guard: (s) =>
          s.phase == ElementLifecyclePhase.active ||
          s.phase == ElementLifecyclePhase.deactivated,
      step: (s) => s.copyWith(
        phase: ElementLifecyclePhase.disposed,
        dirty: false,
        activeDependencySubscriptions: 0,
      ),
    ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('rebuild'),
  ];

  @override
  List<AlwaysProperty<ElementTreeState>> get invariants => [
    TemporalProperty.always(
      'noUseAfterDeactivate',
      prop<ElementTreeState>(
        (s) => !s.usedAfterDeactivate,
        label: '!usedAfterDeactivate',
      ),
    ),
    TemporalProperty.always(
      'noDuplicateDependencySubscription',
      prop<ElementTreeState>(
        (s) => s.activeDependencySubscriptions <= 1,
        label: 'activeDependencySubscriptions <= 1',
      ),
    ),
    TemporalProperty.always(
      'noSubscriptionLeakOnDispose',
      prop<ElementTreeState>(
        (s) =>
            s.phase != ElementLifecyclePhase.disposed ||
            s.activeDependencySubscriptions == 0,
        label: 'disposed => activeDependencySubscriptions == 0',
      ),
    ),
  ];

  @override
  List<TemporalProperty<ElementTreeState>> get liveness => [
    TemporalProperty.leadsTo(
      'dirtyElementRebuilds',
      prop<ElementTreeState>(
        (s) => s.phase == ElementLifecyclePhase.active && s.dirty,
        label: 'active && dirty',
      ),
      prop<ElementTreeState>((s) => !s.dirty, label: '!dirty'),
    ),
  ];
}
