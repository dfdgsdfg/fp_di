import 'package:temporal_prop/temporal_prop.dart';

typedef _BudgetState = ({int remaining, bool frozen});
typedef _BudgetSpec = TemporalSpec<_BudgetState, void, String, void, void>;

final _BudgetSpec _coreBudgetSpec = _BudgetSpec.all([
  _BudgetSpec.invariant(
    'NonNegativeRemaining',
    holds: (s) => s.state!.remaining >= 0,
  ),
  _BudgetSpec.transition(
    'FrozenNeverSpends',
    (prev, next, _) => !prev.frozen || next.remaining == prev.remaining,
  ),
]);

// Override a rule cleanly without mutating the original spec.
final _BudgetSpec _vipBudgetSpec = _coreBudgetSpec.overriddenBy(
  _BudgetSpec.invariant(
    'NonNegativeRemaining',
    holds: (s) => s.state!.remaining >= -10,
  ),
);

typedef _AccountState = ({bool active, _BudgetState budget});

// Lift sub-component spec onto parent state with contravariant mapping + guard.
final TemporalSpec<_AccountState, void, String, void, void> _accountSpec =
    _coreBudgetSpec
        .contramapState<_AccountState>((account) => account.budget)
        .prefixed('budget.')
        .when((s) => s.state?.active ?? false);

final class _BudgetAccount {
  _BudgetAccount({required int initial})
    : _state = (active: true, budget: (remaining: initial, frozen: false)) {
    TemporalRegistry.attachSpec<_AccountState, void, String, void, void>(
      this,
      name: 'BudgetAccount',
      spec: () => _accountSpec,
      initialState: _state,
    );
  }

  _AccountState _state;

  void spend(int amount) {
    _state = (
      active: _state.active,
      budget: (
        remaining: _state.budget.remaining - amount,
        frozen: _state.budget.frozen,
      ),
    );
    TemporalRegistry.record<_AccountState, void, String, void, void>(
      this,
      (m) => m.onStateChange(_state, event: 'Spend'),
    );
  }

  void freeze() {
    _state = (
      active: _state.active,
      budget: (remaining: _state.budget.remaining, frozen: true),
    );
    TemporalRegistry.record<_AccountState, void, String, void, void>(
      this,
      (m) => m.onStateChange(_state, event: 'Freeze'),
    );
  }

  void dispose() {
    TemporalRegistry.record<_AccountState, void, String, void, void>(
      this,
      (m) => m.onDispose(),
    );
  }
}

void main() {
  // Enable runtime monitoring outside TemporalTestZone for this CLI example.
  TemporalRegistry.enabled = true;

  // 1. Algebraic TemporalSpec composition & opt-in runtime monitor.
  final account = _BudgetAccount(initial: 100);
  account.spend(40);
  account.freeze();
  account.spend(0);
  account.dispose();
  print(
    'Composed spec names=${_accountSpec.propertyNames.toList()..sort()}, '
    'VIP rules=${_vipBudgetSpec.length}',
  );

  // 2. Stateless PBT: list reversal is an involution.
  final reverseReport = forAll<List<int>>(
    Gen.list(Gen.integer(min: -100, max: 100), maxLength: 30),
    (xs) {
      final twice = xs.reversed.toList().reversed.toList();
      if (twice.length != xs.length) {
        throw StateError('Length changed after double reverse.');
      }
      for (var i = 0; i < xs.length; i++) {
        if (twice[i] != xs[i]) {
          throw StateError('Element mismatch at index $i.');
        }
      }
    },
    runs: 150,
    seed: 2026,
  );
  print(reverseReport.formatSummary().trimRight());

  // 3. Stateless PBT negative control showing Rose-tree shrinking.
  try {
    forAll<List<int>>(
      Gen.list(Gen.integer(min: 0, max: 100), maxLength: 20),
      (xs) {
        if (xs.any((x) => x > 42)) {
          throw StateError('Found element > 42');
        }
      },
      runs: 150,
      seed: 2026,
    );
    throw StateError('Expected StatelessPropertyFailure');
  } on StatelessPropertyFailure<List<int>> catch (failure) {
    print(
      'Rose-tree shrank list failure: '
      '${failure.originalValue} -> ${failure.shrunkValue} '
      '(${failure.shrinkSteps} shrink steps)',
    );
  }
}
