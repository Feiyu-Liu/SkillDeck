import 'dart:async';

import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_resources/skills_resources.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

/// Serializes passes for one account and cancels work before switching scope.
final class ResourceSyncRuntime {
  ResourceSyncRuntime({
    required this.reconciler,
    required this.diagnostics,
    required this.conflictSuffix,
    required this.onSignInRequired,
    required Stream<List<LocalResourceSyncRow>> changes,
    Timer Function(Duration, void Function()) timer = Timer.new,
    Duration Function()? elapsed,
  }) : _timer = timer,
       _elapsed = elapsed ?? _monotonicClock() {
    _subscription = changes.listen(
      _changed,
      onError: (Object _) {
        _log(ResourceSyncError.unavailable);
      },
    );
  }

  final ResourceReconciler reconciler;
  final AppDiagnostics diagnostics;
  final String Function() conflictSuffix;
  final void Function() onSignInRequired;
  final Timer Function(Duration, void Function()) _timer;
  final Duration Function() _elapsed;
  late final StreamSubscription<List<LocalResourceSyncRow>> _subscription;
  Map<String, int>? _dirty;
  Future<void>? _running;
  Timer? _debounce;
  Duration _retryAt = Duration.zero;
  bool _enabled = false;
  bool _queued = false;
  bool _closed = false;
  int _epoch = 0;

  void setEnabled(bool enabled) {
    if (_closed || _enabled == enabled) return;
    _enabled = enabled;
    if (enabled) {
      check();
    } else {
      _cancel();
    }
  }

  void check() {
    if (!_enabled || _closed || _elapsed() < _retryAt) return;
    if (_running != null) {
      _queued = true;
      return;
    }
    final epoch = _epoch;
    _running = _pass(epoch).whenComplete(() {
      _running = null;
      if (_queued) {
        _queued = false;
        check();
      }
    });
  }

  Future<void> _pass(int epoch) async {
    bool active() => !_closed && _enabled && epoch == _epoch;
    try {
      final result = await AppDiagnostics.withoutDetails(
        () => reconciler.reconcile(
          conflictSuffix: conflictSuffix(),
          active: active,
        ),
      );
      if (!active()) return;
      if (result?.retryAfter case final delay?) _retryAt = _elapsed() + delay;
      _log(result?.code);
      if (result?.code == ResourceSyncError.signInRequired) onSignInRequired();
    } on Object {
      if (active()) _log(ResourceSyncError.unavailable);
    }
  }

  void _changed(List<LocalResourceSyncRow> rows) {
    final dirty = {
      for (final row in rows)
        if (row.dirty && !row.held) row.id: row.revision,
    };
    final previous = _dirty;
    _dirty = dirty;
    if (!_enabled ||
        previous == null ||
        !dirty.entries.any((entry) => previous[entry.key] != entry.value)) {
      return;
    }
    _debounce?.cancel();
    _debounce = _timer(const Duration(seconds: 5), check);
  }

  void _log(ResourceSyncError? code) => diagnostics.info(
    'cloud.resources.pass',
    context: {
      'outcome': code == null ? 'complete' : 'stopped',
      'code': ?code?.name,
    },
  );

  void _cancel() {
    _epoch++;
    _queued = false;
    _debounce?.cancel();
    reconciler.api.cancelInFlight();
  }

  Future<void> close() async {
    _closed = true;
    _cancel();
    await _subscription.cancel();
    await _running;
  }
}

Duration Function() _monotonicClock() {
  final stopwatch = Stopwatch()..start();
  return () => stopwatch.elapsed;
}
