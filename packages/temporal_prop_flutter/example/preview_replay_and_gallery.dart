import 'package:flutter/material.dart';
import 'package:flutter/widget_previews.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef _RoutePreviewSpec = TemporalSpec<String, void, String, void, void>;

final _RoutePreviewSpec _previewSpec =
    FlutterTemporalSpecs.standard<String, void, String, void, void>() +
    FlutterTemporalSpecs.noWorkAfterRoutePop();

final class _ReplayDemoHarness {
  final ValueNotifier<String> status = ValueNotifier<String>('Route Top');
  late final TemporalMonitor<String, void, String, void, void> monitor;

  _ReplayDemoHarness() {
    monitor = _previewSpec.createMonitor(name: 'DetailRouteVM')
      ..onCreate(initialState: status.value);
  }

  void popRoute() {
    status.value = 'Route Popping (300ms transition)';
    monitor.onWidgetLifecycle(
      const WidgetLifecycleSnapshot(routePhase: RouteLifecyclePhase.popping),
      label: 'route.popping',
    );
  }

  void applyLateFetch() {
    status.value = 'Stale Fetch Applied!';
    monitor.onStateChange(status.value, event: 'FetchDone');
  }

  void dispose() {
    monitor.onDispose();
    status.dispose();
  }
}

/// Interactive Flutter Widget Preview replaying a shrunk `NoWorkAfterRoutePop`
/// counterexample step-by-step.
@Preview(group: 'Temporal Prop', name: 'Route Pop Bug Replay')
Widget previewRoutePopReplay() => TemporalReplayPreview<_ReplayDemoHarness>(
  title: 'Route Pop 300ms Race Replay',
  createHarness: _ReplayDemoHarness.new,
  disposeHarness: (h) => h.dispose(),
  stepsBuilder: (h) => [
    TemporalReplayStep(label: 'PopDetail', apply: h.popRoute),
    TemporalReplayStep(label: 'FetchDone', apply: h.applyLateFetch),
  ],
  builder: (_, harness) => ValueListenableBuilder<String>(
    valueListenable: harness.status,
    builder: (_, value, _) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(value, style: const TextStyle(fontSize: 18)),
      ),
    ),
  ),
);

/// Interactive Flutter Widget Preview displaying every reachable state
/// discovered by model checking / UI PBT.
@Preview(group: 'Temporal Prop', name: 'Reachable UI States Gallery')
Widget previewReachableStates() => TemporalStateGallery(
  title: 'Checkout Flow States',
  entries: [
    TemporalGalleryEntry(
      stateLabel: 'Idle',
      traceSteps: const [],
      builder: (_) => const Center(child: Text('Ready to Submit')),
    ),
    TemporalGalleryEntry(
      stateLabel: 'Loading',
      traceSteps: const ['Submit'],
      builder: (_) => const Center(child: CircularProgressIndicator()),
    ),
    TemporalGalleryEntry(
      stateLabel: 'SingleModal',
      traceSteps: const ['Submit', 'Fail', 'OpenModal'],
      builder: (_) => const Center(
        child: Card(
          margin: EdgeInsets.all(16),
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('Session Expired Dialog'),
          ),
        ),
      ),
    ),
  ],
);
