// Thin workspace alias delegating to the published `temporal_prop` executable.
import '../../packages/temporal_prop/bin/temporal_hunt.dart' as cli;

Future<void> main(List<String> args) => cli.main(args);
