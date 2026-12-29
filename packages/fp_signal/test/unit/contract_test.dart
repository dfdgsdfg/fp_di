import 'package:fp_signal/contract.dart' as contract;
import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';
import 'package:test/test.dart';

final class _FakeReadOnlySignal<T> implements contract.Signal<T> {
  _FakeReadOnlySignal(this._source);

  final _FakeWritableSignal<T> _source;

  @override
  T get value => _source.value;

  @override
  void addListener(contract.SignalListener listener) =>
      _source.addListener(listener);

  @override
  void removeListener(contract.SignalListener listener) =>
      _source.removeListener(listener);
}

final class _FakeWritableSignal<T> implements contract.WritableSignal<T> {
  _FakeWritableSignal(this._value, {this.equals});

  T _value;
  final contract.SignalEquals<T>? equals;
  final Set<contract.SignalListener> _listeners = <contract.SignalListener>{};
  bool _disposed = false;
  int addCalls = 0;
  int removeCalls = 0;

  @override
  late final contract.Signal<T> readOnly = _FakeReadOnlySignal<T>(this);

  @override
  T get value => _value;

  @override
  set value(T next) {
    if (_disposed) return;
    final equal = equals != null ? equals!(_value, next) : _value == next;
    if (equal) return;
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
  void addListener(contract.SignalListener listener) {
    if (_disposed) return;
    addCalls++;
    _listeners.add(listener);
  }

  @override
  void removeListener(contract.SignalListener listener) {
    if (_disposed) return;
    removeCalls++;
    _listeners.remove(listener);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _listeners.clear();
  }
}

final class _BridgeHub {
  int value = 1;
  int addCount = 0;
  int removeCount = 0;
  final contract.UniqueIdentityKey identity = contract.UniqueIdentityKey('hub');
  final Set<contract.SignalListener> _listeners = <contract.SignalListener>{};

  void add(contract.SignalListener listener) {
    addCount++;
    _listeners.add(listener);
  }

  void remove(contract.SignalListener listener) {
    removeCount++;
    _listeners.remove(listener);
  }

  void setAndNotify(int next) {
    value = next;
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
  }
}

final class _FakeBridgeSignal<T> implements contract.SignalBridge<T> {
  _FakeBridgeSignal(this._hub, this._read, {this.debugLabel});

  final _BridgeHub _hub;
  final T Function(int raw) _read;

  @override
  contract.UniqueIdentityKey get sourceIdentity => _hub.identity;

  @override
  final String? debugLabel;

  @override
  T get value => _read(_hub.value);

  @override
  void addListener(contract.SignalListener listener) => _hub.add(listener);

  @override
  void removeListener(contract.SignalListener listener) =>
      _hub.remove(listener);
}

final class _FakeBatchSource<T> implements contract.BatchSignalNotifiable<T> {
  _FakeBatchSource(this._committed, {this.debugLabel});

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  final Set<contract.SignalListener> _listeners = <contract.SignalListener>{};

  @override
  final String? debugLabel;

  @override
  int get version => _version;

  @override
  T get value =>
      (_hasStaged && SignalBatch.isBatching) ? _staged as T : _committed;

  set value(T next) {
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  @override
  void addListener(contract.SignalListener listener) =>
      _listeners.add(listener);

  @override
  void removeListener(contract.SignalListener listener) =>
      _listeners.remove(listener);

  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (_committed == next) return false;
    _committed = next;
    _version++;
    return _listeners.isNotEmpty;
  }

