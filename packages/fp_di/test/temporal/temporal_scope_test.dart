import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop/tooling.dart';
import 'package:test/test.dart';

const _authKey = TypedIdentityKey<String>.named('auth');
const _countKey = TypedIdentityKey<int>.named('count');
const _repoKey = TypedIdentityKey<String>.named('repo');

final class _HostWithSpec implements DiTemporalSpecifiable {
  const _HostWithSpec(this.temporalSpec);

  @override
  final DiTemporalSpec? temporalSpec;
}

final class _ScopePbtHarness {
  _ScopePbtHarness(this.scope, {required this.holdOpen});

  final TemporalScope scope;
  DisposeHold? hold;
  bool holdOpen;
  bool initialized = false;
  bool disposed = false;
}

final class _ThrowingSubscribeScope extends ScopeBase {
  _ThrowingSubscribeScope(super.delegate);

  @override
  void addListener(void Function() listener) {
    throw DisposedScopeError();
  }
}

void main() {
  group('V-T-DI-TMP-003 TemporalScope lifecycle & zero-cost wrap', () {
    test('wrap returns raw delegate without invoking spec when disabled', () {
      final previous = TemporalRegistry.enabled;
      TemporalRegistry.enabled = false;
      try {
        final raw = Scope();
        var calls = 0;
        final wrapped = TemporalScope.wrap(
          raw,
          spec: () {
            calls++;
            return DiTemporalSpecs.lifecycle();
          },
        );
        expect(identical(wrapped, raw), isTrue);
        expect(calls, 0);
      } finally {
        TemporalRegistry.enabled = previous;
      }
    });

    test(
      'wrap attaches TemporalScope inside active TemporalTestZone',
      () async {
        final violations = await TemporalTestZone.capture(() async {
          final wrapped = TemporalScope.wrap(
            Scope(
              module: Module(
                components: [Component.value(value: 'ok', key: _authKey)],
              ),
            ),
            spec: DiTemporalSpecs.lifecycle,
            name: 'wrappedRoot',
          );
          expect(wrapped, isA<TemporalScope>());
          await wrapped.initialize();
          expect(wrapped.get<String>(key: _authKey), 'ok');
          await wrapped.dispose();
        });
        expect(violations, isEmpty);
      },
    );

    test('attachHost handles null and non-null specs', () async {
      final raw = Scope();
      expect(TemporalScope.attachHost(const _HostWithSpec(null), raw), isNull);
      await TemporalTestZone.capture(() async {
        final attached = TemporalScope.attachHost(
          _HostWithSpec(DiTemporalSpecs.lifecycle()),
          raw,
        );
        expect(attached, isNotNull);
        await attached!.initialize();
        await attached.dispose();
      });
    });

    test(
      'records init failure, holds, childSpec, and indirect disposal',
      () async {
        // 1. Failing initialize records ScopeInitializeFailed & onFailure.
        final managed = await TemporalTestZone.runManaged<void>(() async {
          final failing = TemporalScope(
            Scope(
              module: Module(
                components: [
                  Component<int>(
                    key: _countKey,
                    dependency: Dependency<int>(
                      create: () async => throw StateError('init failed'),
                    ),
                  ),
                ],
              ),
            ),
            spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 5),
          );
          await expectLater(
            failing.initialize(),
            throwsA(isA<ActivationException>()),
          );
          expect(
            failing.monitor.trace.any((s) => s.event is ScopeInitializeFailed),
            isTrue,
          );
          expect(failing.monitor.trace.any((s) => s.hasFailure), isTrue);
          await failing.dispose();
        });
        expect(managed.session.violations, isEmpty);

        // 2. Idempotent hold counts, waiting dispose, childSpec dispose.
        TemporalScope? observedChild;
        final violations = await TemporalTestZone.capture(() async {
          final parent = TemporalScope(
            Scope(
              module: Module(
                components: [Component.value(value: 'root', key: _authKey)],
              ),
            ),
            spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
            childSpec: (_) =>
                DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
          );
          await parent.initialize();
          final child = parent.child(
            module: Module(
              components: [
                Component<String>(
                  key: _repoKey,
                  dependency: Dependency.require<String>(key: _authKey),
                ),
              ],
            ),
          );
          expect(child, isA<TemporalScope>());
          observedChild = child as TemporalScope;
          await observedChild!.initialize();

          final hold = parent.disposeHold(debugLabel: 'sheet');
          final disposeFuture = parent.dispose();
          // Close idempotently while parent waits on hold; last close records
          // openHoldCount == 0 before ScopeDisposed.
          hold.close();
          hold.close();
          await disposeFuture;

          expect(parent.isDisposed, isTrue);
          expect(observedChild!.isDisposed, isTrue);
          expect(
            observedChild!.monitor.trace.any((s) => s.event is ScopeDisposed),
            isTrue,
          );
          parent.checkQuiescence();
          observedChild!.checkQuiescence();
        });
        expect(violations, isEmpty);
      },
    );

    test('explicit dispose preserves DisposeException and records onFailure '
        'before onDispose', () async {
      // Case A: with onTemporalViolation -> violation routed, DisposeException
      // rethrown.
      final seenViolations = <String>[];
      final badDispose = TemporalScope(
        Scope(
          module: Module(
            components: [
              Component<int>(
                key: _countKey,
                dependency: Dependency<int>(
                  create: () async => 1,
                  dispose: (_) => throw StateError('dispose boom'),
                ),
              ),
            ],
          ),
        ),
        spec: DiTemporalSpecs.all([
          DiTemporalSpecs.never(
            'failOnDisposeEvent',
            (s) => s.event is ScopeDisposed,
          ),
        ]),
        onTemporalViolation: (v, _) => seenViolations.add(v.propertyName),
      );
      await badDispose.initialize();
      await expectLater(badDispose.dispose(), throwsA(isA<DisposeException>()));
      expect(seenViolations, ['failOnDisposeEvent']);
      expect(badDispose.monitor.trace.any((s) => s.hasFailure), isTrue);

      // Case B: without onTemporalViolation -> violation routed to Zone error
      // handler, DisposeException still preserved!
      final zoneErrors = <Object>[];
      await runZonedGuarded(() async {
        final badNoHandler = TemporalScope(
          Scope(
            module: Module(
              components: [
                Component<int>(
                  key: _countKey,
                  dependency: Dependency<int>(
                    create: () async => 1,
                    dispose: (_) => throw StateError('dispose boom 2'),
                  ),
                ),
              ],
            ),
          ),
          spec: DiTemporalSpecs.never(
            'failOnDisposeEvent',
            (s) => s.event is ScopeDisposed,
          ),
        );
        await badNoHandler.initialize();
        await expectLater(
          badNoHandler.dispose(),
          throwsA(isA<DisposeException>()),
        );
      }, (error, _) => zoneErrors.add(error));
      expect(zoneErrors.single, isA<TemporalViolation>());
    });

    test(
      'unwinds monitor and timers on onCreate or addListener failure',
      () async {
        final specTimer = DiTemporalSpecs.scopeEventuallyDisposed(
          within: const Duration(milliseconds: 25),
        );
        final subscribeManaged = await TemporalTestZone.runManaged<void>(
          () async {
            expect(
              () => TemporalScope(
                _ThrowingSubscribeScope(Scope()),
                spec: specTimer,
              ),
              throwsA(isA<DisposedScopeError>()),
            );
            await Future<void>.delayed(const Duration(milliseconds: 45));
          },
        );
        expect(subscribeManaged.session.violations, isEmpty);

        final immediateViolationSpec = DiTemporalSpecs.never(
          'cannotStartDeclared',
          (s) => s.state?.phase == ScopePhase.declared,
        );
        final createManaged = await TemporalTestZone.runManaged<void>(() async {
          expect(
            () => TemporalScope(
              Scope(),
              spec: immediateViolationSpec + specTimer,
            ),
            throwsA(isA<TemporalViolation>()),
          );
          await Future<void>.delayed(const Duration(milliseconds: 45));
        }, throwOnViolation: true);
        // Exactly the initial onCreate violation; specTimer never fired.
        expect(createManaged.session.violations, hasLength(1));
      },
    );
  });

  group('V-T-DI-TMP-004 TemporalViolation isolation in listeners & errors', () {
    test(
      'listener violation never triggers DiListenerException or detaches',
      () async {
        final scopeErrors = <DiException>[];
        final routed = <String>[];
        final raw = Scope(
          module: Module(
            components: [Component.value(value: 'v', key: _authKey)],
          ),
        );
        final errorSub = raw.errors.listen(scopeErrors.add);
        final temporal = TemporalScope(
          raw,
          spec: DiTemporalSpecs.invariant(
            'stayUninitialized',
            when: (s) => s.event is ScopeTransitioned,
            holds: (s) => s.state?.phase != ScopePhase.initialized,
          ),
          onTemporalViolation: (v, _) => routed.add(v.propertyName),
        );
        await temporal.initialize();
        await temporal.dispose();
        await errorSub.cancel();

        expect(routed, ['stayUninitialized']);
        expect(
          scopeErrors.whereType<DiListenerException>(),
          isEmpty,
          reason: 'TemporalViolation must not become a DiListenerException',
        );
        // Listener stayed attached until dispose emitted ScopeDisposed.
        expect(
          temporal.monitor.trace.any((s) => s.event is ScopeDisposed),
          isTrue,
        );
      },
    );

    test(
      'errors stream violation isolates from monitor.onFailure recursion',
      () async {
        final root = Scope(
          module: Module(
            components: [Component.value(value: 'root', key: _authKey)],
          ),
        );
        final child = root.child(
          module: Module(
            components: [
              Component<int>(
                key: _countKey,
                dependency: Dependency.require<String>(
                  key: _authKey,
                ).map((_) => throw StateError('late node error')),
              ),
            ],
          ),
        );
        final routed = <String>[];
        final temporal = TemporalScope(
          child,
          spec: DiTemporalSpecs.never(
            'forbidActivationNotification',
            (s) => s.notification is ActivationException,
          ),
          onTemporalViolation: (v, _) => routed.add(v.propertyName),
        );
        // Child initializes cleanly waiting on `_authKey`; initializing root
        // later triggers automatic failing activation on `Scope.errors`.
        await temporal.initialize();
        await root.initialize();
        await Future<void>.delayed(Duration.zero);
        expect(routed, ['forbidActivationNotification']);
        expect(
          temporal.monitor.trace.where((s) => s.failure is TemporalViolation),
          isEmpty,
        );
        await root.dispose();
      },
    );
  });

  group('V-T-DI-TMP-005 temporal_prop ModelChecker, PBT & SpecInspector', () {
    test('SpecInspector inspects DiTemporalSpec cleanly', () {
      final spec = DiTemporalSpecs.lifecycle(disposalWithinSteps: 4);
      final inspected = inspectTemporalSpec(spec);
      expect(inspected['propertyCount'], 5);
      expect(temporalSpecToJson(spec), contains('disposalMonotonic'));
      expect(temporalSpecToMermaid(spec), contains('flowchart TD'));
    });

    test(
      'TemporalSpecBridge.lift verifies DI state model & catches defect',
      () {
        final spec = DiTemporalSpecs.all([
          DiTemporalSpecs.lifecycle(),
          DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey),
        ]);
        final authActive = NodeState(
          id: 1,
          label: 'auth',
          key: _authKey,
          phase: NodePhase.active,
          commits: 1,
        );
        final repoActive = NodeState(
          id: 2,
          label: 'repo',
          key: _repoKey,
          phase: NodePhase.active,
          commits: 1,
        );

        TemporalModel<ScopeState> buildModel({required bool broken}) =>
            TemporalModel<ScopeState>(
              name: broken ? 'BrokenDiModel' : 'ValidDiModel',
              initialStates: [ScopeState(phase: ScopePhase.declared)],
              actions: [
                ModelAction.deterministic(
                  name: 'init',
                  guard: (s) => s.phase == ScopePhase.declared,
                  step: (_) => ScopeState(
                    phase: ScopePhase.initialized,
                    nodeStates: broken
                        ? [repoActive]
                        : [authActive, repoActive],
                  ),
                ),
                ModelAction.deterministic(
                  name: 'dispose',
                  guard: (s) => s.phase == ScopePhase.initialized,
                  step: (_) => ScopeState(
                    phase: ScopePhase.disposed,
                    nodeStates: [
                      NodeState(
                        id: 1,
                        label: 'auth',
                        key: _authKey,
                        phase: NodePhase.disposed,
                        commits: 1,
                      ),
                      NodeState(
                        id: 2,
                        label: 'repo',
                        key: _repoKey,
                        phase: NodePhase.disposed,
                        commits: 1,
                      ),
                    ],
                  ),
                ),
              ],
            );

        DiTemporalSnapshot projectDiSnapshot(
          ScopeState s, {
          ScopeState? prevState,
          String? actionName,
        }) => DiTemporalSnapshot(
          stepIndex: 0,
          kind: prevState != null
              ? TemporalStepKind.transition
              : TemporalStepKind.create,
          prevState: prevState,
          state: s,
          hasState: true,
          event: switch (actionName) {
            'init' => const ScopeInitialized(),
            'dispose' => const ScopeDisposed(),
            _ => null,
          },
          disposed: s.phase == ScopePhase.disposed,
        );

        final passResult = ModelChecker().verify(
          TemporalSpecBridge.lift(
            buildModel(broken: false),
            spec,
            project: projectDiSnapshot,
          ),
        );
        expect(passResult.passed, isTrue, reason: passResult.reason);

        final failResult = ModelChecker().verify(
          TemporalSpecBridge.lift(
            buildModel(broken: true),
            spec,
            project: projectDiSnapshot,
          ),
        );
        expect(failResult.passed, isFalse);
        expect(
          failResult.violatedProperty,
          'nodeActiveRequiresKey($_repoKey->$_authKey)',
        );
      },
    );

    test(
      'TemporalGenerator drives live TemporalScope in stateful PBT',
      () async {
        final spec = DiTemporalSpecs.lifecycle(disposalWithinSteps: 16);
        final gen = TemporalGenerator<_ScopePbtHarness>(
          name: 'TemporalScopePbt',
          create: (_, _) {
            final scope = TemporalScope(
              Scope(
                module: Module(
                  components: [Component.value(value: 'a', key: _authKey)],
                ),
              ),
              spec: spec,
            );
            return _ScopePbtHarness(scope, holdOpen: false);
          },
          actions: [
            PbtAction<_ScopePbtHarness>(
              name: 'init',
              guard: (h) => !h.initialized && !h.disposed,
              run: (h, _, _) async {
                await h.scope.initialize();
                h.initialized = true;
              },
            ),
            PbtAction<_ScopePbtHarness>(
              name: 'openHold',
              guard: (h) => h.initialized && !h.disposed && !h.holdOpen,
              run: (h, _, _) {
                h.hold = h.scope.disposeHold(debugLabel: 'pbt');
                h.holdOpen = true;
              },
            ),
            PbtAction<_ScopePbtHarness>(
              name: 'closeHold',
              guard: (h) => h.holdOpen,
              run: (h, _, _) {
                h.hold?.close();
                h.hold = null;
                h.holdOpen = false;
              },
            ),
            PbtAction<_ScopePbtHarness>(
              name: 'dispose',
              guard: (h) => !h.disposed && !h.holdOpen,
              run: (h, _, _) async {
                await h.scope.dispose();
                h.disposed = true;
              },
            ),
          ],
          dispose: (h) async {
            h.hold?.close();
            h.hold = null;
            h.holdOpen = false;
            if (!h.disposed) {
              await h.scope.dispose();
              h.disposed = true;
            }
          },
          checkQuiescence: true,
          defaultRuns: 15,
          defaultMaxSteps: 8,
        );

        final result = await runTemporalGenerator(gen, seed: 123);
        expect(
          result.passed,
          isTrue,
          reason: result.counterexample?.toString(),
        );
      },
    );
  });
}
