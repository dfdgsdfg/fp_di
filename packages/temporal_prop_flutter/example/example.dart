import 'dart:async';

import 'package:flutter/material.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef _CounterSpec = TemporalSpec<int, void, String, void, void>;

final _CounterSpec _counterSpec =
    FlutterTemporalSpecs.standard<int, void, String, void, void>() +
    FlutterTemporalSpecs.noWorkAfterRoutePop() +
    _CounterSpec.invariant(
      'NonNegativeCount',
      holds: (s) => (s.state ?? 0) >= 0,
    );

final class _CounterHost {
  final Set<Timer> _timers = <Timer>{};
  final void Function()? onChanged;
  int count = 0;
  bool exitedOrDisposed = false;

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
        if (exitedOrDisposed) return;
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

  void cancelTimers() {
    for (final timer in _timers.toList(growable: false)) {
      timer.cancel();
    }
    _timers.clear();
  }

  void dispose() {
    exitedOrDisposed = true;
    cancelTimers();
    TemporalRegistry.record<int, void, String, void, void>(
      this,
      (m) => m.onDispose(),
    );
  }
}

void main() {
  TemporalRegistry.enabled = true;
  runApp(const TemporalCounterApp());
}

/// Minimal Flutter application demonstrating [TemporalNavigatorObserver],
/// [FlutterTemporalSpecs], [TemporalWidgetScope],
/// [TemporalWidgetScope.schedulePostFrame], and [TemporalAsyncZone].
class TemporalCounterApp extends StatefulWidget {
  /// Creates a [TemporalCounterApp].
  const TemporalCounterApp({super.key});

  @override
  State<TemporalCounterApp> createState() => _TemporalCounterAppState();
}

class _TemporalCounterAppState extends State<TemporalCounterApp> {
  final TemporalNavigatorObserver _navigatorObserver =
      TemporalNavigatorObserver();
  late final _CounterHost _host;
  String _frameStatus = 'Frame idle';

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

  void _openSingleModal(BuildContext context) {
    if (_navigatorObserver.activeModalCount > 0) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Guarded Dialog'),
        content: const Text('NoDoubleModal prevents duplicate overlays.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _scheduleTrackedPostFrame(BuildContext context) {
    TemporalWidgetScope.schedulePostFrame(context, () {
      if (!mounted) return;
      setState(() => _frameStatus = 'Tracked post-frame fired');
    });
  }

  void _openDetailPage(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const _DetailRoutePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorObservers: [_navigatorObserver],
      home: TemporalWidgetScope<int, void, String, void, void>(
        host: _host,
        navigatorObserver: _navigatorObserver,
        builder: (scopedContext) => _CounterScaffold(
          host: _host,
          frameStatus: _frameStatus,
          onShowModal: () => _openSingleModal(scopedContext),
          onPostFrame: () => _scheduleTrackedPostFrame(scopedContext),
          onOpenDetail: () => _openDetailPage(scopedContext),
        ),
      ),
    );
  }
}

class _CounterScaffold extends StatefulWidget {
  final _CounterHost host;
  final String frameStatus;
  final VoidCallback onShowModal;
  final VoidCallback onPostFrame;
  final VoidCallback onOpenDetail;

  const _CounterScaffold({
    required this.host,
    required this.frameStatus,
    required this.onShowModal,
    required this.onPostFrame,
    required this.onOpenDetail,
  });

  @override
  State<_CounterScaffold> createState() => _CounterScaffoldState();
}

class _CounterScaffoldState extends State<_CounterScaffold> {
  @override
  void dispose() {
    // Cancel scoped timers before ancestor TemporalWidgetScope unmounts.
    widget.host.cancelTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('temporal_prop_flutter')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Count: ${widget.host.count}'),
            Text(widget.frameStatus),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ElevatedButton(
                  onPressed: widget.onShowModal,
                  child: const Text('Show Modal'),
                ),
                ElevatedButton(
                  onPressed: widget.onPostFrame,
                  child: const Text('PostFrame'),
                ),
                ElevatedButton(
                  onPressed: widget.onOpenDetail,
                  child: const Text('Open Detail'),
                ),
              ],
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: widget.host.incrementAfterDelay,
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _DetailRoutePage extends StatelessWidget {
  const _DetailRoutePage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detail Route')),
      body: Center(
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Pop Back'),
        ),
      ),
    );
  }
}
