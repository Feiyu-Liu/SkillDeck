import 'dart:async';

import 'package:intl/intl.dart';

import 'package:skills_manager/shared/widgets/app_dialog.dart';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_note_review.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/notifications/app_notification.dart';
import 'package:skills_manager/shared/notifications/app_notification_controller.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/shared/widgets/app_tooltip.dart';

typedef _SkillStatus = ({
  CloudSkillSyncStatus status,
  SyncNeedsAttention? attention,
});

final class CloudSkillSyncMark extends ConsumerWidget {
  const CloudSkillSyncMark({required this.skillId, super.key});

  final WorkspaceSkillId skillId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    if (runtime == null) {
      return const SizedBox.shrink();
    }
    final state = ref.watch(
      cloudSyncStateProvider.select(
        (snapshot) => snapshot.value?.accountId == runtime.accountId
            ? (
                snapshot.value!.skill(skillId.value),
                snapshot.value!.metadataAttention[skillId.value]?.reason,
                snapshot.value!.metadataWaitingSkillIds.contains(skillId.value),
                snapshot.value!.activationAttention.containsKey(skillId.value),
              )
            : null,
      ),
    );
    if (state == null) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    final (content, metadata, metadataWaiting, activationBlocked) = state;
    final (icon, color) = _statusIcon(content.status, palette);
    Widget mark(IconData icon, Color color, String label) => Padding(
      padding: const EdgeInsets.only(left: 6),
      child: AppTooltip(
        message: label,
        child: Icon(
          icon,
          size: AppSizes.iconXs,
          color: color,
          semanticLabel: label,
        ),
      ),
    );
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark(icon, color, _label(l10n, content)),
        if (activationBlocked)
          mark(
            LucideIcons.triangleAlert,
            palette.warning,
            l10n.errorActivation,
          ),
        if (metadataWaiting)
          mark(LucideIcons.clock, palette.info, l10n.cloudMetadataWaiting),
        if (metadata != null)
          mark(
            LucideIcons.fileWarning,
            palette.warning,
            cloudNoteAttentionLabel(l10n, metadata),
          ),
      ],
    );
  }
}

/// The value a person just chose for a Skill's sync, shown by the header
/// button and the sync row until the action settles.
final _pendingSyncProvider = NotifierProvider<_PendingSync, Map<String, bool>>(
  _PendingSync.new,
);

final class _PendingSync extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() => const {};

  void set(String id, bool? value) => state = {
    for (final entry in state.entries)
      if (entry.key != id) entry.key: entry.value,
    id: ?value,
  };
}

/// The Skill's status with a pending choice applied, so a press shows its
/// result at once instead of after the queued action and upload finish.
_SkillStatus _withPending(_SkillStatus actual, bool? pending) =>
    switch (pending) {
      true when actual.status == CloudSkillSyncStatus.deviceOnly => (
        status: CloudSkillSyncStatus.waiting,
        attention: null,
      ),
      false when actual.status != CloudSkillSyncStatus.deviceOnly => (
        status: CloudSkillSyncStatus.deviceOnly,
        attention: null,
      ),
      _ => actual,
    };

(IconData, Color) _statusIcon(
  CloudSkillSyncStatus status,
  AppPalette palette,
) => switch (status) {
  CloudSkillSyncStatus.deviceOnly => (
    LucideIcons.cloudOff,
    palette.textSecondary,
  ),
  CloudSkillSyncStatus.synced => (LucideIcons.cloudCheck, palette.success),
  CloudSkillSyncStatus.waiting => (LucideIcons.cloudUpload, palette.info),
  CloudSkillSyncStatus.applying => (LucideIcons.refreshCw, palette.info),
  CloudSkillSyncStatus.attention => (
    LucideIcons.triangleAlert,
    palette.warning,
  ),
};

/// The header button that shows a Skill's sync status and turns its sync on
/// or off. Hidden while Cloud sync is off on this Mac.
final class CloudSkillSyncButton extends ConsumerStatefulWidget {
  const CloudSkillSyncButton({
    required this.skillId,
    required this.enabled,
    super.key,
  });

  final WorkspaceSkillId skillId;
  final bool enabled;

  @override
  ConsumerState<CloudSkillSyncButton> createState() =>
      _CloudSkillSyncButtonState();
}

