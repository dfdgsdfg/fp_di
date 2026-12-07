import 'dart:async';

import 'contract.dart';

/// Mixin providing a default [Completer] for [CompletableEvent] types.
mixin CompletableEventMixin implements CompletableEvent {
  @override
  final Completer<void> completer = Completer<void>();
}
