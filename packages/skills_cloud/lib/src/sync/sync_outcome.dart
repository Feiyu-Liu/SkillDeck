import '../api/cloud_result.dart';
import '../api/metadata_values.dart';

sealed class SyncOutcome {
  const SyncOutcome();
}

final class SkillSynced extends SyncOutcome {
  const SkillSynced();
}

final class SkillDeviceOnly extends SyncOutcome {
  const SkillDeviceOnly();
}

/// This client cannot decode the Lineage's Portable Source.
final class UnreadableLineage extends SyncOutcome {
  const UnreadableLineage();
}

final class SkillRemoved extends SyncOutcome {
  const SkillRemoved();
}

final class WaitingToUpload extends SyncOutcome {
  const WaitingToUpload({this.retryAfter});
  final Duration? retryAfter;
}

enum AttentionReason {
  incomingDraft,
  syncMergeConflict,
  removedWithDraft,
  tooLarge,
  slotOccupied,
  missingAfterReset,
  sourceReplacedWithLocalChanges,
}

final class SyncNeedsAttention extends SyncOutcome {
  const SyncNeedsAttention(
    this.reason, {
    this.deviceName,
    this.occupant,
    this.remoteUpdatedAt,
  });
  final AttentionReason reason;
  final String? deviceName, occupant;
  final DateTime? remoteUpdatedAt;
}

final class SyncAccountCondition extends SyncOutcome {
  const SyncAccountCondition(this.condition);
  final CloudApiError condition;
}

enum MetadataAttentionReason { noteConflict, noteTooLarge }

final class SyncMetadataAttention {
  const SyncMetadataAttention(
    this.reason, {
    this.note,
    this.localNote,
    this.hasUnsubmittedLocalNote = false,
  });
  final MetadataAttentionReason reason;
  final CloudNote? note;
  final String? localNote;
  final bool hasUnsubmittedLocalNote;
}

enum ActivationAttentionReason {
  occupied,
  sharedChoices,
  agentLimit,
  applyFailed,
}
