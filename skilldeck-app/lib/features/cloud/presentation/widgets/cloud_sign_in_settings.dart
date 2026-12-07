import 'cloud_sign_in_dialog.dart';

import 'dart:async';

import 'package:skills_manager/shared/widgets/app_dialog_motion.dart';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:next_ui/next_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:skills_manager/features/cloud/cloud_auto_sync.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:skills_manager/features/store/presentation/store_plans.dart';
import 'package:skills_manager/features/cloud/resource_sync_providers.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/shared/widgets/app_dialog.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_device_exclusions.dart';
import 'package:skills_manager/features/settings/presentation/widgets/settings_layout.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/shared/widgets/app_progress_bar.dart';

class CloudSignInSettings extends ConsumerWidget {
  const CloudSignInSettings({required this.showSectionHeader, super.key});

  final bool showSectionHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(cloudOriginProvider) == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final state = ref.watch(cloudSignInViewModelProvider).value;
    final vm = ref.read(cloudSignInViewModelProvider.notifier);
    void startSignIn() => unawaited(showCloudSignInDialog(context, ref));
    final email = state?.account?.email;
    final phase = state?.phase;
    final metadataUnavailable =
        phase == CloudSignInPhase.signedIn &&
        ref.watch(
          cloudSyncStateProvider.select(
            (sync) =>
                sync.value?.accountId == state?.account?.id &&
                sync.value?.metadataUnavailable == true,
          ),
        );

    final sync = ref.watch(cloudSyncStateProvider).value;
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    final showSync =
        phase == CloudSignInPhase.signedIn &&
        runtime != null &&
        runtime.accountId == state?.account?.id &&
        sync?.accountId == runtime.accountId &&
        sync!.running;

    AppButton button(
      String label,
      VoidCallback callback, {
      bool primary = false,
      bool loading = false,
    }) => AppButton(
      label: label,
      size: NeoButtonSize.small,
      style: primary ? NeoButtonVariant.primary : NeoButtonVariant.secondary,
      onPressed: callback,
      loading: loading,
    );

