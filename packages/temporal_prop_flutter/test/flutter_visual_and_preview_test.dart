import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef _StateSpec = TemporalSpec<String, void, String, void, void>;

final class _FlowVM with TemporalHostMixin<String, void, String, void, void> {
  final bool allowInvalidTransition;
  String phase = 'idle';

  _FlowVM({this.allowInvalidTransition = false}) {
    initTemporalMonitor(initialState: phase);
  }

  @override
  _StateSpec get temporalSpec => _StateSpec.invariant(
    'NoSubmitAfterDone',
    holds: (s) => s.state != 'buggy',
  );

  void start() {
    if (phase != 'idle') return;
    phase = 'loading';
    recordTemporal((m) => m.onStateChange(phase, event: 'Start'));
  }

  void finish() {
    if (phase != 'loading') return;
    phase = 'done';
    recordTemporal((m) => m.onStateChange(phase, event: 'Finish'));
  }

  void failOrSubmitAfterDone() {
    if (phase != 'done') return;
    if (allowInvalidTransition) {
      phase = 'buggy';
      recordTemporal((m) => m.onStateChange(phase, event: 'InvalidLateTap'));
    }
  }

  void dispose() => disposeTemporalMonitor();
}

final class _FlowHarness {
  final GlobalKey boundaryKey = GlobalKey();
  final _FlowVM vm;

  _FlowHarness({required bool allowInvalidTransition})
    : vm = _FlowVM(allowInvalidTransition: allowInvalidTransition);
}

