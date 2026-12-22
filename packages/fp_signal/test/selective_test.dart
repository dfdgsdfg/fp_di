import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

final class _ProbeSignal<T> implements Signal<T> {
  _ProbeSignal(
    this._value, {
    this.throwOnAdd = false,
    this.throwOnRemove = false,
    this.throwOnRead = false,
  });

  T _value;
  final bool throwOnAdd;
  final bool throwOnRemove;
  final bool throwOnRead;
  final Set<SignalListener> _listeners = <SignalListener>{};
  int addCount = 0;
  int removeCount = 0;
  int readCount = 0;

  @override
  T get value {
    readCount++;
    if (throwOnRead) throw StateError('probe read error');
    return _value;
  }

  void emit(T next) {
    _value = next;
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
  }

  @override
  void addListener(SignalListener listener) {
    if (throwOnAdd) throw StateError('probe add error');
    addCount++;
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    if (throwOnRemove) throw StateError('probe remove error');
    removeCount++;
    _listeners.remove(listener);
  }

  int get listenerCount => _listeners.length;
}

final class _CovariantBridge<T> implements SignalBridge<T> {
  _CovariantBridge(
    this.sourceIdentity,
    this._read, {
    List<SignalListener>? sharedListeners,
    this.debugLabel,
  }) : _listeners = sharedListeners ?? <SignalListener>[];

  @override
  final UniqueIdentityKey sourceIdentity;
  @override
  final String? debugLabel;
  final T Function() _read;
  int addCalls = 0;
  int removeCalls = 0;
  final List<SignalListener> _listeners;

  @override
  T get value => _read();

  @override
  void addListener(SignalListener listener) {
    addCalls++;
    _listeners.add(listener);
  }

  @override
  void removeListener(SignalListener listener) {
    removeCalls++;
    _listeners.remove(listener);
  }

  void fire() {
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
  }
}

