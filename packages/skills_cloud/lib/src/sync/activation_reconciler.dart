import '../api/cloud_api.dart';
import '../api/cloud_result.dart';
import '../api/metadata_values.dart';
import 'sync_metadata_state.dart';
import 'sync_outcome.dart';
import 'sync_state_store.dart';
import 'sync_workspace.dart';

final class ActivationReconciler {
  ActivationReconciler(this.api, this.workspace, this.store, this.onFailure);
  final CloudApi api;
  final ActivationSyncWorkspace workspace;
  final SyncStateStore store;
  final void Function(CloudApiResult<Object?> result) onFailure;
  final attention = <String, ActivationAttentionReason>{};
  void Function(String skill, String agent, bool enabled)? onReceived;

  Future<bool> sync(SyncLink link, {LineageMetadata? observed}) async {
    final id = link.lineageId;
    if (id == null || link.effective == null || link.attentionAttempt != null) {
      return true;
    }
    if (observed == null) {
      final result = await api.readMetadata(id);
      if (result is ApiNotFound || result is ApiLineageEnded) return true;
      if (result is! CloudApiSuccess<LineageMetadata>) {
        onFailure(result);
        return false;
      }
      observed = result.value;
    }
    final entries = observed.activations;
    if (entries == null) return true;
    final groups = await workspace.activationGroups(link.managedSkillId);
    var state = await store.metadataState();
    final versionsSeen = {
      for (final entry in entries.entries) entry.key: entry.value.version,
    };
    if (state.activationApplyFailures[id] case final failure?
        when !_sameVersions(failure.versions, versionsSeen)) {
      attention.remove(link.managedSkillId);
    }
    final old =
        state.activations[id] ?? const <String, ActivationObservation>{};
    final records = {
      for (final group in groups)
        for (final key in group.agents.keys) key: ?old[key],
    };
    ActivationAttentionReason? blocked;
    var entryCount = entries.length;
    for (final group in groups) {
      final changed = <String, bool>{};
      final versions = <String, int>{};
      // A key new to a folder whose siblings are already recorded, such as
      // the Universal key, joins it: the folder's local state is known, so
      // the key publishes that state instead of adopting another Device's
      // view of it.
      bool joins(String key) =>
          old[key] == null &&
          group.agents.keys.any((other) => other != key && old[other] != null);
      for (final key in group.agents.keys) {
        final remote = entries[key];
        final previous = old[key];
        if (remote != null) {
          versions[key] = remote.version;
          if (previous?.version != remote.version && !joins(key)) {
            changed[key] = remote.enabled;
          }
        }
      }
      // A shared folder has one local state. Apply a changed cloud choice
      // before seeding absent siblings so the apply cannot echo as a local edit.
      if (changed.values.toSet().length > 1) {
        blocked = ActivationAttentionReason.sharedChoices;
        continue;
      }
      final desired = changed.values.firstOrNull ?? group.enabled;
      if (desired != group.enabled) {
        final result = await _apply(
          link.managedSkillId,
          group,
          desired,
          changed.keys,
        );
        if (result == ActivationApplyResult.retry) {
          if (!await _failedApply(link, state, versionsSeen)) return false;
          state = await store.metadataState();
          blocked = ActivationAttentionReason.applyFailed;
          continue;
        }
        if (result == ActivationApplyResult.occupied) {
          blocked = ActivationAttentionReason.occupied;
          continue;
        }
      }
      final adopted = <String, bool>{};
      for (final key in group.agents.keys) {
        final previous = old[key];
        final remote = entries[key];
        final seed =
            remote == null &&
            previous == null &&
            (!state.activations.containsKey(id) ||
                state.blockedActivations.contains(id) ||
                joins(key));
        final claimed =
            remote != null && remote.enabled != desired && joins(key);
        final edited =
            previous != null &&
            previous.enabled != group.enabled &&
            // A previous pass may have committed one sibling before losing its
            // HTTP response. Finish the other edits if the observed cloud
            // changes agree with the actual local state.
            desired == group.enabled &&
            remote?.enabled != group.enabled;
        if (!seed && !edited && !claimed) continue;
        if (remote == null && entryCount >= 64) {
          blocked = ActivationAttentionReason.agentLimit;
          continue;
        }
        final result = await api.writeActivation(
          id,
          key,
          enabled: desired,
          version: claimed ? remote.version : previous?.version ?? 0,
        );
        if (result is CloudApiSuccess<CloudActivation>) {
          if (remote == null) entryCount++;
          versions[key] = result.value.version;
        } else if (result is ApiActivationChanged) {
          final current = result.current;
          versions[key] = current?.version ?? 0;
          if (current != null) adopted[key] = current.enabled;
        } else if (result is ApiInvalidRequest && remote == null) {
          // A concurrent writer may have consumed the final key.
          blocked = ActivationAttentionReason.agentLimit;
        } else {
          onFailure(result);
          return false;
        }
      }
      if (adopted.values.toSet().length > 1) {
        blocked = ActivationAttentionReason.sharedChoices;
        continue;
      }
      final settled = adopted.values.firstOrNull ?? desired;
      if (settled != desired) {
        final applied = await _apply(
          link.managedSkillId,
          group,
          settled,
          adopted.keys,
        );
        if (applied == ActivationApplyResult.retry) {
          if (!await _failedApply(link, state, versionsSeen)) return false;
          state = await store.metadataState();
          blocked = ActivationAttentionReason.applyFailed;
          continue;
        }
        if (applied == ActivationApplyResult.occupied) {
          blocked = ActivationAttentionReason.occupied;
          continue;
        }
      }
      for (final key in group.agents.keys) {
        if (blocked == ActivationAttentionReason.agentLimit &&
            !versions.containsKey(key)) {
          continue;
        }
        records[key] = ActivationObservation(settled, versions[key] ?? 0);
      }
    }
    if (blocked != null) {
      attention[link.managedSkillId] = blocked;
    } else {
      attention.remove(link.managedSkillId);
    }
    await store.setMetadataState(
      state.copyWith(
        activations: {...state.activations, id: records},
        activationApplyFailures: {
          for (final entry in state.activationApplyFailures.entries)
            if (entry.key != id ||
                blocked == ActivationAttentionReason.applyFailed)
              entry.key: entry.value,
        },
        blockedActivations: {
          ...state.blockedActivations.where((key) => key != id),
          if (blocked != null) id,
        },
      ),
    );
    return true;
  }