void main() {
  group('Visual state graph, screenshots, and Flutter preview widgets', () {
    testWidgets(
      'visits 100% of ModelChecker BFS prefixes, captures state PNGs & shrunk '
      'counterexample filmstrip, and writes standard artifact bundles',
      (tester) async {
        final abstractModel = TemporalModel<String>(
          name: 'FlowAbstract',
          initialStates: const ['idle'],
          actions: [
            ModelAction.deterministic(
              name: 'Start',
              guard: (s) => s == 'idle',
              step: (_) => 'loading',
            ),
            ModelAction.deterministic(
              name: 'Finish',
              guard: (s) => s == 'loading',
              step: (_) => 'done',
            ),
          ],
        );
        final prefixes = const ModelChecker().extractShortestPrefixes<String>(
          abstractModel,
        );
        expect(prefixes, [
          ['Start'],
          ['Start', 'Finish'],
        ]);

        Future<_FlowHarness> mountFlow({
          required bool allowInvalidTransition,
        }) async {
          final h = _FlowHarness(
            allowInvalidTransition: allowInvalidTransition,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: h.boundaryKey,
                    child: Container(
                      width: 120,
                      height: 60,
                      color: Colors.indigo,
                      alignment: Alignment.center,
                      child:
                          TemporalWidgetScope<String, void, String, void, void>(
                            host: h.vm,
                            disposeHostMonitorOnUnmount: true,
                            builder: (_) => Text(h.vm.phase),
                          ),
                    ),
                  ),
                ),
              ),
            ),
          );
          return h;
        }

        Future<Uint8List?> snap(_FlowHarness h) => tester.runAsync<Uint8List?>(
          () => captureRepaintBoundaryPng(h.boundaryKey),
        );

        Future<void> teardownFlow(_FlowHarness h) async {
          h.vm.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
        }

        final artifactTemp = Directory.systemTemp.createTempSync(
          'tp_flutter_visual_',
        );
        addTearDown(() => artifactTemp.deleteSync(recursive: true));
        final passArtifactDir = '${artifactTemp.path}/pass';
        final failArtifactDir = '${artifactTemp.path}/fail';

        final discoveredOrder = <String>[];
        final passResult = await runWidgetPropertyTest<_FlowHarness>(
          name: 'FlowVisualSweep',
          setup: (_, _) => mountFlow(allowInvalidTransition: false),
          pump: ([d]) => tester.pump(d),
          teardown: teardownFlow,
          artifactDir: passArtifactDir,
          sourceHashes: const {'lib/flow.dart': 'sha256:deadbeef'},
          initialPrefixes: prefixes,
          visitAllPrefixes: true,
          observeState: (h) => h.vm.phase,
          onNewState: (stateKey, _, _) => discoveredOrder.add(stateKey),
          captureFrame: snap,
          actions: [
            WidgetPbtAction<_FlowHarness>.guided(
              name: 'Start',
              guard: (h) => h.vm.phase == 'idle',
              run: (h, ctx) async {
                h.vm.start();
                ctx.classify('started');
                ctx.tag('phase', h.vm.phase);
                await tester.pump();
              },
            ),
            WidgetPbtAction<_FlowHarness>.guided(
              name: 'Finish',
              guard: (h) => h.vm.phase == 'loading',
              run: (h, ctx) async {
                h.vm.finish();
                ctx.classify('finished');
                ctx.tag('phase', h.vm.phase);
                await tester.pump();
              },
            ),
          ],
          runs: 4,
          maxSteps: 4,
          seed: 2026,
          requireTriggered: const ['NoSubmitAfterDone'],
        );

        expect(passResult.passed, isTrue);
        expect(discoveredOrder, containsAll(['idle', 'loading', 'done']));

        final graph = passResult.report!.stateGraph!;
        expect(graph.states, containsAll(['idle', 'loading', 'done']));
        expect(graph.toMermaid(), contains('stateDiagram-v2'));
        expect(
          graph.stateScreenshots.keys,
          containsAll(['idle', 'loading', 'done']),
        );
        for (final png in graph.stateScreenshots.values) {
          // Valid PNG file signature: 89 50 4E 47
          expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
        }

        final diffCheck = TemporalPbtDiff.compare(const <String, Object?>{
          'status': 'passed',
          'temporalCoverage': {
            'NoSubmitAfterDone': {'triggers': 1, 'vacuous': false},
          },
        }, jsonDecode(passResult.toJsonString()) as Map<String, Object?>);
        expect(diffCheck.improved, isTrue);

        // Failing sweep captures shrunk counterexample filmstrip & artifacts.
        final failResult = await runWidgetPropertyTest<_FlowHarness>(
          name: 'FlowBuggySweep',
          setup: (_, _) => mountFlow(allowInvalidTransition: true),
          pump: ([d]) => tester.pump(d),
          teardown: teardownFlow,
          artifactDir: failArtifactDir,
          initialPrefixes: prefixes,
          observeState: (h) => h.vm.phase,
          captureFrame: snap,
          actions: [
            WidgetPbtAction<_FlowHarness>.sync('Start', (h) => h.vm.start()),
            WidgetPbtAction<_FlowHarness>.sync('Finish', (h) => h.vm.finish()),
            WidgetPbtAction<_FlowHarness>.sync(
              'InvalidLateTap',
              (h) => h.vm.failOrSubmitAfterDone(),
              guard: (h) => h.vm.phase == 'done',
            ),
          ],
          runs: 8,
          maxSteps: 6,
          seed: 2026,
        );

        expect(failResult.passed, isFalse);
        final failure = failResult.failure!;
        expect(failure.violation.propertyName, 'NoSubmitAfterDone');
        expect(failure.filmstrip, isNotEmpty);
        expect(failure.filmstrip.any((f) => f.isViolation), isTrue);
        for (final frame in failure.filmstrip) {
          expect(frame.pngBytes, isNotNull);
          expect(frame.pngBytes!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
        }

        // Verify pass artifact bundle files (manifest, report.md, CSVs, PNGs).
        expect(File('$passArtifactDir/manifest.json').existsSync(), isTrue);
        final passManifest =
            jsonDecode(
                  File('$passArtifactDir/manifest.json').readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(
          passManifest['sourceHashes'],
          equals(const {'lib/flow.dart': 'sha256:deadbeef'}),
        );
        expect(File('$passArtifactDir/report.json').existsSync(), isTrue);
        expect(File('$passArtifactDir/properties.csv').existsSync(), isTrue);
        expect(
          File('$passArtifactDir/transitions.csv').readAsStringSync(),
          contains('idle,Start,loading,'),
        );
        final passMd = File('$passArtifactDir/report.md').readAsStringSync();
        expect(passMd, contains('```mermaid'));
        expect(passMd, contains('stateDiagram-v2'));
        expect(passMd, contains('screenshots/state_idle.png'));
        expect(
          File('$passArtifactDir/screenshots/state_idle.png').existsSync(),
          isTrue,
        );

        // Verify fail artifact bundle files (counterexample + filmstrip PNGs).
        final failManifest =
            jsonDecode(
                  File('$failArtifactDir/manifest.json').readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(failManifest['status'], 'violation');
        expect(
          File('$failArtifactDir/counterexample.json').existsSync(),
          isTrue,
        );
        final failMd = File('$failArtifactDir/report.md').readAsStringSync();
        expect(failMd, contains('Shrunk Counterexample Filmstrip'));
        expect(failMd, contains('screenshots/step_00_'));
      },
    );

    testWidgets(
      'TemporalReplayPreview steps forward/backward, resets, and surfaces '
      'violations; TemporalStateGallery renders all state cards',
      (tester) async {
        final log = <String>[];
        var subtreeInits = 0;
        var subtreeDisposes = 0;
        final _RouteHarnessForPreview Function() makeHarness =
            _RouteHarnessForPreview.new;

        await tester.pumpWidget(
          TemporalReplayPreview<_RouteHarnessForPreview>(
            title: 'Pop Replay',
            createHarness: makeHarness,
            disposeHarness: (h) {
              log.add('dispose');
              h.dispose();
            },
            stepsBuilder: (h) => [
              TemporalReplayStep(label: 'PopDetail', apply: h.pop),
              TemporalReplayStep(label: 'FetchDone', apply: h.lateFetch),
            ],
            builder: (_, h) => _LifecycleProbe(
              onInit: () => subtreeInits++,
              onDispose: () => subtreeDisposes++,
              child: Center(child: Text(h.status)),
            ),
          ),
        );

        expect(subtreeInits, 1);
        expect(subtreeDisposes, 0);

        expect(find.text('Pop Replay'), findsOneWidget);
        expect(find.text('Step 0/2: <Init>'), findsOneWidget);
        expect(find.text('ready'), findsOneWidget);

        await tester.tap(find.byTooltip('Next step'));
        await tester.pump();
        expect(find.text('Step 1/2: PopDetail'), findsOneWidget);
        expect(find.text('popping'), findsOneWidget);

        await tester.tap(find.byTooltip('Next step'));
        await tester.pump();
        expect(find.text('Step 2/2: FetchDone'), findsOneWidget);
        expect(
          find.textContaining('VIOLATION (NoWorkAfterRoutePop)'),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Previous step'));
        await tester.pump();
        expect(log, contains('dispose'));
        expect(subtreeInits, 2);
        expect(subtreeDisposes, 1);
        expect(find.text('Step 1/2: PopDetail'), findsOneWidget);
        expect(find.textContaining('VIOLATION'), findsNothing);

        await tester.tap(find.byTooltip('Reset'));
        await tester.pump();
        expect(subtreeInits, 3);
        expect(subtreeDisposes, 2);
        expect(find.text('Step 0/2: <Init>'), findsOneWidget);

        await tester.pumpWidget(
          TemporalStateGallery(
            title: 'Gallery Demo',
            entries: [
              TemporalGalleryEntry(
                stateLabel: 'Idle',
                builder: (_) => const Text('IdleCard'),
              ),
              TemporalGalleryEntry(
                stateLabel: 'Done',
                traceSteps: const ['Start', 'Finish'],
                builder: (_) => const Text('DoneCard'),
              ),
            ],
          ),
        );
        expect(find.text('Gallery Demo (2 states)'), findsOneWidget);
        expect(find.text('IdleCard'), findsOneWidget);
        expect(find.text('DoneCard'), findsOneWidget);
        expect(find.text('Start -> Finish'), findsOneWidget);
      },
    );
  });
}

final class _RouteHarnessForPreview {
  String status = 'ready';
  late final TemporalMonitor<String, void, String, void, void> monitor;

  _RouteHarnessForPreview() {
    monitor =
        FlutterTemporalSpecs.noWorkAfterRoutePop<
              String,
              void,
              String,
              void,
              void
            >()
            .createMonitor(name: 'PreviewVM')
          ..onCreate(initialState: status);
  }

  void pop() {
    status = 'popping';
    monitor.onWidgetLifecycle(
      const WidgetLifecycleSnapshot(routePhase: RouteLifecyclePhase.popping),
      label: 'route.popping',
    );
  }

  void lateFetch() {
    status = 'fetched';
    monitor.onStateChange(status, event: 'FetchDone');
  }

  void dispose() => monitor.onDispose();
}

class _LifecycleProbe extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;
  final Widget child;

  const _LifecycleProbe({
    required this.onInit,
    required this.onDispose,
    required this.child,
  });

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
