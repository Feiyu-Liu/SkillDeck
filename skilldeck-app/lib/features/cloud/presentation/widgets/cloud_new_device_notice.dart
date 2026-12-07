import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';
import 'package:skills_manager/shared/notifications/app_notification.dart';
import 'package:skills_manager/shared/notifications/app_notification_controller.dart';

/// Tells a new Device, once per account, that synced Skills arrived without
/// an Agent to use them.
///
/// Activations sync for Agents both Devices have, so most synced Skills are
/// already on. The notice appears only when one is on for no Agent here, and
/// points at the Skill page rather than asking for every Skill at once.
final class CloudNewDeviceNotice extends ConsumerStatefulWidget {
  const CloudNewDeviceNotice({super.key});

  @override
  ConsumerState<CloudNewDeviceNotice> createState() =>
      _CloudNewDeviceNoticeState();
}

final class _CloudNewDeviceNoticeState
    extends ConsumerState<CloudNewDeviceNotice> {
  final Set<String> _offered = {};

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(cloudSyncRuntimeProvider);
    final state = ref.watch(cloudSyncStateProvider).value;
    final skills = ref.watch(workspaceSnapshotProvider).value?.skills;
    if (runtime != null &&
        skills != null &&
        state?.accountId == runtime.accountId &&
        state!.bootstrapCompleted &&
        skills.any(
          (skill) =>
              state.installedSkillIds.contains(skill.id.value) &&
              skill.activations.isEmpty,
        ) &&
        _offered.add(runtime.accountId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_notify(runtime));
      });
    }
    return const SizedBox.shrink();
  }

  Future<void> _notify(CloudSyncRuntime runtime) async {
    if (!_current(runtime) ||
        !await ref.read(claimCloudActivationOfferProvider)(runtime.accountId) ||
        !_current(runtime)) {
      return;
    }
    ref
        .read(appNotificationControllerProvider.notifier)
        .info(AppNotificationMessage.syncedSkillsNotActivated);
  }

  bool _current(CloudSyncRuntime runtime) =>
      mounted && identical(ref.read(cloudSyncRuntimeProvider), runtime);
}
