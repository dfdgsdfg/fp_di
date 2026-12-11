// Flutter Counter ViewModel example using ViewModelScope,
// selectListenable slices, transition listenable, and NotificationListener.
import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:flutter/material.dart';

/// Immutable state owned by [CounterViewModel].
final class CounterState {
  /// Creates a [CounterState].
  const CounterState(this.count);

  /// Current counter value.
  final int count;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CounterState && other.count == count;

  @override
  int get hashCode => count.hashCode;
}

/// Base event dispatched to [CounterViewModel].
sealed class CounterEvent {
  const CounterEvent();
}

/// Increments the counter by 1.
final class IncrementCounter extends CounterEvent {
  /// Creates an [IncrementCounter] event.
  const IncrementCounter();
}

/// Decrements the counter by 1.
final class DecrementCounter extends CounterEvent {
  /// Creates a [DecrementCounter] event.
  const DecrementCounter();
}

/// Resets the counter to 0 and emits a one-shot notification.
final class ResetCounter extends CounterEvent {
  /// Creates a [ResetCounter] event.
  const ResetCounter();
}

final class _IncrementCommand
    extends ViewCommand<CounterState, String, IncrementCounter> {
  @override
  void execute(
    ViewCommandContext<CounterState, String, IncrementCounter> context,
  ) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(CounterState(context.currentState.count + 1));
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _DecrementCommand
    extends ViewCommand<CounterState, String, DecrementCounter> {
  @override
  void execute(
    ViewCommandContext<CounterState, String, DecrementCounter> context,
  ) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(CounterState(context.currentState.count - 1));
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _ResetCommand
    extends ViewCommand<CounterState, String, ResetCounter> {
  @override
  void execute(ViewCommandContext<CounterState, String, ResetCounter> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(const CounterState(0));
    context.emitTransition(TransitionStatus.idle);
    context.emitNotification('Counter reset');
  }
}

/// Pure-Dart command view model driving [CounterApp].
final class CounterViewModel
    extends CommandViewModel<CounterState, String, CounterEvent> {
  /// Creates a [CounterViewModel].
  CounterViewModel({int initialCount = 0})
    : super(initialState: CounterState(initialCount));

  /// Selects the numeric count from nullable [CounterState].
  static final StateSelector<CounterState?, int> countSelector =
      StateSelector<CounterState?, int>(
        (Signal<CounterState?> source) =>
            source.map((CounterState? state) => state?.count ?? 0),
      );

  /// Selects whether the count is even.
  static final StateSelector<CounterState?, bool> isEvenSelector =
      StateSelector<CounterState?, bool>(
        (Signal<CounterState?> source) =>
            source.map((CounterState? state) => (state?.count ?? 0).isEven),
      );

  /// Whether `onDispose` has run.
  bool didRunOnDispose = false;

  @override
  List<Command<CounterState, dynamic>> get commands =>
      <Command<CounterState, dynamic>>[
        _IncrementCommand(),
        _DecrementCommand(),
        _ResetCommand(),
      ];

  @override
  void onDispose() {
    didRunOnDispose = true;
  }
}

void main() => runApp(const CounterApp());

/// Counter application showcasing provider-free [ViewModelScope] bindings.
final class CounterApp extends StatelessWidget {
  /// Creates a [CounterApp].
  ///
  /// When [viewModel] is omitted, [ViewModelScope] owns its lifecycle.
  const CounterApp({super.key, this.viewModel});

  /// Optional caller-owned view model exposed via [ViewModelScope.value].
  final CounterViewModel? viewModel;

  @override
  Widget build(BuildContext context) {
    final child = const _CounterScreen();
    final external = viewModel;
    return MaterialApp(
      home: external == null
          ? ViewModelScope<CounterViewModel>(
              create: (BuildContext _) => CounterViewModel(),
              child: child,
            )
          : ViewModelScope<CounterViewModel>.value(
              viewModel: external,
              child: child,
            ),
    );
  }
}

final class _CounterScreen extends StatefulWidget {
  const _CounterScreen();

  @override
  State<_CounterScreen> createState() => _CounterScreenState();
}

final class _CounterScreenState extends State<_CounterScreen> {
  String _banner = 'No notifications';

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<CounterViewModel>();
    return ViewModelNotificationListener<String>(
      viewModel: vm,
      onNotification: (BuildContext _, String notification) {
        setState(() => _banner = notification);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('ViewModel Counter')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ValueListenableBuilder<int>(
                valueListenable: vm.state.selectListenable(
                  CounterViewModel.countSelector,
                ),
                builder: (BuildContext _, int count, Widget? _) =>
                    Text('Count: $count'),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: vm.state.selectListenable(
                  CounterViewModel.isEvenSelector,
                ),
                builder: (BuildContext _, bool isEven, Widget? _) =>
                    Text(isEven ? 'Parity: even' : 'Parity: odd'),
              ),
              ValueListenableBuilder<TransitionStatus>(
                valueListenable: vm.transition.listenable,
                builder: (BuildContext _, TransitionStatus status, Widget? _) =>
                    Text('Status: ${status.name}'),
              ),
              Text('Notification: $_banner'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  ElevatedButton(
                    onPressed: () => context.readVm<CounterViewModel>().add(
                      const IncrementCounter(),
                    ),
                    child: const Text('Increment'),
                  ),
                  ElevatedButton(
                    onPressed: () => context.readVm<CounterViewModel>().add(
                      const DecrementCounter(),
                    ),
                    child: const Text('Decrement'),
                  ),
                  TextButton(
                    onPressed: () => context.readVm<CounterViewModel>().add(
                      const ResetCounter(),
                    ),
                    child: const Text('Reset'),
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