final class _CloudSkillSyncButtonState
    extends ConsumerState<CloudSkillSyncButton> {
  /// Presses whose actions are still queued. The runtime runs them in order,
  /// so the last press decides, and the button stays pressable meanwhile: an
  /// action can wait behind an upload that is already running.
  int _inFlight = 0;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    if (runtime == null || !runtime.masterEnabled) {
      return const SizedBox.shrink();
    }
    final state = ref.watch(cloudSyncStateProvider).value;
    if (state?.accountId != runtime.accountId) return const SizedBox.shrink();
    final id = widget.skillId.value;
    final pending = ref.watch(_pendingSyncProvider)[id];
    final status = _withPending(state!.skill(id), pending);
    final on = pending ?? state.links.containsKey(id);
    final conflict =
        status.attention?.reason == AttentionReason.syncMergeConflict;
    final l10n = context.l10n;
    final palette = AppPalette.of(context);
    final (icon, _) = _statusIcon(status.status, palette);
    // Grey only while the Skill stays on this device; every other state
    // shares the upload blue.
    final color = status.status == CloudSkillSyncStatus.deviceOnly
        ? palette.textSecondary
        : palette.info;
    final canToggle =
        widget.enabled &&
        state.bootstrapCompleted &&
        !conflict &&
        !state.starting.contains(id) &&
        status.status != CloudSkillSyncStatus.applying &&
        state.notice != CloudSyncNotice.stopped;
    return AppIconButton(
      key: const Key('cloud-sync-toggle'),
      icon: icon,
      tooltip: conflict
          ? _label(l10n, status)
          : on
          ? l10n.cloudSyncStop
          : l10n.cloudSyncToggle,
      foregroundColor: color,
      buttonSize: NeoButtonSize.medium,
      onPressed: canToggle ? () => unawaited(_toggle(runtime, id, !on)) : null,
    );
  }

  Future<void> _toggle(
    CloudSyncRuntime runtime,
    String id,
    bool enabled,
  ) async {
    final pending = ref.read(_pendingSyncProvider.notifier);
    final notifications = ref.read(appNotificationControllerProvider.notifier);
    setState(() => _inFlight++);
    pending.set(id, enabled);
    try {
      if (enabled && !await runtime.eligible(id)) {
        if (!mounted ||
            !await showAppConfirmDialog(
              context: context,
              icon: LucideIcons.cloudUpload,
              title: context.l10n.cloudForeign,
              confirmLabel: context.l10n.cloudEnable,
            )) {
          return;
        }
      }
      if (!mounted || ref.read(cloudSyncRuntimeProvider) != runtime) return;
      notifications.success(
        enabled
            ? AppNotificationMessage.cloudSkillSyncOn
            : AppNotificationMessage.cloudSkillSyncOff,
      );
      final outcome = await runtime.runAction(
        (sync) => enabled ? sync.startSyncing(id) : sync.stopSyncing(id),
      );
      if (!enabled && outcome is! SkillDeviceOnly && outcome is! SkillRemoved) {
        notifications.warning(AppNotificationMessage.cloudSkillSyncFailed);
      }
    } on Object {
      // Account switches and stable stop notices are surfaced by the runtime;
      // anything else leaves the Skill as it was.
      if (ref.read(cloudSyncRuntimeProvider) == runtime &&
          runtime.masterEnabled) {
        notifications.warning(AppNotificationMessage.cloudSkillSyncFailed);
      }
    } finally {
      if (mounted) setState(() => _inFlight--);
      if (!mounted || _inFlight == 0) pending.set(id, null);
    }
  }
}

/// The meta line of a Skill's source card: [leading], then the Skill's sync
/// status, with anything that needs the person's attention underneath. Only
/// [leading] shows while Cloud sync is off on this Mac.
final class CloudSkillSyncTile extends ConsumerWidget {
  const CloudSkillSyncTile({
    required this.skillId,
    required this.enabled,
    this.onEditNote,
    this.publishedAt,
    this.actions,
    this.leading = const SizedBox.shrink(),
    super.key,
  });

  final WorkspaceSkillId skillId;
  final bool enabled;
  final VoidCallback? onEditNote;
  final DateTime? publishedAt;

  /// Shown first on the line, also while sync is off.
  final Widget leading;

