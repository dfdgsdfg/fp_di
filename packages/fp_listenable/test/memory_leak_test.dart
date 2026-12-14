import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:fp_signal/fp_signal.dart' show SignalAlgebra;
import 'package:temporal_prop/temporal_prop.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

void _setupBridgeExpandoChain(DisposalLeakTracker tracker) {
  for (var i = 0; i < 40; i++) {
    final notifier = ValueNotifier<_TaggedPayload?>(_TaggedPayload('L1_$i'));
    final bridgedSig = notifier.asSignal();
    final derived = bridgedSig.map((p) => p?.tag.length ?? 0);
    final derivedVl = derived.asValueListenable();
    final bvn = BatchValueNotifier<int>(i);
    final bvnSig = bvn.readOnly.asSignal();
    final backVl = bvnSig.asValueListenable();

    tracker.trackCreated(notifier, label: 'plainNotifier_$i');
    tracker.trackCreated(bridgedSig, label: 'bridgedSig_$i');
    tracker.trackCreated(derivedVl, label: 'derivedVl_$i');
    tracker.trackCreated(bvn, label: 'bvn_$i');
    tracker.trackCreated(backVl, label: 'backVl_$i');

    void cb() {}
    derivedVl.addListener(cb);
    backVl.addListener(cb);
    notifier.value = null;
    bvn.value = i + 1;
    derivedVl.removeListener(cb);
    backVl.removeListener(cb);
    notifier.dispose();
    bvn.dispose();

    tracker.trackDisposed(backVl);
    tracker.trackDisposed(bvn);
    tracker.trackDisposed(derivedVl);
    tracker.trackDisposed(bridgedSig);
    tracker.trackDisposed(notifier);
  }
}

ValueListenable<int> _setupIfPlainNotifierSnapshot(
  DisposalLeakTracker tracker,
  BatchValueNotifier<bool> cond,
  ValueNotifier<_TaggedPayload?> plainBranch,
  BatchValueNotifier<_TaggedPayload?> otherBranch,
) {
  final payload = _TaggedPayload('ifPlainNotifierPayload');
  tracker.trackCreated(payload, label: payload.tag);
  plainBranch.value = payload;

  final chosen = cond.readOnly
      .choose(onTrue: plainBranch, onFalse: otherBranch.readOnly)
      .map((p) => p?.tag.length ?? 0);
  void cb() {}
  chosen.addListener(cb);
  cond.value = false;
  plainBranch.value = null;
  tracker.trackDisposed(payload);
  return chosen;
}

ValueListenable<_TaggedPayload> _setupOrElsePlainNotifierSnapshot(
  DisposalLeakTracker tracker,
  BatchValueNotifier<_TaggedPayload?> primary,
  ValueNotifier<_TaggedPayload> plainFallback,
) {
  final payload = _TaggedPayload('orElsePlainNotifierPayload');
  tracker.trackCreated(payload, label: payload.tag);
  plainFallback.value = payload;

  final result = primary.readOnly.orElse(plainFallback);
  void cb() {}
  result.addListener(cb);
  primary.value = _TaggedPayload('replacement');
  plainFallback.value = _TaggedPayload('otherFallback');
  tracker.trackDisposed(payload);
  return result;
}

void _setupObserverCycles(DisposalLeakTracker tracker) {
  for (var i = 0; i < 40; i++) {
    final plain = ValueNotifier<int>(i);
    final obsPlain = ListenableTemporalObserver.attach<int>(
      plain,
      spec: SignalTemporalSpecs.invariant<int>('p', holds: (v) => v >= 0),
    );
    final batch = BatchValueNotifier<int>(i);
    final obsBatch = ListenableTemporalObserver.attach<int>(
      batch.readOnly,
      spec: SignalTemporalSpecs.invariant<int>('b', holds: (v) => v >= 0),
    );
    tracker.trackCreated(plain, label: 'plain_$i');
    tracker.trackCreated(obsPlain, label: 'obsPlain_$i');
    tracker.trackCreated(batch, label: 'batch_$i');
    tracker.trackCreated(obsBatch, label: 'obsBatch_$i');

    plain.value = i + 1;
    ListenableBatch.run(() => batch.value = i + 2);

    obsPlain.recordDispose();
    obsPlain.dispose();
    plain.dispose();
    obsBatch.recordDispose();
    obsBatch.dispose();
    batch.dispose();

    tracker.trackDisposed(obsPlain);
    tracker.trackDisposed(plain);
    tracker.trackDisposed(obsBatch);
    tracker.trackDisposed(batch);
  }
}

void main() {
  group('fp_listenable memory leak regressions', () {
    test(
      '3-hop Expando bridges and observer cycles are garbage collected',
      () async {
        final tracker = DisposalLeakTracker();
        _setupBridgeExpandoChain(tracker);
        _setupObserverCycles(tracker);

        final report = await tracker.collectLeaks(gcCycles: 3);
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );

    test('selective ValueListenables release inactive plain ValueNotifier '
        'snapshots on branch switch', () async {
      final tracker = DisposalLeakTracker();
      final cond = BatchValueNotifier<bool>(true);
      final plainBranch = ValueNotifier<_TaggedPayload?>(null);
      final otherBranch = BatchValueNotifier<_TaggedPayload?>(null);
      final keepIf = _setupIfPlainNotifierSnapshot(
        tracker,
        cond,
        plainBranch,
        otherBranch,
      );

      final primary = BatchValueNotifier<_TaggedPayload?>(null);
      final plainFallback = ValueNotifier<_TaggedPayload>(
        _TaggedPayload('initFallback'),
      );
      final keepOrElse = _setupOrElsePlainNotifierSnapshot(
        tracker,
        primary,
        plainFallback,
      );

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(keepIf.value, 0);
      expect(keepOrElse.value.tag, 'replacement');

      cond.dispose();
      plainBranch.dispose();
      otherBranch.dispose();
      primary.dispose();
      plainFallback.dispose();
    });

    testWidgets('ValueListenableSelector swap errors and unmount '
        'detach listeners cleanly', (WidgetTester tester) async {
      final first = BatchValueNotifier<int>(1);
      final second = BatchValueNotifier<int>(2);
      final throwingDerived = second.map<int>(
        (_) => throw StateError('sel boom'),
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableSelector<int, int>(
            valueListenable: first.readOnly,
            selector: (v) => v,
            builder: (_, v, _) => Text('$v'),
          ),
        ),
      );
      expect(first.hasListeners, isTrue);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableSelector<int, int>(
            valueListenable: throwingDerived,
            selector: (v) => v,
            builder: (_, v, _) => Text('$v'),
          ),
        ),
      );
      expect(tester.takeException(), isStateError);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(first.hasListeners, isFalse);
      expect(second.hasListeners, isFalse);

      first.dispose();
      second.dispose();
    });
  });
}
