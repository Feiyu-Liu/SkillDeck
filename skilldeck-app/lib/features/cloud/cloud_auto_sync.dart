import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';

final cloudAutoSyncProvider = AsyncNotifierProvider<CloudAutoSync, bool>(
  CloudAutoSync.new,
);

final class CloudAutoSync extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final currentRef = ref;
    final account = ref.watch(
      cloudSignInViewModelProvider.select(
        (value) => value.value?.verifiedAccount?.id,
      ),
    );
    final origin = ref.watch(cloudOriginProvider);
    if (account == null || origin == null) return false;

    final pending = <String>{};
    var enablement = 0;

    bool isReady(AsyncValue<CloudSyncState> value) {
      final sync = value.value;
      return !value.isLoading &&
          sync?.accountId == account &&
          sync?.bootstrapCompleted == true &&
          sync?.notice != CloudSyncNotice.stopped;
    }

    Future<void> flush() async {
      final runtime = currentRef.read(cloudSyncRuntimeProvider);
      if (state.isLoading ||
          state.value != true ||
          pending.isEmpty ||
          runtime == null ||
          runtime.accountId != account ||
          !isReady(currentRef.read(cloudSyncStateProvider))) {
        return;
      }
      final workspace = currentRef.read(workspaceSnapshotProvider).value;
      if (workspace == null) return;
      final latest = workspace.skills.map((skill) => skill.id.value).toSet();
      final added = pending.intersection(latest);
      pending.clear();

      final batchEnablement = enablement;
      final unstarted = await runtime.startDeviceOnlySkills(added);
      if (!currentRef.mounted || batchEnablement != enablement) return;
      pending.addAll(unstarted);
      if (unstarted.isNotEmpty &&
          runtime != currentRef.read(cloudSyncRuntimeProvider)) {
        // A replacement can become ready while the old batch is draining.
        unawaited(flush());
      }
    }

    void queueStarts(Iterable<String> ids) {
      pending.addAll(ids);
      unawaited(flush());
    }

    ref.listen(workspaceSnapshotProvider, (previous, current) {
      final before = previous?.value;
      final after = current.value;
      if (ref.read(cloudSyncRuntimeProvider)?.masterEnabled != true ||
          before == null ||
          after == null ||
          state.isLoading ||
          state.value != true) {
        return;
      }
      final existing = before.skills.map((skill) => skill.id.value).toSet();
      final latest = after.skills.map((skill) => skill.id.value).toSet();
      queueStarts(latest.difference(existing));
    });
    // Batch status updates must not immediately retry their own failures.
    ref.listen(cloudSyncRuntimeProvider, (old, next) {
      if (old != next) {
        enablement++;
        pending.clear();
      }
    });
    ref.listen(cloudSyncStateProvider.select(isReady), (_, ready) {
      if (ready) unawaited(flush());
    });
    listenSelf((_, next) {
      if (next.value != true) {
        enablement++;
        pending.clear();
      }
    });

    return await SharedPreferencesAsync().getBool(
          _key(origin.toString(), account),
        ) ??
        false;
  }

  Future<void> setEnabled(String account, bool enabled) async {
    final currentRef = ref;
    final origin = currentRef.read(cloudOriginProvider);
    final currentAccount = currentRef
        .read(cloudSignInViewModelProvider)
        .value
        ?.verifiedAccount
        ?.id;
    if (origin == null || account != currentAccount) return;
    try {
      await SharedPreferencesAsync().setBool(
        _key(origin.toString(), account),
        enabled,
      );
    } on Exception {
      return;
    }
    if (!currentRef.mounted) return;
    state = AsyncData(enabled);
  }

  String _key(String origin, String account) {
    final scope = sha256.convert(utf8.encode(jsonEncode([origin, account])));
    return 'agent_skills.cloud.auto_sync.$scope';
  }
}
