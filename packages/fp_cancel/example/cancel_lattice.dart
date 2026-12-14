import 'package:fp_cancel/fp_cancel.dart';

/// Custom domain cause extending [CancelReason].
final class SupersededReason extends CancelReason {
  const SupersededReason(this.requestId);

  final int requestId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SupersededReason && other.requestId == requestId;

  @override
  int get hashCode => Object.hash(SupersededReason, requestId);

  @override
  String toString() => 'SupersededReason($requestId)';
}

void main() {
  // 1. Bounded distributive lattice identities preserve references.
  final a = CancelSource();
  final b = CancelSource();
  final c = CancelSource();
  final d = CancelSource();

  assert(identical(a.token | CancelToken.never, a.token));
  assert(identical(a.token & CancelToken.cancelled(), a.token));
  assert(identical(a.token & CancelToken.never, CancelToken.never));

  // 2. Diamond deduplication: (c | b) & (c | d) fires its listener once.
  final diamond = (c.token | b.token) & (c.token | d.token);
  var diamondFires = 0;
  diamond.addListener(() => diamondFires++);
  c.cancel(const SupersededReason(42));
  assert(diamond.isCancelled);
  assert(diamondFires == 1);
  assert(
    diamond.reason ==
        const CombinedCancelReason([
          SupersededReason(42),
          SupersededReason(42),
        ]),
  );

  // 3. Lazy timeout joined with an early parent cancels its timer on exit.
  final guarded = a.token | CancelToken.timeout(const Duration(minutes: 5));
  var timeoutHit = false;
  guarded.addListener(() => timeoutHit = true);
  a.cancel(const ExternalCancelReason('user-abort'));
  assert(timeoutHit);
  assert(guarded.reason == const ExternalCancelReason('user-abort'));

  // 4. Parent link & non-cancelling dispose().
  final parent = CancelSource();
  final detachedChild = CancelSource(parent: parent.token);
  detachedChild.dispose();
  parent.cancel(const DisposedCancelReason());
  assert(!detachedChild.isCancelled);

  // 5. Listener error isolation across fast-paths and sources.
  final reported = <Object>[];
  var reachedSibling = false;
  final isolated = CancelSource(
    onListenerError: (error, _) => reported.add(error),
  );
  isolated.addListener(() => throw StateError('listener-1-failed'));
  isolated.addListener(() => reachedSibling = true);
  isolated.cancel();
  assert(reachedSibling);
  assert(reported.length == 1);

  print(
    'lattice ok: diamond=$diamondFires reason=${diamond.reason} '
    'errors=${reported.length}',
  );
}
