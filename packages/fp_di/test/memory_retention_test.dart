import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _Payload {
  _Payload(this.label);

  final String label;
  final List<int> padding = List<int>.filled(64, 7);
}

const _depKey = DiKey<_Payload>(name: 'dep');
const _lazyKey = DiKey<Lazy<_Payload>>(name: 'lazy');
const _parentKey = DiKey<_Payload>(name: 'parent');
const _childKey = DiKey<_Payload>(name: 'child');

Future<Lazy<_Payload>> _allocateAndDisposeLazyScope(
  DisposalLeakTracker tracker, {
  required int index,
  required bool forceBeforeDispose,
}) async {
  final scope = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('dep-$index');
              tracker.trackCreated(value, label: 'dep-$index');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
        Component<Lazy<_Payload>>(
          key: _lazyKey,
          dependency: Dependency.require<_Payload>(key: _depKey).map((dep) {
            final value = _Payload('lazy-$index:${dep.label}');
            tracker.trackCreated(value, label: 'lazy-$index');
            return value;
          }, dispose: tracker.trackDisposed).lazy(),
        ),
      ],
    ),
  );
  tracker.trackCreated(scope, label: 'lazy-scope-$index');
  await scope.initialize();
  final lazy = scope.get<Lazy<_Payload>>(key: _lazyKey);
  if (forceBeforeDispose) {
    await lazy.force();
  }
  await scope.dispose();
  tracker.trackDisposed(scope);
  return lazy;
}

Future<DisposeHold> _allocateAndCloseCoreHold(
  DisposalLeakTracker tracker,
  int index,
) async {
  final scope = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('hold-core-$index');
              tracker.trackCreated(value, label: 'hold-core-dep-$index');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
      ],
    ),
  );
  tracker.trackCreated(scope, label: 'hold-core-scope-$index');
  await scope.initialize();
  final hold = scope.disposeHold(debugLabel: 'core-hold-$index');
  hold.close();
  await scope.dispose();
  tracker.trackDisposed(scope);
  return hold;
}

Future<DisposeHold> _allocateAndCloseTemporalHold(
  DisposalLeakTracker tracker,
  int index,
) async {
  final scope = TemporalScope(
    Scope(
      module: Module(
        components: [
          Component<_Payload>(
            key: _depKey,
            dependency: Dependency<_Payload>(
              create: () {
                final value = _Payload('hold-temporal-$index');
                tracker.trackCreated(value, label: 'hold-temporal-dep-$index');
                return value;
              },
              dispose: tracker.trackDisposed,
            ),
          ),
        ],
      ),
    ),
    spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
  );
  tracker.trackCreated(scope, label: 'hold-temporal-scope-$index');
  tracker.trackCreated(scope.monitor, label: 'hold-temporal-monitor-$index');
  await scope.initialize();
  final hold = scope.disposeHold(debugLabel: 'temporal-hold-$index');
  hold.close();
  await scope.dispose();
  tracker.trackDisposed(scope.monitor);
  tracker.trackDisposed(scope);
  return hold;
}

Future<void> _churnCoreChild(
  Scope parent,
  DisposalLeakTracker tracker,
  int index,
) async {
  final child = parent.child(
    module: Module(
      components: [
        Component<_Payload>(
          key: _childKey,
          dependency: Dependency.require<_Payload>(key: _parentKey).map((
            parentValue,
          ) {
            final value = _Payload('core-child-$index:${parentValue.label}');
            tracker.trackCreated(value, label: 'core-child-val-$index');
            return value;
          }, dispose: tracker.trackDisposed),
        ),
      ],
    ),
  );
  tracker.trackCreated(child, label: 'core-child-scope-$index');
  await child.initialize();
  await child.dispose();
  tracker.trackDisposed(child);
}

Future<void> _churnTemporalChild(
  TemporalScope parent,
  DisposalLeakTracker tracker,
  int index,
) async {
  final child =
      parent.child(
            module: Module(
              components: [
                Component<_Payload>(
                  key: _childKey,
                  dependency: Dependency.require<_Payload>(key: _parentKey).map(
                    (parentValue) {
                      final value = _Payload(
                        'temporal-child-$index:${parentValue.label}',
                      );
                      tracker.trackCreated(
                        value,
                        label: 'temporal-child-val-$index',
                      );
                      return value;
                    },
                    dispose: tracker.trackDisposed,
                  ),
                ),
              ],
            ),
          )
          as TemporalScope;
  tracker.trackCreated(child, label: 'temporal-child-scope-$index');
  tracker.trackCreated(child.monitor, label: 'temporal-child-monitor-$index');
  await child.initialize();
  await child.dispose();
  tracker.trackDisposed(child.monitor);
  tracker.trackDisposed(child);
}