  @override
  void notifyBatchListeners() {
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

void main() {
  group('package:fp_signal/contract.dart pure contracts', () {
    test('standalone WritableSignal fake composes across derived graphs', () {
      final flag = _FakeWritableSignal<bool>(false);
      final fake = _FakeWritableSignal<int>(10);
      final nullable = _FakeWritableSignal<int?>(null);

      final doubled = fake.readOnly.map((int x) => x * 2);
      final sum = (fake.readOnly, doubled).zip.mapN((int a, int b) => a + b);
      final chosen = flag.readOnly.choose(onTrue: sum, onFalse: doubled);
      final withFallback = nullable.readOnly.orElse(chosen);

      expect(withFallback.value, 20);
      expect(fake.hasListeners, isFalse);
      expect(flag.hasListeners, isFalse);

      final log = <int>[];
      void onChanged() => log.add(withFallback.value);
      withFallback.addListener(onChanged);

      expect(flag.hasListeners, isTrue);
      expect(fake.hasListeners, isTrue);
      expect(nullable.hasListeners, isTrue);

      fake.value = 15;
      expect(withFallback.value, 30);
      flag.value = true;
      expect(withFallback.value, 45);
      nullable.value = 99;
      expect(withFallback.value, 99);
      expect(fake.hasListeners, isFalse);

      expect(SignalShapeGraph.of(withFallback).nodeCount, greaterThan(1));

      withFallback.removeListener(onChanged);
      expect(flag.hasListeners, isFalse);
      expect(nullable.hasListeners, isFalse);
      expect(log, <int>[30, 45, 99]);

      flag.dispose();
      fake.dispose();
      nullable.dispose();
      expect(fake.isDisposed, isTrue);
    });

    test('SignalBridge implementations share sourceIdentity in diamonds', () {
      final hub = _BridgeHub();
      final intView = _FakeBridgeSignal<int>(
        hub,
        (int v) => v,
        debugLabel: 'i',
      );
      final objView = _FakeBridgeSignal<Object?>(
        hub,
        (int v) => v * 10,
        debugLabel: 'o',
      );
      final joined = (
        intView,
        objView,
      ).zip.mapN((int a, Object? b) => '$a:${b as int}');

      final seen = <String>[];
      void onJoined() => seen.add(joined.value);
      joined.addListener(onJoined);
      expect(hub.addCount, 1);

      hub.setAndNotify(3);
      expect(seen, <String>['3:30']);

      joined.removeListener(onJoined);
      expect(hub.removeCount, 1);
    });

    test('BatchSignalNotifiable contract joins SignalBatch.run commits', () {
      final custom = _FakeBatchSource<int>(1, debugLabel: 'custom');
      final derived = custom.map((int x) => x * 5);
      final seen = <int>[];
      void onDerived() => seen.add(derived.value);
      derived.addListener(onDerived);

      SignalBatch.run(() {
        custom.value = 4;
        expect(custom.value, 4);
        custom.value = 6;
      });
      expect(seen, <int>[30]);

      // Async callback rejection triggers discardStaged().
      expect(
        () => SignalBatch.run<Object?>(() {
          custom.value = 99;
          return Future<void>.value();
        }),
        throwsArgumentError,
      );
      expect(custom.value, 6);
      expect(derived.value, 30);

      derived.removeListener(onDerived);
    });

    test(
      'read-only views, constants, and combinators hide write contracts',
      () {
        final mutable = MutableSignal<int>(1);
        final readOnly = mutable.readOnly;
        final constant = Signals.constant<int>(2);
        final mapped = readOnly.map((int x) => x + 1);
        final selective = Signals.constant<bool>(
          true,
        ).choose(onTrue: readOnly, onFalse: constant);

        expect(mutable, isA<contract.WritableSignal<int>>());
        expect(mutable, isA<contract.BatchSignalNotifiable<int>>());

        expect(readOnly, isNot(isA<contract.WritableSignal<Object?>>()));
        expect(readOnly, isNot(isA<contract.BatchSignalNotifiable<Object?>>()));
        expect(constant, isNot(isA<contract.WritableSignal<Object?>>()));
        expect(mapped, isNot(isA<contract.WritableSignal<Object?>>()));
        expect(selective, isNot(isA<contract.WritableSignal<Object?>>()));

        expect(
          const contract.SignalChoice<int, String>.left(1),
          isA<contract.SignalLeft<int, String>>(),
        );
        expect(
          const contract.SignalChoice<int, String>.right('ok'),
          isA<contract.SignalRight<int, String>>(),
        );

        mutable.dispose();
      },
    );
  });
}
