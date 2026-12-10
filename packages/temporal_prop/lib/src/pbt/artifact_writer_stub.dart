import 'artifact_bundle.dart';

/// Collects lightweight runtime provenance for environments without `dart:io`.
Map<String, Object?> collectDefaultTemporalProvenance() =>
    const <String, Object?>{'platform': 'web'};

/// Reads `TEMPORAL_HUNT_OUT_DIR` when supported by the platform.
String? readTemporalArtifactDirEnv() => null;

/// Writes [bundle] into [directoryPath] when `dart:io` is available.
Future<String> writeTemporalArtifactBundle(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) => throw UnsupportedError(
  'writeTemporalArtifactBundle requires dart:io support.',
);
