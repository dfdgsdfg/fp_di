// Cancellation on owner disposal (R-UC-RT-LC-008, phase A). Each test names
// the Cancellation.tla property whose counterexample it bridges.
import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

final _session = TypedIdentityKey<String>.named('session');

/// Collects the node changes that a listener of [scope] sees. Each call of the
/// listener compares `scope.state` with the value that the last call kept.
final class _Changes {
  _Changes(this.scope) : _last = scope.state {
    scope.addListener(_onChange);
  }

  final Scope scope;
  ScopeState _last;

  /// The (earlier, later) pairs of every changed node, in call order.
  final pairs = <(NodeState?, NodeState?)>[];

  void _onChange() {
    final now = scope.state;
    pairs.addAll(now.changedSince(_last));
    _last = now;
  }

  /// The states in which a node committed an activation.
  List<NodeState> get commits => [
    for (final (earlier, later) in pairs)
      if (later != null && later.commits > (earlier?.commits ?? 0)) later,
  ];
}

/// A session whose creation waits for [gate] or for the token.
Component<String> _sessionComponent({
  required Future<void> gate,
  required List<String> log,
  bool cooperative = true,
}) => Component<String>(
  key: _session,
  dependency: Dependency.cancellation().map((token) async {
    log.add('create');
    log.add(
      await Future.any([
        gate.then((_) => 'finished'),
        if (cooperative) token.whenCancelled.then((_) => 'stopped'),
      ]),
    );
    return 'me';
  }, dispose: (_) => log.add('dispose')),
);

