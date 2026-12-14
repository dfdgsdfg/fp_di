import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/contract.dart' as contract;
import 'package:fp_listenable/fp_listenable.dart';

final class _FakeReadOnlyListenable<T>
    implements contract.SignalValueListenable<T> {
  _FakeReadOnlyListenable(this._owner);

  final _FakeWritableValueListenable<T> _owner;

  @override
  T get value => _owner.value;

  @override
  void addListener(VoidCallback listener) => _owner.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _owner.removeListener(listener);
}

final class _FakeWritableValueListenable<T>
    implements contract.WritableValueListenable<T> {
  _FakeWritableValueListenable(this._value);

  T _value;
  final Set<VoidCallback> _listeners = <VoidCallback>{};
  bool _disposed = false;

  @override
  late final contract.SignalValueListenable<T> readOnly =
      _FakeReadOnlyListenable<T>(this);

  @override
  T get value => _value;

  @override
  set value(T next) {
    if (_disposed || _value == next) return;
    _value = next;
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
  }

  @override
  bool get hasListeners => !_disposed && _listeners.isNotEmpty;

  @override
  bool get isDisposed => _disposed;

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_disposed) return;
    _listeners.remove(listener);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _listeners.clear();
  }
}

void main() {
  group('package:fp_listenable/contract.dart pure contracts', () {
    testWidgets(
      'WritableValueListenable fake works with widgets and combinators',
      (WidgetTester tester) async {
        final useUpper = _FakeWritableValueListenable<bool>(false);
        final text = _FakeWritableValueListenable<String>('hello');
        final upper = text.readOnly.map((String s) => s.toUpperCase());
        final lower = text.readOnly.map((String s) => s.toLowerCase());
        final display = useUpper.readOnly.choose(onTrue: upper, onFalse: lower);

        // Bridges seamlessly back to Signal<T>.
        expect(text.readOnly.asSignal(), isA<contract.Signal<String>>());
        expect(display.value, 'hello');

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: <Widget>[
                ValueListenableBuilder<String>(
                  valueListenable: display,
                  builder: (_, String val, _) => Text('v:$val'),
                ),
                ValueListenableSelector<String, int>(
                  valueListenable: display,
                  selector: (String s) => s.length,
                  builder: (_, int len, _) => Text('len:$len'),
                ),
              ],
            ),
          ),
        );

        expect(find.text('v:hello'), findsOneWidget);
        expect(find.text('len:5'), findsOneWidget);
        expect(useUpper.hasListeners, isTrue);
        expect(text.hasListeners, isTrue);

        useUpper.value = true;
        text.value = 'World!';
        await tester.pump();
        expect(find.text('v:WORLD!'), findsOneWidget);
        expect(find.text('len:6'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        expect(useUpper.hasListeners, isFalse);
        expect(text.hasListeners, isFalse);

        useUpper.dispose();
        text.dispose();
        expect(useUpper.isDisposed, isTrue);
      },
    );

    test(
      'BatchValueNotifier and derived views enforce write encapsulation',
      () {
        final notifier = BatchValueNotifier<int>(1);
        final readOnly = notifier.readOnly;
        final constant = ValueListenables.constant<int>(2);
        final mapped = readOnly.map((int x) => x + 1);
        final cond = BatchValueNotifier<bool>(true);
        final selective = cond.readOnly.choose(
          onTrue: readOnly,
          onFalse: mapped,
        );

        expect(notifier, isA<contract.WritableValueListenable<int>>());
        expect(notifier, isA<contract.WritableSignal<int>>());
        expect(notifier, isA<contract.BatchValueNotifiable<int>>());

        expect(readOnly, isA<contract.SignalValueListenable<int>>());
        expect(
          readOnly,
          isNot(isA<contract.WritableValueListenable<Object?>>()),
        );
        expect(readOnly, isNot(isA<contract.WritableSignal<Object?>>()));
        expect(
          constant,
          isNot(isA<contract.WritableValueListenable<Object?>>()),
        );
        expect(mapped, isNot(isA<contract.WritableValueListenable<Object?>>()));
        expect(
          selective,
          isNot(isA<contract.WritableValueListenable<Object?>>()),
        );

        bool sameInt(int a, int b) => a == b;
        final contract.ValueEquals<int> eq = sameInt;
        expect(eq(1, 1), isTrue);
        expect(
          const contract.SignalChoice<int, String>.left(7),
          isA<contract.SignalLeft<int, String>>(),
        );
        expect(
          const contract.SignalChoice<int, String>.right('done'),
          isA<contract.SignalRight<int, String>>(),
        );

        cond.dispose();
        notifier.dispose();
      },
    );
  });
}
