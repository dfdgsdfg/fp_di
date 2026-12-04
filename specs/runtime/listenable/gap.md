---
type: gap
title: "Algebraic ValueListenable Composition — Known Gaps"
description: "Verified open differences between the accepted fp_listenable adapter spec and the current standalone implementation."
tags: [runtime, listenable, gap]
---

# Algebraic ValueListenable Composition — Known Gaps

[Requirements](requirements.md) · [Design](spec.md) · [Decision log](log.md)

## <a id="g-rt-vl-001"></a>G-RT-VL-001 — fp_listenable embeds a standalone engine instead of extending fp_signal

- Spec: [`spec.md#context--boundaries`](spec.md#context--boundaries) requires `fp_listenable` to depend on `fp_signal` and implement `ValueListenable` / `ValueNotifier` by subclassing `fp_signal` base classes and delegating `ListenableBatch` to `SignalBatch`.
- Implementation: `packages/fp_listenable/pubspec.yaml:18-20` depends only on `flutter: sdk: flutter` without `fp_signal`, and `packages/fp_listenable/lib/src/engine.dart:1-12` embeds a standalone push-pull engine without `packages/fp_signal/`.
- Impact: Pure-Dart domain layers cannot reuse `Signal<T>` or share `SignalBatch` transactions with Flutter `ValueListenable` widgets, and adapter types cannot inherit from `fp_signal` base classes yet.
- Resolution condition: Create `packages/fp_signal/` implementing [Signal algebra](../signal/spec.md), refactor `packages/fp_listenable/` onto `fp_signal` with bidirectional `Signal<T>` / `ValueListenable<T>` bridges, and pass all `RT-SG` and `RT-VL` checks.
- Evidence: Inspected `packages/fp_listenable/pubspec.yaml` and `packages/fp_listenable/lib/src/engine.dart`; no `packages/fp_signal/` directory exists in `pubspec.yaml` workspace members yet.
