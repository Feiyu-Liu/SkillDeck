import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_resources/skills_resources.dart';
import 'package:skills_manager/features/cloud/data/resource_sync_adapter.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';

final resourceSyncEnabledProvider =
    AsyncNotifierProvider<ResourceSyncPreference, bool>(
      ResourceSyncPreference.new,
    );

final class ResourceSyncPreference extends AsyncNotifier<bool> {
  static const _key = 'agent_skills.cloud.sync_resources';
  final _preferences = SharedPreferencesAsync();

  @override
  Future<bool> build() async => await _preferences.getBool(_key) ?? true;

  Future<void> setEnabled(bool value) async {
    final previous = state.value;
    state = const AsyncLoading();
    try {
      await _preferences.setBool(_key, value);
      if (ref.mounted) state = AsyncData(value);
    } on Object {
      if (ref.mounted) state = AsyncData(previous ?? true);
    }
  }
}

enum ResourceNotSyncedReason {
  signedOut,
  disabled,
  accountChanged,
  waiting,
  rejected,
}

typedef ResourceSyncStatus = ({
  bool synced,
  ResourceNotSyncedReason? reason,
  ResourceSyncError? error,
});

final _resourceSyncRowsProvider =
    StreamProvider.autoDispose<List<LocalResourceSyncRow>>((ref) async* {
      final repository = await ref.watch(resourceRepositoryProvider.future);
      if (repository case ResourceSuccess(:final value)) {
        yield* ResourceSyncAdapter(value).watch();
      }
    });

final resourceSyncStatusProvider = Provider.autoDispose
    .family<ResourceSyncStatus, String>((ref, id) {
      final authenticated =
          ref.watch(cloudSignInViewModelProvider).value?.verifiedAccount !=
          null;
      final enabled = ref.watch(resourceSyncEnabledProvider).value == true;
      final row = ref
          .watch(_resourceSyncRowsProvider)
          .value
          ?.where((row) => row.id == id)
          .firstOrNull;
      final error = ResourceSyncError.values.asNameMap()[row?.issue];
      final reason = switch (row) {
        _ when row?.held == true => ResourceNotSyncedReason.accountChanged,
        _ when !authenticated => ResourceNotSyncedReason.signedOut,
        _ when !enabled => ResourceNotSyncedReason.disabled,
        _ when error != null => ResourceNotSyncedReason.rejected,
        _ when row?.syncedVersion == null || row?.dirty == true =>
          ResourceNotSyncedReason.waiting,
        _ => null,
      };
      return (synced: reason == null, reason: reason, error: error);
    });
