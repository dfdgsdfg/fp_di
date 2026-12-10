import 'dart:async';

import 'package:flutter/material.dart';
import 'package:temporal_prop/temporal_prop.dart';

/// Single deterministic replay step displayed and executed inside
/// [TemporalReplayPreview].
final class TemporalReplayStep {
  /// Short label describing this step (for example `'PopDetail'`).
  final String label;

  /// Callback advancing the previewed harness by one logical step.
  final FutureOr<void> Function() apply;

  /// Delay before advancing automatically during playback.
  final Duration pauseAfter;

  /// Creates a [TemporalReplayStep].
  const TemporalReplayStep({
    required this.label,
    required this.apply,
    this.pauseAfter = const Duration(milliseconds: 500),
  });
}

/// Interactive visual player for replaying discovered state sequences or shrunk
/// counterexamples frame-by-frame inside Flutter's `@Preview` or `testWidgets`.
class TemporalReplayPreview<H> extends StatefulWidget {
  /// Factory constructing a clean harness instance for each replay reset.
  final H Function() createHarness;

  /// Renders the target widget tree for the current [harness].
  final Widget Function(BuildContext context, H harness) builder;

  /// Builds the ordered replay step list bound to [harness].
  final List<TemporalReplayStep> Function(H harness) stepsBuilder;

  /// Optional cleanup hook invoked before replacing or disposing a harness.
  final void Function(H harness)? disposeHarness;

  /// Optional banner title shown in the replay header.
  final String? title;

  /// Whether playback starts automatically on mount.
  final bool autoPlay;

  /// Creates a [TemporalReplayPreview].
  const TemporalReplayPreview({
    super.key,
    required this.createHarness,
    required this.builder,
    required this.stepsBuilder,
    this.disposeHarness,
    this.title,
    this.autoPlay = false,
  });

  @override
  State<TemporalReplayPreview<H>> createState() =>
      _TemporalReplayPreviewState<H>();
}

class _TemporalReplayPreviewState<H> extends State<TemporalReplayPreview<H>> {
  H? _harness;
  List<TemporalReplayStep> _steps = const <TemporalReplayStep>[];
  int _appliedCount = 0;
  bool _playing = false;
  bool _stepping = false;
  Timer? _autoPlayTimer;
  final List<TemporalViolation> _violations = <TemporalViolation>[];
  int? _firstViolationStep;
  int _generation = 0;
  int _harnessEpoch = 0;

  @override
  void initState() {
    super.initState();
    _initFreshHarness();
    if (widget.autoPlay && _steps.isNotEmpty) {
      _playing = true;
      _scheduleNextAutoStep();
    }
  }

  void _initFreshHarness() {
    _harnessEpoch++;
    _violations.clear();
    _firstViolationStep = null;
    _appliedCount = 0;
    final created = widget.createHarness();
    _harness = created;
    _steps = widget.stepsBuilder(created);
  }

  @override
  void dispose() {
    _generation++;
    _autoPlayTimer?.cancel();
    _disposeCurrentHarness();
    super.dispose();
  }

  void _disposeCurrentHarness() {
    final current = _harness;
    _harness = null;
    if (current != null && widget.disposeHarness != null) {
      widget.disposeHarness!(current);
    }
  }

  Future<void> _executeSingleStep(int index) async {
    final res = await TemporalTestZone.runManaged<void>(() async {
      await _steps[index].apply();
    }, throwOnViolation: false);
    if (res.session.violations.isNotEmpty) {
      _violations.addAll(res.session.violations);
      _firstViolationStep ??= index + 1;
    }
  }

  Future<void> _seekTo(int targetCount) async {
    if (_stepping) return;
    _stepping = true;
    final myGen = _generation;
    try {
      if (targetCount < _appliedCount) {
        _disposeCurrentHarness();
        _initFreshHarness();
        if (!mounted || myGen != _generation) return;
        setState(() {});
      }
      while (_appliedCount < targetCount &&
          _appliedCount < _steps.length &&
          mounted &&
          myGen == _generation) {
        final idx = _appliedCount;
        await _executeSingleStep(idx);
        if (!mounted || myGen != _generation) return;
        setState(() => _appliedCount = idx + 1);
      }
    } finally {
      _stepping = false;
    }
  }

  void _scheduleNextAutoStep() {
    _autoPlayTimer?.cancel();
    if (!_playing || _appliedCount >= _steps.length) {
      if (mounted) setState(() => _playing = false);
      return;
    }
    final delay = _appliedCount < _steps.length
        ? _steps[_appliedCount].pauseAfter
        : const Duration(milliseconds: 500);
    _autoPlayTimer = Timer(delay, () async {
      if (!mounted || !_playing) return;
      await _seekTo(_appliedCount + 1);
      _scheduleNextAutoStep();
    });
  }

