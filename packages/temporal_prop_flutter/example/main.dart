import 'dart:async';

import 'package:flutter/material.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef _CounterSpec = TemporalSpec<int, void, String, void, void>;

final _CounterSpec _counterSpec = _CounterSpec.all([
  _CounterSpec.invariant('NonNegativeCount', holds: (s) => (s.state ?? 0) >= 0),
  _CounterSpec.invariant(
    'NoPendingTimerOnDispose',
    when: (s) => s.kind == TemporalStepKind.dispose,
    holds: (s) => (s.asyncEnv?.activeTimers ?? 0) == 0,
  ),
], debugLabel: 'CounterHostSpec');

final class _CounterHost {
  final Set<Timer> _timers = <Timer>{};
  final void Function()? onChanged;
  int count = 0;

  _CounterHost({this.onChanged});

  void init() {
    TemporalRegistry.attachSpec<int, void, String, void, void>(
      this,
      spec: () => _counterSpec,
      initialState: count,
    );
  }

  void incrementAfterDelay() {
    TemporalAsyncZone.run<void, int, void, String, void, void>(this, () {
      late final Timer timer;
      timer = Timer(const Duration(milliseconds: 50), () {
        _timers.remove(timer);
        count++;
        onChanged?.call();
        TemporalRegistry.record<int, void, String, void, void>(
          this,
          (m) => m.onStateChange(count, event: 'Increment'),
        );
      });
      _timers.add(timer);
    });
  }

  void dispose() {
    for (final timer in _timers.toList(growable: false)) {
      timer.cancel();
    }
    _timers.clear();
    TemporalRegistry.record<int, void, String, void, void>(
      this,
      (m) => m.onDispose(),
    );
  }
}

void main() => runApp(const TemporalCounterApp());

/// Minimal Flutter application demonstrating [TemporalWidgetScope] and
/// [TemporalAsyncZone].
class TemporalCounterApp extends StatefulWidget {
  /// Creates a [TemporalCounterApp].
  const TemporalCounterApp({super.key});

  @override
  State<TemporalCounterApp> createState() => _TemporalCounterAppState();
}

class _TemporalCounterAppState extends State<TemporalCounterApp> {
  late final _CounterHost _host;

  @override
  void initState() {
    super.initState();
    _host = _CounterHost(
      onChanged: () {
        if (mounted) setState(() {});
      },
    )..init();
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: TemporalWidgetScope<int, void, String, void, void>(
        host: _host,
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('temporal_prop_flutter')),
          body: Center(child: Text('Count: ${_host.count}')),
          floatingActionButton: FloatingActionButton(
            onPressed: _host.incrementAfterDelay,
            child: const Icon(Icons.add),
          ),
        ),
      ),
    );
  }
}
