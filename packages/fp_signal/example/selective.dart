// Selective Applicative branching: active-branch-only subscriptions,
// SignalBatch.run switches, and SignalShapeGraph dashed branch inspection.
//
//   dart run packages/fp_signal/example/selective.dart
import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/tooling.dart';

void main() {
  final isVip = MutableSignal<bool>(false, debugLabel: 'isVip');
  final regularRate = MutableSignal<int>(100, debugLabel: 'regularRate');
  final vipRate = MutableSignal<int>(70, debugLabel: 'vipRate');
  final promoCode = MutableSignal<String?>('SPRING', debugLabel: 'promo');

  // Inactive branch keeps zero upstream listeners and zero evaluations.
  final activeRate = isVip.readOnly.choose(
    onTrue: vipRate.readOnly,
    onFalse: regularRate.readOnly,
    debugLabel: 'activeRate',
  );
  final effectivePromo = promoCode.readOnly.orElse(
    Signals.constant<String>('NONE'),
    debugLabel: 'effectivePromo',
  );
  final gatedVipBonus = isVip.readOnly.when(
    vipRate.readOnly,
    debugLabel: 'vipBonus',
  );

  // Two-way SignalChoice branching with .branch and .select.
  final mode = MutableSignal<SignalChoice<int, String>>(
    const SignalLeft<int, String>(10),
    debugLabel: 'mode',
  );
  final formatted = mode.readOnly.branch<String>(
    onLeft: vipRate.readOnly.map(
      (int r) =>
          (int n) => 'left:${n * r}',
    ),
    onRight: Signals.constant<String Function(String)>(
      (String s) => 'right:$s',
    ),
    debugLabel: 'formatted',
  );
  final scaledOrConstant = mode.readOnly.select(
    Signals.constant<String Function(int)>((int n) => 'selected:${n * 2}'),
    debugLabel: 'scaled',
  );

  void onRate() => print('activeRate -> ${activeRate.value}');
  activeRate.addListener(onRate);
  print(
    'initial=${activeRate.value}, vipHasListeners=${vipRate.hasListeners}, '
    'regularHasListeners=${regularRate.hasListeners}',
  );

  // Inactive branch writes trigger zero updates.
  vipRate.value = 60;
  print('after inactive vip write: ${activeRate.value}');

  // Glitch-free batched branch switch updates active branch & listener once.
  SignalBatch.run(() {
    isVip.value = true;
    vipRate.value = 50;
    regularRate.value = 999;
  });
  print(
    'switched=${activeRate.value}, vipHasListeners=${vipRate.hasListeners}, '
    'regularHasListeners=${regularRate.hasListeners}',
  );

  // Static shape over-approximates both branches with dashed edges (-.->).
  final shape = SignalShapeGraph.of(activeRate);
  print('promo=${effectivePromo.value}, bonus=${gatedVipBonus.value}');
  print('formatted=${formatted.value}, scaled=${scaledOrConstant.value}');
  print(
    'shape nodes=${shape.nodeCount}, depth=${shape.depth}, '
    'hasDashed=${shape.toMermaid().contains('-.->')}',
  );

  activeRate.removeListener(onRate);
  isVip.dispose();
  regularRate.dispose();
  vipRate.dispose();
  promoCode.dispose();
  mode.dispose();
}
