import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';
// Verify zero ambiguous extension conflicts when both packages are imported.
import 'package:fp_signal/fp_signal.dart';

final class _TrackedValueNotifier<T> extends ValueNotifier<T> {
  _TrackedValueNotifier(super.value);

  int addCalls = 0;
  int removeCalls = 0;

  bool get isTrackedAttached => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    addCalls++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    removeCalls++;
    super.removeListener(listener);
  }
}

final class _TrackedTextController extends TextEditingController {
  _TrackedTextController({super.text});

  int addCalls = 0;
  int removeCalls = 0;

  bool get isTrackedAttached => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    addCalls++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    removeCalls++;
    super.removeListener(listener);
  }
}

void main() {
  group('V-T-RT-VL-010 Selective Applicative combinators', () {
    test(
      'Select/Branch/If/OrElse classes & extensions work with 0 ambiguous calls',
      () {
        final choiceSrc = BatchValueNotifier<SignalChoice<int, int>>(
          const SignalLeft<int, int>(3),
        );
        final leftSrc = _TrackedValueNotifier<int>(10);
        final rightSrc = _TrackedValueNotifier<int>(5);
        final onLeftFn = leftSrc.map(
          (int d) =>
              (int x) => x + d,
        );
        final onRightFn = rightSrc.map(
          (int m) =>
              (int x) => x * m,
        );

        // Class constructors over ValueListenable / SignalValueListenable.
        final classSelected = SelectValueListenable<int, int>(
          selector: choiceSrc,
          onLeft: onLeftFn,
        );
        final classBranched = BranchValueListenable<int, int, int>(
          selector: choiceSrc,
          onLeft: onLeftFn,
          onRight: onRightFn,
        );
        final cond = ValueNotifier<bool>(true);
        final tBranch = _TrackedTextController(text: 'alpha');
        final fBranch = _TrackedTextController(text: 'beta');
        final classIf = IfValueListenable<TextEditingValue>(
          condition: cond,
          onTrue: tBranch,
          onFalse: fBranch,
        );

        final opt = BatchValueNotifier<String?>(null);
        final fb = _TrackedValueNotifier<String>('fallback');
        final classOrElse = OrElseValueListenable<String>(
          source: opt,
          fallback: fb,
        );

        // Extension methods on ValueListenable (plain Flutter ValueNotifier).
        final vlChoice = ValueNotifier<SignalChoice<int, int>>(
          const SignalLeft<int, int>(1),
        );
        final vlSelected = vlChoice.select(onLeftFn);
        final vlBranched = vlChoice.branch(
          onLeft: onLeftFn,
          onRight: onRightFn,
        );
        final vlChosen = cond.choose(onTrue: tBranch, onFalse: fBranch);
        final vlWhen = cond.when(tBranch);
        final vlOpt = ValueNotifier<int?>(null);
        final vlOrElse = vlOpt.orElse(leftSrc);

        // Extension methods on SignalValueListenable with fp_signal in scope.
        final sigSelected = choiceSrc.select(onLeftFn);
        final sigBranched = choiceSrc.branch(
          onLeft: onLeftFn,
          onRight: onRightFn,
        );
        final sigCond = BatchValueNotifier<bool>(true);
        final sigChosen = sigCond.choose(
          onTrue: opt.map((String? s) => s?.length ?? 0),
          onFalse: rightSrc,
        );
        final sigWhen = sigCond.when(rightSrc);
        final sigOrElse = opt.orElse(fb);

        // Also ensure Signal from fp_signal coexists without shadowing.
        expect(sigSelected, isA<SignalValueListenable<int>>());
        expect(sigBranched, isA<SignalValueListenable<int>>());
        expect(sigChosen, isA<SignalValueListenable<int>>());
        expect(sigWhen, isA<SignalValueListenable<int?>>());
        expect(sigOrElse, isA<SignalValueListenable<String>>());
        expect(vlSelected, isA<SignalValueListenable<int>>());
        expect(vlBranched, isA<SignalValueListenable<int>>());
        expect(vlChosen, isA<SignalValueListenable<TextEditingValue>>());
        expect(vlWhen, isA<SignalValueListenable<TextEditingValue?>>());
        expect(vlOrElse, isA<SignalValueListenable<int>>());
        expect(Signals.constant(0), isA<Signal<int>>());

        void noop() {}
        classSelected.addListener(noop);
        expect(classSelected.value, 13);
        expect(leftSrc.isTrackedAttached, isTrue);
        expect(rightSrc.isTrackedAttached, isFalse);
        choiceSrc.value = const SignalRight<int, int>(99);
        expect(classSelected.value, 99);
        expect(leftSrc.isTrackedAttached, isFalse);
        classSelected.removeListener(noop);

        classBranched.addListener(noop);
        expect(classBranched.value, 99 * 5);
        expect(rightSrc.isTrackedAttached, isTrue);
        expect(leftSrc.isTrackedAttached, isFalse);
        choiceSrc.value = const SignalLeft<int, int>(4);
        expect(classBranched.value, 14);
        expect(leftSrc.isTrackedAttached, isTrue);
        expect(rightSrc.isTrackedAttached, isFalse);
        classBranched.removeListener(noop);

        // Plain TextEditingController active-branch-only attachment.
        classIf.addListener(noop);
        expect(classIf.value.text, 'alpha');
        expect(tBranch.isTrackedAttached, isTrue);
        expect(fBranch.isTrackedAttached, isFalse);
        cond.value = false;
        expect(classIf.value.text, 'beta');
        expect(tBranch.isTrackedAttached, isFalse);
        expect(fBranch.isTrackedAttached, isTrue);
        fBranch.text = 'gamma';
        expect(classIf.value.text, 'gamma');
        tBranch.text = 'ignored';
        expect(tBranch.isTrackedAttached, isFalse);
        classIf.removeListener(noop);
        expect(tBranch.isTrackedAttached, isFalse);
        expect(fBranch.isTrackedAttached, isFalse);

        classOrElse.addListener(noop);
        expect(classOrElse.value, 'fallback');
        expect(fb.isTrackedAttached, isTrue);
        opt.value = 'present';
        expect(classOrElse.value, 'present');
        expect(fb.isTrackedAttached, isFalse);
        classOrElse.removeListener(noop);
        expect(fb.isTrackedAttached, isFalse);

        choiceSrc.dispose();
        leftSrc.dispose();
        rightSrc.dispose();
        cond.dispose();
        tBranch.dispose();
        fBranch.dispose();
        opt.dispose();
        fb.dispose();
        vlChoice.dispose();
        vlOpt.dispose();
        sigCond.dispose();
      },
    );

    testWidgets(
      'ListenableBatch.run branch switch triggers at most 1 widget rebuild',
      (WidgetTester tester) async {
        final cond = BatchValueNotifier<bool>(true);
        final left = BatchValueNotifier<int>(10);
        final right = BatchValueNotifier<int>(200);
        final chosen = cond.choose(
          onTrue: left.map((int v) => v + 1),
          onFalse: right.map((int v) => v + 2),
        );

        var builderBuilds = 0;
        var selectorBuilds = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: <Widget>[
                ValueListenableBuilder<int>(
                  valueListenable: chosen,
                  builder: (BuildContext context, int value, Widget? child) {
                    builderBuilds++;
                    return Text('b:$value');
                  },
                ),
                ValueListenableSelector<int, int>(
                  valueListenable: chosen,
                  selector: (int v) => v * 10,
                  builder:
                      (BuildContext context, int projected, Widget? child) {
                        selectorBuilds++;
                        return Text('s:$projected');
                      },
                ),
              ],
            ),
          ),
        );

        expect(find.text('b:11'), findsOneWidget);
        expect(find.text('s:110'), findsOneWidget);
        expect(builderBuilds, 1);
        expect(selectorBuilds, 1);
        expect(left.hasListeners, isTrue);
        expect(right.hasListeners, isFalse);

        // Coalesced batch flips condition and updates both branches.
        ListenableBatch.run(() {
          cond.value = false;
          right.value = 300;
          left.value = 999;
        });
        await tester.pump();

        expect(find.text('b:302'), findsOneWidget);
        expect(find.text('s:3020'), findsOneWidget);
        expect(builderBuilds, 2);
        expect(selectorBuilds, 2);
        expect(left.hasListeners, isFalse);
        expect(right.hasListeners, isTrue);

        // Inactive branch write causes 0 widget rebuilds.
        left.value = 1000;
        await tester.pump();
        expect(builderBuilds, 2);
        expect(selectorBuilds, 2);

        // Unmount cleans up active branch subscriptions.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(cond.hasListeners, isFalse);
        expect(left.hasListeners, isFalse);
        expect(right.hasListeners, isFalse);

        cond.dispose();
        left.dispose();
        right.dispose();
      },
    );

    test(
      'ValueShapeGraph over-approximates branches with dashed Mermaid edges',
      () {
        final cond = _TrackedValueNotifier<bool>(true);
        final shared = _TrackedValueNotifier<int>(5);
        var evals = 0;
        final tBranch = shared.map((int x) {
          evals++;
          return x + 1;
        }, debugLabel: 'tBranch');
        final fBranch = shared.map((int x) {
          evals++;
          return x * 2;
        }, debugLabel: 'fBranch');
        final root = cond.choose(onTrue: tBranch, onFalse: fBranch);

        final shape = ValueShapeGraph.of(root);
        expect(cond.addCalls, 0);
        expect(shared.addCalls, 0);
        expect(evals, 0);
        expect(shape.hasDiamond, isTrue);
        expect(shape.depth, 2);
        expect(shape.nodeCount, 5);
        expect(
          shape.sources,
          containsAll(<ValueListenable<Object?>>[cond, shared]),
        );
        final mermaid = shape.toMermaid();
        expect(mermaid, contains('-->'));
        expect(mermaid, contains('-.->'));

        cond.dispose();
        shared.dispose();
      },
    );
  });
}
