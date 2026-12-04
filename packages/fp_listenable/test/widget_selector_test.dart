import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';

final class _State {
  const _State(this.a, this.b);

  final int a;
  final int b;
}

final class _CustomHost<T>
    with ChangeNotifier
    implements BatchValueNotifiable<T> {
  _CustomHost(this._committed);

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;

  @override
  String? get debugLabel => 'customHost';

  @override
  int get version => _version;

  @override
  T get value => _hasStaged ? _staged as T : _committed;

  void write(T next) {
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
  }

  @override
  bool get hasListeners => super.hasListeners;

  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return false;
    if (hasListeners && _committed == next) return false;
    _committed = next;
    _version++;
    return hasListeners;
  }

  @override
  void notifyBatchListeners() => notifyListeners();

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

void main() {
  group('V-T-RT-VL-006 Flutter ValueListenableBuilder & Selector', () {
    testWidgets('ValueListenableBuilder works with sources and derived nodes', (
      WidgetTester tester,
    ) async {
      final notifier = BatchValueNotifier<int>(1);
      final host = _CustomHost<int>(10);
      final sum = CombiningValueListenable2<int, int, int>(
        source1: notifier.readOnly,
        source2: host,
        combiner: (int x, int y) => x + y,
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableBuilder<int>(
            valueListenable: sum,
            builder: (BuildContext context, int val, Widget? _) =>
                Text('sum:$val'),
          ),
        ),
      );

      expect(find.text('sum:11'), findsOneWidget);
      expect(notifier.hasListeners, isTrue);
      expect(host.hasListeners, isTrue);

      ListenableBatch.run(() {
        notifier.value = 5;
        host.write(20);
      });
      await tester.pump();
      expect(find.text('sum:25'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(notifier.hasListeners, isFalse);
      expect(host.hasListeners, isFalse);

      notifier.dispose();
      host.dispose();
    });

    testWidgets(
      'ValueListenableSelector filters slices, preserves child, swaps source, '
      'updates selector, and detaches on dispose',
      (WidgetTester tester) async {
        final s1 = BatchValueNotifier<_State>(const _State(1, 100));
        final s2 = BatchValueNotifier<_State>(const _State(9, 200));
        const staticChild = SizedBox(key: ValueKey<String>('static'));

        var builds = 0;
        Widget? seenChild;

        Widget buildSelector(
          ValueListenable<_State> listenable,
          int Function(_State) selector,
        ) => Directionality(
          textDirection: TextDirection.ltr,
          child: ValueListenableSelector<_State, int>(
            valueListenable: listenable,
            selector: selector,
            builder: (BuildContext context, int selected, Widget? child) {
              builds++;
              seenChild = child;
              return Column(children: <Widget>[Text('sel:$selected'), ?child]);
            },
            child: staticChild,
          ),
        );

        await tester.pumpWidget(buildSelector(s1.readOnly, (_State s) => s.a));
        expect(find.text('sel:1'), findsOneWidget);
        expect(builds, 1);
        expect(identical(seenChild, staticChild), isTrue);
        expect(s1.hasListeners, isTrue);

        // Unrelated slice `b` updates: 0 selector rebuilds.
        s1.value = const _State(1, 999);
        await tester.pump();
        expect(builds, 1);
        expect(find.text('sel:1'), findsOneWidget);

        // Matching slice `a` updates: rebuilds once with identical static
        // child.
        s1.value = const _State(2, 999);
        await tester.pump();
        expect(builds, 2);
        expect(identical(seenChild, staticChild), isTrue);
        expect(find.text('sel:2'), findsOneWidget);

        // Updating selector closure with the SAME valueListenable shows new
        // slice.
        await tester.pumpWidget(buildSelector(s1.readOnly, (_State s) => s.b));
        expect(builds, 3);
        expect(find.text('sel:999'), findsOneWidget);
        expect(s1.hasListeners, isTrue);

        // Swapping valueListenable detaches old source and attaches new source.
        await tester.pumpWidget(buildSelector(s2.readOnly, (_State s) => s.a));
        expect(s1.hasListeners, isFalse);
        expect(s2.hasListeners, isTrue);
        expect(find.text('sel:9'), findsOneWidget);

        // Unmount detaches synchronously.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(s1.hasListeners, isFalse);
        expect(s2.hasListeners, isFalse);

        s1.dispose();
        s2.dispose();
      },
    );
  });
}
