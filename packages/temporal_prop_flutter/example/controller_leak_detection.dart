import 'package:flutter/material.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

/// Search bar demonstrating a `didUpdateWidget` controller overwrite leak that
/// static `dispose()` lints miss.
///
/// Even though [dispose] calls `_controller.dispose()`, replacing
/// `_controller` when [queryKey] changes without disposing the old instance
/// leaks one [TextEditingController] per update when [fixLeak] is `false`.
class LeakyQuerySearchField extends StatefulWidget {
  /// Identifier triggering controller recreation on update.
  final String queryKey;

  /// When `false`, overwrites `_controller` without calling `dispose()` first.
  final bool fixLeak;

  /// Creates a [LeakyQuerySearchField].
  const LeakyQuerySearchField({
    super.key,
    required this.queryKey,
    this.fixLeak = false,
  });

  @override
  State<LeakyQuerySearchField> createState() => _LeakyQuerySearchFieldState();
}

class _LeakyQuerySearchFieldState extends State<LeakyQuerySearchField> {
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.queryKey);
  }

  @override
  void didUpdateWidget(covariant LeakyQuerySearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queryKey != widget.queryKey) {
      if (widget.fixLeak) {
        _controller.dispose();
      }
      _controller = TextEditingController(text: widget.queryKey);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _controller);
}

/// Loader demonstrating an async `create-after-dispose` notifier leak.
///
/// Calling [finishLoad] after the widget unmounts creates a `ValueNotifier`
/// outside `dispose()` unless guarded by [fixLeak] (`mounted`).
class AsyncNotifierLoader extends StatefulWidget {
  /// Callback registering [finishLoad] with the host or test harness.
  final void Function(VoidCallback completeLoad) onBindComplete;

  /// When `false`, allocates a [ValueNotifier] even after unmount.
  final bool fixLeak;

  /// Creates an [AsyncNotifierLoader].
  const AsyncNotifierLoader({
    super.key,
    required this.onBindComplete,
    this.fixLeak = false,
  });

  @override
  State<AsyncNotifierLoader> createState() => _AsyncNotifierLoaderState();
}

class _AsyncNotifierLoaderState extends State<AsyncNotifierLoader> {
  ValueNotifier<String>? _status;

  @override
  void initState() {
    super.initState();
    widget.onBindComplete(_completeLoad);
  }

  void _completeLoad() {
    if (widget.fixLeak && !mounted) return;
    _status?.dispose();
    _status = ValueNotifier<String>('loaded');
  }

  @override
  void dispose() {
    _status?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(_status?.value ?? 'loading');
}

/// Minimal demo app inspecting leaked objects live via
/// [TemporalAllocationTracker].
void main() {
  runApp(const _ControllerLeakDemoApp());
}

class _ControllerLeakDemoApp extends StatefulWidget {
  const _ControllerLeakDemoApp();

  @override
  State<_ControllerLeakDemoApp> createState() => _ControllerLeakDemoAppState();
}

class _ControllerLeakDemoAppState extends State<_ControllerLeakDemoApp> {
  final TemporalAllocationTracker _tracker = TemporalAllocationTracker();
  int _queryVersion = 0;
  bool _fixLeak = false;

  @override
  void initState() {
    super.initState();
    _tracker.start();
  }

  @override
  void dispose() {
    _tracker.stopAndDrainLeaks();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              title: const Text('Fix controller overwrite leak'),
              value: _fixLeak,
              onChanged: (v) => setState(() => _fixLeak = v),
            ),
            LeakyQuerySearchField(
              queryKey: 'q$_queryVersion',
              fixLeak: _fixLeak,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                _tracker.markStep(_queryVersion + 1, 'UpdateQuery');
                setState(() => _queryVersion++);
              },
              child: Text('Update Query (active: ${_tracker.activeCount})'),
            ),
          ],
        ),
      ),
    ),
  );
}
