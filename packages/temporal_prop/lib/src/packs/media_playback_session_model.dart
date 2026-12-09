import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';
import '../stdlib/composed_system.dart';
import '../stdlib/pack_descriptor.dart';

/// Abstraction profile for [MediaPlaybackSessionModel].
enum PlaybackProfile {
  /// Basic play, buffer, pause, audio-focus loss, and dispose lifecycle.
  basicFocus,

  /// Adds route coverage, app backgrounding, and audio ducking transitions.
  audioFocusAndRoute,
}

/// Abstract playback state of a media player session.
enum PlaybackPhase {
  /// Player is idle before media loads.
  idle,

  /// Player is buffering before starting playback.
  buffering,

  /// Player is actively producing audio or video output.
  playing,

  /// Player is paused while preserving session state.
  paused,

  /// Player has been disposed and must ignore further commands.
  disposed,
}

/// Abstract platform audio-focus state.
enum AudioFocusPhase {
  /// No audio focus requested or held.
  none,

  /// Exclusive audio focus granted.
  gained,

  /// Audio focus temporarily ducked for another sound.
  ducked,

  /// Audio focus lost permanently or transiently.
  lost,
}

/// Immutable state of a media playback session with audio focus and visibility.
final class MediaPlaybackSessionState {
  /// Current player phase.
  final PlaybackPhase phase;

  /// Current platform audio-focus state.
  final AudioFocusPhase audioFocus;

  /// Whether the hosting route is covered by another route.
  final bool routeCovered;

  /// Whether the hosting application is paused in the background.
  final bool appPaused;

  /// Safety latch tripped if a command mutates the player after disposal.
  final bool commandAfterDispose;

  /// Creates an immutable [MediaPlaybackSessionState].
  const MediaPlaybackSessionState({
    this.phase = PlaybackPhase.idle,
    this.audioFocus = AudioFocusPhase.none,
    this.routeCovered = false,
    this.appPaused = false,
    this.commandAfterDispose = false,
  });

  /// Whether media is actively playing or buffering to play.
  bool get isPlayingOrBuffering =>
      phase == PlaybackPhase.playing || phase == PlaybackPhase.buffering;

  /// Returns a copy of this state with the given fields replaced.
  MediaPlaybackSessionState copyWith({
    PlaybackPhase? phase,
    AudioFocusPhase? audioFocus,
    bool? routeCovered,
    bool? appPaused,
    bool? commandAfterDispose,
  }) => MediaPlaybackSessionState(
    phase: phase ?? this.phase,
    audioFocus: audioFocus ?? this.audioFocus,
    routeCovered: routeCovered ?? this.routeCovered,
    appPaused: appPaused ?? this.appPaused,
    commandAfterDispose: commandAfterDispose ?? this.commandAfterDispose,
  );

