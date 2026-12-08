import 'dart:async';

import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/data/workspace_sync_adapter.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

enum CloudSyncNotice { storageLimit, stopped, remoteOff }

enum CloudSkillSyncStatus { deviceOnly, synced, waiting, applying, attention }

final class CloudSyncState {
  const CloudSyncState({
    this.accountId,
    this.links = const {},
    this.outcomes = const {},
    this.metadataAttention = const {},
    this.metadataWaitingSkillIds = const {},
    this.vocabularyAttention = const {},
    this.metadataUnavailable = false,
    this.activationAttention = const {},
    this.receivedActivations = const {},
    this.exclusions = const {},
    this.applying = const {},
    this.starting = const {},
    this.installedSkillIds = const {},
    this.bootstrapCompleted = false,
    this.notice,
    this.running = false,
    this.checking = false,
    this.retryPending = false,
    this.checkFailed = false,
    this.lastFeedCheck,
    this.received = const {},
    this.transfer,
  });

  final ({String name, bool upload, int current, int total})? transfer;
  final Map<String, int> received;
  final Map<String, ActivationAttentionReason> activationAttention;
  final Map<({String skill, String agent}), bool> receivedActivations;
  final String? accountId;
  final Map<String, SyncLink> links;
  final Map<String, SyncOutcome> outcomes;
  final Map<String, SyncMetadataAttention> metadataAttention;
  final Set<String> metadataWaitingSkillIds;
  final Map<String, MetadataLimit> vocabularyAttention;
  final bool metadataUnavailable;
  final Set<String> exclusions, applying, starting, installedSkillIds;
  final bool bootstrapCompleted;
  final CloudSyncNotice? notice;
  final bool running, checking, retryPending, checkFailed;
  final DateTime? lastFeedCheck;

  String? occupiedLineage(String skillId) {
    for (final entry in outcomes.entries) {
      final lineageId = links[entry.key]?.lineageId ?? entry.key;
      if (exclusions.contains(lineageId) ||
          links[skillId]?.lineageId == lineageId) {
        continue;
      }
      if (entry.value
          case SyncNeedsAttention(
            reason: AttentionReason.slotOccupied,
            occupant: final occupant?,
          )
          when occupant == skillId) {
        return lineageId;
      }
    }
    return null;
  }

  ({CloudSkillSyncStatus status, SyncNeedsAttention? attention}) skill(
    String skillId,
  ) {
    if (applying.contains(skillId)) {
      return (status: CloudSkillSyncStatus.applying, attention: null);
    }
    final link = links[skillId];
    final outcome = outcomes[skillId] ?? link?.attentionAttempt?.outcome;
    if (outcome is! SyncNeedsAttention && occupiedLineage(skillId) != null) {
      return (
        status: CloudSkillSyncStatus.attention,
        attention: SyncNeedsAttention(
          AttentionReason.slotOccupied,
          occupant: skillId,
        ),
      );
    }
    return switch (outcome) {
      final SyncNeedsAttention reason => (
        status: CloudSkillSyncStatus.attention,
        attention: reason,
      ),
      WaitingToUpload() => (
        status: CloudSkillSyncStatus.waiting,
        attention: null,
      ),
      _ when link == null => (
        status: starting.contains(skillId)
            ? CloudSkillSyncStatus.waiting
            : CloudSkillSyncStatus.deviceOnly,
        attention: null,
      ),
      _ when link.clientKey != null => (
        status: CloudSkillSyncStatus.waiting,
        attention: null,
      ),
      _ when link.uploadBlockedByQuota => (
        status: CloudSkillSyncStatus.waiting,
        attention: null,
      ),
      _ => (status: CloudSkillSyncStatus.synced, attention: null),
    };
  }
}