void main() {
  group('Memory retention regressions', () {
    test('retaining stale Lazy after scope disposal does not retain Scope '
        'or values', () async {
      final sampler = await VmServiceMemorySampler.connect(
        collectClassAllocations: false,
      );
      try {
        final tracker = DisposalLeakTracker();
        final retained = <Lazy<_Payload>>[
          await _allocateAndDisposeLazyScope(
            tracker,
            index: 0,
            forceBeforeDispose: false,
          ),
          await _allocateAndDisposeLazyScope(
            tracker,
            index: 1,
            forceBeforeDispose: true,
          ),
        ];

        for (final lazy in retained) {
          await expectLater(
            lazy.force(),
            throwsA(isA<DisposedLazyException>()),
          );
        }

        final report = await tracker.collectLeaks(
          vmServiceSampler: sampler,
          gcCycles: 3,
          resolveRetainingPaths: true,
        );
        expect(report.notDisposed, isEmpty);
        expect(
          report.notGced,
          isEmpty,
          reason: report.notGced
              .map((l) => '${l.label}: ${l.retainingPath?.formatChain()}')
              .join('\n'),
        );
        expect(report.hasLeaks, isFalse);
        expect(retained, hasLength(2));
      } finally {
        await sampler.close();
      }
    });

    test('LazyHolder retries after transient failure and rejects during '
        'hold-delayed disposal', () async {
      var attempts = 0;
      final retryScope = await Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              dependency: Dependency<int>(
                create: () {
                  attempts++;
                  if (attempts == 1) throw StateError('transient');
                  return 42;
                },
              ).lazy(),
            ),
          ],
        ),
      ).initialize();
      final retryLazy = retryScope.get<Lazy<int>>();
      await expectLater(retryLazy.force(), throwsStateError);
      expect(await retryLazy.force(), 42);
      await retryScope.dispose();

      final heldScope = await Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              dependency: Dependency<int>(create: () => 7).lazy(),
            ),
          ],
        ),
      ).initialize();
      final heldLazy = heldScope.get<Lazy<int>>();
      expect(await heldLazy.force(), 7);
      final hold = heldScope.disposeHold(debugLabel: 'delay-release');
      final disposing = heldScope.dispose();
      expect(heldScope.state.phase, ScopePhase.disposeRequested);
      await expectLater(
        heldLazy.force(),
        throwsA(isA<DisposedLazyException>()),
      );
      hold.close();
      await disposing;
    });

    test(
      'retaining closed Scope DisposeHold does not retain disposed Scope',
      () async {
        final sampler = await VmServiceMemorySampler.connect(
          collectClassAllocations: false,
        );
        try {
          final tracker = DisposalLeakTracker();
          final retainedHolds = <DisposeHold>[
            for (var i = 0; i < 3; i++)
              await _allocateAndCloseCoreHold(tracker, i),
          ];

          for (final hold in retainedHolds) {
            hold.close();
          }

          final report = await tracker.collectLeaks(
            vmServiceSampler: sampler,
            gcCycles: 3,
            resolveRetainingPaths: true,
          );
          expect(report.notDisposed, isEmpty);
          expect(
            report.notGced,
            isEmpty,
            reason: report.notGced
                .map((l) => '${l.label}: ${l.retainingPath?.formatChain()}')
                .join('\n'),
          );
          expect(report.hasLeaks, isFalse);
          expect(retainedHolds, hasLength(3));
        } finally {
          await sampler.close();
        }
      },
    );

    test('retaining closed TemporalScope DisposeHold does not retain '
        'TemporalScope or monitor', () async {
      final sampler = await VmServiceMemorySampler.connect(
        collectClassAllocations: false,
      );
      try {
        final tracker = DisposalLeakTracker();
        final retainedHolds = <DisposeHold>[
          for (var i = 0; i < 3; i++)
            await _allocateAndCloseTemporalHold(tracker, i),
        ];

        for (final hold in retainedHolds) {
          hold.close();
        }

        final report = await tracker.collectLeaks(
          vmServiceSampler: sampler,
          gcCycles: 3,
          resolveRetainingPaths: true,
        );
        expect(report.notDisposed, isEmpty);
        expect(
          report.notGced,
          isEmpty,
          reason: report.notGced
              .map((l) => '${l.label}: ${l.retainingPath?.formatChain()}')
              .join('\n'),
        );
        expect(report.hasLeaks, isFalse);
        expect(retainedHolds, hasLength(3));
      } finally {
        await sampler.close();
      }
    });

    test('child Scope and TemporalScope churn under live parents leaves '
        'zero leaks', () async {
      final sampler = await VmServiceMemorySampler.connect(
        collectClassAllocations: false,
      );
      final coreParent = await Scope(
        module: Module(
          components: [
            Component<_Payload>(
              key: _parentKey,
              dependency: Dependency<_Payload>(
                create: () => _Payload('core-parent'),
              ),
            ),
          ],
        ),
      ).initialize();
      final temporalParent = TemporalScope(
        Scope(
          module: Module(
            components: [
              Component<_Payload>(
                key: _parentKey,
                dependency: Dependency<_Payload>(
                  create: () => _Payload('temporal-parent'),
                ),
              ),
            ],
          ),
        ),
        spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
        childSpec: (_) => DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
      );
      await temporalParent.initialize();
      try {
        final tracker = DisposalLeakTracker();
        for (var i = 0; i < 6; i++) {
          await _churnCoreChild(coreParent, tracker, i);
          await _churnTemporalChild(temporalParent, tracker, i);
        }

        final report = await tracker.collectLeaks(
          vmServiceSampler: sampler,
          gcCycles: 3,
          resolveRetainingPaths: true,
        );
        expect(report.notDisposed, isEmpty);
        expect(
          report.notGced,
          isEmpty,
          reason: report.notGced
              .map((l) => '${l.label}: ${l.retainingPath?.formatChain()}')
              .join('\n'),
        );
        expect(report.hasLeaks, isFalse);
      } finally {
        await temporalParent.dispose();
        await coreParent.dispose();
        await sampler.close();
      }
    });
  });
}
