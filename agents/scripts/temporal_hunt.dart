// Thin workspace alias delegating to the published `temporal_prop` executable.
import 'dart:io';

/// Launches `dart run temporal_prop:temporal_hunt` with forwarded [args].
Future<void> main(List<String> args) async {
  final process = await Process.start(Platform.resolvedExecutable, <String>[
    'run',
    'temporal_prop:temporal_hunt',
    ...args,
  ], mode: ProcessStartMode.inheritStdio);
  exit(await process.exitCode);
}
