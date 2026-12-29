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

    testWidgets(
      'ValueListenableSelector guards unmounted _onValueChanged, preserves '
      'shared upstream on swap, and rolls back selector throws',
      (WidgetTester tester) async {
        // 1. Unmount from sibling listener on a snapshot-iterating notifier.
        final snapshotSource = _SnapshotValueNotifier<int>(0);
        final showSelector = ValueNotifier<bool>(true);
        late VoidCallback unmounter;
        unmounter = () {
          showSelector.value = false;
          snapshotSource.removeListener(unmounter);
        };
        snapshotSource.addListener(unmounter);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableBuilder<bool>(
              valueListenable: showSelector,
              builder: (_, bool show, _) => show
                  ? ValueListenableSelector<int, int>(
                      valueListenable: snapshotSource,
                      selector: (int v) => v,
                      builder: (_, int v, _) => Text('snap:$v'),
                    )
                  : const Text('hidden'),
            ),
          ),
        );
        snapshotSource.value = 1;
        await tester.pump();
        expect(find.text('hidden'), findsOneWidget);
        expect(snapshotSource.hasListeners, isFalse);

        // 2. Swapping between two branches over a shared upstream keeps it
        // attached without 1 -> 0 -> 1 thrash.
        var drops = 0;
        final shared = _DropCountingNotifier<int>(1, onDrop: () => drops++);
        final left = shared.map((int x) => x + 1);
        final right = shared.map((int x) => x + 2);

        Widget buildWith(ValueListenable<int> src, int Function(int) sel) =>
            Directionality(
              textDirection: TextDirection.ltr,
              child: ValueListenableSelector<int, int>(
                valueListenable: src,
                selector: sel,
                builder: (_, int v, _) => Text('v:$v'),
              ),
            );

        await tester.pumpWidget(buildWith(left, (int x) => x));
        expect(drops, 0);
        await tester.pumpWidget(buildWith(right, (int x) => x));
        expect(drops, 0);
        expect(find.text('v:3'), findsOneWidget);

        // 3. Throwing selector on didUpdateWidget detaches both sources cleanly
        // even if Flutter drops the root element without calling dispose().
        await tester.pumpWidget(
          buildWith(left, (int _) => throw StateError('bad selector')),
        );
        expect(tester.takeException(), isStateError);
        expect(shared.isListened, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(shared.isListened, isFalse);

        // 4. Throwing selector in initState detaches before dispose runs.
        await tester.pumpWidget(
          buildWith(left, (int _) => throw StateError('init selector fail')),
        );
        expect(tester.takeException(), isStateError);
        expect(shared.isListened, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(shared.isListened, isFalse);

        showSelector.dispose();
        snapshotSource.dispose();
        shared.dispose();
      },
    );
  });
}

final class _SnapshotValueNotifier<T> extends ValueNotifier<T> {
  _SnapshotValueNotifier(super.value);

  final List<VoidCallback> _raw = <VoidCallback>[];

  @override
  bool get hasListeners => _raw.isNotEmpty;

  @override
  void addListener(VoidCallback listener) => _raw.add(listener);

  @override
  void removeListener(VoidCallback listener) => _raw.remove(listener);

  @override
  void notifyListeners() {
    for (final fn in List<VoidCallback>.of(_raw)) {
      fn();
    }
  }
}

final class _DropCountingNotifier<T> extends ValueNotifier<T> {
  _DropCountingNotifier(super.value, {required this.onDrop});

  final VoidCallback onDrop;

  bool get isListened => hasListeners;

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      onDrop();
    }
  }
}