/// Runs all work for one verified Cloud Account in a single queue.
final class CloudSyncRuntime {
  CloudSyncRuntime({
    required this.accountId,
    required Reconciler reconciler,
    required AppDiagnostics diagnostics,
    required void Function() onSignInRequired,
    void Function()? onFeedCheck,
    this.saveEpoch,
    this.saveNotes,
    this.saveActivations,
    this.purge,
    this.savePendingUploads,
    Set<String> pendingUploads = const {},
    this.masterEnabled = true,
    bool remoteOff = false,
    bool rebaselineTagsOnStart = false,
    Duration Function()? elapsed,
    Timer Function(Duration, void Function()) createTimer = Timer.new,
  }) : _hasResourceCheck = onFeedCheck != null,
       _reconciler = reconciler,
       _diagnostics = diagnostics,
       _onSignInRequired = onSignInRequired,
       _rebaselineTags = rebaselineTagsOnStart,
       _elapsed = elapsed ?? _monotonicClock(),
       _createTimer = createTimer,
       _pendingUploads = {...pendingUploads} {
    _notice = remoteOff ? CloudSyncNotice.remoteOff : null;
    _snapshot = CloudSyncState(accountId: accountId, notice: _notice);
    _scheduler = FeedCheckScheduler(
      onStateChanged: () => _publish(_snapshot.links, _snapshot.exclusions),
      check: () async {
        onFeedCheck?.call();
        if (!masterEnabled) return const FeedCheckResult.success();
        _checkFailed = true;
        final result = await _feedCheck();
        _checkFailed = !result.succeeded;
        return result;
      },
      elapsed: _elapsed,
      createTimer: createTimer,
    );
  }

  final String accountId;
  final Reconciler _reconciler;
  final bool _hasResourceCheck;
  final AppDiagnostics _diagnostics;
  final void Function() _onSignInRequired;
  final Duration Function() _elapsed;
  final Timer Function(Duration, void Function()) _createTimer;
  late final FeedCheckScheduler _scheduler;
  final _updates = StreamController<CloudSyncState>.broadcast();
  final _applying = <String>{};
  final _starting = <String>{};

  /// Progress of the device-only uploads [startDeviceOnlySkills] started:
  /// each Skill runs as its own queued action, so the count spans them.
  int _batchTotal = 0;
  int _batchDone = 0;
  final _installed = <String>{};
  Future<void> _tail = Future.value();
  Future<void>? _closeFuture;
  late CloudSyncState _snapshot;
  CloudSyncNotice? _notice;
  Timer? _debounce;
  Duration _retryNotBefore = Duration.zero;
  bool _bootstrapped = false;
  bool _rebaselineTags;
  bool _stopped = false;
  DateTime? _lastFeedCheck;
  bool _checkFailed = false;
  Timer? _retryExpiry;

  bool masterEnabled;

  /// Skills this Device asked to upload whose upload has not started yet.
  ///
  /// Persisted so that an App restart or runtime replacement resumes the
  /// remaining uploads after the next bootstrap instead of dropping them.
  final Set<String> _pendingUploads;
  final Future<void> Function(Set<String>)? savePendingUploads;
  Future<void> _pendingSave = Future.value();
  bool _resumeScheduled = false;

  void _savePending() {
    final save = savePendingUploads;
    // Disabling purges the saved list; never write it back afterwards.
    if (save == null || !masterEnabled) return;
    final value = Set<String>.unmodifiable(_pendingUploads);
    _pendingSave = _pendingSave.then(
      (_) => save(value).catchError((Object _) {}),
    );
  }

  final Future<void> Function(int)? saveEpoch;
  final Future<void> Function(bool remote)? purge;
  final Future<void> Function(bool)? saveNotes;
  Future<void> setNotes(bool value) => _enqueue(() async {
    await saveNotes?.call(value);
    if (value && !_reconciler.notesEnabled) {
      final state = await _reconciler.state.metadataState();
      await _reconciler.state.setMetadataState(
        state.copyWith(bootstrapped: false),
      );
    }
    _reconciler.notesEnabled = value;
    syncNow();
  });
  final Future<void> Function(bool)? saveActivations;
  bool get activationsEnabled => _reconciler.activationsEnabled;
  Future<void> setActivations(bool enabled) => _enqueue(() async {
    await _reconciler.setActivations(enabled);
    await saveActivations?.call(enabled);
    syncNow();
  });
  bool get notesEnabled => _reconciler.notesEnabled;
  Future<bool> eligible(String id) => _reconciler.eligible(id);
  Future<
    ({
      int epoch,
      bool enabled,
      Set<String> uploads,
      int downloads,
      int conflicts,
      int remoteCount,
    })
  >
  preview(Future<void> cancel) => _reconciler.preview(cancel);

