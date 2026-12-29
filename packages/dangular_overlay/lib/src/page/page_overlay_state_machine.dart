import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:flutter/foundation.dart' show mustCallSuper;

import 'contract.dart';

/// Initialize before dispatch or host mounting. Caller-owned hosts do not
/// dispose this machine automatically; use `PageOverlayHost.owned` or dispose
/// explicitly when the page lifecycle ends.
class PageOverlayStateMachine
    extends CommandStateMachine<PageOverlayState, PageOverlayEvent>
    implements PageOverlayTarget {
  /// Creates a [PageOverlayStateMachine].
  PageOverlayStateMachine({
    List<Command<PageOverlayState, dynamic>> extraCommands = const [],
  }) : super(initialState: PageOverlayState()) {
    for (final type in const [
      PushPageOverlayEvent,
      PopPageOverlayEvent,
      PopPageOverlaysByPrefixEvent,
      PopAllPageOverlaysEvent,
    ]) {
      if (!extraCommands.any((command) => command.eventType == type)) {
        on(_PageCommand(type, this));
      }
    }
    extraCommands.forEach(onDelegated);
  }
  @override
  bool get isAlive => isInitialized && !isDisposing && !isDisposed;

  static void _settleDroppedEvent(Object? event) {
    Object? cursor = event;
    for (var depth = 0; cursor != null && depth < 16; depth++) {
      if (cursor is PushPageOverlayEvent) {
        cursor.route.onDismiss(null);
      }
      if (cursor is DelegatableEvent) {
        final next = cursor.event;
        if (identical(next, cursor)) break;
        cursor = next;
      } else {
        break;
      }
    }
  }

  @override
  void add(PageOverlayEvent event) {
    if (isDisposing || isDisposed) {
      _settleDroppedEvent(event);
    }
    super.add(event);
  }

  @override
  Future<void> addCompletable(PageOverlayEvent event) {
    if (isDisposing || isDisposed) {
      _settleDroppedEvent(event);
    }
    return super.addCompletable(event);
  }

  @override
  void pushPageOverlay(PageOverlayRoute<dynamic> route) {
    if (!isAlive) {
      route.onDismiss(null);
      return;
    }
    add(PushPageOverlayEvent(route));
  }

  @override
  void popPageOverlay(IdentityKey key, [Object? result]) =>
      add(PopPageOverlayEvent(key, result));
  @override
  void popPageOverlaysByPrefix(IdentityKey prefix) =>
      add(PopPageOverlaysByPrefixEvent(prefix));
  @override
  void popAllPageOverlays() => add(const PopAllPageOverlaysEvent());
  PageOverlayEvent _unwrapEvent(PageOverlayEvent raw) {
    Object? cursor = raw;
    for (var depth = 0; depth < 16 && cursor is DelegatableEvent; depth++) {
      final next = cursor.event;
      if (identical(next, cursor) || next is! PageOverlayEvent) break;
      cursor = next;
    }
    return cursor is PageOverlayEvent ? cursor : raw;
  }

  void _apply(CommandContext<PageOverlayState, PageOverlayEvent> c) {
    final old = c.currentState.stack;
    final removed = <PageOverlayRoute<dynamic>>[];
    final List<PageOverlayRoute<dynamic>> next;
    final event = _unwrapEvent(c.event);
    switch (event) {
      case PushPageOverlayEvent(:final route):
        if (route.isDismissed) {
          return;
        }
        removed.addAll(
          old.where((r) => r.key == route.key && !identical(r, route)),
        );
        next = [...old.where((r) => r.key != route.key), route];
      case PopPageOverlayEvent(:final key, :final result):
        for (final route in old.where((r) => r.key == key)) {
          route.dismissDynamic(result);
        }
        next = old.where((r) => r.key != key).toList();
      case PopPageOverlaysByPrefixEvent(:final prefix):
        removed.addAll(old.where((r) => r.key.hasPrefix(prefix)));
        next = old.where((r) => !r.key.hasPrefix(prefix)).toList();
      case PopAllPageOverlaysEvent():
        removed.addAll(old);
        next = [];
      default:
        throw UnsupportedError(
          "Unsupported page overlay event: ${c.event.runtimeType}",
        );
    }
    c.emit(PageOverlayState(stack: next));
    for (final route in removed) {
      route.onDismiss(null);
    }
  }

  /// Drains active page overlays so attached hosts clear immediately, then
  /// disposes the state machine.
  ///
  /// Subclasses overriding this method MUST invoke `super.dispose`.
  @override
  @mustCallSuper
  FutureOr<void> dispose() {
    if (isInitialized &&
        !isDisposing &&
        !isDisposed &&
        state.value.stack.isNotEmpty) {
      super.add(const PopAllPageOverlaysEvent());
    }
    return super.dispose();
  }

  /// Settles all remaining page overlay route futures.
  ///
  /// Subclasses overriding this hook MUST invoke `super.onDispose`.
  @override
  @mustCallSuper
  void onDispose() {
    for (final route in state.value.stack) {
      route.onDismiss(null);
    }
  }
}

final class _PageCommand extends Command<PageOverlayState, PageOverlayEvent> {
  const _PageCommand(this.eventType, this.machine);
  @override
  final Type eventType;
  final PageOverlayStateMachine machine;
  @override
  void execute(CommandContext<PageOverlayState, PageOverlayEvent> c) =>
      machine._apply(c);
}
