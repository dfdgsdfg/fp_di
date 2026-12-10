import 'dart:io';

import 'artifact_bundle.dart';

/// Collects Dart SDK and OS provenance for artifact manifests.
Map<String, Object?> collectDefaultTemporalProvenance() => <String, Object?>{
  'sdk': Platform.version.split(' ').first,
  'os': Platform.operatingSystem,
  'osVersion': Platform.operatingSystemVersion,
};

/// Reads the `TEMPORAL_HUNT_OUT_DIR` override set by `temporal_hunt`,
/// or `null` when unset or blank.
String? readTemporalArtifactDirEnv() {
  final raw = Platform.environment['TEMPORAL_HUNT_OUT_DIR']?.trim();
  return (raw == null || raw.isEmpty) ? null : raw;
}

/// Writes every text and screenshot file of [bundle] into [directoryPath].
///
/// Uses synchronous filesystem calls so execution succeeds inside both standard
/// Dart VM isolates and Flutter `FakeAsync` `testWidgets` zones.
Future<String> writeTemporalArtifactBundle(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) async {
  final dir = Directory(directoryPath);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final rootPath = dir.path;

  for (final entry in bundle.textFiles().entries) {
    final file = File('$rootPath/${entry.key}');
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(entry.value);
  }

  for (final entry in bundle.binaryFiles.entries) {
    final file = File('$rootPath/${entry.key}');
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsBytesSync(entry.value, flush: true);
  }

  return rootPath;
}
