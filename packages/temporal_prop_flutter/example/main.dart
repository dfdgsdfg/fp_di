import 'dart:async';

import 'package:flutter/material.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

final TemporalSpec<int, void, String, void, void> _counterSpec =
    TemporalSpec<int, void, String, void, void>.build((spec) {
      spec.invariant('NonNegativeCount', holds: (s) => (s.state ?? 0) >= 0);
      spec.invariant(
        'NoPendingTimerOnDispose',
        when: (s) => s.kind == TemporalStepKind.dispose,
        holds: (s) => (s.asyncEnv?.activeTimers ?? 0) == 0,
      );
    }, debugLabel: 'CounterHostSpec');

final class _CounterHost {
  int count = 0;

  void init() {
    TemporalRegistry.attachSpec<int, void, String, void, void>(
      this,
      spec: () => _counterSpec,
      initialState: count,
    );
  }

  void incrementAfterDelay() {
    TemporalAsyncZone.run<void, int, void, String, void, void>(this, () {
      Timer(const Duration(milliseconds: 50), () {
        count++;
        TemporalRegistry.record<int, void, String, void, void>(
          this,
          (m) => m.onStateChange(count, event: 'Increment'),
        );
      });
    });
  }

  void dispose() {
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
  final _host = _CounterHost();

  @override
  void initState() {
    super.initState();
    _host.init();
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