  Future<bool> enable(
    int epoch,
    bool alreadyOn,
    Iterable<String> uploads,
  ) async {
    if (_stopped) return false;
    final enabled = await _enqueue(() async {
      if (masterEnabled) return false;
      final api = _reconciler.api;
      if (!alreadyOn) {
        final result = await api.setSyncState(true, epoch);
        if (result is! CloudApiSuccess<({bool enabled, int epoch})> ||
            !result.value.enabled) {
          return false;
        }
        epoch = result.value.epoch;
      }
      if (_stopped) return false;
      await saveEpoch?.call(epoch);
      if (_stopped) return false;
      api.syncEpoch = epoch;
      masterEnabled = true;
      _notice = null;
      if (_scheduler.running) {
        _scheduler.onForeground();
      } else {
        start();
      }
      return true;
    });
    if (!enabled) return false;
    _resumeScheduled = true;
    // Each upload already runs in the same queue. Bootstrap gets the first
    // opportunity to link matching Skills before the upload eligibility check.
    // The caller does not wait for the uploads: they report progress through
    // the published transfer state, and [initialUploads] completes after them.
    _initialUploads = startDeviceOnlySkills(uploads).then<void>((_) {});
    return true;
  }

  /// The uploads the latest [enable] started; complete once they finish.
  Future<void> get initialUploads => _initialUploads;
  Future<void> _initialUploads = Future.value();

  Future<bool> disable() async {
    final disabled = await _enqueue(() async {
      final api = _reconciler.api;
      final epoch = api.syncEpoch;
      if (epoch == null || !masterEnabled) return false;
      final result = await api.setSyncState(false, epoch);
      if (result is ApiSyncEpochChanged) {
        remoteEpochChanged();
        return true;
      }
      if (result is! CloudApiSuccess<({bool enabled, int epoch})> ||
          result.value.enabled) {
        return false;
      }
      await _disableLocally(false);
      return true;
    });
    // The API callback can already have queued cleanup behind this operation.
    await _remoteCleanup;
    return disabled;
  }

  Future<void>? _remoteCleanup;

  void remoteEpochChanged() {
    if (_stopped || !masterEnabled) return;
    masterEnabled = false;
    _pendingUploads.clear();
    _stop();
    final drained = _tail;
    _tail = _remoteCleanup = drained.then((_) async {
      await purge?.call(true);
      _notice = CloudSyncNotice.remoteOff;
      _publish({}, {});
    });
  }

  Future<void> _disableLocally(bool remote) async {
    masterEnabled = false;
    _pendingUploads.clear();
    _stop();
    await purge?.call(remote);
  }

  void syncNow() {
    if (masterEnabled && !_stopped && _elapsed() >= _retryNotBefore) {
      _scheduler.checkNow();
    }
  }

