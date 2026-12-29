import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Rebuilds safely when synchronous state listeners fire during a build.
/// Shared by overlay hosts; callbacks are invalidated when the host unmounts.
mixin HostRebuild<W extends StatefulWidget> on State<W> {
  bool _rebuildPending = false;

  /// Requests a rebuild, deferring until post-frame if currently in build.
  void requestHostRebuild() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_rebuildPending) return;
      _rebuildPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _rebuildPending = false;
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }
}
