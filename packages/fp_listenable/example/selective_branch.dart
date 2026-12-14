// Selective Applicative branching over BatchValueNotifier and Flutter
// TextEditingController, keeping inactive branches unsubscribed.
import 'package:flutter/material.dart';
import 'package:fp_listenable/fp_listenable.dart';

/// Controls two mutually exclusive form inputs selected by [useCustomInput].
final class SelectiveBranchController {
  SelectiveBranchController({String? presetText, String? customText})
    : useCustomInput = BatchValueNotifier<bool>(false, debugLabel: 'useCustom'),
      presetController = TextEditingController(text: presetText ?? 'Standard'),
      customController = TextEditingController(text: customText ?? 'Custom') {
    activeSummary = useCustomInput.readOnly.choose<String>(
      onTrue: customController.map((TextEditingValue v) => 'Custom: ${v.text}'),
      onFalse: presetController.map(
        (TextEditingValue v) => 'Preset: ${v.text}',
      ),
      debugLabel: 'activeSummary',
    );
  }

  final BatchValueNotifier<bool> useCustomInput;
  final TextEditingController presetController;
  final TextEditingController customController;
  late final SignalValueListenable<String> activeSummary;

  bool get hasConditionListeners => useCustomInput.hasListeners;

  void switchToCustom(String nextCustomText) {
    ListenableBatch.run(() {
      useCustomInput.value = true;
      customController.text = nextCustomText;
    });
  }

  void dispose() {
    useCustomInput.dispose();
    presetController.dispose();
    customController.dispose();
  }
}

void main() {
  final controller = SelectiveBranchController();
  runApp(SelectiveBranchApp(controller: controller));
}

/// Renders [SelectiveBranchController.activeSummary] using a
/// [ValueListenableBuilder].
final class SelectiveBranchApp extends StatelessWidget {
  const SelectiveBranchApp({required this.controller, super.key});

  final SelectiveBranchController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ValueListenableBuilder<String>(
              valueListenable: controller.activeSummary,
              builder: (BuildContext context, String text, Widget? _) {
                return Text(text);
              },
            ),
            TextButton(
              onPressed: () => controller.switchToCustom('Express'),
              child: const Text('Use Custom'),
            ),
          ],
        ),
      ),
    );
  }
}
