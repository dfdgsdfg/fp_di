// Version-stamped memoization, custom equality suppression with instance
// retention, and zero-cost equality skipping on unobserved sources.
import 'package:fp_signal/fp_signal.dart';

final class _Snapshot {
  const _Snapshot(this.bucket, this.detail);

  final int bucket;
  final String detail;

  @override
  String toString() => 'Snapshot(bucket=$bucket, detail=$detail)';
}

void main() {
  var sourceEqualsCalls = 0;
  final source = MutableSignal<int>(
    1,
    equals: (int a, int b) {
      sourceEqualsCalls++;
      return a == b;
    },
  );

  var derivedEvals = 0;
  final byParity = source
      .map((int x) {
        derivedEvals++;
        return _Snapshot(x % 2, 'from-$x');
      })
      .distinct(equals: (_Snapshot a, _Snapshot b) => a.bucket == b.bucket);

  // Detached multi-hop reads memoize until source changes.
  final s1 = byParity.value;
  final s2 = byParity.value;
  print('Detached cache same=${identical(s1, s2)}, evals=$derivedEvals');

  // Equal per custom equals: prior Snapshot instance is retained.
  source.value = 3;
  final s3 = byParity.value;
  print(
    'Unchanged bucket -> retained same=${identical(s1, s3)} ($s3), '
    'unobserved source equalsCalls=$sourceEqualsCalls',
  );

  // Attach and watch notifications.
  var notifies = 0;
  void onChanged() {
    notifies++;
    print('  notify #$notifies -> ${byParity.value}');
  }

  byParity.addListener(onChanged);
  source.value = 5; // Same odd bucket -> 0 notifications.
  print('After write=5 (odd): notifies=$notifies');
  source.value = 6; // Even bucket -> 1 notification.
  print('After write=6 (even): notifies=$notifies');

  byParity.removeListener(onChanged);
  source.dispose();
}
