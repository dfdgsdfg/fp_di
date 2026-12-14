import 'package:fp_cancel/fp_cancel.dart';
import 'package:test/test.dart';

void main() {
  group('cancel cost', () {
    const bound = Duration(seconds: 1);

    test('source.20000_create_cancel_zero_listeners within 1 s', () {
      const iterations = 20000;
      const reason = ExternalCancelReason('bench');

      for (var i = 0; i < 1000; i++) {
        CancelSource().cancel(reason);
      }

      var cancelledCount = 0;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        final source = CancelSource();
        source.cancel(reason);
        if (source.isCancelled) cancelledCount++;
      }
      sw.stop();

      print(
        'source.20000_create_cancel_zero_listeners: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(cancelledCount, iterations);
      expect(sw.elapsed, lessThan(bound));
    });

    test('lattice.10000_any_all_attach_detach_cancel within 1 s', () {
      const iterations = 10000;
      const reason = ExternalCancelReason('lattice');

      for (var i = 0; i < 500; i++) {
        final a = CancelSource();
        final b = CancelSource();
        final joined = a.token | b.token;
        final off = joined.addListener(() {});
        off();
        a.cancel(reason);
      }

      var observed = 0;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        final a = CancelSource();
        final b = CancelSource();
        final combined = (a.token | b.token) & a.token;
        final off = combined.addListener(() => observed++);
        if (i.isEven) {
          off();
        }
        a.cancel(reason);
      }
      sw.stop();

      print(
        'lattice.10000_any_all_attach_detach_cancel: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(observed, iterations ~/ 2);
      expect(sw.elapsed, lessThan(bound));
    });

    test('scope_and_task.10000_sync_fast_path_runs within 1 s', () {
      const iterations = 10000;
      final pipeline = CancelTask.value(
        3,
      ).map((n) => n * 2).tap((_, _) {}).andThen((_, n) => n + 1);

      for (var i = 0; i < 500; i++) {
        CancelScope.run<int>((scope) => scope.runTask(pipeline));
      }

      var sum = 0;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        sum += CancelScope.run<int>((scope) => scope.runTask(pipeline)) as int;
      }
      sw.stop();

      print(
        'scope_and_task.10000_sync_fast_path_runs: '
        '${sw.elapsedMicroseconds / 1000.0} ms',
      );
      expect(sum, iterations * 7);
      expect(sw.elapsed, lessThan(bound));
    });
  });
}