  Future<bool> _failedApply(
    SyncLink link,
    SyncMetadataState state,
    Map<String, int> versions,
  ) async {
    final id = link.lineageId!;
    final previous = state.activationApplyFailures[id];
    final attempts = _sameVersions(previous?.versions, versions)
        ? (previous!.attempts + 1).clamp(1, 3)
        : 1;
    await store.setMetadataState(
      state.copyWith(
        activationApplyFailures: {
          ...state.activationApplyFailures,
          id: ActivationApplyFailure(attempts, versions),
        },
        blockedActivations: {
          ...state.blockedActivations.where((key) => key != id),
          if (attempts == 3) id,
        },
      ),
    );
    if (attempts < 3) {
      attention.remove(link.managedSkillId);
      return false;
    }
    return true;
  }

  bool _sameVersions(Map<String, int>? a, Map<String, int> b) =>
      a != null &&
      a.length == b.length &&
      a.entries.every((entry) => b[entry.key] == entry.value);

  Future<ActivationApplyResult> _apply(
    String skillId,
    WorkspaceActivationGroup group,
    bool enabled,
    Iterable<String> changed,
  ) async {
    final result = await workspace.applyActivation(skillId, group, enabled);
    if (result == ActivationApplyResult.applied) {
      for (final key in changed) {
        onReceived?.call(skillId, group.agents[key]!, enabled);
      }
    }
    return result;
  }
}
