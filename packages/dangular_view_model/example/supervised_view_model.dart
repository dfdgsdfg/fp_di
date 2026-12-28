// Flutter ViewModelSupervisor example keeping stable listenables and
// ViewModelNotificationListener subscriptions across child rotations,
// failed rollbacks, and explicit reboots inside ViewModelScope.
import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
// Kept for Flutter >=3.38.1 compatibility.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Account session phases managed by [SupervisorPlan].
enum AccountPhase {
  /// Anonymous guest session.
  guest,

  /// Signed-in member session.
  member,
}

/// Alias for the supervised [ViewModel] used in this example.
typedef AccountViewModelSupervisor =
    ViewModelSupervisor<AccountPhase, AccountViewState, String, AccountEvent>;

/// Immutable state emitted by [AccountChildViewModel].
final class AccountViewState {
  /// Creates an [AccountViewState].
  const AccountViewState({
    required this.phase,
    required this.label,
    this.pings = 0,
  });

  /// Active account phase.
  final AccountPhase phase;

  /// Human-readable child generation label.
  final String label;

  /// Number of pings processed by this child instance.
  final int pings;
}

/// Base event handled by [AccountChildViewModel].
sealed class AccountEvent {
  const AccountEvent();
}

/// Increments the active child's ping counter and emits a notice.
final class PingAccount extends AccountEvent {
  /// Creates a [PingAccount] event.
  const PingAccount();
}

final class _PingCommand
    extends ViewCommand<AccountViewState, String, PingAccount> {
  @override
  void execute(ViewCommandContext<AccountViewState, String, PingAccount> ctx) {
    final current = ctx.currentState;
    final nextPings = current.pings + 1;
    ctx.emitTransition(TransitionStatus.busy);
    ctx.emit(
      AccountViewState(
        phase: current.phase,
        label: current.label,
        pings: nextPings,
      ),
    );
    ctx.emitNotification('${current.label}:ping#$nextPings');
    ctx.emitTransition(TransitionStatus.idle);
  }
}

/// Single-use child [ViewModel] rotated by [AccountViewModelSupervisor].
final class AccountChildViewModel
    extends CommandViewModel<AccountViewState, String, AccountEvent> {
  /// Creates an [AccountChildViewModel] for [phase] and [label].
  AccountChildViewModel({
    required this.phase,
    required this.label,
    this.failInit = false,
    super.parentCancelToken,
  }) : super(
         initialState: AccountViewState(phase: phase, label: label),
       ) {
    on(_PingCommand());
  }

  /// Phase owned by this child.
  final AccountPhase phase;

  /// Generation label for this child.
  final String label;

  /// Whether [onInit] throws to demonstrate atomic rollback.
  final bool failInit;

  @override
  Future<void> onInit() async {
    if (failInit) {
      throw StateError('$label init failed');
    }
  }
}

/// Builds a [AccountViewModelSupervisor] with optional [onChildCreated] hook
/// and [shouldFailNextInit] predicate for failure-rollback demos.
AccountViewModelSupervisor createAccountSupervisor({
  void Function(AccountChildViewModel child)? onChildCreated,
  bool Function()? shouldFailNextInit,
}) {
  var nextSeq = 0;
  final plan = SupervisorPlan<AccountPhase>(
    initial: AccountPhase.guest,
    transitions: {
      AccountPhase.guest: {AccountPhase.member},
      AccountPhase.member: {AccountPhase.guest},
    },
  );
  return AccountViewModelSupervisor(
    plan: plan,
    create: (phase, token) {
      final child = AccountChildViewModel(
        phase: phase,
        label: '${phase.name}#${nextSeq++}',
        failInit: shouldFailNextInit?.call() ?? false,
        parentCancelToken: token,
      );
      onChildCreated?.call(child);
      return child;
    },
  );
}

void main() => runApp(const SupervisedSessionApp());

/// App wiring [AccountViewModelSupervisor] into [ViewModelScope].
final class SupervisedSessionApp extends StatelessWidget {
  /// Creates a [SupervisedSessionApp].
  const SupervisedSessionApp({super.key, this.supervisor});

  /// Optional externally owned [AccountViewModelSupervisor].
  final AccountViewModelSupervisor? supervisor;

  @override
  Widget build(BuildContext context) {
    final external = supervisor;
    const body = _SupervisedSessionBody();
    return MaterialApp(
      home: external == null
          ? ViewModelScope<AccountViewModelSupervisor>(
              create: (BuildContext _) => createAccountSupervisor(),
              child: body,
            )
          : ViewModelScope<AccountViewModelSupervisor>.value(
              viewModel: external,
              child: body,
            ),
    );
  }
}

final class _SupervisedSessionBody extends StatefulWidget {
  const _SupervisedSessionBody();

  @override
  State<_SupervisedSessionBody> createState() => _SupervisedSessionBodyState();
}

class _SupervisedSessionBodyState extends State<_SupervisedSessionBody> {
  String _latestNotice = 'None';

  void _runGuarded(Future<void> Function() action) {
    unawaited(() async {
      try {
        await action();
      } on StateError {
        /* Status listenable already reflects TransitionStatus.failure. */
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.vmOf<AccountViewModelSupervisor>();
    return Scaffold(
      appBar: AppBar(title: const Text('Supervised ViewModel Session')),
      body: ViewModelNotificationListener<String>(
        viewModel: vm,
        onNotification: (BuildContext _, String notice) =>
            setState(() => _latestNotice = notice),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ValueListenableBuilder<AccountViewState?>(
                valueListenable: vm.state.listenable,
                builder: (BuildContext _, AccountViewState? state, Widget? _) =>
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Phase: ${state?.phase.name ?? 'none'}'),
                        Text('Label: ${state?.label ?? 'uninitialized'}'),
                        Text('Pings: ${state?.pings ?? 0}'),
                        Text('Generation: ${vm.generation}'),
                      ],
                    ),
              ),
              ValueListenableBuilder<TransitionStatus>(
                valueListenable: vm.transition.listenable,
                builder: (BuildContext _, TransitionStatus status, Widget? _) =>
                    Text('Status: ${status.name}'),
              ),
              Text('Notice: $_latestNotice'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  ElevatedButton(
                    onPressed: () => vm.add(const PingAccount()),
                    child: const Text('Ping'),
                  ),
                  ElevatedButton(
                    onPressed: () =>
                        _runGuarded(() => vm.transitionTo(AccountPhase.member)),
                    child: const Text('Sign In'),
                  ),
                  ElevatedButton(
                    onPressed: () =>
                        _runGuarded(() => vm.transitionTo(AccountPhase.guest)),
                    child: const Text('Sign Out'),
                  ),
                  ElevatedButton(
                    onPressed: () => _runGuarded(vm.reboot),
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