void main() {
  group('V-T-RT-SG-009 Selective Applicative combinators', () {
    test('SignalChoice structural equality, hashCode, and toString', () {
      const a1 = SignalChoice<int, String>.left(7);
      const a2 = SignalLeft<int, String>(7);
      const a3 = SignalLeft<int, String>(8);
      const b1 = SignalChoice<int, String>.right('ok');
      const b2 = SignalRight<int, String>('ok');
      const b3 = SignalRight<int, String>('no');

      expect(a1, equals(a2));
      expect(a1.hashCode, a2.hashCode);
      expect(a1, isNot(equals(a3)));
      expect(a1.toString(), 'SignalLeft(7)');

      expect(b1, equals(b2));
      expect(b1.hashCode, b2.hashCode);
      expect(b1, isNot(equals(b3)));
      expect(b1, isNot(equals(a1)));
      expect(b1.toString(), 'SignalRight(ok)');
    });

    test(
      'pure construction and active-branch-only attach/detach across all 4 combinators',
      () {
        final choiceSrc = MutableSignal<SignalChoice<int, int>>(
          const SignalRight<int, int>(100),
        );
        final leftSrc = MutableSignal<int>(2);
        final rightSrc = MutableSignal<int>(3);
        var leftHandlerCalls = 0;
        var rightHandlerCalls = 0;

        final onLeftFn = leftSrc.map((int l) {
          leftHandlerCalls++;
          return (int x) => x + l;
        });
        final onRightFn = rightSrc.map((int r) {
          rightHandlerCalls++;
          return (int x) => x * r;
        });

        final selected = choiceSrc.select(onLeftFn);
        final branched = choiceSrc.branch(onLeft: onLeftFn, onRight: onRightFn);
        expect(choiceSrc.hasListeners, isFalse);
        expect(leftSrc.hasListeners, isFalse);
        expect(rightSrc.hasListeners, isFalse);
        expect(leftHandlerCalls, 0);
        expect(rightHandlerCalls, 0);

        final selectSeen = <int>[];
        void onSelected() => selectSeen.add(selected.value);
        selected.addListener(onSelected);
        expect(selected.value, 100);
        expect(choiceSrc.hasListeners, isTrue);
        expect(leftSrc.hasListeners, isFalse);
        expect(leftHandlerCalls, 0);

        choiceSrc.value = const SignalLeft<int, int>(10);
        expect(selected.value, 12);
        expect(leftSrc.hasListeners, isTrue);
        expect(selectSeen, <int>[12]);

        // Left handler update propagates while SignalLeft is active.
        leftSrc.value = 5;
        expect(selected.value, 15);
        expect(selectSeen, <int>[12, 15]);

        // Switching back to SignalRight detaches leftSrc.
        choiceSrc.value = const SignalRight<int, int>(42);
        expect(selected.value, 42);
        expect(leftSrc.hasListeners, isFalse);
        expect(selectSeen, <int>[12, 15, 42]);

        // Updates to detached leftSrc do not re-evaluate onLeftFn.
        final callsBefore = leftHandlerCalls;
        leftSrc.value = 99;
        expect(leftHandlerCalls, callsBefore);

        selected.removeListener(onSelected);
        expect(choiceSrc.hasListeners, isFalse);

        // Two-way BranchSignal switches active listener onLeftFn <-> onRightFn.
        final branchSeen = <int>[];
        void onBranch() => branchSeen.add(branched.value);
        branched.addListener(onBranch);
        // choiceSrc is SignalRight(42), rightSrc == 3 => 42 * 3 = 126.
        expect(branched.value, 126);
        expect(rightSrc.hasListeners, isTrue);
        expect(leftSrc.hasListeners, isFalse);

        choiceSrc.value = const SignalLeft<int, int>(10);
        expect(branched.value, 109);
        expect(leftSrc.hasListeners, isTrue);
        expect(rightSrc.hasListeners, isFalse);

        branched.removeListener(onBranch);
        expect(choiceSrc.hasListeners, isFalse);
        expect(leftSrc.hasListeners, isFalse);
        expect(rightSrc.hasListeners, isFalse);

        // IfSignal (.choose / .when) and OrElseSignal (.orElse)
        final cond = MutableSignal<bool>(true);
        final tSrc = MutableSignal<int>(10);
        final fSrc = MutableSignal<int>(20);
        final chosen = cond.choose(onTrue: tSrc, onFalse: fSrc);
        final gated = cond.when(tSrc);

        void noop() {}
        chosen.addListener(noop);
        expect(chosen.value, 10);
        expect(tSrc.hasListeners, isTrue);
        expect(fSrc.hasListeners, isFalse);

        cond.value = false;
        expect(chosen.value, 20);
        expect(tSrc.hasListeners, isFalse);
        expect(fSrc.hasListeners, isTrue);
        chosen.removeListener(noop);
        expect(fSrc.hasListeners, isFalse);

        gated.addListener(noop);
        expect(gated.value, isNull);
        expect(tSrc.hasListeners, isFalse);
        cond.value = true;
        expect(gated.value, 10);
        expect(tSrc.hasListeners, isTrue);
        gated.removeListener(noop);
        expect(tSrc.hasListeners, isFalse);

        final opt = MutableSignal<int?>(5);
        final fb = MutableSignal<int>(77);
        final fallback = opt.orElse(fb);
        fallback.addListener(noop);
        expect(fallback.value, 5);
        expect(fb.hasListeners, isFalse);
        opt.value = null;
        expect(fallback.value, 77);
        expect(fb.hasListeners, isTrue);
        opt.value = 9;
        expect(fallback.value, 9);
        expect(fb.hasListeners, isFalse);
        fallback.removeListener(noop);

        choiceSrc.dispose();
        leftSrc.dispose();
        rightSrc.dispose();
        cond.dispose();
        tSrc.dispose();
        fSrc.dispose();
        opt.dispose();
        fb.dispose();
      },
    );

    test('preserves shared ancestors and deduplicates backing identities', () {
      var rootListeners = 0;
      var rootTransitions = <int>[];
      final sharedProbe = _ProbeSignal<int>(10);
      final shared = sharedProbe.map((int x) {
        rootListeners = sharedProbe.listenerCount;
        rootTransitions.add(sharedProbe.listenerCount);
        return x + 1;
      });

      final cond = MutableSignal<bool>(true);
      var trueAttachDrops = 0;
      final onTrue = shared.map((int x) {
        if (sharedProbe.listenerCount == 0) trueAttachDrops++;
        return x * 2;
      });
      final onFalse = shared.map((int x) {
        if (sharedProbe.listenerCount == 0) trueAttachDrops++;
        return x * 3;
      });
      final branch = cond.choose(onTrue: onTrue, onFalse: onFalse);

      void noop() {}
      branch.addListener(noop);
      expect(branch.value, 22);
      expect(sharedProbe.addCount, 1);
      expect(sharedProbe.removeCount, 0);
      expect(rootListeners, 1);

      // Switching true -> false attaches onFalse BEFORE detaching onTrue,
      // so sharedProbe.removeCount stays 0 throughout the switch.
      cond.value = false;
      expect(branch.value, 33);
      expect(sharedProbe.addCount, 1);
      expect(sharedProbe.removeCount, 0);
      expect(sharedProbe.listenerCount, 1);
      expect(trueAttachDrops, 0);
      expect(rootTransitions.every((int c) => c >= 1), isTrue);

      branch.removeListener(noop);
      expect(sharedProbe.removeCount, 1);
      expect(sharedProbe.listenerCount, 0);

      // Backing identity dedup: MutableSignal vs readOnly & SignalBridge.
      final src = MutableSignal<int?>(1);
      final dedupOrElse = src.orElse(src.readOnly.map((int? v) => v ?? 0));
      dedupOrElse.addListener(noop);
      expect(dedupOrElse.value, 1);
      src.value = null;
      expect(dedupOrElse.value, 0);
      src.value = 4;
      expect(dedupOrElse.value, 4);
      dedupOrElse.removeListener(noop);
      expect(src.hasListeners, isFalse);

      // Switching between MutableSignal and its readOnly view keeps 1 sub.
      final swSrc = MutableSignal<int>(5);
      final swCond = MutableSignal<bool>(true);
      final sameBacking = swCond.choose(onTrue: swSrc, onFalse: swSrc.readOnly);
      final seen = <int>[];
      void onSame() => seen.add(sameBacking.value);
      sameBacking.addListener(onSame);
      expect(sameBacking.value, 5);
      swCond.value = false;
      swSrc.value = 8;
      expect(sameBacking.value, 8);
      expect(seen, <int>[8]);
      sameBacking.removeListener(onSame);
      expect(swSrc.hasListeners, isFalse);

      // Covariant SignalBridge identity deduplication
      final bridgeId = UniqueIdentityKey('bridge');
      final sharedBridgeListeners = <SignalListener>[];
      var backing = 7;
      final b1 = _CovariantBridge<int?>(
        bridgeId,
        () => backing,
        sharedListeners: sharedBridgeListeners,
      );
      final b2 = _CovariantBridge<int>(
        bridgeId,
        () => 99,
        sharedListeners: sharedBridgeListeners,
      );
      final b3 = _CovariantBridge<int>(
        bridgeId,
        () => backing + 1,
        sharedListeners: sharedBridgeListeners,
      );
      final bridgedCond = MutableSignal<bool>(true);
      final bridged = bridgedCond.choose<Object?>(onTrue: b1, onFalse: b3);
      final bridgedOrElse = b1.orElse(b2);

      bridgedOrElse.addListener(noop);
      expect(b1.addCalls, 1);
      expect(b2.addCalls, 0);
      bridgedOrElse.removeListener(noop);
      expect(b1.removeCalls, 1);

      bridged.addListener(noop);
      expect(b1.addCalls, 2);
      bridgedCond.value = false;
      // Same backing identity across onTrue (b1) and onFalse (b3)
      expect(b1.removeCalls, 1);
      expect(b3.addCalls, 0);
      backing = 10;
      b3.fire();
      expect(bridged.value, 11);
      bridged.removeListener(noop);
      expect(b1.removeCalls, 2);
      expect(b3.removeCalls, 0);

      cond.dispose();
      src.dispose();
      swSrc.dispose();
      swCond.dispose();
      bridgedCond.dispose();
    });

    test(
      'SignalBatch.run switches glitch-free and reconciles batched attach',
      () {
        final cond = MutableSignal<bool>(true);
        final a = MutableSignal<int>(1);
        final b = MutableSignal<int>(100);
        final chosen = cond.choose(
          onTrue: a.map((int x) => x * 2),
          onFalse: b.map((int x) => x * 3),
        );

        final seen = <int>[];
        void record() => seen.add(chosen.value);
        chosen.addListener(record);
        expect(chosen.value, 2);

        SignalBatch.run(() {
          cond.value = false;
          b.value = 200;
          a.value = 9;
        });
        expect(chosen.value, 600);
        expect(seen, <int>[600]);
        expect(a.hasListeners, isFalse);
        expect(b.hasListeners, isTrue);

        chosen.removeListener(record);
        expect(a.hasListeners, isFalse);
        expect(b.hasListeners, isFalse);

        // Case 1: attach inside SignalBatch.run after true -> false -> true.
        cond.value = true;
        final revertedChosen = cond.choose(onTrue: a, onFalse: b);
        void noop() {}
        SignalBatch.run(() {
          cond.value = false;
          revertedChosen.addListener(noop);
          // While batching, staged value selected onFalse.
          expect(b.hasListeners, isTrue);
          expect(a.hasListeners, isFalse);
          cond.value = true;
        });
        // After flush, reverted cond == true must attach a and detach b.
        expect(revertedChosen.value, 9);
        expect(a.hasListeners, isTrue);
        expect(b.hasListeners, isFalse);
        revertedChosen.removeListener(noop);

        // Case 2: attach inside rejected Future SignalBatch.run callback
        cond.value = true;
        final rejectedChosen = cond.choose(onTrue: a, onFalse: b);
        expect(
          () => SignalBatch.run<Object?>(() {
            cond.value = false;
            rejectedChosen.addListener(noop);
            expect(b.hasListeners, isTrue);
            return Future<void>.value();
          }),
          throwsArgumentError,
        );
        // Staged cond = false discarded -> flush reconciles back to onTrue.
        expect(cond.value, isTrue);
        expect(rejectedChosen.value, 9);
        expect(a.hasListeners, isTrue);
        expect(b.hasListeners, isFalse);
        rejectedChosen.removeListener(noop);

        cond.dispose();
        a.dispose();
        b.dispose();
      },
    );

    test(
      'two-stage mid-flush pull skips inactive external branch & handles flip',
      () {
        // Case A: cond remains true; onFalse is attached externally elsewhere.
        final s1 = MutableSignal<int>(1);
        final cond1 = s1.map((int x) => x > 0);
        var falseEvals1 = 0;
        final onTrue1 = s1.map((int x) => x * 10);
        final onFalse1 = s1.map((int x) {
          falseEvals1++;
          return x * 100;
        });
        final ifSig1 = cond1.choose(onTrue: onTrue1, onFalse: onFalse1);

        void noop() {}
        onFalse1.addListener(noop); // externally attached!
        ifSig1.addListener(noop);
        expect(ifSig1.value, 10);
        final falseEvalsBefore = falseEvals1;

        var pulledValueInCondListener = -1;
        void onCondChange() {
          // Fires after Phase 1a (during flush before Phase 2).
          pulledValueInCondListener = ifSig1.value;
        }

        // Wait: attach listener directly to s1 (Phase 1b fires before Phase 2).
        s1.addListener(onCondChange);
        s1.value = 2;
        expect(pulledValueInCondListener, 20);
        // Phase 1b pulled cond1 & onTrue1, but MUST NOT pull onFalse1 early!
        expect(falseEvals1, falseEvalsBefore + 1); // only from Phase 2 rank 1!
        s1.removeListener(onCondChange);

        // Also test onFalse driven by an independent source in the same batch.
        final sOther = MutableSignal<int>(5);
        var otherFalseEvals = 0;
        final otherFalse = sOther.map((int x) {
          otherFalseEvals++;
          return x * 1000;
        });
        final ifSig2 = cond1.choose(onTrue: onTrue1, onFalse: otherFalse);
        otherFalse.addListener(noop);
        ifSig2.addListener(noop);
        final otherBefore = otherFalseEvals;

        var evalsDuringMidFlushPull = -1;
        var midFlushRead = -1;
        void onS1Phase1b() {
          midFlushRead = ifSig2.value;
          evalsDuringMidFlushPull = otherFalseEvals;
        }

        s1.addListener(onS1Phase1b);
        SignalBatch.run(() {
          s1.value = 3;
          sOther.value = 6;
        });
        // During onS1Phase1b mid-flush pull, otherFalse had NOT been pulled!
        expect(midFlushRead, 30);
        expect(evalsDuringMidFlushPull, otherBefore);
        // After Phase 2 finishes, otherFalse updated for its external listener.
        expect(otherFalseEvals, otherBefore + 1);

        // Case B: mid-flush pull when cond flips true -> false in the wave!
        final sFlip = MutableSignal<int>(1);
        final condFlip = sFlip.map((int x) => x > 0);
        var branchAEvals = 0;
        var branchBEvals = 0;
        final branchA = sFlip.map((int x) {
          branchAEvals++;
          return x * 10;
        });
        final branchB = sFlip.map((int x) {
          branchBEvals++;
          return x * 100;
        });
        final ifFlip = condFlip.choose(onTrue: branchA, onFalse: branchB);
        ifFlip.addListener(noop);
        expect(ifFlip.value, 10);
        expect(branchAEvals, 1);
        expect(branchBEvals, 0);

        var midFlushFlipped = -1;
        void onFlipPhase1b() {
          midFlushFlipped = ifFlip.value;
        }

        sFlip.addListener(onFlipPhase1b);
        sFlip.value = -4;
        expect(midFlushFlipped, -400);
        expect(branchAEvals, 1);
        expect(branchBEvals, 1);

        sFlip.removeListener(onFlipPhase1b);
        ifFlip.removeListener(noop);
        s1.removeListener(onS1Phase1b);
        ifSig1.removeListener(noop);
        onFalse1.removeListener(noop);
        ifSig2.removeListener(noop);
        otherFalse.removeListener(noop);

        s1.dispose();
        sOther.dispose();
        sFlip.dispose();
      },
    );

    test(
      'exception rollback on attach/switch & removeListener error isolation',
      () {
        // 1) Initial attach failure rolls back cond subscription cleanly.
        final cond = MutableSignal<bool>(true);
        var shouldThrowRead = true;
        final trueSrc = MutableSignal<int>(1);
        final badTrue = trueSrc.map((int x) {
          if (shouldThrowRead) throw StateError('bad initial branch');
          return x;
        });
        final safeFalse = MutableSignal<int>(2);
        final sel = cond.choose(onTrue: badTrue, onFalse: safeFalse);

        void noop() {}
        expect(() => sel.addListener(noop), throwsStateError);
        expect(cond.hasListeners, isFalse);
        expect(trueSrc.hasListeners, isFalse);
        expect(safeFalse.hasListeners, isFalse);

        // Retry after fixing condition succeeds cleanly.
        shouldThrowRead = false;
        sel.addListener(noop);
        expect(sel.value, 1);
        expect(cond.hasListeners, isTrue);
        expect(trueSrc.hasListeners, isTrue);

        // 2) Failed branch switch preserves old branch subscription & cache.
        var throwSwitch = true;
        final badFalseSrc = MutableSignal<int>(10);
        final badFalse = badFalseSrc.map((int x) {
          if (throwSwitch) throw StateError('switch failed');
          return x * 2;
        });
        final selSwitch = cond.choose(onTrue: trueSrc, onFalse: badFalse);
        final log = <int>[];
        void onSelSwitch() => log.add(selSwitch.value);
        selSwitch.addListener(onSelSwitch);
        expect(selSwitch.value, 1);

        expect(() => cond.value = false, throwsStateError);
        // Previous active branch (trueSrc) stays attached and cache stays 1.
        expect(selSwitch.value, 1);
        expect(trueSrc.hasListeners, isTrue);
        expect(badFalseSrc.hasListeners, isFalse);
        expect(log, isEmpty);

        // Cond committed false before Phase 2 threw, so when trueSrc updates
        // it retries cond (false -> throws again while throwSwitch is true).
        expect(() => trueSrc.value = 5, throwsStateError);
        expect(selSwitch.value, 1);
        throwSwitch = false;
        trueSrc.value = 7;
        expect(selSwitch.value, 20);
        expect(trueSrc.hasListeners, isFalse);
        expect(badFalseSrc.hasListeners, isTrue);

        selSwitch.removeListener(onSelSwitch);
        sel.removeListener(noop);

        // External removeListener throwing during switch keeps new slot.
        final throwRemoveProbe = _ProbeSignal<int>(11, throwOnRemove: true);
        final safeNew = MutableSignal<int>(22);
        final extCond = MutableSignal<bool>(true);
        final extSel = extCond.choose(
          onTrue: throwRemoveProbe,
          onFalse: safeNew,
        );
        extSel.addListener(noop);
        expect(extSel.value, 11);

        // Should not throw and must commit safeNew as active slot.
        extCond.value = false;
        expect(extSel.value, 22);
        safeNew.value = 33;
        expect(extSel.value, 33);

        // Cleanup without throwing on test teardown (only safeNew is attached).
        extSel.removeListener(noop);

        cond.dispose();
        trueSrc.dispose();
        safeFalse.dispose();
        badFalseSrc.dispose();
        safeNew.dispose();
        extCond.dispose();
      },
    );

    test(
      'detached short-circuit, activeSlot return recompute & batch non-poison',
      () {
        final cond = MutableSignal<bool>(true);
        final a = MutableSignal<int>(10);
        var bReads = 0;
        final b = MutableSignal<int>(20).map((int x) {
          bReads++;
          if (cond.value) throw StateError('inactive branch must not run');
          return x + 1;
        });

        final detached = cond.choose(onTrue: a, onFalse: b);
        expect(detached.value, 10);
        expect(bReads, 0);

        // Switch true -> false -> true while `a` version stays unchanged!
        cond.value = false;
        expect(detached.value, 21);
        expect(bReads, 1);

        cond.value = true;
        expect(detached.value, 10);
        expect(bReads, 1);

        // Detached batch read short-circuits without poisoning cache on revert.
        var evalA = 0;
        var evalB = 0;
        final batchA = a.map((int x) {
          evalA++;
          return x * 2;
        });
        final batchB = MutableSignal<int>(99);
        final batchBMap = batchB.map((int x) {
          evalB++;
          return x * 3;
        });
        final batchSel = cond.choose(onTrue: batchA, onFalse: batchBMap);
        expect(batchSel.value, 20);
        expect(evalA, 1);
        expect(evalB, 0);

        SignalBatch.run(() {
          cond.value = false;
          batchB.value = 5;
          expect(batchSel.value, 15);
          expect(evalB, 1);
          // Reverting before exit: cache stays untouched at committed 20.
          cond.value = true;
          batchB.value = 99;
        });
        expect(batchSel.value, 20);
        expect(evalB, 1);

        cond.dispose();
        a.dispose();
        batchB.dispose();
      },
    );

    test('10,000-hop deep selective chain runs without stack overflow', () {
      final cond = MutableSignal<bool>(true);
      final inactiveLeaf = MutableSignal<int>(0);
      var inactiveReads = 0;
      final inactive = inactiveLeaf.map((int x) {
        inactiveReads++;
        return x;
      });
      final leaf = MutableSignal<int>(1);

      Signal<int> chain = leaf;
      for (var i = 0; i < 10000; i++) {
        chain = cond.choose(onTrue: chain, onFalse: inactive);
      }

      expect(chain.value, 1);
      expect(inactiveReads, 0);

      SignalBatch.run(() {
        leaf.value = 2;
        expect(chain.value, 2);
        leaf.value = 1;
      });
      expect(chain.value, 1);

      void noop() {}
      chain.addListener(noop);
      expect(chain.value, 1);
      expect(inactiveLeaf.hasListeners, isFalse);

      leaf.value = 9;
      expect(chain.value, 9);
      expect(inactiveReads, 0);

      final shape = SignalShapeGraph.of(chain);
      expect(shape.depth, 10001);
      expect(shape.sources, containsAll(<Signal<Object?>>[cond, leaf]));

      chain.removeListener(noop);
      expect(cond.hasListeners, isFalse);
      expect(leaf.hasListeners, isFalse);
      expect(inactiveLeaf.hasListeners, isFalse);

      cond.dispose();
      leaf.dispose();
      inactiveLeaf.dispose();
    });

    test(
      'SignalShapeGraph over-approximates branches with dashed Mermaid edges',
      () {
        final cond = _ProbeSignal<bool>(true);
        final shared = _ProbeSignal<int>(3);
        var tCalls = 0;
        var fCalls = 0;
        final onTrue = shared.map((int x) {
          tCalls++;
          return x + 1;
        }, debugLabel: 'onTrue');
        final onFalse = shared.map((int x) {
          fCalls++;
          return x * 2;
        }, debugLabel: 'onFalse');
        final root = cond.choose(onTrue: onTrue, onFalse: onFalse);

        final shape = SignalShapeGraph.of(root);
        expect(cond.addCount, 0);
        expect(shared.addCount, 0);
        expect(tCalls, 0);
        expect(fCalls, 0);
        expect(shape.root.label, 'if<int>');
        expect(shape.depth, 2);
        expect(shape.nodeCount, 5);
        expect(shape.hasDiamond, isTrue);
        expect(shape.sources, containsAll(<Signal<Object?>>[cond, shared]));

        final mermaid = shape.toMermaid();
        expect(mermaid, contains('-->'));
        expect(mermaid, contains('-.->'));

        // Default labels for SelectSignal, BranchSignal, OrElseSignal.
        final sChoice = MutableSignal<SignalChoice<int, int>>(
          const SignalLeft<int, int>(1),
        );
        final h = Signals.constant<int Function(int)>((int x) => x);
        expect(
          SignalShapeGraph.of(sChoice.select(h)).root.label,
          'select<int, int>',
        );
        final branched = sChoice.branch(onLeft: h, onRight: h);
        expect(
          SignalShapeGraph.of(branched).root.label,
          'branch<int, int, int>',
        );
        final sOpt = MutableSignal<int?>(null);
        expect(
          SignalShapeGraph.of(sOpt.orElse(Signals.constant(0))).root.label,
          'orElse<int>',
        );

        sChoice.dispose();
        sOpt.dispose();
      },
    );
  });
}