    final plans = ref.watch(entitlementsProvider);
    final (title, description, action, additionalAction) = switch (phase) {
      null => (l10n.cloudAccount, l10n.cloudCheckingSession, null, null),
      CloudSignInPhase.signedOut => (
        l10n.cloudAccount,
        l10n.cloudSignedOut,
        button(l10n.cloudSignIn, startSignIn, primary: true),
        null,
      ),
      CloudSignInPhase.signingIn => (l10n.cloudAccount, null, null, null),
      CloudSignInPhase.failed => (
        l10n.cloudAccount,
        switch (state?.failure) {
          CloudSignInFailure.network => l10n.cloudSignInNetworkFailed,
          CloudSignInFailure.busy => l10n.cloudSignInBusy,
          _ => l10n.cloudSignInOtherFailed,
        },
        button(l10n.cloudSignIn, startSignIn, primary: true),
        null,
      ),
      CloudSignInPhase.sessionCheckFailed => (
        l10n.cloudAccount,
        l10n.cloudSessionCheckFailed,
        button(l10n.cloudTryAgain, vm.refreshSession, primary: true),
        null,
      ),
      CloudSignInPhase.offline => (
        email ?? l10n.cloudAccount,
        l10n.cloudOffline,
        button(l10n.cloudTryAgain, vm.refreshSession, primary: true),
        button(l10n.cloudSignOut, vm.signOut),
      ),
      CloudSignInPhase.signedIn => (
        email ?? l10n.cloudAccount,
        metadataUnavailable ? l10n.cloudMetadataUnavailable : null,
        button(l10n.cloudSignOut, vm.signOut),
        null,
      ),
      CloudSignInPhase.signingOut => (
        email ?? l10n.cloudAccount,
        l10n.cloudSigningOut,
        null,
        null,
      ),
      CloudSignInPhase.signOutFailed => (
        email ?? l10n.cloudAccount,
        l10n.cloudSignOutFailed,
        button(l10n.cloudSignOut, vm.signOut),
        null,
      ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showSectionHeader) ...[
          SettingsSectionHeader(
            title: l10n.cloudSettingsTitle,
            description: l10n.cloudSettingsSubtitle,
          ),
          const SizedBox(height: AppSpacing.xl),
        ] else ...[
          Text(
            l10n.cloudSettingsSubtitle,
            style: AppTypography.of(context).bodyMuted,
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        SettingsGroup(
          label: l10n.cloudSettingsAccount,
          children: [
            SettingsRow(
              leading: email == null || email.isEmpty
                  ? null
                  : Text(
                      email.characters.first.toUpperCase(),
                      style: AppTypography.of(context).sectionLabel,
                    ),
              title: title,
              description: description,
              below: state?.verifiedAccount != null
                  ? _AccountPlan(state!.verifiedAccount!.id)
                  : null,
              trailing: additionalAction == null
                  ? action
                  : Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [action!, additionalAction],
                    ),
            ),
          ],
        ),
        if (state?.verifiedAccount case final account?) ...[
          const SizedBox(height: AppSpacing.xl),
          SettingsGroup(
            label: l10n.cloudThisMac,
            children: [
              _MasterRow(key: ValueKey(account.id), accountId: account.id),
              if (showSync) ...[
                SettingsRow(
                  title: sync.checking || sync.transfer != null
                      ? l10n.cloudWorking
                      : l10n.cloudCurrent,
                  description: switch (sync.transfer) {
                    final transfer? =>
                      transfer.upload
                          ? l10n.cloudUploadProgress(
                              transfer.current,
                              transfer.name,
                              transfer.total,
                            )
                          : l10n.cloudDownloadProgress(
                              transfer.current,
                              transfer.name,
                              transfer.total,
                            ),
                    null => l10n.cloudSyncedCount(
                      sync.links.keys
                          .where(
                            (id) =>
                                sync.skill(id).status ==
                                CloudSkillSyncStatus.synced,
                          )
                          .length,
                    ),
                  },
                  below: sync.lastFeedCheck == null
                      ? null
                      : _LastSyncRow(
                          key: ValueKey(sync.lastFeedCheck),
                          last: sync.lastFeedCheck!,
                        ),
                  trailing: AppButton(
                    key: const Key('cloud-sync-now'),
                    label: l10n.cloudSyncNow,
                    size: NeoButtonSize.small,
                    loading: sync.checking,
                    onPressed: sync.checking || sync.retryPending
                        ? null
                        : runtime.syncNow,
                  ),
                ),
                SettingsRow(
                  title: l10n.cloudAuto,
                  description: l10n.cloudAutoHint,
                  trailing: CupertinoSwitch(
                    value: ref.watch(cloudAutoSyncProvider).value == true,
                    onChanged: (value) => ref
                        .read(cloudAutoSyncProvider.notifier)
                        .setEnabled(account.id, value),
                  ),
                ),
                _DeviceOnlyRow(sync: sync),
              ],
              if (ref.watch(resourceLibraryEnabledProvider))
                const _ResourceSyncSettings(),
              if (showSync && sync.retryPending)
                SettingsRow(title: l10n.cloudSyncRetryPending),
              if (sync?.accountId == account.id &&
                  sync != null &&
                  !sync.checking &&
                  (sync.notice != null ||
                      (showSync && sync.checkFailed && !sync.retryPending)))
                SettingsRow(
                  title: switch (sync.notice) {
                    CloudSyncNotice.remoteOff => l10n.cloudRemoteOff,
                    CloudSyncNotice.stopped => l10n.cloudSyncStopped,
                    CloudSyncNotice.storageLimit => l10n.cloudSyncStorageLimit,
                    null => l10n.cloudSignInNetworkFailed,
                  },
                  trailing:
                      sync.notice == CloudSyncNotice.storageLimit &&
                          ref
                              .read(entitlementsProvider.notifier)
                              .knownFor(account.id) &&
                          !plans.contains('pro')
                      ? button(l10n.cloudQuotaUpgrade, openStorePlans)
                      : null,
                ),
            ],
          ),
          if (showSync) ...[
            const SizedBox(height: AppSpacing.xl),
            SettingsGroup(
              label: l10n.cloudContentGroup,
              children: [
                SettingsRow(
                  title: l10n.cloudContent,
                  description: l10n.cloudFiles,
                  trailing: Text(
                    l10n.cloudAlwaysOn,
                    style: AppTypography.of(context).caption,
                  ),
                ),
                SettingsRow(
                  title: l10n.cloudActivations,
                  description: l10n.cloudActivationsHint,
                  trailing: CupertinoSwitch(
                    value: runtime.activationsEnabled,
                    onChanged: runtime.setActivations,
                  ),
                ),
                SettingsRow(
                  title: l10n.cloudNotes,
                  description: l10n.cloudNotesHint,
                  trailing: CupertinoSwitch(
                    value: runtime.notesEnabled,
                    onChanged: runtime.setNotes,
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

class _AccountPlan extends ConsumerWidget {
  const _AccountPlan(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entitlements = ref.watch(entitlementsProvider);
    if (!ref.read(entitlementsProvider.notifier).knownFor(id)) {
      return const SizedBox.shrink();
    }
    final billing = ref.read(entitlementsProvider.notifier).billing;
    final size = billing?.syncUsedBytes;
    final limit = billing?.syncLimitBytes;
    final plan = entitlements.contains('pro')
        ? context.l10n.cloudPlanPro
        : context.l10n.cloudPlanFree;
    final caption = AppTypography.of(context).caption;
    if (size == null || limit == null) {
      return Text(
        [
          plan,
          if (size != null) context.l10n.cloudUsage(_size(size)),
        ].join(' · '),
        style: caption,
      );
    }
    final warning = size * 5 >= limit * 4;
    final warningColor = AppPalette.of(context).warningStrong;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: '$plan · ',
            children: [
              TextSpan(
                text: context.l10n.cloudQuotaUsage(
                  _quotaSize(limit),
                  _quotaSize(size),
                ),
                style: warning ? TextStyle(color: warningColor) : null,
              ),
            ],
          ),
          style: caption,
        ),
        const SizedBox(height: AppSpacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          // The column aligns its children to the start, so without a full
          // width the track would shrink to the filled part.
          child: SizedBox(
            width: double.infinity,
            child: AppProgressBar(
              key: const Key('cloud-quota-bar'),
              progress: limit <= 0 ? 1 : size / limit,
              color: warning ? warningColor : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _LastSyncRow extends StatefulWidget {
  const _LastSyncRow({required this.last, super.key});
  final DateTime last;
  @override
  State<_LastSyncRow> createState() => _LastSyncRowState();
}

class _LastSyncRowState extends State<_LastSyncRow> {
  late Timer _timer;
  late int _minutes;
  @override
  void initState() {
    super.initState();
    final age = DateTime.now().difference(widget.last);
    _minutes = age.isNegative ? 0 : age.inMinutes;
    final next = _minutes + 1;
    _timer = Timer(Duration(minutes: next) - age, () {
      setState(() => _minutes = next);
      _timer = Timer.periodic(const Duration(minutes: 1), (timer) {
        setState(() => _minutes = next + timer.tick);
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    _minutes == 0
        ? context.l10n.cloudSyncedJustNow
        : context.l10n.cloudLastSync(_minutes),
  );
}

class _ResourceSyncSettings extends ConsumerWidget {
  const _ResourceSyncSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preference = ref.watch(resourceSyncEnabledProvider);
    final l10n = context.l10n;
    return SettingsRow(
      title: l10n.cloudResourceSyncTitle,
      description: l10n.cloudResourceSyncDetail,
      trailing: Semantics(
        label: l10n.cloudResourceSyncTitle,
        child: CupertinoSwitch(
          key: const Key('cloud-sync-resources'),
          value: preference.value ?? true,
          onChanged: preference.isLoading
              ? null
              : (value) {
                  unawaited(
                    ref
                        .read(resourceSyncEnabledProvider.notifier)
                        .setEnabled(value),
                  );
                },
        ),
      ),
    );
  }
}

String _size(int bytes) =>
    '${(bytes / 1000000).toStringAsFixed(bytes % 1000000 == 0 ? 0 : 1)} MB';

String _quotaSize(int bytes) {
  const mb = 1024 * 1024;
  const gb = 1024 * mb;
  final unit = bytes >= gb ? gb : mb;
  final value = (bytes / unit).toStringAsFixed(bytes % unit == 0 ? 0 : 1);
  return '$value ${unit == gb ? 'GB' : 'MB'}';
}

class _DeviceOnlyRow extends ConsumerStatefulWidget {
  const _DeviceOnlyRow({required this.sync});
  final CloudSyncState sync;
  @override
  ConsumerState<_DeviceOnlyRow> createState() => _DeviceOnlyRowState();
}

class _DeviceOnlyRowState extends ConsumerState<_DeviceOnlyRow> {
  bool open = false;

  bool get _canStart =>
      widget.sync.bootstrapCompleted &&
      widget.sync.starting.isEmpty &&
      widget.sync.notice != CloudSyncNotice.stopped;

  void _startAll(List<WorkspaceSkill> skills) {
    final runtime = ref.read(cloudSyncRuntimeProvider);
    if (runtime == null || runtime.accountId != widget.sync.accountId) return;
    // Ineligible Skills stay on this Mac; each one asks on its own toggle.
    unawaited(
      runtime.startDeviceOnlySkills([for (final s in skills) s.id.value]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final skills =
        ref
            .watch(workspaceSnapshotProvider)
            .value
            ?.skills
            .where(
              (s) =>
                  widget.sync.skill(s.id.value).status ==
                  CloudSkillSyncStatus.deviceOnly,
            )
            .toList() ??
        [];
    return Column(
      children: [
        SettingsRow(
          title: context.l10n.cloudThisDevice,
          description: context.l10n.cloudDeviceCount(skills.length),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              if (skills.isNotEmpty)
                AppButton(
                  key: const Key('cloud-sync-all'),
                  label: context.l10n.cloudSyncAll,
                  size: NeoButtonSize.small,
                  loading: widget.sync.starting.isNotEmpty,
                  onPressed: _canStart ? () => _startAll(skills) : null,
                ),
              AppButton(
                label: context.l10n.cloudView,
                size: NeoButtonSize.small,
                onPressed: () => setState(() => open = !open),
              ),
            ],
          ),
        ),
        if (open) ...[
          for (final skill in skills) SettingsRow(title: skill.displayName),
          const CloudDeviceExclusions(),
        ],
      ],
    );
  }
}

class _MasterRow extends ConsumerWidget {
  const _MasterRow({required this.accountId, super.key});
  final String accountId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    final enabled = runtime?.masterEnabled == true;
    final l = context.l10n;
    return SettingsRow(
      title: l.cloudMaster,
      description: enabled ? l.cloudMasterOn : l.cloudMasterOff,
      trailing: CupertinoSwitch(
        key: const Key('cloud-master'),
        value: enabled,
        onChanged: runtime?.accountId != accountId
            ? null
            : (_) => AppDialogMotion.show<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) =>
                    _MasterDialog(runtime: runtime!, enable: !enabled),
              ),
      ),
    );
  }
}

class _MasterDialog extends ConsumerStatefulWidget {
  const _MasterDialog({required this.runtime, required this.enable});
  final CloudSyncRuntime runtime;
  final bool enable;
  @override
  ConsumerState<_MasterDialog> createState() => _MasterDialogState();
}

class _MasterDialogState extends ConsumerState<_MasterDialog> {
  final cancel = Completer<void>();
  late var preview = widget.runtime.preview(cancel.future);
  bool auto = true, saving = false, failed = false;
  @override
  void dispose() {
    cancel.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    void close() => Navigator.of(context).pop();
    ref.listen(cloudSyncRuntimeProvider, (_, next) {
      if (next != widget.runtime && mounted && !saving) close();
    });
    ref.watch(entitlementsProvider);
    final entitlements = ref.read(entitlementsProvider.notifier);
    final billing = entitlements.knownFor(widget.runtime.accountId)
        ? entitlements.billing
        : null;
    final size = billing?.syncUsedBytes;
    final limit = billing?.syncLimitBytes;
    return FutureBuilder(
      future: preview,
      builder: (context, snapshot) {
        final plan = snapshot.data;
        final error = snapshot.hasError || failed;
        return AppConfirmDialog(
          icon: widget.enable ? LucideIcons.cloudUpload : LucideIcons.trash2,
          tone: widget.enable ? AppDialogTone.info : AppDialogTone.danger,
          title: widget.enable ? l.cloudEnableTitle : l.cloudDeleteTitle,
          message: widget.enable ? l.cloudCompare : l.cloudDeleteWarning,
          onEscape: saving ? null : close,
          sections: [
            AppDialogSection(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.sm,
                children: [
                  if (error)
                    _PlanLine(
                      icon: LucideIcons.wifiOff,
                      text: l.cloudSignInNetworkFailed,
                      warning: true,
                    )
                  else if (plan == null)
                    const SizedBox(
                      height: 60,
                      child: Center(child: CupertinoActivityIndicator()),
                    )
                  else if (widget.enable) ...[
                    if (plan.uploads.isNotEmpty)
                      _PlanLine(
                        icon: LucideIcons.cloudUpload,
                        text: l.cloudUploads(plan.uploads.length),
                      ),
                    if (plan.downloads > 0)
                      _PlanLine(
                        icon: LucideIcons.cloudDownload,
                        text: l.cloudDownloads(plan.downloads),
                      ),
                    if (plan.conflicts > 0)
                      _PlanLine(
                        icon: LucideIcons.triangleAlert,
                        text: l.cloudConflicts(plan.conflicts),
                        warning: true,
                      ),
                    if (size != null && limit != null && size >= limit)
                      _PlanLine(
                        icon: LucideIcons.hardDrive,
                        text: l.cloudSyncStorageLimit,
                        warning: true,
                      ),
                    const SizedBox(height: AppSpacing.xs),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: saving ? null : () => setState(() => auto = !auto),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CupertinoCheckbox(
                              value: auto,
                              onChanged: saving
                                  ? null
                                  : (v) => setState(() => auto = v == true),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(child: Text(l.cloudAutoCheck)),
                        ],
                      ),
                    ),
                  ] else ...[
                    _PlanLine(
                      icon: LucideIcons.trash2,
                      text: l.cloudDeleteCount(
                        plan.remoteCount,
                        size == null ? '—' : _size(size),
                      ),
                      warning: true,
                    ),
                    _PlanLine(icon: LucideIcons.laptop, text: l.cloudKeepHere),
                    _PlanLine(
                      icon: LucideIcons.monitorSmartphone,
                      text: l.cloudKeepOthers,
                    ),
                  ],
                ],
              ),
            ),
          ],
          actions: [
            AppButton(label: l.commonCancel, onPressed: saving ? null : close),
            AppButton(
              label: error
                  ? l.cloudTryAgain
                  : widget.enable
                  ? l.cloudEnable
                  : l.cloudDelete,
              style: !widget.enable && !error
                  ? NeoButtonVariant.danger
                  : NeoButtonVariant.primary,
              loading: saving,
              onPressed: saving || (!error && plan == null)
                  ? null
                  : () async {
                      if (error) {
                        setState(() {
                          failed = false;
                          preview = widget.runtime.preview(cancel.future);
                        });
                        return;
                      }
                      if (ref.read(cloudSyncRuntimeProvider) !=
                          widget.runtime) {
                        close();
                        return;
                      }
                      setState(() => saving = true);
                      try {
                        final success = widget.enable
                            ? await widget.runtime.enable(
                                plan!.epoch,
                                plan.enabled,
                                plan.uploads,
                              )
                            : await widget.runtime.disable();
                        if (mounted && success && widget.enable) {
                          await ref
                              .read(cloudAutoSyncProvider.notifier)
                              .setEnabled(widget.runtime.accountId, auto);
                        }
                        if (!mounted) return;
                        if (success) {
                          close();
                          return;
                        }
                      } on Object {
                        /* Show the existing retryable failure. */
                      }
                      if (mounted) {
                        setState(() {
                          saving = false;
                          failed = true;
                        });
                      }
                    },
            ),
          ],
        );
      },
    );
  }
}

class _PlanLine extends StatelessWidget {
  const _PlanLine({
    required this.icon,
    required this.text,
    this.warning = false,
  });

  final IconData icon;
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 16,
            color: warning ? palette.warningStrong : palette.textSecondary,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            text,
            style: AppTypography.of(context).body.copyWith(height: 1.45),
          ),
        ),
      ],
    );
  }
}