  Stream<CloudSyncState> watch() => Stream.multi((controller) {
    controller.add(_snapshot);
    final subscription = _updates.stream.listen(
      controller.add,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
  });

  void start() {
    if (masterEnabled || _hasResourceCheck) _scheduler.start();
  }

  void onForeground() {
    if (masterEnabled || _hasResourceCheck) _scheduler.onForeground();
  }

  void onReconnect() {
    if (masterEnabled || _hasResourceCheck) _scheduler.onReconnect();
  }

  void onWake() {
    if (masterEnabled || _hasResourceCheck) _scheduler.onWake();
  }

  void onWorkspaceCommitted() {
    if (_stopped) return;
    _debounce?.cancel();
    _debounce = _createTimer(const Duration(seconds: 2), () {
      unawaited(_localCheck());
    });
  }

  ({String name, bool upload, int current, int total})? _transfer;
  void transfer(String name, bool upload) {
    if (upload && _batchTotal > 0) {
      final current = _batchDone + 1;
      _transfer = (
        name: name,
        upload: true,
        current: current,
        total: _batchTotal < current ? current : _batchTotal,
      );
      _publish(_snapshot.links, _snapshot.exclusions);
      return;
    }
    final previous = _transfer;
    final int current, total;
    if (upload) {
      current =
          (previous == null || !previous.upload || _batchTotal > 0
              ? 0
              : previous.current) +
          1;
      total = current;
    } else {
      current = ++_downloadsDone;
      total = _downloadsPlanned < current ? current : _downloadsPlanned;
    }
    _transfer = (name: name, upload: upload, current: current, total: total);
    _publish(_snapshot.links, _snapshot.exclusions);
  }

  // Downloads the current pass expects ([planDownloads]) and has started.
  int _downloadsPlanned = 0, _downloadsDone = 0;

  /// Adds [count] downloads the current pass expects to the progress total.
  void planDownloads(int count) => _downloadsPlanned += count;

  final _received = <String, int>{};
  Timer? _receivedTimer;
  bool _receiving = false;
  void onReceived(String id) {
    if (!_receiving || _stopped) return;
    _received.update(id, (count) => count + 1, ifAbsent: () => 1);
    _receivedTimer?.cancel();
    _receivedTimer = _createTimer(const Duration(seconds: 5), dismissReceived);
    _publish(_snapshot.links, _snapshot.exclusions);
  }

  final _receivedActivations = <({String skill, String agent}), bool>{};
  void onActivationReceived(String skill, String agent, bool enabled) {
    if (_stopped) return;
    _receivedActivations[(skill: skill, agent: agent)] = enabled;
    _receivedTimer?.cancel();
    _receivedTimer = _createTimer(const Duration(seconds: 5), dismissReceived);
    _publish(_snapshot.links, _snapshot.exclusions);
  }

  void dismissReceived() {
    _receivedTimer?.cancel();
    _received.clear();
    _receivedActivations.clear();
    _publish(_snapshot.links, _snapshot.exclusions);
  }

  void onApplying(String skillId, bool applying) {
    if (applying) {
      _applying.add(skillId);
    } else {
      _applying.remove(skillId);
    }
    _publish(_snapshot.links, _snapshot.exclusions);
  }

  Future<Set<String>> startDeviceOnlySkills(Iterable<String> ids) async {
    if (_stopped || !masterEnabled) return ids.toSet();
    final requested = ids.toSet();
    final pending = requested.where((id) {
      return !_snapshot.links.containsKey(id) &&
          _snapshot.skill(id).status == CloudSkillSyncStatus.deviceOnly &&
          _starting.add(id);
    }).toList();
    final before = _pendingUploads.length;
    final linked = requested.where(_snapshot.links.containsKey).toSet();
    _pendingUploads
      ..removeAll(linked)
      ..addAll(pending);
    if (linked.isNotEmpty || _pendingUploads.length != before) _savePending();
    if (pending.isEmpty) return {};
    final unstarted = <String>{};
    _batchTotal += pending.length;
    _publish(_snapshot.links, _snapshot.exclusions);
    try {
      for (final id in pending) {
        try {
          await runAction((reconciler) async {
            // A Feed Check can link a Skill after the Workspace publishes it.
            if (!await reconciler.eligible(id) ||
                _snapshot.links.containsKey(id) ||
                _snapshot.skill(id).status != CloudSkillSyncStatus.waiting) {
              return const SkillDeviceOnly();
            }
            return reconciler.startSyncing(id);
          });
          // Linked or deliberately skipped: either way nothing is left to do.
          if (_pendingUploads.remove(id)) _savePending();
        } on Object {
          unstarted.add(id);
        }
        _batchDone++;
        // Release each Skill as soon as its own upload settles, so its sync
        // control works again without waiting for the rest of the batch.
        _starting.remove(id);
        _publish(_snapshot.links, _snapshot.exclusions);
      }
    } finally {
      _starting.removeAll(pending);
      if (_starting.isEmpty) {
        _batchTotal = _batchDone = 0;
        _transfer = null;
      }
      _publish(_snapshot.links, _snapshot.exclusions);
    }
    return unstarted;
  }

  Future<SyncOutcome> reconcileSkill(String skillId) =>
      runAction((reconciler) => reconciler.reconcileSkill(skillId));

  Future<SyncOutcome> resolveNoteConflict(
    String skillId, {
    required int expectedVersion,
    required String? expectedLocalNote,
    required String? value,
  }) => runAction((reconciler) async {
    final remaining = _retryNotBefore - _elapsed();
    if (remaining > Duration.zero) {
      return WaitingToUpload(retryAfter: remaining);
    }
    return reconciler.resolveNoteConflict(
      skillId,
      expectedVersion: expectedVersion,
      expectedLocalNote: expectedLocalNote,
      value: value,
    );
  });

  Future<T> runAction<T>(Future<T> Function(Reconciler) action) =>
      _enqueue(() async {
        final result = await action(_reconciler);
        if (result is SyncAccountCondition) _account(result);
        if (result is WaitingToUpload) _respectRetryAfter(result.retryAfter);
        return result;
      });

  Future<T> _enqueue<T>(Future<T> Function() work) {
    final result = _tail.then((_) async {
      if (_stopped) throw StateError('cloud_sync_inactive');
      // Each queued pass plans and counts its own downloads.
      _downloadsPlanned = _downloadsDone = 0;
      try {
        final result = await AppDiagnostics.withoutDetails(() {
          final workspace = _reconciler.workspace;
          return workspace is WorkspaceSyncAdapter
              ? workspace.withActivationPass(work)
              : work();
        });
        // Between a batch's Skills the line keeps the batch's progress
        // instead of falling back to the synced count.
        if (_batchTotal == 0 || _transfer?.upload != true) _transfer = null;
        await _refresh();
        return result;
      } on StateError catch (error) {
        final code = switch (error.message) {
          'cloud_protocol' => 'cloud_protocol',
          'cloud_workspace_contract' => 'cloud_workspace_contract',
          'sync_state_quarantine_failed' => 'sync_state_quarantine_failed',
          'local_state_io' => 'local_state_io',
          _ => 'unexpected_state',
        };
        _diagnostics.info('cloud.sync.stopped', context: {'code': code});
        _notice = CloudSyncNotice.stopped;
        _stop();
        _publish(_snapshot.links, _snapshot.exclusions);
        throw StateError(code);
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _localCheck() async {
    if (!_bootstrapped || _stopped) return;
    try {
      await _enqueue(() async {
        if (_retryNotBefore > _elapsed()) return;
        final result = await _reconciler.checkLocalChanges();
        _respectRetryAfter(result.retryAfter);
        _account(_reconciler.accountCondition);
      });
    } on Object {
      // The periodic check retries an uncommitted cursor while still active.
    }
  }

  Future<FeedCheckResult> _feedCheck() => _enqueue(() async {
    final remaining = _retryNotBefore - _elapsed();
    if (remaining > Duration.zero) {
      return FeedCheckResult.failure(retryAfter: remaining);
    }
    if (_rebaselineTags) {
      await _reconciler.rebaselineTagEligibility();
      _rebaselineTags = false;
    }
    if (!_bootstrapped) {
      if (await _reconciler.state.feedCursor() == null) {
        final result = await _reconciler.bootstrap();
        _installed.addAll(result.activationOfferSkillIds);
        _respectRetryAfter(result.retryAfter);
        _account(_reconciler.accountCondition);
        if (!result.completed || _stopped) {
          return _stopped
              ? const FeedCheckResult.success()
              : FeedCheckResult.failure(retryAfter: result.retryAfter);
        }
        if (result.retryAfter case final delay?) {
          _bootstrapped = true;
          _resumePendingUploads();
          return FeedCheckResult.success(retryAfter: delay);
        }
      }
      _bootstrapped = true;
      _resumePendingUploads();
    }
    // Workspace cursors also retry on reconnect or the next scheduled check.
    final local = await _reconciler.checkLocalChanges();
    _respectRetryAfter(local.retryAfter);
    final account = _reconciler.accountCondition;
    if (_stopped ||
        account?.condition is ApiSyncEpochChanged ||
        account?.condition is ApiSignInRequired ||
        local.retryAfter != null) {
      _account(account);
      return local;
    }
    _receiving = true;
    final FeedCheckResult result;
    try {
      result = await _reconciler.feedCheck();
    } finally {
      _receiving = false;
    }
    if (result.succeeded) _lastFeedCheck = DateTime.now();
    _respectRetryAfter(result.retryAfter);
    _account(_reconciler.accountCondition ?? account);
    return local.followedBy(result);
  });

  /// Restarts uploads an earlier runtime saved but did not get to.
  ///
  /// Runs outside the current queue item, so the caller must not await it.
  void _resumePendingUploads() {
    if (_resumeScheduled || _pendingUploads.isEmpty) return;
    _resumeScheduled = true;
    final saved = Set.of(_pendingUploads);
    _initialUploads = Future(() async {
      final local = await _enqueue(
        () async => {
          for (final skill in await _reconciler.workspace.listSkills())
            skill.id,
        },
      );
      final gone = saved.difference(local);
      if (gone.isNotEmpty) {
        _pendingUploads.removeAll(gone);
        _savePending();
      }
      await startDeviceOnlySkills(saved.intersection(local));
    }).catchError((Object _) {});
  }

  void _respectRetryAfter(Duration? delay) {
    if (delay == null) return;
    final deadline = _elapsed() + delay;
    if (deadline <= _retryNotBefore) return;
    _retryNotBefore = deadline;
    _retryExpiry?.cancel();
    _retryExpiry = _createTimer(
      delay,
      () => _publish(_snapshot.links, _snapshot.exclusions),
    );
  }

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  void _account(SyncAccountCondition? outcome) {
    switch (outcome?.condition) {
      case ApiSyncEpochChanged():
        remoteEpochChanged();
      case ApiSignInRequired():
        _stop();
        _onSignInRequired();
      case ApiStorageLimitReached():
        _notice = CloudSyncNotice.storageLimit;
      default:
        if (_notice == CloudSyncNotice.storageLimit) _notice = null;
    }
  }

  Future<void> _refresh() async {
    final links = await _reconciler.state.links();
    final exclusions = await _reconciler.state.exclusions();
    _publish({for (final link in links) link.managedSkillId: link}, exclusions);
  }

  void _publish(Map<String, SyncLink> links, Set<String> exclusions) {
    _snapshot = CloudSyncState(
      accountId: accountId,
      links: Map.unmodifiable(links),
      outcomes: _reconciler.outcomes,
      metadataAttention: Map.unmodifiable(_reconciler.metadataAttention),
      metadataWaitingSkillIds: Set.unmodifiable(
        _reconciler.metadataWaitingSkillIds,
      ),
      vocabularyAttention: Map.unmodifiable(_reconciler.vocabularyAttention),
      metadataUnavailable: _reconciler.metadataUnavailable,
      exclusions: Set.unmodifiable(exclusions),
      applying: Set.unmodifiable(_applying),
      starting: Set.unmodifiable(_starting),
      bootstrapCompleted: _bootstrapped,
      installedSkillIds: Set.unmodifiable(_installed),
      notice: _notice,
      transfer: _transfer,
      received: Map.unmodifiable(_received),
      receivedActivations: Map.unmodifiable(_receivedActivations),
      activationAttention: Map.unmodifiable(_reconciler.activationAttention),
      running: masterEnabled && _scheduler.running && !_stopped,
      checking: masterEnabled && _scheduler.checking,
      retryPending: _scheduler.retryPending || _elapsed() < _retryNotBefore,
      lastFeedCheck: _lastFeedCheck,
      checkFailed: _checkFailed,
    );
    if (!_updates.isClosed) _updates.add(_snapshot);
  }

  void _stop() {
    _stopped = true;
    _receivedTimer?.cancel();
    _received.clear();
    _receivedActivations.clear();
    _scheduler.stop();
    _retryExpiry?.cancel();
    _debounce?.cancel();
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _stop();
    await _tail;
    unawaited(_updates.close());
  }
}
