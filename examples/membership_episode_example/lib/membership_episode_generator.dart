import 'dart:async';

import 'package:membership_episode_example/membership_episode_vm.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Deliberately naive initial generator (Phase 0 of an Ephyra-style hunt):
/// - `init` always sets `canAccess: true` (starving `purchase` via guard!)
/// - `ext:MediaActivated` sends a hardcoded mismatched contentId `999`
///   (leaving `readyPlayerRequiresActivation` vacuous!)
/// - Sequential interleaving with 0% async errors (never hits catch paths!)
TemporalGenerator<MembershipEpisodeVM> buildShallowEpisodeGenerator({
  bool bugMissingTryFinallyOnPurchase = false,
  bool bugSkipGenerationGuardOnHop = false,
  bool bugPlayWithoutAccess = false,
}) => TemporalGenerator<MembershipEpisodeVM>(
  name: 'shallow_episode_generator',
  create: (_, fuzz) => MembershipEpisodeVM(
    initialContentId: 1,
    fuzz: fuzz,
    bugMissingTryFinallyOnPurchase: bugMissingTryFinallyOnPurchase,
    bugSkipGenerationGuardOnHop: bugSkipGenerationGuardOnHop,
    bugPlayWithoutAccess: bugPlayWithoutAccess,
  ),
  actions: [
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'init',
      weight: 4,
      guard: (vm) => !vm.isDisposed && !vm.state.isInitialized,
      run: (vm, ctx) {
        ctx.classify('init_accessible');
        unawaited(vm.init(canAccess: true, isPreview: false, hasScript: false));
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'purchase',
      weight: 2,
      guard: (vm) =>
          !vm.isDisposed &&
          !vm.isBusy &&
          vm.state.isInitialized &&
          !vm.state.canAccess,
      run: (vm, ctx) {
        ctx.classify('purchase_attempted');
        unawaited(vm.purchase());
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'ext:MediaActivated',
      weight: 2,
      guard: (vm) => !vm.isDisposed,
      run: (vm, ctx) {
        ctx.tag('mediaActivated.idMatch', 'miss');
        vm.onExternalEvent(const MediaActivatedExtEvent(999));
      },
    ),
  ],
  dispose: (vm) => vm.dispose(),
  interleaving: AsyncInterleavingMode.sequential,
  asyncErrorProbability: 0.0,
  defaultRuns: 40,
  defaultMaxSteps: 12,
);

/// Inductively rewritten generator after reading the shallow run's JSON
/// telemetry (guard-blocked `purchase`, vacuous
/// `readyPlayerRequiresActivation`, and uncovered `catch`/hop/script paths).
TemporalGenerator<MembershipEpisodeVM> buildGuidedEpisodeGenerator({
  bool bugMissingTryFinallyOnPurchase = false,
  bool bugSkipGenerationGuardOnHop = false,
  bool bugPlayWithoutAccess = false,
  List<String> requireTriggered = const [],
}) => TemporalGenerator<MembershipEpisodeVM>(
  name: 'guided_episode_generator',
  create: (_, fuzz) => MembershipEpisodeVM(
    initialContentId: 1,
    fuzz: fuzz,
    bugMissingTryFinallyOnPurchase: bugMissingTryFinallyOnPurchase,
    bugSkipGenerationGuardOnHop: bugSkipGenerationGuardOnHop,
    bugPlayWithoutAccess: bugPlayWithoutAccess,
  ),
  actions: [
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'init',
      weight: 3,
      guard: (vm) => !vm.isDisposed && !vm.state.isInitialized,
      run: (vm, ctx) {
        final canAccess = ctx.rng.nextBool();
        final isPreview = ctx.rng.nextBool();
        final hasScript = ctx.rng.nextBool();
        ctx.classify(canAccess ? 'init_accessible' : 'init_locked');
        unawaited(
          vm.init(
            canAccess: canAccess,
            isPreview: isPreview,
            hasScript: hasScript,
          ),
        );
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'retarget(in-place hop)',
      weight: 2,
      guard: (vm) => !vm.isDisposed,
      run: (vm, ctx) {
        final nextId = vm.state.contentId == 1 ? 2 : 1;
        if (vm.isBusy) ctx.classify('hop_while_busy');
        ctx.classify('in_place_hop');
        unawaited(
          vm.retarget(
            nextId,
            canAccess: ctx.rng.nextBool(),
            isPreview: ctx.rng.nextBool(),
            hasScript: ctx.rng.nextBool(),
          ),
        );
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'purchase',
      weight: 4,
      guard: (vm) =>
          !vm.isDisposed &&
          !vm.isBusy &&
          vm.state.isInitialized &&
          !vm.state.canAccess,
      run: (vm, ctx) {
        ctx.classify('purchase_attempted');
        unawaited(vm.purchase());
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'toggleScriptSheet',
      weight: 2,
      guard: (vm) => !vm.isDisposed && vm.state.hasScript,
      run: (vm, ctx) {
        ctx.classify('script_sheet_toggled');
        vm.toggleScriptSheet();
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'ext:MediaActivated',
      weight: 3,
      guard: (vm) => !vm.isDisposed,
      run: (vm, ctx) {
        final match = ctx.rng.nextInt(4) != 0;
        final id = match ? vm.state.contentId : 999;
        ctx.tag('mediaActivated.idMatch', match ? 'hit' : 'miss');
        if (match) ctx.classify('media_activated_matched');
        vm.onExternalEvent(MediaActivatedExtEvent(id));
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'ext:MediaDeactivated',
      weight: 2,
      guard: (vm) => !vm.isDisposed,
      run: (vm, ctx) {
        ctx.classify('media_deactivated');
        vm.onExternalEvent(const MediaDeactivatedExtEvent());
      },
    ),
    PbtAction<MembershipEpisodeVM>.guided(
      name: 'ext:AuthRequired',
      weight: 1,
      guard: (vm) => !vm.isDisposed,
      run: (vm, ctx) {
        ctx.classify('auth_required');
        vm.onExternalEvent(const AuthRequiredExtEvent());
      },
    ),
  ],
  dispose: (vm) => vm.dispose(),
  interleaving: AsyncInterleavingMode.mixed,
  asyncErrorProbability: 0.35,
  defaultRuns: 80,
  defaultMaxSteps: 20,
  requireTriggered: requireTriggered,
);
