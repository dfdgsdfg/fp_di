# Catching Real Flutter Timing Bugs

Single-path `testWidgets` assertions test fixed happy paths.
They rarely trigger timing races across route exit animations, duplicate modal
triggers, post-frame callbacks, and async completions.
`temporal_prop_flutter` catches five common Flutter temporal failure classes and
shrinks failing UI sequences deterministically inside `FakeAsync`.

See [example.dart](../example/example.dart),
[widget_frame_ordering.dart](../example/widget_frame_ordering.dart), and
[flutter_temporal_pbt_test.dart](../test/flutter_temporal_pbt_test.dart) for
complete runnable code.

## 1. The 300ms `didPop` to `dispose()` Route Exit Gap

`Navigator.pop()` starts an exit transition before `State.dispose()` executes.
When an in-flight `Future` or stream listener fires during that transition,
stale updates hit the exiting page.

- Attach `TemporalNavigatorObserver` to `MaterialApp.navigatorObservers`.
- Pass it to `TemporalWidgetScope(navigatorObserver: ...)`.
- Add `FlutterTemporalSpecs.noWorkAfterRoutePop()` to your ViewModel spec.
- Use `widgetPropertyTest` to interleave `PopDetail` and async completions across
  partial `tester.pump(duration)` advances.

## 2. Overlapping Double Modals

Concurrent error listeners or rapid taps can call `showDialog` twice before a
frame renders, stacking duplicate modals.

- Compose `FlutterTemporalSpecs.noDoubleModal(maxModals: 1)`.
- Guard modal entry on `observer.activeModalCount == 0` (or ViewModel flag).
- Include overlapping `OpenModal` actions in `widgetPropertyTest` to verify the
  guard under concurrent triggers.

## 3. Ghost `addPostFrameCallback` After Dispose

Teams often defer work with `addPostFrameCallback` to avoid calling `setState`
during `build()`.
If the route pops or unmounts before the frame ends, the callback fires against
an exiting or disposed `BuildContext`.

- Schedule deferred UI callbacks through
  `TemporalWidgetScope.schedulePostFrame(context, callback)`.
- Include `FlutterTemporalSpecs.noPostFrameAfterDispose()` or
  `FlutterTemporalSpecs.noPendingPostFrameOnDispose()`.
- In tests, schedule the callback and unmount (`pumpWidget(SizedBox.shrink())`)
  to confirm guards reject stale context access.

## 4. Synchronous Side Effects During `build()`

Emitting notifications or state transitions synchronously inside `build()` risks
re-entrant `setState` / `markNeedsBuild` errors.

- Compose `FlutterTemporalSpecs.noBuildPhaseSideEffects()`.
- Both `TemporalWidgetScope` and `TemporalAsyncZone` stay off by default in
  debug apps and activate automatically inside `TemporalTestZone` /
  `widgetPropertyTest` (or when `TemporalRegistry.enabled = true`).

## 5. Leaked and Background `Timer` Instances

Undisposed `Timer` instances cause memory leaks, `testWidgets` pending-timer
failures, and stale background polling while paused.

- Run timer creation inside `TemporalAsyncZone.run(host, ...)`.
- Compose `FlutterTemporalSpecs.noLeakedTimerOnDispose()` and
  `FlutterTemporalSpecs.noBackgroundTimers()`.
- Test transitions with `tester.binding.handleAppLifecycleStateChanged` and
  verify frames resume before unmounting.
