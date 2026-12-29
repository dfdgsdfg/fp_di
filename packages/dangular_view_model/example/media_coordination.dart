// Flutter ViewModel example showcasing ExecutionLane ordering, CancelGroup
// barriers, EventPolicy.restartable/droppable, parentCancelToken cancellation,
// selectListenable slices, and ViewModelNotificationListener.
import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
// Kept for Flutter >=3.38.1 compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Immutable UI state exposed by [MediaPlayerViewModel].
final class MediaPlayerState {
  /// Creates a [MediaPlayerState].
  const MediaPlayerState({
    this.bootstrapped = false,
    this.track = 'None',
    this.positionSeconds = 0,
    this.downloads = 0,
    this.reboots = 0,
  });

  /// Whether decoder initialization completed.
  final bool bootstrapped;

  /// Currently loaded track label.
  final String track;

  /// Active playback offset in seconds.
  final int positionSeconds;

  /// Completed offline downloads.
  final int downloads;

  /// Completed reboot cycles.
  final int reboots;

  /// Returns an updated copy of this state.
  MediaPlayerState copyWith({
    bool? bootstrapped,
    String? track,
    int? positionSeconds,
    int? downloads,
    int? reboots,
  }) => MediaPlayerState(
    bootstrapped: bootstrapped ?? this.bootstrapped,
    track: track ?? this.track,
    positionSeconds: positionSeconds ?? this.positionSeconds,
    downloads: downloads ?? this.downloads,
    reboots: reboots ?? this.reboots,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaPlayerState &&
          other.bootstrapped == bootstrapped &&
          other.track == track &&
          other.positionSeconds == positionSeconds &&
          other.downloads == downloads &&
          other.reboots == reboots;

  @override
  int get hashCode =>
      Object.hash(bootstrapped, track, positionSeconds, downloads, reboots);
}

/// One-shot UI notification emitted by [MediaPlayerViewModel].
sealed class MediaNotice {
  const MediaNotice();

  /// Human-readable message rendered in the banner.
  String get message;
}

/// Notice emitted after cancelled playback hardware resources release.
final class PlaybackCleanedNotice extends MediaNotice {
  /// Creates a [PlaybackCleanedNotice].
  const PlaybackCleanedNotice(this.track);

  /// Track whose active run cleaned up.
  final String track;

  @override
  String get message => 'Cleaned: $track';
}

/// Notice emitted once a reboot barrier finishes recovery.
final class RebootCompletedNotice extends MediaNotice {
  /// Creates a [RebootCompletedNotice].
  const RebootCompletedNotice(this.rebootCount);

  /// Total completed reboot cycles.
  final int rebootCount;

  @override
  String get message => 'Reboot #$rebootCount ready';
}

/// Base event dispatched to [MediaPlayerViewModel].
sealed class MediaEvent {
  const MediaEvent();
}

/// Runs decoder initialization on [MediaPlayerViewModel.bootstrapLane].
final class BootstrapPlayer extends MediaEvent {
  /// Creates a [BootstrapPlayer] event.
  const BootstrapPlayer();
}

/// Loads [track] on [MediaPlayerViewModel.playbackLane] after bootstrap.
final class LoadTrack extends MediaEvent {
  /// Creates a [LoadTrack] event.
  const LoadTrack(this.track);

  /// Track title to load.
  final String track;
}

/// Seeks playback to [seconds], superseding prior in-flight seeks.
final class SeekTrack extends MediaEvent {
  /// Creates a [SeekTrack] event.
  const SeekTrack(this.seconds);

