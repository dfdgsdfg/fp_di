import 'dart:math';

import 'package:temporal_prop/temporal_prop.dart';

enum _AccountTier { free, pro, enterprise }

typedef _QuotaConfig = ({
  _AccountTier tier,
  int quota,
  String tenantSlug,
  DateTime createdAt,
});

typedef _QuotaState = ({_AccountTier tier, int quota, int used});
typedef _QuotaSpec = TemporalSpec<_QuotaState, void, String, void, void>;

final _QuotaSpec _quotaSpec = _QuotaSpec.invariant(
  'UsedWithinQuota',
  holds: (s) => s.state!.used >= 0 && s.state!.used <= s.state!.quota,
);

final class _QuotaHost {
  _QuotaHost({required _QuotaConfig config, required this.buggyProOverflow})
    : tier = config.tier,
      quota = config.quota,
      tenantSlug = config.tenantSlug {
    monitor = _quotaSpec.createMonitor(name: 'QuotaHost')
      ..onCreate(initialState: state);
  }

  final _AccountTier tier;
  final int quota;
  final String tenantSlug;
  final bool buggyProOverflow;
  late final TemporalMonitor<_QuotaState, void, String, void, void> monitor;

  int used = 0;

  _QuotaState get state => (tier: tier, quota: quota, used: used);

  void consume(int amount) {
    final allow =
        (buggyProOverflow && tier == _AccountTier.pro) ||
        used + amount <= quota;
    if (!allow) return;
    used += amount;
    monitor.onStateChange(state, event: 'Consume($amount)');
  }

  void reset() {
    used = 0;
    monitor.onStateChange(state, event: 'Reset');
  }

  void dispose() => monitor.onDispose();
}

TemporalGenerator<_QuotaHost> _buildQuotaGenerator({
  required bool buggyProOverflow,
}) {
  final initGen = Gen.combine4(
    Gen.enumValue(_AccountTier.values),
    Gen.integer(min: 1, max: 50),
    Gen.slug(minLength: 2, maxLength: 12),
    Gen.dateTime(min: DateTime.utc(2024), max: DateTime.utc(2026)),
  ).map((t) => (tier: t.$1, quota: t.$2, tenantSlug: t.$3, createdAt: t.$4));

  return TemporalGenerator.withInitialState<_QuotaHost, _QuotaConfig>(
    name: buggyProOverflow ? 'BuggyProQuota' : 'SafeQuota',
    initialState: initGen,
    create: (config, _, _) =>
        _QuotaHost(config: config, buggyProOverflow: buggyProOverflow),
    actions: [
      PbtAction.withInput<_QuotaHost, int>(
        name: 'Consume',
        input: Gen.integer(min: 1, max: 25),
        run: (host, amount, _) => host.consume(amount),
      ),
      PbtAction<_QuotaHost>.sync('Reset', (host) => host.reset()),
    ],
    dispose: (host) => host.dispose(),
    requireTriggered: const ['UsedWithinQuota'],
  );
}

Future<void> main() async {
  // 1. Sample built-in app-domain generators deterministically.
  final rng = Random(2026);
  final sample = (
    tier: Gen.enumValue(_AccountTier.values).generate(rng).value,
    uuid: Gen.uuid().generate(rng).value,
    email: Gen.email().generate(rng).value,
    uri: Gen.uri().generate(rng).value,
    delay: Gen.duration(
      min: const Duration(milliseconds: 10),
      max: const Duration(seconds: 2),
    ).generate(rng).value,
    payload: Gen.jsonObject(maxDepth: 2, maxEntries: 2).generate(rng).value,
  );
  print(
    'App-domain sample: tier=${sample.tier.name}, uuid=${sample.uuid}, '
    'email=${sample.email}, delay=${sample.delay.inMilliseconds}ms',
  );

  // 2. Passing run across generated initial states, enums, and inputs.
  final safeRun = await runTemporalGenerator(
    _buildQuotaGenerator(buggyProOverflow: false),
    runs: 40,
    maxSteps: 10,
    seed: 2026,
    throwOnFailure: true,
  );
  print(safeRun.report!.formatSummary().trimRight());

  // 3. Joint shrinking across InitialState + action sequence + input payload.
  final buggyRun = await runTemporalGenerator(
    _buildQuotaGenerator(buggyProOverflow: true),
    runs: 40,
    maxSteps: 10,
    seed: 2026,
    throwOnFailure: false,
  );
  final failure = buggyRun.failure;
  if (buggyRun.passed ||
      failure == null ||
      failure.violation.propertyName != 'UsedWithinQuota') {
    throw StateError('Expected UsedWithinQuota failure on buggy pro quota.');
  }
  print(
    'Jointly shrank initial=${failure.initialStateDescription} '
    'and steps=${[for (final s in failure.minimalSteps) s.description]}',
  );
}
