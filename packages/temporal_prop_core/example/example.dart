import 'package:temporal_prop_core/temporal_prop_core.dart';

typedef _SessionState = ({bool open, int pending});
typedef _SessionSpec = TemporalSpec<_SessionState, void, String, void, void>;

final _SessionSpec _sessionContract = _SessionSpec.all([
  _SessionSpec.invariant(
    'NonNegativePending',
    holds: (s) => s.state!.pending >= 0,
  ),
  _SessionSpec.always(
    'NoWorkAddedAfterClose',
    (t) => t
        .once((s) => s.event == 'Close')
        .implies(t.prop((s) => s.event != 'AddWork')),
  ),
  _SessionSpec.leadsTo(
    'CloseDrainsPending',
    trigger: (s) => !s.state!.open,
    target: (s) => s.state!.pending == 0,
  ),
]);

final class _SessionHost
    with TemporalHostMixin<_SessionState, void, String, void, void> {
  _SessionHost() {
    initTemporalMonitor(initialState: _state);
  }

  _SessionState _state = (open: true, pending: 0);

  @override
  _SessionSpec get temporalSpec => _sessionContract;

  void addWork() {
    _state = (open: _state.open, pending: _state.pending + 1);
    recordTemporal((m) => m.onStateChange(_state, event: 'AddWork'));
  }

  void finishAll() {
    _state = (open: false, pending: 0);
    recordTemporal((m) => m.onStateChange(_state, event: 'Close'));
    disposeTemporalMonitor();
  }
}

void main() {
  TemporalRegistry.enabled = true;
  final host = _SessionHost();
  host.addWork();
  host.finishAll();
  print(
    'Contract verified in debug mode: '
    '${_sessionContract.propertyNames.toList()..sort()}',
  );
}