  void _togglePlay() {
    setState(() {
      if (_playing) {
        _playing = false;
        _autoPlayTimer?.cancel();
      } else {
        if (_appliedCount >= _steps.length) {
          _disposeCurrentHarness();
          _initFreshHarness();
        }
        _playing = true;
        _scheduleNextAutoStep();
      }
    });
  }

  Widget _buildBody(BuildContext context) {
    final harness = _harness;
    final stepLabel = _appliedCount == 0
        ? '<Init>'
        : _steps[_appliedCount - 1].label;
    final hasViolation = _violations.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: hasViolation ? Colors.red.shade50 : Colors.blueGrey.shade50,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title ?? 'Temporal Replay Preview',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text('Step $_appliedCount/${_steps.length}: $stepLabel'),
                ],
              ),
              if (hasViolation)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'VIOLATION (${_violations.first.propertyName}) '
                    'at step ${_firstViolationStep ?? _appliedCount}',
                    style: TextStyle(
                      color: Colors.red.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Reset',
                onPressed: () {
                  _playing = false;
                  _autoPlayTimer?.cancel();
                  _seekTo(0);
                },
                icon: const Icon(Icons.replay),
              ),
              IconButton(
                tooltip: 'Previous step',
                onPressed: _appliedCount > 0
                    ? () {
                        _playing = false;
                        _autoPlayTimer?.cancel();
                        _seekTo(_appliedCount - 1);
                      }
                    : null,
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton(
                tooltip: _playing ? 'Pause' : 'Play',
                onPressed: _steps.isNotEmpty ? _togglePlay : null,
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
              ),
              IconButton(
                tooltip: 'Next step',
                onPressed: _appliedCount < _steps.length
                    ? () {
                        _playing = false;
                        _autoPlayTimer?.cancel();
                        _seekTo(_appliedCount + 1);
                      }
                    : null,
                icon: const Icon(Icons.skip_next),
              ),
              const SizedBox(width: 8),
              for (var i = 0; i < _steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('${i + 1}. ${_steps[i].label}'),
                    selected: _appliedCount == i + 1,
                    selectedColor: _firstViolationStep == i + 1
                        ? Colors.red.shade200
                        : null,
                    onSelected: (_) {
                      _playing = false;
                      _autoPlayTimer?.cancel();
                      _seekTo(i + 1);
                    },
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: harness == null
              ? const SizedBox.shrink()
              : KeyedSubtree(
                  key: ValueKey<int>(_harnessEpoch),
                  child: widget.builder(context, harness),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Material(child: _buildBody(context));
    if (Directionality.maybeOf(context) == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: content),
      );
    }
    return content;
  }
}

/// Single state entry displayed by [TemporalStateGallery].
final class TemporalGalleryEntry {
  /// Short label of the reachable UI state.
  final String stateLabel;

  /// Action path that reached this state (`<Init>` when empty).
  final List<String> traceSteps;

  /// Builder rendering the live widget representing this state.
  final WidgetBuilder builder;

  /// Creates a [TemporalGalleryEntry].
  const TemporalGalleryEntry({
    required this.stateLabel,
    this.traceSteps = const [],
    required this.builder,
  });
}

/// Visual gallery rendering every reachable UI state discovered from a model or
/// property test for visual inspection in Flutter `@Preview` or `testWidgets`.
class TemporalStateGallery extends StatelessWidget {
  /// Reachable UI states to render as live preview cards.
  final List<TemporalGalleryEntry> entries;

  /// Optional header title displayed above the gallery.
  final String? title;

  /// Card width for each rendered state preview.
  final double cardWidth;

  /// Card height for each rendered state preview.
  final double cardHeight;

  /// Creates a [TemporalStateGallery].
  const TemporalStateGallery({
    super.key,
    required this.entries,
    this.title,
    this.cardWidth = 320,
    this.cardHeight = 360,
  });

  Widget _buildContent(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            '${title ?? 'Temporal State Gallery'} (${entries.length} states)',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                for (final entry in entries)
                  SizedBox(
                    width: cardWidth,
                    height: cardHeight,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            color: Colors.blueGrey.shade50,
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.stateLabel,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  entry.traceSteps.isEmpty
                                      ? '<Init>'
                                      : entry.traceSteps.join(' -> '),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          Expanded(child: Builder(builder: entry.builder)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Material(child: _buildContent(context));
    if (Directionality.maybeOf(context) == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: content),
      );
    }
    return content;
  }
}