  /// Actions that resolve the Skill's sync problem, shown under its status.
  final Widget? actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    if (runtime == null || !runtime.masterEnabled) return leading;
    final state = ref.watch(cloudSyncStateProvider).value;
    if (state?.accountId != runtime.accountId) return leading;
    final id = skillId.value;
    final status = _withPending(
      state!.skill(id),
      ref.watch(_pendingSyncProvider)[id],
    );
    final l10n = context.l10n;
    final palette = AppPalette.of(context);
    final typography = AppTypography.of(context);
    final metadata = state.metadataAttention[id];
    final conflict =
        status.attention?.reason == AttentionReason.syncMergeConflict;
    final format = DateFormat.Md(Localizations.localeOf(context).languageCode)
        .add_Hm();
    final detail = conflict
        ? [
            if (publishedAt case final local?)
              '${l10n.cloudThisMac} · ${format.format(local.toLocal())}',
            [
              status.attention?.deviceName ?? l10n.cloudOtherDevice,
              if (status.attention?.remoteUpdatedAt case final remote?)
                format.format(remote.toLocal()),
            ].join(' · '),
            l10n.cloudConflictPaused,
          ].join('  ')
        : null;
    final (icon, color) = _statusIcon(status.status, palette);
    final activation = state.activationAttention[id];
    final notes =
        runtime.notesEnabled &&
        (metadata != null || state.metadataWaitingSkillIds.contains(id));
    final label = _label(l10n, status);
    final short = _shortLabel(l10n, status);
    final below = [
      // A problem's short name sits on the line; its explanation sits here,
      // above the actions that resolve it.
      if (label != short) Text(label, style: typography.caption),
      ?detail == null ? null : Text(detail, style: typography.caption),
      if (activation != null)
        Text(
          activation == ActivationAttentionReason.occupied
              ? l10n.errorExternalSkillConflict
              : l10n.errorActivation,
          style: typography.caption.copyWith(color: palette.warning),
        ),
      if (notes && state.metadataWaitingSkillIds.contains(id))
        Text(l10n.cloudMetadataWaiting, style: typography.caption),
      if (notes && metadata != null)
        CloudNoteReviewAction(
          skillId: id,
          runtime: runtime,
          attention: metadata,
          onEditNote: onEditNote,
          enabled: enabled && state.notice != CloudSyncNotice.stopped,
        ),
      ?actions,
    ];
    final line = Row(
      key: const Key('cloud-sync-row'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            short,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.caption.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
    final statusLine = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        leading,
        const SizedBox(width: 20),
        Flexible(child: line),
      ],
    );
    if (below.isEmpty) {
      return Row(children: [Flexible(child: statusLine)]);
    }
    // Like the source row's action above it, anything that needs attention
    // sits at the end of the line.
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: statusLine),
        const SizedBox(width: 12),
        Flexible(
          child: DefaultTextStyle.merge(
            textAlign: TextAlign.end,
            child: Column(
              key: const Key('cloud-sync-attention'),
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: AppSpacing.xs,
              children: below,
            ),
          ),
        ),
      ],
    );
  }
}

/// The few words the source card shows for a Skill's sync status.
String _shortLabel(AppLocalizations l10n, _SkillStatus state) =>
    switch (state.status) {
      CloudSkillSyncStatus.deviceOnly => l10n.cloudSyncDeviceOnly,
      CloudSkillSyncStatus.synced => l10n.cloudSyncSynced,
      CloudSkillSyncStatus.waiting => l10n.cloudSyncWaiting,
      CloudSkillSyncStatus.applying => l10n.cloudSyncShortApplying,
      CloudSkillSyncStatus.attention => switch (state.attention!.reason) {
        AttentionReason.incomingDraft => l10n.cloudSyncShortIncomingDraft,
        AttentionReason.syncMergeConflict => l10n.cloudSyncShortConflict,
        AttentionReason.removedWithDraft => l10n.cloudSyncShortRemoved,
        AttentionReason.tooLarge => l10n.cloudSyncShortTooLarge,
        AttentionReason.slotOccupied => l10n.cloudSyncShortNameTaken,
        AttentionReason.missingAfterReset => l10n.cloudSyncShortMissing,
        AttentionReason.sourceReplacedWithLocalChanges =>
          l10n.cloudSyncShortSourceReplaced,
      },
    };

String _label(AppLocalizations l10n, _SkillStatus state) =>
    switch (state.status) {
      CloudSkillSyncStatus.deviceOnly => l10n.cloudSyncDeviceOnly,
      CloudSkillSyncStatus.synced => l10n.cloudSyncSynced,
      CloudSkillSyncStatus.waiting => l10n.cloudSyncWaiting,
      CloudSkillSyncStatus.applying => l10n.cloudSyncApplying,
      CloudSkillSyncStatus.attention => switch (state.attention!.reason) {
        AttentionReason.incomingDraft => l10n.cloudSyncIncomingDraft,
        AttentionReason.syncMergeConflict => l10n.cloudSyncMergeConflict,
        AttentionReason.removedWithDraft => l10n.cloudSyncRemovedWithDraft,
        AttentionReason.tooLarge => l10n.cloudSyncTooLarge,
        AttentionReason.slotOccupied => l10n.cloudSyncSlotOccupied,
        AttentionReason.missingAfterReset => l10n.cloudSyncMissingAfterReset,
        AttentionReason.sourceReplacedWithLocalChanges =>
          l10n.cloudSyncSourceReplaced,
      },
    };
