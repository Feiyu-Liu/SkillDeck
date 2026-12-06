import 'package:skills_cloud/skills_cloud.dart'
    show InstalledStoreSkill, StoreSkillCheck, StoreSkillStatus;
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/updates/models/skill_update_state.dart';

/// The Store Release a Skill was installed from, or `null` when the Skill did
/// not come from the Store at [storeOrigin].
InstalledStoreSkill? installedStoreRelease(
  WorkspaceSkill? skill,
  String? storeOrigin,
) {
  final release = skill?.source.cloudRelease;
  if (release == null || release.origin != storeOrigin) return null;
  return (channelId: release.channelId, releaseId: release.releaseId);
}

/// Maps a Store observation onto the Workspace update vocabulary.
///
/// The Store Change Feed reports only Channels that changed, so a Store Skill
/// without an observation is on its latest Release.
WorkspaceUpdateStatus storeUpdateStatus(StoreSkillStatus? status) =>
    switch (status) {
      StoreSkillStatus.updateAvailable => WorkspaceUpdateStatus.updateAvailable,
      StoreSkillStatus.installedReleaseWithdrawn ||
      StoreSkillStatus.channelGone => WorkspaceUpdateStatus.sourceUnavailable,
      StoreSkillStatus.needsNewerApp ||
      StoreSkillStatus.upToDate ||
      null => WorkspaceUpdateStatus.current,
    };

/// The update state of a Skill installed from the SkillDeck Store, or `null`
/// for any other Source.
///
/// The Workspace cannot check a Store Release itself, so Store Skills take
/// their update state from the Store check instead of the shared scheduler.
SkillUpdateState? storeUpdateState(
  WorkspaceSkill? skill,
  String? storeOrigin,
  Map<WorkspaceSkillId, StoreSkillCheck> checks,
) {
  if (skill == null || installedStoreRelease(skill, storeOrigin) == null) {
    return null;
  }
  return SkillUpdateChecked(
    WorkspaceUpdateReport(
      skillId: skill.id,
      status: storeUpdateStatus(checks[skill.id]?.status),
    ),
  );
}
