# When to Use `temporal_prop`

Example-based unit tests check single happy paths.
They miss rare event interleavings, teardown races, and out-of-order callbacks.
Use `temporal_prop` when correctness depends on event order, lifecycle state, or boundary isolation.

## High-Leverage Domains

| Problem Area | Failure Mode | Primary Primitive | Runnable Example |
|---|---|---|---|
| Async interleavings | Stale `Future` overwrites newer request; microtask/timer race | `AsyncFuzzController` (`concurrent` / `mixed`) + `DartAsyncModel` | [stream_and_async_races.dart](../example/stream_and_async_races.dart) |
| Lifecycle & teardown ordering | `StreamController.close()` before `StreamSubscription.cancel()` | `TemporalSpec` (`always` with `once`, `invariant`, `leadsTo`) + `StreamResourceModel` | [stream_and_async_races.dart](../example/stream_and_async_races.dart) |
| Cross-boundary protocols | Reordered Pigeon / `MethodChannel` callbacks, `Isolate` replies, retries | `MediationChannelModel`, `NetworkCacheRetryModel`, generation checks | [pigeon_and_channel_boundary.dart](../example/pigeon_and_channel_boundary.dart) |
| Multi-input state machines | Failure appears only for one `enum` tier + action sequence + payload | `TemporalGenerator.withInitialState` + `PbtAction.withInput` | [generators_and_initial_state.dart](../example/generators_and_initial_state.dart) |
| Flutter render & input order | `setState` during persistent frame, use after `deactivate`, uncancelled pointer | `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, `GesturePointerFocusModel` | [widget_frame_ordering.dart](../../temporal_prop_flutter/example/widget_frame_ordering.dart) |

## Cross-Boundary Isolation (Pigeon, `MethodChannel`, and `Isolate`)

Platform channels and isolates do not guarantee that async completions return in call order.
Attach a monotonic generation counter or request token on every outbound call.
Reject incoming replies whose generation differs from the latest active generation.
Model this boundary first with `MediationChannelModel(profile: MediationProfile.reorderedAndStale)`.
Then fuzz the live Dart adapter with `AsyncInterleavingMode.concurrent` so late callbacks land after supersede or `dispose()`.

## Lifecycle and Dispose Ordering

Resource bugs happen when cleanup actions run in the wrong sequence:

1. Cancel `StreamSubscription` instances before closing the owning `StreamController`.
2. Stop timers and `Ticker` instances before disposing their owner.
3. Guard queued microtasks and async callbacks against post-dispose execution with past-time `t.once(...)`.

## Flutter Rendering and Interaction Order

Many Flutter framework assertions stem from phase ordering rather than UI pixels.
Model-check phase sequences in pure Dart with `package:temporal_prop_flutter/models.dart` before running slower widget tests.
Verify frame phases (`FlutterFrameSchedulerModel`), widget mount/deactivate (`ElementTreeLifecycleModel`), and pointer-cancel or focus disposal (`GesturePointerFocusModel`).
Pair those abstract checks with `TemporalWidgetScope` and `TemporalAsyncZone` inside `flutter_test` to catch leaked timers and post-dispose updates.

## When Plain Unit Tests Are Enough

Do not model pure leaf calculations with `TemporalModel` or `TemporalGenerator`.
Use stateless `forAll` only when an algebraic law (such as round-trip serialization, commutativity, or idempotence) covers many inputs better than hardcoded assertions.