  /// Target offset in seconds.
  final int seconds;
}

/// Downloads the current track offline while dropping duplicate taps.
final class DownloadOffline extends MediaEvent {
  /// Creates a [DownloadOffline] event.
  const DownloadOffline();
}

/// Cancels active playback work, awaits cleanup, and reboots decoders.
final class RebootPlayer extends MediaEvent {
  /// Creates a [RebootPlayer] event.
  const RebootPlayer();
}

Future<bool> _delayCancellably(CancelToken token, Duration duration) async {
  if (token.isCancelled) return false;
  final completer = Completer<bool>();
  final timer = Timer(duration, () {
    if (!completer.isCompleted) completer.complete(true);
  });
  final detach = token.addListener(() {
    timer.cancel();
    if (!completer.isCompleted) completer.complete(false);
  });
  final completed = await completer.future;
  detach();
  return completed && !token.isCancelled;
}

final class _BootstrapCommand
    extends ViewCommand<MediaPlayerState, MediaNotice, BootstrapPlayer> {
  _BootstrapCommand(this.stepDuration);
  final Duration stepDuration;

  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    ViewCommandContext<MediaPlayerState, MediaNotice, BootstrapPlayer> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    if (!await _delayCancellably(context.cancelToken, stepDuration)) return;
    context.emit(context.currentState.copyWith(bootstrapped: true));
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _LoadTrackCommand
    extends ViewCommand<MediaPlayerState, MediaNotice, LoadTrack> {
  _LoadTrackCommand(this.stepDuration);
  final Duration stepDuration;

  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    ViewCommandContext<MediaPlayerState, MediaNotice, LoadTrack> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    if (!await _delayCancellably(context.cancelToken, stepDuration)) return;
    context.emit(
      context.currentState.copyWith(
        track: context.event.track,
        positionSeconds: 0,
      ),
    );
    context.emitTransition(TransitionStatus.idle);
  }

  @override
  void after(
    ViewCommandContext<MediaPlayerState, MediaNotice, LoadTrack> context,
  ) {
    final vm = context.capability<MediaPlayerViewModel>();
    if (vm != null && context.cancelToken.isCancelled) {
      vm.cleanedCancelledLoads++;
      context.resetBusyIfOwned();
      vm.emitNotification(PlaybackCleanedNotice(context.event.track));
    }
  }
}

final class _SeekTrackCommand
    extends ViewCommand<MediaPlayerState, MediaNotice, SeekTrack> {
  _SeekTrackCommand(this.stepDuration);
  final Duration stepDuration;

  @override
  EventPolicy get policy => const EventPolicy.restartable();

  @override
  Future<void> execute(
    ViewCommandContext<MediaPlayerState, MediaNotice, SeekTrack> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    if (!await _delayCancellably(context.cancelToken, stepDuration)) return;
    context.emit(
      context.currentState.copyWith(positionSeconds: context.event.seconds),
    );
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _DownloadOfflineCommand
    extends ViewCommand<MediaPlayerState, MediaNotice, DownloadOffline> {
  _DownloadOfflineCommand(this.stepDuration);
  final Duration stepDuration;

  @override
  EventPolicy get policy => const EventPolicy.droppable();

  @override
  Future<void> execute(
    ViewCommandContext<MediaPlayerState, MediaNotice, DownloadOffline> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    if (!await _delayCancellably(context.cancelToken, stepDuration)) return;
    context.emit(
      context.currentState.copyWith(
        downloads: context.currentState.downloads + 1,
      ),
    );
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _RebootPlayerCommand
    extends ViewCommand<MediaPlayerState, MediaNotice, RebootPlayer> {
  _RebootPlayerCommand(this.stepDuration);
  final Duration stepDuration;

  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    ViewCommandContext<MediaPlayerState, MediaNotice, RebootPlayer> context,
  ) async {
    context.emitTransition(TransitionStatus.busy);
    if (!await _delayCancellably(context.cancelToken, stepDuration)) return;
    final nextReboots = context.currentState.reboots + 1;
    context.emit(
      context.currentState.copyWith(
        bootstrapped: true,
        track: 'None',
        positionSeconds: 0,
        reboots: nextReboots,
      ),
    );
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification(RebootCompletedNotice(nextReboots));
  }
}

/// Coordinated Flutter [CommandViewModel] managing lanes, barriers, policies,
/// and cooperative parent cancellation.
final class MediaPlayerViewModel
    extends CommandViewModel<MediaPlayerState, MediaNotice, MediaEvent> {
  /// Creates a [MediaPlayerViewModel] with configurable [stepDuration] and
  /// optional [parentCancelToken].
  MediaPlayerViewModel({
    Duration stepDuration = const Duration(milliseconds: 40),
    super.parentCancelToken,
  }) : super(initialState: const MediaPlayerState()) {
    registerCapability<MediaPlayerViewModel>(this);

    on(
      _BootstrapCommand(stepDuration),
      coordination: CommandCoordination.onLane(bootstrapLane),
    );

    on(
      _LoadTrackCommand(stepDuration),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination:
          CommandCoordination.onLane(playbackLane) +
          CommandCoordination.afterLanes(<ExecutionLane>[bootstrapLane]) +
          CommandCoordination.dropWhileGroups(<CancelGroup>[rebootGroup]),
    );

    on(
      _SeekTrackCommand(stepDuration),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination:
          CommandCoordination.dropWhileLanes(<ExecutionLane>[bootstrapLane]) +
          CommandCoordination.dropWhileGroups(<CancelGroup>[rebootGroup]),
    );

    on(
      _DownloadOfflineCommand(stepDuration),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination: CommandCoordination.dropWhileGroups(<CancelGroup>[
        rebootGroup,
      ]),
    );

    on(
      _RebootPlayerCommand(stepDuration),
      cancelGroups: <CancelGroup>[rebootGroup],
      coordination:
          CommandCoordination.cancelAndAwaitGroups(<CancelGroup>[
            playbackGroup,
          ]) +
          CommandCoordination.onLane(bootstrapLane),
    );
  }

  /// Lane serializing bootstrap and reboot initialization.
  final ExecutionLane bootstrapLane = ExecutionLane('bootstrap');

  /// Lane serializing track loading behind [bootstrapLane].
  final ExecutionLane playbackLane = ExecutionLane('playback');

  /// Group cancelling active playback work during [RebootPlayer].
  final CancelGroup playbackGroup = CancelGroup('playback');

  /// Group active while rebooting to reject conflicting commands.
  final CancelGroup rebootGroup = CancelGroup('reboot');

  /// Count of cancelled [LoadTrack] runs whose `after()` cleanup executed.
  int cleanedCancelledLoads = 0;

  /// Selects whether decoders have bootstrapped.
  static final StateSelector<MediaPlayerState?, bool> bootstrappedSelector =
      StateSelector<MediaPlayerState?, bool>(
        (Signal<MediaPlayerState?> s) =>
            s.map((MediaPlayerState? state) => state?.bootstrapped ?? false),
      );

  /// Selects the active track label.
  static final StateSelector<MediaPlayerState?, String> trackSelector =
      StateSelector<MediaPlayerState?, String>(
        (Signal<MediaPlayerState?> s) =>
            s.map((MediaPlayerState? state) => state?.track ?? 'None'),
      );

  /// Selects the playback offset in seconds.
  static final StateSelector<MediaPlayerState?, int> positionSelector =
      StateSelector<MediaPlayerState?, int>(
        (Signal<MediaPlayerState?> s) =>
            s.map((MediaPlayerState? state) => state?.positionSeconds ?? 0),
      );

  /// Selects completed offline downloads.
  static final StateSelector<MediaPlayerState?, int> downloadsSelector =
      StateSelector<MediaPlayerState?, int>(
        (Signal<MediaPlayerState?> s) =>
            s.map((MediaPlayerState? state) => state?.downloads ?? 0),
      );

  /// Selects completed reboot count.
  static final StateSelector<MediaPlayerState?, int> rebootsSelector =
      StateSelector<MediaPlayerState?, int>(
        (Signal<MediaPlayerState?> s) =>
            s.map((MediaPlayerState? state) => state?.reboots ?? 0),
      );
}

void main() => runApp(const MediaCoordinationApp());

/// Interactive Flutter app bound to [MediaPlayerViewModel].
final class MediaCoordinationApp extends StatelessWidget {
  /// Creates a [MediaCoordinationApp].
  const MediaCoordinationApp({super.key, this.viewModel});

  /// Optional caller-owned [MediaPlayerViewModel].
  final MediaPlayerViewModel? viewModel;

  @override
  Widget build(BuildContext context) {
    final child = const _MediaPlayerScreen();
    final external = viewModel;
    return MaterialApp(
      home: external == null
          ? ViewModelScope<MediaPlayerViewModel>(
              create: (BuildContext _) => MediaPlayerViewModel(),
              child: child,
            )
          : ViewModelScope<MediaPlayerViewModel>.value(
              viewModel: external,
              child: child,
            ),
    );
  }
}

final class _MediaPlayerScreen extends StatefulWidget {
  const _MediaPlayerScreen();

  @override
  State<_MediaPlayerScreen> createState() => _MediaPlayerScreenState();
}

final class _MediaPlayerScreenState extends State<_MediaPlayerScreen> {
  String _notice = 'No notices';

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<MediaPlayerViewModel>();
    return ViewModelNotificationListener<MediaNotice>(
      viewModel: vm,
      onNotification: (BuildContext _, MediaNotice notice) {
        setState(() => _notice = notice.message);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Coordinated Media Player')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ValueListenableBuilder<bool>(
                valueListenable: vm.state.selectListenable(
                  MediaPlayerViewModel.bootstrappedSelector,
                ),
                builder: (BuildContext _, bool ready, Widget? _) =>
                    Text('Bootstrapped: $ready'),
              ),
              ValueListenableBuilder<String>(
                valueListenable: vm.state.selectListenable(
                  MediaPlayerViewModel.trackSelector,
                ),
                builder: (BuildContext _, String track, Widget? _) =>
                    Text('Track: $track'),
              ),
              ValueListenableBuilder<int>(
                valueListenable: vm.state.selectListenable(
                  MediaPlayerViewModel.positionSelector,
                ),
                builder: (BuildContext _, int pos, Widget? _) =>
                    Text('Position: ${pos}s'),
              ),
              ValueListenableBuilder<int>(
                valueListenable: vm.state.selectListenable(
                  MediaPlayerViewModel.downloadsSelector,
                ),
                builder: (BuildContext _, int downloads, Widget? _) =>
                    Text('Downloads: $downloads'),
              ),
              ValueListenableBuilder<int>(
                valueListenable: vm.state.selectListenable(
                  MediaPlayerViewModel.rebootsSelector,
                ),
                builder: (BuildContext _, int reboots, Widget? _) =>
                    Text('Reboots: $reboots'),
              ),
              ValueListenableBuilder<TransitionStatus>(
                valueListenable: vm.transition.listenable,
                builder: (BuildContext _, TransitionStatus status, Widget? _) =>
                    Text('Status: ${status.name}'),
              ),
              Text('Notice: $_notice'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  ElevatedButton(
                    onPressed: () => vm.add(const BootstrapPlayer()),
                    child: const Text('Bootstrap'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const LoadTrack('Track A')),
                    child: const Text('Load Track A'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const LoadTrack('Track B')),
                    child: const Text('Load Track B'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const SeekTrack(120)),
                    child: const Text('Seek 120s'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const SeekTrack(240)),
                    child: const Text('Seek 240s'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const DownloadOffline()),
                    child: const Text('Download Offline'),
                  ),
                  ElevatedButton(
                    onPressed: () => vm.add(const RebootPlayer()),
                    child: const Text('Reboot'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
