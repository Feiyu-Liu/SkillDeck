import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:next_ui/next_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:skills_manager/features/cloud/cloud_sync_all.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:skills_manager/features/cloud/resource_sync_providers.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';
import 'package:skills_manager/shared/widgets/app_dialog.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_device_exclusions.dart';
import 'package:skills_manager/features/settings/presentation/widgets/settings_layout.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';

class CloudSignInSettings extends ConsumerWidget {
  const CloudSignInSettings({required this.showSectionHeader, super.key});

  final bool showSectionHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(cloudOriginProvider) == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final state = ref.watch(cloudSignInViewModelProvider).value;
    final vm = ref.read(cloudSignInViewModelProvider.notifier);
    void startSignIn() => vm.startSignIn(
      uiLocale: Localizations.localeOf(context).languageCode == 'zh'
          ? 'zh'
          : 'en',
    );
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

    final (title, description, action, additionalAction) = switch (phase) {
      null => (l10n.cloudAccount, l10n.cloudCheckingSession, null, null),
      CloudSignInPhase.signedOut => (
        l10n.cloudAccount,
        l10n.cloudSignedOut,
        button(l10n.cloudSignIn, startSignIn, primary: true),
        null,
      ),
      CloudSignInPhase.signingIn => (
        l10n.cloudAccount,
        l10n.cloudSigningIn,
        button(l10n.cloudSignIn, startSignIn, primary: true, loading: true),
        null,
      ),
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
            trailing: showSync
                ? AppButton(
                    key: const Key('cloud-sync-now'),
                    label: l10n.cloudSyncNow,
                    size: NeoButtonSize.small,
                    loading: sync.checking,
                    onPressed: sync.checking || sync.retryPending
                        ? null
                        : runtime.syncNow,
                  )
                : null,
            children: [
              _SyncAllSettings(
                key: ValueKey(account.id),
                accountId: account.id,
              ),
              if (ref.watch(resourceLibraryEnabledProvider))
                const _ResourceSyncSettings(),
              if (sync?.exclusions.isNotEmpty == true)
                const CloudDeviceExclusions(),
              if (showSync && sync.retryPending)
                SettingsRow(title: l10n.cloudSyncRetryPending),
              if (showSync && sync.lastFeedCheck != null)
                _LastSyncRow(
                  key: ValueKey(sync.lastFeedCheck),
                  last: sync.lastFeedCheck!,
                ),
              if (sync?.accountId == account.id &&
                  sync != null &&
                  !sync.checking &&
                  (sync.notice != null ||
                      (showSync && sync.checkFailed && !sync.retryPending)))
                SettingsRow(
                  title: switch (sync.notice) {
                    CloudSyncNotice.stopped => l10n.cloudSyncStopped,
                    CloudSyncNotice.storageLimit => l10n.cloudSyncStorageLimit,
                    null => l10n.cloudSignInNetworkFailed,
                  },
                ),
            ],
          ),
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
    return Text(
      entitlements.contains('pro')
          ? context.l10n.cloudPlanPro
          : context.l10n.cloudPlanFree,
      style: AppTypography.of(context).caption,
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
  Widget build(BuildContext context) => SettingsRow(
    title: _minutes == 0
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

class _SyncAllSettings extends ConsumerStatefulWidget {
  const _SyncAllSettings({required this.accountId, super.key});

  final String accountId;

  @override
  ConsumerState<_SyncAllSettings> createState() => _SyncAllSettingsState();
}

class _SyncAllSettingsState extends ConsumerState<_SyncAllSettings> {
  bool _changing = false;

  @override
  Widget build(BuildContext context) {
    final preference = ref.watch(cloudSyncAllProvider);
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    final sync = ref.watch(cloudSyncStateProvider).value;
    final workspace = ref.watch(workspaceSnapshotProvider).value;
    final l10n = context.l10n;
    final enabled = !preference.isLoading && preference.value == true;
    final canEnable =
        runtime?.accountId == widget.accountId &&
        sync?.accountId == widget.accountId &&
        sync?.bootstrapCompleted == true &&
        sync?.notice != CloudSyncNotice.stopped &&
        workspace != null;
    return SettingsRow(
      title: l10n.cloudSyncAllTitle,
      description: enabled ? l10n.cloudSyncAllOn : l10n.cloudSyncAllOff,
      trailing: Semantics(
        label: l10n.cloudSyncAllTitle,
        child: CupertinoSwitch(
          key: const Key('cloud-sync-all'),
          value: enabled,
          onChanged:
              _changing || preference.isLoading || !(enabled || canEnable)
              ? null
              : (value) {
                  final candidates = value
                      ? [
                          for (final skill in workspace!.skills)
                            if (sync!.skill(skill.id.value).status ==
                                CloudSkillSyncStatus.deviceOnly)
                              skill.id.value,
                        ]
                      : const <String>[];
                  unawaited(_toggle(value, candidates));
                },
        ),
      ),
    );
  }

  Future<void> _toggle(bool enabled, List<String> candidates) async {
    setState(() => _changing = true);
    try {
      final l10n = context.l10n;
      if (candidates.isNotEmpty &&
          !await showAppConfirmDialog(
            context: context,
            icon: LucideIcons.cloudUpload,
            title: l10n.cloudSyncAllConfirmTitle(candidates.length),
            message: l10n.cloudSyncAllConfirm,
            confirmLabel: l10n.cloudSyncAllConfirmAction,
            confirmKey: const Key('cloud-sync-all-confirm'),
            cancelKey: const Key('cloud-sync-all-cancel'),
          )) {
        return;
      }
      if (!mounted) return;
      await ref
          .read(cloudSyncAllProvider.notifier)
          .setEnabled(widget.accountId, enabled, confirmed: candidates);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }
}