  /// Records a playback command, latching [commandAfterDispose] if disposed.
  MediaPlaybackSessionState recordCommand(PlaybackPhase targetPhase) {
    if (phase == PlaybackPhase.disposed) {
      return copyWith(commandAfterDispose: true);
    }
    return copyWith(phase: targetPhase);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaPlaybackSessionState &&
          phase == other.phase &&
          audioFocus == other.audioFocus &&
          routeCovered == other.routeCovered &&
          appPaused == other.appPaused &&
          commandAfterDispose == other.commandAfterDispose;

  @override
  int get hashCode => Object.hash(
    phase,
    audioFocus,
    routeCovered,
    appPaused,
    commandAfterDispose,
  );

  @override
  String toString() =>
      'Media(${phase.name}, focus=${audioFocus.name}'
      '${routeCovered ? ', covered' : ''}'
      '${appPaused ? ', appPaused' : ''}'
      '${commandAfterDispose ? ', CMD_AFTER_DISPOSE!' : ''})';
}

/// Tier 2 pure-Dart reference protocol pack modeling media playback, audio
/// focus, route coverage, and background pause obligations.
final class MediaPlaybackSessionModel
    extends TemporalModule<MediaPlaybackSessionState> {
  @override
  final String name;

  /// Abstraction profile controlling route/app pause and ducking transitions.
  final PlaybackProfile profile;

  /// Whether `dispose` is enabled as a local action.
  final bool allowDispose;

  /// Creates a [MediaPlaybackSessionModel].
  MediaPlaybackSessionModel({
    this.name = 'media',
    this.profile = PlaybackProfile.basicFocus,
    this.allowDispose = true,
  });

  @override
  Iterable<MediaPlaybackSessionState> initialStates() => const [
    MediaPlaybackSessionState(),
  ];

  @override
  List<ModelAction<MediaPlaybackSessionState>> get actions => [
    ModelAction<MediaPlaybackSessionState>.deterministic(
      name: 'requestPlay',
      guard: (s) =>
          s.phase != PlaybackPhase.disposed &&
          !s.isPlayingOrBuffering &&
          !s.routeCovered &&
          !s.appPaused &&
          s.audioFocus != AudioFocusPhase.lost,
      step: (s) => s.copyWith(
        phase: PlaybackPhase.buffering,
        audioFocus: s.audioFocus == AudioFocusPhase.ducked
            ? AudioFocusPhase.ducked
            : AudioFocusPhase.gained,
      ),
    ),
    ModelAction<MediaPlaybackSessionState>.deterministic(
      name: 'bufferReady',
      guard: (s) =>
          s.phase == PlaybackPhase.buffering &&
          !s.routeCovered &&
          !s.appPaused &&
          (s.audioFocus == AudioFocusPhase.gained ||
              s.audioFocus == AudioFocusPhase.ducked),
      step: (s) => s.copyWith(phase: PlaybackPhase.playing),
    ),
    ModelAction<MediaPlaybackSessionState>.deterministic(
      name: 'pause',
      guard: (s) => s.isPlayingOrBuffering,
      step: (s) => s.copyWith(phase: PlaybackPhase.paused),
    ),
    ModelAction<MediaPlaybackSessionState>.deterministic(
      name: 'loseAudioFocus',
      guard: (s) =>
          s.phase != PlaybackPhase.disposed &&
          s.audioFocus != AudioFocusPhase.lost,
      step: (s) => s.copyWith(
        audioFocus: AudioFocusPhase.lost,
        phase: s.isPlayingOrBuffering ? PlaybackPhase.paused : s.phase,
      ),
    ),
    ModelAction<MediaPlaybackSessionState>.deterministic(
      name: 'gainAudioFocus',
      guard: (s) =>
          s.phase != PlaybackPhase.disposed &&
          (s.audioFocus == AudioFocusPhase.lost ||
              s.audioFocus == AudioFocusPhase.ducked),
      step: (s) => s.copyWith(audioFocus: AudioFocusPhase.gained),
    ),
    if (profile == PlaybackProfile.audioFocusAndRoute) ...[
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'duckAudioFocus',
        guard: (s) =>
            s.phase != PlaybackPhase.disposed &&
            s.audioFocus == AudioFocusPhase.gained,
        step: (s) => s.copyWith(audioFocus: AudioFocusPhase.ducked),
      ),
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'coverRoute',
        guard: (s) => s.phase != PlaybackPhase.disposed && !s.routeCovered,
        step: (s) => s.copyWith(
          routeCovered: true,
          phase: s.isPlayingOrBuffering ? PlaybackPhase.paused : s.phase,
        ),
      ),
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'revealRoute',
        guard: (s) => s.phase != PlaybackPhase.disposed && s.routeCovered,
        step: (s) => s.copyWith(routeCovered: false),
      ),
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'appPause',
        guard: (s) => s.phase != PlaybackPhase.disposed && !s.appPaused,
        step: (s) => s.copyWith(
          appPaused: true,
          phase: s.isPlayingOrBuffering ? PlaybackPhase.paused : s.phase,
        ),
      ),
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'appResume',
        guard: (s) => s.phase != PlaybackPhase.disposed && s.appPaused,
        step: (s) => s.copyWith(appPaused: false),
      ),
    ],
    if (allowDispose)
      ModelAction<MediaPlaybackSessionState>.deterministic(
        name: 'dispose',
        guard: (s) => s.phase != PlaybackPhase.disposed,
        step: (s) => s.copyWith(
          phase: PlaybackPhase.disposed,
          audioFocus: AudioFocusPhase.none,
        ),
      ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('bufferReady'),
  ];

  @override
  List<AlwaysProperty<MediaPlaybackSessionState>> get invariants => [
    TemporalProperty.always(
      'noPlaybackWhileRouteCovered',
      prop<MediaPlaybackSessionState>(
        (s) => !s.routeCovered || s.phase != PlaybackPhase.playing,
        label: 'routeCovered => !playing',
      ),
    ),
    TemporalProperty.always(
      'noPlaybackWhileAppPaused',
      prop<MediaPlaybackSessionState>(
        (s) => !s.appPaused || s.phase != PlaybackPhase.playing,
        label: 'appPaused => !playing',
      ),
    ),
    TemporalProperty.always(
      'noPlaybackAfterFocusLoss',
      prop<MediaPlaybackSessionState>(
        (s) =>
            s.audioFocus != AudioFocusPhase.lost ||
            s.phase != PlaybackPhase.playing,
        label: 'focusLost => !playing',
      ),
    ),
    TemporalProperty.always(
      'noCommandsAfterDispose',
      prop<MediaPlaybackSessionState>(
        (s) => !s.commandAfterDispose,
        label: '!commandAfterDispose',
      ),
    ),
  ];

  @override
  List<TemporalProperty<MediaPlaybackSessionState>> get liveness => [
    TemporalProperty.leadsTo(
      'bufferingSettles',
      prop<MediaPlaybackSessionState>(
        (s) => s.phase == PlaybackPhase.buffering,
        label: 'buffering',
      ),
      prop<MediaPlaybackSessionState>(
        (s) => s.phase != PlaybackPhase.buffering,
        label: '!buffering',
      ),
    ),
  ];
}

/// Pack descriptor for [MediaPlaybackSessionModel].
const TemporalPackDescriptor temporalPropMediaPack = TemporalPackDescriptor(
  id: 'temporal_prop.media',
  targetPackage: 'media_player_protocol',
  targetVersionConstraint: '>=1.0.0 <2.0.0',
  tier: TemporalModuleTier.externalPack,
  modules: [
    TemporalModuleDescriptor(
      moduleName: 'media',
      stateTypeName: 'MediaPlaybackSessionState',
      profiles: ['basicFocus', 'audioFocusAndRoute'],
      invariantNames: [
        'noPlaybackWhileRouteCovered',
        'noPlaybackWhileAppPaused',
        'noPlaybackAfterFocusLoss',
        'noCommandsAfterDispose',
      ],
      livenessNames: ['bufferingSettles'],
    ),
  ],
);