void main() {
  test('dispose cancels the token at the call and nothing commits '
      '(CancelPrompt, NoCommitAfterCancel)', () async {
    final log = <String>[];
    final gate = Completer<void>();
    final app = Scope();
    final changes = _Changes(app);
    final session = app.child(
      module: Module(
        components: [_sessionComponent(gate: gate.future, log: log)],
      ),
    );
    final setup = session.initialize();
    final outcome = expectLater(
      setup,
      throwsA(isA<ActivationCanceledException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(log, ['create']);

    final disposal = session.dispose();
    await outcome;
    await disposal;
    expect(log, ['create', 'stopped', 'dispose']);
    expect(changes.commits, isEmpty, reason: 'no node activated');
    expect(
      changes.commits.where((node) => node.key != null),
      isEmpty,
      reason: 'no key became available',
    );
    expect(app.maybeGet<String>(key: _session), isNull);
    gate.complete();
    await app.dispose();
  });

  test('the token is canceled before dispose() returns', () async {
    final tokens = <CancelToken>[];
    final gate = Completer<void>();
    final scope = Scope(
      module: Module(
        components: [
          Component<int>.effect(
            dependency: Dependency.cancellation().map((token) async {
              tokens.add(token);
              await gate.future;
              return 1;
            }),
          ),
        ],
      ),
    );
    final setup = scope.initialize().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    await Future<void>.delayed(Duration.zero);
    expect(tokens.single.isCancelled, isFalse);
    final disposal = scope.dispose();
    expect(
      tokens.single.isCancelled,
      isTrue,
      reason: 'synchronous at the call',
    );
    gate.complete();
    expect(await setup, isA<ActivationCanceledException>());
    await disposal;
  });

  test('an uncooperative creation settles, is disposed once, and does not '
      'commit (LeaseAccounted)', () async {
    final log = <String>[];
    final gate = Completer<void>();
    final session = Scope(
      module: Module(
        components: [
          _sessionComponent(gate: gate.future, log: log, cooperative: false),
        ],
      ),
    );
    final setup = session.initialize().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    await Future<void>.delayed(Duration.zero);
    final disposal = session.dispose();
    gate.complete(); // the creation ignores the token and finishes late
    expect(await setup, isA<ActivationCanceledException>());
    await disposal;
    expect(log, ['create', 'finished', 'dispose']);
  });

  test(
    'a setup queued behind the disposal never runs (NoSetupAfterCancel)',
    () async {
      final log = <String>[];
      final hold = Completer<void>();
      final app = Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency(
                create: () async {
                  await hold.future;
                  return 0;
                },
              ),
            ),
          ],
        ),
      );
      final busy = app.initialize(); // occupies the queue
      final session = app.child(
        module: Module(
          components: [
            _sessionComponent(gate: Completer<void>().future, log: log),
          ],
        ),
      );
      final setup = session.initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      final disposal = session.dispose(); // requested before the setup starts
      hold.complete();
      await busy;
      expect(await setup, isA<ActivationCanceledException>());
      await disposal;
      expect(log, isEmpty, reason: 'the setup never ran');
      expect(
        session.initialize,
        throwsA(isA<DisposedScopeError>()),
        reason: 'a new call after the disposal is rejected',
      );
      await app.dispose();
    },
  );

  test(
    'no step starts after the token is canceled (NoStepAfterCancel)',
    () async {
      final log = <String>[];
      final gate = Completer<void>();
      final scope = Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency:
                  Dependency<int>(
                    create: () async {
                      log.add('first');
                      await gate.future;
                      return 1;
                    },
                    dispose: (_) => log.add('dispose first'),
                  ).map((v) {
                    log.add('second');
                    return v + 1;
                  }, dispose: (_) => log.add('dispose second')),
            ),
          ],
        ),
      );
      final setup = scope.initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      await Future<void>.delayed(Duration.zero);
      final disposal = scope.dispose();
      gate.complete();
      expect(await setup, isA<ActivationCanceledException>());
      await disposal;
      expect(log, ['first', 'dispose first']);
    },
  );

  test('the next setup starts after the canceled rollback finishes '
      '(CleanupBeforeNextSetup)', () async {
    final log = <String>[];
    final gate = Completer<void>();
    final app = Scope();
    await app.initialize();
    final first = app.child(
      module: Module(
        components: [_sessionComponent(gate: gate.future, log: log)],
      ),
    );
    final firstSetup = first.initialize().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    await Future<void>.delayed(Duration.zero);
    final logout = first.dispose();
    final second = app.child(
      module: Module(
        components: [
          Component<String>(
            key: _session,
            dependency: Dependency(
              create: () {
                log.add('create second');
                return 'you';
              },
            ),
          ),
        ],
      ),
    );
    await second.initialize();
    expect(await firstSetup, isA<ActivationCanceledException>());
    await logout;
    expect(log, ['create', 'stopped', 'dispose', 'create second']);
    expect(second.get<String>(key: _session), 'you');
    await app.dispose();
  });

  test(
    'the token of an active component is canceled when it deactivates',
    () async {
      final tokens = <CancelToken>[];
      final scope = await Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency.cancellation().map((token) {
                tokens.add(token);
                return 1;
              }),
            ),
          ],
        ),
      ).initialize();
      expect(tokens.single.isCancelled, isFalse);
      await scope.dispose();
      expect(tokens.single.isCancelled, isTrue);
      await tokens.single.whenCancelled;
    },
  );

  test(
    'a canceled automatic activation is not reported as a failure',
    () async {
      final key = TypedIdentityKey<int>.named('value');
      final gate = Completer<void>();
      final root = Scope(
        module: Module(components: [Component.value(value: 1, key: key)]),
      );
      final consumers = root.child(
        module: Module(
          components: [
            Component<int>(
              key: TypedIdentityKey<int>.named('consumer'),
              dependency: Dependency.require<int>(key: key).map((v) async {
                await gate.future;
                return v;
              }),
            ),
          ],
        ),
      );
      final errors = <DiException>[];
      final subscription = root.errors.listen(errors.add);
      await consumers.initialize(); // waits for the parent's key
      final wake = root.initialize(); // activates the consumer automatically
      await Future<void>.delayed(Duration.zero);
      final disposal = consumers.dispose();
      gate.complete();
      await wake;
      await disposal;
      await Future<void>.delayed(Duration.zero);
      expect(root.isInitialized, isTrue);
      expect(errors, isEmpty);
      await subscription.cancel();
      await root.dispose();
    },
  );

  group('withdrawal', () {
    final value = TypedIdentityKey<int>.named('value');
    final reader = TypedIdentityKey<int>.named('reader');

    test('disposing a publisher cancels an in-flight reader, which waits for '
        'the withdrawal and then reads the fallback '
        '(CancelPropagatesToDependents, NoCancelLivelock)', () async {
      final gate = Completer<void>();
      final seen = <int>[];
      final root = Scope(
        module: Module(components: [Component.value(value: 2, key: value)]),
      );
      final mid = root.child(
        module: Module(components: [Component.value(value: 1, key: value)]),
      );
      final child = mid.child(
        module: Module(
          components: [
            Component<int>(
              key: reader,
              dependency:
                  (
                    Dependency.require<int>(key: value),
                    Dependency.cancellation(),
                  ).zip.mapN((v, token) async {
                    seen.add(v);
                    await Future.any([gate.future, token.whenCancelled]);
                    return v;
                  }),
            ),
          ],
        ),
      );
      await root.initialize();
      await mid.initialize();
      final setup = child.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(seen, [1], reason: 'the reader started with the nearer value');

      final withdrawal = mid.node(key: value).dispose();
      // The reader is canceled, rolls back, and stays inactive: initialize
      // succeeds without committing the departing value.
      await setup;
      expect(child.nodes.single.isActive, isFalse);
      expect(seen, [1], reason: 'no reactivation before the withdrawal');

      // The withdrawal reconciles: the reader activates with the fallback.
      gate.complete();
      await withdrawal;
      expect(child.get<int>(key: reader), 2, reason: 'the fallback');
      expect(seen, [1, 2]);
      await root.dispose();
    });

    test(
      'a reader of an active dependent of the publisher is canceled too',
      () async {
        final gate = Completer<void>();
        final root = Scope(
          module: Module(components: [Component.value(value: 1, key: value)]),
        );
        final doubled = TypedIdentityKey<int>.named('doubled');
        final mid = root.child(
          module: Module(
            components: [
              Component<int>(
                key: doubled,
                dependency: Dependency.require<int>(
                  key: value,
                ).map((v) => v * 2),
              ),
            ],
          ),
        );
        var runs = 0;
        final child = mid.child(
          module: Module(
            components: [
              Component<int>(
                key: reader,
                dependency:
                    (
                      Dependency.require<int>(key: doubled),
                      Dependency.cancellation(),
                    ).zip.mapN((v, token) async {
                      runs++;
                      await Future.any([gate.future, token.whenCancelled]);
                      return v;
                    }),
              ),
            ],
          ),
        );
        await root.initialize();
        await mid.initialize();
        final setup = child.initialize();
        await Future<void>.delayed(Duration.zero);
        final withdrawal = root.node(key: value).dispose();
        await setup;
        await withdrawal;
        expect(runs, 1, reason: 'canceled, and waiting without a value');
        expect(child.nodes.single.missing, [doubled]);
        gate.complete();
        await root.dispose();
      },
    );
  });

  group('failure regions', () {
    test('a failed step cancels the token before the first inverse '
        '(SignalBeforeInverse)', () async {
      final seenAtDispose = <bool>[];
      final scope = Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency.cancellation()
                  .map(
                    (token) => token,
                    dispose: (token) => seenAtDispose.add(token.isCancelled),
                  )
                  .map((_) => throw StateError('second step failed')),
            ),
          ],
        ),
      );
      await expectLater(
        scope.initialize(),
        throwsA(
          isA<ActivationException>().having(
            (e) => e.cause,
            'cause',
            isA<StateError>(),
          ),
        ),
        reason: 'a failure stays an activation failure',
      );
      expect(seenAtDispose, [true]);
      await scope.dispose();
    });

    test('a failed Lazy creation cancels only its own region and leaves the '
        'owner active (CaughtFailureIsolated)', () async {
      final ownerTokens = <CancelToken>[];
      final seenAtDispose = <bool>[];
      var attempts = 0;
      final lazyKey = TypedIdentityKey<Lazy<int>>();
      final scope = await Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              key: lazyKey,
              dependency: Dependency.cancellation()
                  .map((token) {
                    ownerTokens.add(token);
                    return token;
                  }, dispose: (token) => seenAtDispose.add(token.isCancelled))
                  .map((_) {
                    if (++attempts == 1) throw StateError('first force');
                    return 7;
                  })
                  .lazy(),
            ),
          ],
        ),
      ).initialize();
      final lazy = scope.get(key: lazyKey);
      await expectLater(lazy.force(), throwsA(isA<StateError>()));
      expect(seenAtDispose, [true], reason: 'the region token, before dispose');
      expect(ownerTokens.single.isCancelled, isTrue);
      expect(scope.nodes.single.isActive, isTrue, reason: 'owner stays');
      expect(await lazy.force(), 7, reason: 'a failure is not cached');
      expect(ownerTokens.last.isCancelled, isFalse);
      await scope.dispose();
    });

    test('disposing the owner stops a Lazy creation in flight', () async {
      final gate = Completer<void>();
      final lazyKey = TypedIdentityKey<Lazy<String>>();
      final log = <String>[];
      final scope = await Scope(
        module: Module(
          components: [
            Component<Lazy<String>>(
              key: lazyKey,
              dependency: Dependency.cancellation().map((token) async {
                log.add('create');
                await Future.any([gate.future, token.whenCancelled]);
                log.add(token.isCancelled ? 'stopped' : 'finished');
                return 'value';
              }).lazy(),
            ),
          ],
        ),
      ).initialize();
      final forced = scope.get(key: lazyKey).force();
      final outcome = expectLater(
        forced,
        throwsA(isA<DisposedLazyException>()),
      );
      await Future<void>.delayed(Duration.zero);
      await scope.dispose();
      await outcome;
      expect(log, ['create', 'stopped']);
      gate.complete();
    });
  });

  group('integration histories', () {
    // Bridges Integration.tla: a canceled activation, the failure of its
    // late release, and the callers that share one disposal.
    test('owner cancel: the late release failure reaches initialize, and two '
        'dispose callers share one result '
        '(RecipientsExact, CallersAgree, ReleaseAtMostOnce)', () async {
      final gate = Completer<void>();
      var releases = 0;
      final lateError = StateError('late release failed');
      final scope = Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency<int>(
                create: () async {
                  await gate.future; // ignores the cancellation token
                  return 1;
                },
                dispose: (_) {
                  releases++;
                  throw lateError;
                },
              ),
            ),
          ],
        ),
      );
      final changes = _Changes(scope);
      final setup = scope.initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      await Future<void>.delayed(Duration.zero);
      expect(releases, 0);

      final first = scope.dispose().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      final second = scope.dispose().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      gate.complete();

      final canceled = await setup;
      expect(canceled, isA<ActivationCanceledException>());
      expect(
        (canceled as ActivationCanceledException).rollbackFailures.map(
          (failure) => failure.error,
        ),
        [lateError],
        reason: 'the late release failure goes to the initialize caller',
      );
      expect(await first, isNull);
      expect(await second, isNull, reason: 'both callers share one result');
      expect(releases, 1, reason: 'the late lease is released once');
      expect(changes.commits, isEmpty, reason: 'no node activated');
      expect(scope.nodes.where((m) => m.isActive), isEmpty);
    });

    test('withdrawal cancel: the late release failure of the reader goes to '
        'errors, the release failure of the publisher to both dispose '
        'callers, and the reader activates again after the withdrawal '
        '(RecipientsExact, NoReactivateBeforeWithdrawal)', () async {
      final value = TypedIdentityKey<int>.named('value');
      final reader = TypedIdentityKey<int>.named('reader');
      final gate = Completer<void>();
      final log = <String>[];
      final pubError = StateError('publisher release failed');
      final lateError = StateError('late release failed');
      final root = Scope(
        module: Module(
          components: [
            Component<int>(
              key: value,
              dependency: Dependency<int>(
                create: () => 1,
                dispose: (_) {
                  log.add('release publisher');
                  throw pubError;
                },
              ),
            ),
          ],
        ),
      );
      final child = root.child(
        module: Module(
          components: [
            Component<int>(
              key: reader,
              dependency: Dependency.maybe<int>(key: value).map(
                (v) async {
                  log.add('create reader ${v ?? 'fallback'}');
                  await gate.future; // ignores the cancellation token
                  return v ?? -1;
                },
                dispose: (_) {
                  log.add('release reader');
                  throw lateError;
                },
              ),
            ),
          ],
        ),
      );
      await root.initialize();
      final errors = <DiException>[];
      final subscription = root.errors.listen(errors.add);
      final setup = child.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['create reader 1']);

      final publisher = root.node(key: value);
      final first = publisher.dispose().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      final second = publisher.dispose().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      gate.complete();

      await setup; // the withdrawn reader stays inactive: initialize succeeds
      final one = await first;
      final two = await second;
      await Future<void>.delayed(Duration.zero);

      expect(one, isA<DisposeException>());
      expect(identical(one, two), isTrue, reason: 'one shared result');
      expect(
        (one as DisposeException).disposeFailures.map(
          (failure) => failure.error,
        ),
        [pubError],
        reason: 'only the publisher release; not the late one of the reader',
      );
      expect(errors, hasLength(1));
      expect(errors.single, isA<DisposeException>());
      expect(
        (errors.single as DisposeException).disposeFailures.map(
          (failure) => failure.error,
        ),
        [lateError],
        reason: 'the late release of the reader reaches errors',
      );
      expect(log, [
        'create reader 1',
        'release reader',
        'release publisher',
        'create reader fallback',
      ], reason: 'the reader reactivates only after the publisher released');
      expect(child.get<int>(key: reader), -1, reason: 'the fallback');
      await subscription.cancel();
      try {
        await root.dispose();
      } on DisposeException {
        // the reactivated reader release fails again; not under test
      }
    });
  });

  group('tokens outside the runtime', () {
    /// A cancelable function, written once and called by a component and by
    /// a test.
    Future<String> login(CancelToken token) async {
      await Future.any([
        Future<void>.delayed(const Duration(seconds: 5)),
        token.whenCancelled,
      ]);
      return token.isCancelled ? 'aborted' : 'me';
    }

    test('a controller cancels its token once', () async {
      final controller = CancelSource();
      final result = login(controller.token);
      expect(controller.token.isCancelled, isFalse);
      controller
        ..cancel()
        ..cancel();
      expect(controller.isCancelled, isTrue);
      expect(controller.token.isCancelled, isTrue);
      expect(await result, 'aborted');
    });

    test('CancelToken.never is never canceled', () async {
      final none = CancelToken.never;
      expect(none.isCancelled, isFalse);
      var completed = false;
      unawaited(none.whenCancelled.then((_) => completed = true));
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      expect(identical(CancelToken.never, none), isTrue);
    });

    test('Dependency.cancellation exposes a read-only token view', () async {
      const strKey = TypedIdentityKey<String>.named('ro_str');
      const intKey = TypedIdentityKey<int>.named('ro_int');
      CancelToken? capturedFirst;
      CancelToken? capturedSecond;
      final scope = Scope(
        module: Module(
          components: [
            Component<String>(
              key: strKey,
              dependency: Dependency.cancellation().map((token) {
                capturedFirst = token;
                return 'ok';
              }),
            ),
            Component<int>(
              key: intKey,
              dependency:
                  (
                    Dependency.require<String>(key: strKey),
                    Dependency.cancellation(),
                  ).zip.mapN((_, token) {
                    capturedSecond = token;
                    return 1;
                  }),
            ),
          ],
        ),
      );
      await scope.initialize();
      expect(capturedFirst, isNotNull);
      expect(capturedFirst, isNot(isA<CancelSource>()));
      expect(capturedSecond, isNotNull);
      expect(capturedSecond, isNot(isA<CancelSource>()));
      await scope.dispose();
      expect(capturedFirst!.isCancelled, isTrue);
      expect(capturedSecond!.isCancelled, isTrue);
    });

    test('Dependency.lazy exposes a read-only token view', () async {
      const lazyKey = TypedIdentityKey<Lazy<int>>.named('ro_lazy');
      const failLazyKey = TypedIdentityKey<Lazy<int>>.named('ro_fail_lazy');
      final captured = <CancelToken>[];
      var attempts = 0;

      final scope = Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              key: lazyKey,
              dependency: Dependency.cancellation().map((token) {
                captured.add(token);
                return 42;
              }).lazy(),
            ),
            Component<Lazy<int>>(
              key: failLazyKey,
              dependency: Dependency.cancellation().map((token) {
                captured.add(token);
                if (++attempts == 1) throw StateError('fail first');
                return 7;
              }).lazy(),
            ),
          ],
        ),
      );
      await scope.initialize();

      expect(await scope.get(key: lazyKey).force(), 42);
      expect(captured.length, 1);
      expect(captured[0], isNot(isA<CancelSource>()));
      expect(captured[0].isCancelled, isFalse);

      await expectLater(
        scope.get(key: failLazyKey).force(),
        throwsA(isA<StateError>()),
      );
      expect(captured.length, 2);
      expect(captured[1], isNot(isA<CancelSource>()));
      expect(captured[1].isCancelled, isTrue);

      expect(await scope.get(key: failLazyKey).force(), 7);
      expect(captured.length, 3);
      expect(captured[2], isNot(isA<CancelSource>()));
      expect(captured[2].isCancelled, isFalse);

      await scope.dispose();
      expect(captured[0].isCancelled, isTrue);
      expect(captured[2].isCancelled, isTrue);
    });
  });

  group('fp_cancel integration', () {
    test('Dependency.cancellation composes directly with CancelToken lattice '
        'and CancelTask', () async {
      final slowGate = Completer<void>();
      final tokenGate = Completer<CancelToken>();

      final scope = Scope(
        module: Module(
          components: [
            Component<String>(
              key: const TypedIdentityKey<String>.named('out'),
              dependency: Dependency.cancellation().map((token) async {
                tokenGate.complete(token);
                final combined =
                    token | CancelToken.timeout(const Duration(seconds: 5));
                await Future.any([slowGate.future, combined.whenCancelled]);
                return combined.isCancelled ? 'aborted' : 'ok';
              }),
            ),
          ],
        ),
      );
      final init = scope.initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      final token = await tokenGate.future;
      final taskResult = CancelTask<String>(
        (t) => t.isCancelled ? 'cancelled' : 'running',
      ).run(token);
      expect(taskResult, 'running');

      await scope.dispose();
      expect(await init, isA<ActivationCanceledException>());
      expect(token.isCancelled, isTrue);
      expect(token.reason, const DisposedCancelReason());
      slowGate.complete();
    });

    test('a throwing CancelToken listener does not abort Scope.dispose or '
        'sibling cancellation', () async {
      final gate1 = Completer<void>();
      final gate2 = Completer<void>();
      final siblingCancelled = Completer<void>();
      final uncaught = <Object>[];

      await runZonedGuarded(() async {
        final scope = Scope(
          module: Module(
            components: [
              Component<int>(
                key: const TypedIdentityKey<int>.named('first'),
                dependency: Dependency.cancellation().map((token) async {
                  token.addListener(() => throw StateError('listener boom'));
                  await Future.any([gate1.future, token.whenCancelled]);
                  return 1;
                }),
              ),
              Component<int>(
                key: const TypedIdentityKey<int>.named('second'),
                dependency: Dependency.cancellation().map((token) async {
                  token.addListener(() {
                    if (!siblingCancelled.isCompleted) {
                      siblingCancelled.complete();
                    }
                  });
                  await Future.any([gate2.future, token.whenCancelled]);
                  return 2;
                }),
              ),
            ],
          ),
        );
        final init = scope.initialize().then<Object?>(
          (_) => null,
          onError: (Object e) => e,
        );
        await Future<void>.delayed(Duration.zero);

        final disposal = scope.dispose();
        await siblingCancelled.future.timeout(const Duration(seconds: 2));
        gate1.complete();
        gate2.complete();
        expect(await init, isA<ActivationCanceledException>());
        await disposal;
      }, (error, _) => uncaught.add(error));

      expect(uncaught, hasLength(1));
      expect(uncaught.single, isA<StateError>());
    });

    test('mapped CancelReason differentiates owner dispose from withdrawal '
        'and failure', () async {
      final valueKey = TypedIdentityKey<int>.named('v');
      final readerKey = TypedIdentityKey<int>.named('r');
      final withdrawalGate = Completer<void>();
      final capturedWithdrawalTokens = <CancelToken>[];

      final root = Scope(
        module: Module(components: [Component.value(value: 2, key: valueKey)]),
      );
      final mid = root.child(
        module: Module(components: [Component.value(value: 1, key: valueKey)]),
      );
      final child = mid.child(
        module: Module(
          components: [
            Component<int>(
              key: readerKey,
              dependency:
                  (
                    Dependency.require<int>(key: valueKey),
                    Dependency.cancellation(),
                  ).zip.mapN((v, token) async {
                    capturedWithdrawalTokens.add(token);
                    await Future.any([
                      withdrawalGate.future,
                      token.whenCancelled,
                    ]);
                    return v;
                  }),
            ),
          ],
        ),
      );

      await root.initialize();
      await mid.initialize();
      final setup = child.initialize();
      await Future<void>.delayed(Duration.zero);

      final withdrawal = mid.node(key: valueKey).dispose();
      await setup;
      expect(
        capturedWithdrawalTokens.first.reason,
        const ExternalCancelReason(null, 'publisher withdrawn'),
      );
      withdrawalGate.complete();
      await withdrawal;
      await root.dispose();
      expect(
        capturedWithdrawalTokens.last.reason,
        const DisposedCancelReason(),
      );

      final failedTokens = <CancelToken>[];
      final failScope = Scope(
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency.cancellation()
                  .map((t) {
                    failedTokens.add(t);
                    return t;
                  })
                  .map((_) => throw StateError('boom')),
            ),
          ],
        ),
      );
      await expectLater(
        failScope.initialize(),
        throwsA(isA<ActivationException>()),
      );
      expect(
        failedTokens.single.reason,
        const ExternalCancelReason(null, 'activation failed'),
      );
      await failScope.dispose();
    });
  });

  group('custom CancelController via cancelControllerFactory', () {
    test('allocates lazily, uses factory across root and child scopes, and '
        'exposes read-only token view', () async {
      final created = <_TrackingController>[];
      final tokens = <CancelToken>[];
      var plainCreated = false;

      final root = Scope(
        cancelControllerFactory: ({parent}) {
          final controller = _TrackingController(parent: parent);
          created.add(controller);
          return controller;
        },
        module: Module(
          components: [
            Component<int>(
              key: const TypedIdentityKey<int>.named('plain'),
              dependency: Dependency<int>(
                create: () {
                  plainCreated = true;
                  return 1;
                },
              ),
            ),
            Component<int>(
              key: const TypedIdentityKey<int>.named('withToken'),
              dependency: Dependency.cancellation().map((token) {
                tokens.add(token);
                return 2;
              }),
            ),
          ],
        ),
      );

      final child = root.child(
        module: Module(
          components: [
            Component<int>(
              key: const TypedIdentityKey<int>.named('childToken'),
              dependency: Dependency.cancellation().map((token) {
                tokens.add(token);
                return 3;
              }),
            ),
          ],
        ),
      );

      await root.initialize();
      expect(plainCreated, isTrue);
      // Only the component reading Dependency.cancellation() allocated one.
      expect(created, hasLength(1));
      expect(tokens, hasLength(1));
      expect(tokens[0], isNot(isA<CancelController>()));
      expect(identical(tokens[0], created[0].token), isTrue);

      await child.initialize();
      expect(created, hasLength(2));
      expect(tokens, hasLength(2));
      expect(tokens[1], isNot(isA<CancelController>()));
      expect(identical(tokens[1], created[1].token), isTrue);

      await child.dispose();
      expect(created[1].cancelCount, 1);
      expect(created[1].disposeCount, 1);
      expect(created[0].cancelCount, 0);
      expect(created[0].disposeCount, 0);

      await root.dispose();
      expect(created[0].cancelCount, 1);
      expect(created[0].disposeCount, 1);
    });

    test(
      'calls standalone CancelController dispose exactly once across '
      'deactivation, failure rollback, owner dispose, and selective park',
      () async {
        // 1. Standalone CancelController on active deactivation (ComponentNode)
        // and Scope.dispose().
        final standalone = <_StandaloneController>[];
        final keyA = TypedIdentityKey<int>.named('a');
        final keyB = TypedIdentityKey<int>.named('b');
        final scope = Scope(
          cancelControllerFactory: ({parent}) {
            final c = _StandaloneController(parent: parent);
            standalone.add(c);
            return c;
          },
          module: Module(
            components: [
              Component<int>(
                key: keyA,
                dependency: Dependency.cancellation().map((_) => 1),
              ),
              Component<int>(
                key: keyB,
                dependency: Dependency.cancellation().map((_) => 2),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(standalone, hasLength(2));
        await scope.node(key: keyA).dispose();
        expect(standalone[0].disposeCount, 1);
        expect(standalone[0].isCancelled, isTrue);
        await scope.dispose();
        expect(standalone[1].disposeCount, 1);
        expect(standalone[1].isCancelled, isTrue);

        // 2. Failure rollback disposes controller once.
        final failedControllers = <_TrackingController>[];
        final failScope = Scope(
          cancelControllerFactory: ({parent}) {
            final c = _TrackingController(parent: parent);
            failedControllers.add(c);
            return c;
          },
          module: Module(
            components: [
              Component<int>.effect(
                dependency: Dependency.cancellation().map(
                  (_) => throw StateError('boom'),
                ),
              ),
            ],
          ),
        );
        await expectLater(
          failScope.initialize(),
          throwsA(isA<ActivationException>()),
        );
        expect(failedControllers, hasLength(1));
        expect(failedControllers.single.cancelCount, 1);
        expect(failedControllers.single.disposeCount, 1);
        await failScope.dispose();

        // 3. Owner disposal during in-flight activation disposes controller
        // once.
        final ownerControllers = <_TrackingController>[];
        final started = Completer<void>();
        final gate = Completer<void>();
        final ownerScope = Scope(
          cancelControllerFactory: ({parent}) {
            final c = _TrackingController(parent: parent);
            ownerControllers.add(c);
            return c;
          },
          module: Module(
            components: [
              Component<int>.effect(
                dependency: Dependency.cancellation().map((token) async {
                  started.complete();
                  await Future.any([gate.future, token.whenCancelled]);
                  return 1;
                }),
              ),
            ],
          ),
        );
        final init = ownerScope.initialize().then<Object?>(
          (_) => null,
          onError: (Object e) => e,
        );
        await started.future;
        final disposal = ownerScope.dispose();
        gate.complete();
        expect(await init, isA<ActivationCanceledException>());
        await disposal;
        expect(ownerControllers, hasLength(1));
        expect(ownerControllers.single.cancelCount, 1);
        expect(ownerControllers.single.disposeCount, 1);

        // 4. Selective BranchUnsatisfiedSignal parking disposes controller
        // once.
        final parkedControllers = <_TrackingController>[];
        const flagKey = TypedIdentityKey<bool>.named('flag');
        const absentKey = TypedIdentityKey<int>.named('absent');
        final selectiveScope = Scope(
          cancelControllerFactory: ({parent}) {
            final c = _TrackingController(parent: parent);
            parkedControllers.add(c);
            return c;
          },
          module: Module(
            components: [
              Component.value(value: true, key: flagKey),
              Component<int>(
                key: const TypedIdentityKey<int>.named('selective'),
                dependency:
                    (
                          Dependency.require<bool>(key: flagKey),
                          Dependency.cancellation(),
                        ).zip
                        .mapN((flag, _) => flag)
                        .choose(
                          onTrue: Dependency.require<int>(key: absentKey),
                          onFalse: Dependency<int>(create: () => 0),
                        ),
              ),
            ],
          ),
        );
        await selectiveScope.initialize();
        expect(parkedControllers, hasLength(1));
        expect(parkedControllers.single.disposeCount, 1);
        await selectiveScope.dispose();
      },
    );

    test('Dependency.lazy and nested Dependency.lazy propagate parent token '
        'and dispose child controllers on rollback and release', () async {
      final created = <_TrackingController>[];
      const outerKey = TypedIdentityKey<Lazy<Lazy<CancelToken>>>.named('outer');
      const failKey = TypedIdentityKey<Lazy<int>>.named('fail');
      var attempts = 0;

      final scope = Scope(
        cancelControllerFactory: ({parent}) {
          final c = _TrackingController(parent: parent);
          created.add(c);
          return c;
        },
        module: Module(
          components: [
            Component<Lazy<Lazy<CancelToken>>>(
              key: outerKey,
              dependency: Dependency.cancellation()
                  .map((outerToken) => outerToken)
                  .lazy()
                  .map((inner) => inner)
                  .lazy(),
            ),
            Component<Lazy<int>>(
              key: failKey,
              dependency: Dependency.cancellation().map((_) {
                if (++attempts == 1) throw StateError('lazy fail');
                return 7;
              }).lazy(),
            ),
          ],
        ),
      );

      await scope.initialize();
      // Neither lazy has been forced yet: no controllers allocated.
      expect(created, isEmpty);

      final innerLazy = await scope.get(key: outerKey).force();
      // Episode root (1) + outer lazy child (2) with parent == root.token.
      expect(created, hasLength(2));
      expect(created[0].parent, isNull);
      expect(identical(created[1].parent, created[0].token), isTrue);

      final capturedToken = await innerLazy.force();
      // Inner lazy allocates nested child (3) with parent == outerLazy.token.
      expect(created, hasLength(3));
      expect(identical(created[2].parent, created[1].token), isTrue);
      expect(identical(capturedToken, created[2].token), isTrue);

      // Failed Lazy.force() allocates, cancels, and disposes child controller.
      await expectLater(
        scope.get(key: failKey).force(),
        throwsA(isA<StateError>()),
      );
      // Fail node's episode root (created[3]) + failed lazy child (created[4]).
      expect(created, hasLength(5));
      expect(identical(created[4].parent, created[3].token), isTrue);
      expect(created[4].isCancelled, isTrue);
      expect(created[4].disposeCount, 1);

      await scope.dispose();
      // Disposing owner cancels episode roots (propagates to active lazy
      // children) and disposes all lazy + episode controllers once.
      for (final controller in created) {
        expect(controller.isCancelled, isTrue);
        expect(controller.disposeCount, 1);
      }
    });

    test('external cancellation of custom controller triggers checkpoint, '
        'rolls back leases, and blocks commit', () async {
      final external = CancelSource();
      final log = <String>[];
      final key = TypedIdentityKey<String>.named('guarded');

      final scope = Scope(
        cancelControllerFactory: ({parent}) {
          final effectiveParent = parent == null
              ? external.token
              : (parent | external.token);
          return _TrackingController(parent: effectiveParent);
        },
        module: Module(
          components: [
            Component<String>(
              key: key,
              dependency:
                  (
                        Dependency.cancellation(),
                        Dependency<String>(
                          create: () {
                            log.add('create1');
                            return 'first';
                          },
                          dispose: (v) => log.add('dispose:$v'),
                        ),
                      ).zip
                      .mapN((_, v) {
                        log.add('cancelExternal');
                        external.cancel(
                          const ExternalCancelReason(null, 'user abort'),
                        );
                        return '$v-next';
                      })
                      .map((v) {
                        log.add('afterCancel');
                        return v;
                      }),
            ),
          ],
        ),
      );

      await expectLater(
        scope.initialize(),
        throwsA(isA<ActivationCanceledException>()),
      );
      expect(log, ['create1', 'cancelExternal', 'dispose:first']);
      await scope.dispose();
    });

    test('custom onListenerError receives synchronous listener exceptions '
        'through cancelControllerFactory', () async {
      final routed = <Object>[];
      final started = Completer<void>();
      final gate = Completer<void>();

      final scope = Scope(
        cancelControllerFactory: ({parent}) => CancelSource(
          parent: parent,
          onListenerError: (error, _) => routed.add(error),
        ),
        module: Module(
          components: [
            Component<int>.effect(
              dependency: Dependency.cancellation().map((token) async {
                token.addListener(() => throw StateError('custom routed'));
                started.complete();
                await Future.any([gate.future, token.whenCancelled]);
                return 1;
              }),
            ),
          ],
        ),
      );

      final init = scope.initialize().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      await started.future;
      final disposal = scope.dispose();
      gate.complete();
      expect(await init, isA<ActivationCanceledException>());
      await disposal;

      expect(routed, hasLength(1));
      expect(routed.single, isA<StateError>());
    });
  });
}

final class _TrackingController extends CancelControllerBase {
  _TrackingController({this.parent}) : super(parent: parent);

  final CancelToken? parent;
  int cancelCount = 0;
  int disposeCount = 0;

  @override
  void onCancel(CancelReason reason) {
    cancelCount++;
  }

  @override
  void onDispose() {
    disposeCount++;
  }
}

final class _StandaloneController implements CancelController {
  _StandaloneController({CancelToken? parent})
    : _delegate = CancelSource(parent: parent);

  final CancelSource _delegate;
  int disposeCount = 0;

  @override
  CancelToken get token => _delegate.token;

  @override
  bool get isCancelled => _delegate.isCancelled;

  @override
  CancelReason? get reason => _delegate.reason;

  @override
  Future<CancelReason> get whenCancelled => _delegate.whenCancelled;

  @override
  CancelListener addListener(CancelListener onCancel) =>
      _delegate.addListener(onCancel);

  @override
  void cancel([CancelReason? reason]) => _delegate.cancel(reason);

  @override
  void dispose() {
    disposeCount++;
    _delegate.dispose();
  }
}
