import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:skills_resources/skills_resources.dart';
import 'package:skills_manager/features/cloud/data/resource_sync_adapter.dart';
import 'package:skills_manager/features/cloud/data/resource_sync_runtime.dart';
import 'package:skills_manager/features/cloud/resource_sync_providers.dart';
import 'package:skills_manager/features/resources/resource_providers.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_device_identity.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/data/file_sync_state_store.dart';
import 'package:skills_manager/features/cloud/data/workspace_sync_adapter.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/settings/settings_providers.dart';
import 'package:skills_manager/features/skills/skills_providers.dart';
import 'package:skills_manager/features/skills/device_agents_providers.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/features/store/store_providers.dart';

typedef CloudSyncLifecycleState = ({
  CloudSyncRuntime? runtime,
  bool startupFailed,
});
const _idle = (runtime: null, startupFailed: false);

final cloudSyncLifecycleProvider =
    NotifierProvider<CloudSyncRuntimeController, CloudSyncLifecycleState>(
      CloudSyncRuntimeController.new,
    );

final cloudSyncRuntimeProvider = Provider<CloudSyncRuntime?>((ref) {
  return ref.watch(cloudSyncLifecycleProvider.select((owner) => owner.runtime));
});

final cloudAccountSessionStoreProvider =
    Provider.family<CloudSessionStore, String>(
      (ref, accountId) =>
          _AccountSessionStore(ref.watch(cloudSessionStoreProvider), accountId),
    );

final cloudSyncStateProvider = StreamProvider<CloudSyncState>((ref) {
  final owner = ref.watch(cloudSyncLifecycleProvider);
  return owner.runtime?.watch() ??
      Stream.value(
        CloudSyncState(
          notice: owner.startupFailed ? CloudSyncNotice.stopped : null,
        ),
      );
});

const _wakeChannel = MethodChannel('skilldeck/cloud_lifecycle');

final claimCloudActivationOfferProvider =
    Provider<Future<bool> Function(String)>((ref) {
      final origin = ref.watch(cloudOriginProvider);
      return (accountId) async {
        final scope = sha256.convert(
          utf8.encode(jsonEncode([origin?.toString(), accountId])),
        );
        final key = 'agent_skills.cloud.activation_offered.$scope';
        final preferences = SharedPreferencesAsync();
        try {
          if (await preferences.getBool(key) == true) return false;
          await preferences.setBool(key, true);
        } on Object {
          // The view still offers once per account in this process.
        }
        return true;
      };
    });

/// The App owns lifecycle listeners even while an account is offline.
final class CloudSyncRuntimeController
    extends Notifier<CloudSyncLifecycleState> {
  Future<void> _transition = Future.value();
  CloudSyncRuntime? _current;
  ResourceSyncRuntime? _resources;
  bool _closing = false;
  int _epoch = 0;
  void Function()? _restart;

  void restart() {
    if (ref.mounted && !_closing) _restart?.call();
  }

  @override
  CloudSyncLifecycleState build() {
    final origin = ref.watch(cloudOriginProvider);
    if (origin == null) return _idle;
    final client = ref.watch(cloudHttpClientProvider);
    if (client == null) return _idle;
    final local = ref.watch(skillsManagerRuntimeProvider);
    final diagnostics = ref.watch(appDiagnosticsProvider);
    final repository = ref.watch(skillsWorkspaceRepositoryProvider);
    final device = ref.watch(cloudDeviceProvider);

    final resourcesEnabled = ref.watch(resourceLibraryEnabledProvider);
    if (resourcesEnabled) {
      ref.listen(resourceSyncEnabledProvider, (_, next) {
        if (next case AsyncData(:final value)) _resources?.setEnabled(value);
      });
    }

    void changeAccount(String? accountId, {required bool explicitSignIn}) {
      final epoch = ++_epoch;
      final old = _current;
      final oldResources = _resources;
      _current = null;
      _resources = null;
      if (old != null) state = _idle;
      final drained = Future.wait([
        if (old != null) old.close(),
        if (oldResources != null) oldResources.close(),
      ]);
      _transition = _transition.then((_) async {
        await drained;
        if (!_active(epoch)) return;
        state = _idle;
        if (accountId == null) return;
        try {
          final support = await getApplicationSupportDirectory();
          final scope = sha256.convert(
            utf8.encode(jsonEncode([origin.toString(), accountId])),
          );
          final prefs = SharedPreferencesAsync();
          final epochKey = 'agent_skills.cloud.epoch.$scope';
          final pendingUploadsKey = 'agent_skills.cloud.pending_uploads.$scope';
          final savedEpoch = await prefs.getInt(epochKey);
          if (!_active(epoch)) return;
          CloudSyncRuntime? skillRuntime;
          final api = CloudApi(
            onEpochChanged: () => skillRuntime?.remoteEpochChanged(),
            syncEpoch: savedEpoch != null && savedEpoch > 0 ? savedEpoch : null,
            client: client,
            origin: origin,
            sessions: ref.read(cloudAccountSessionStoreProvider(accountId)),
          );

          void onSignInRequired() {
            if (_active(epoch)) {
              unawaited(
                ref
                    .read(cloudSignInViewModelProvider.notifier)
                    .sessionExpired(accountId),
              );
            }
          }

          if (resourcesEnabled) {
            try {
              final resources = await ref.read(
                resourceRepositoryProvider.future,
              );
              if (!_active(epoch)) return;
              if (resources case ResourceSuccess(:final value)) {
                final adapter = ResourceSyncAdapter(value);
                final scope = sha256
                    .convert(
                      utf8.encode(jsonEncode([origin.toString(), accountId])),
                    )
                    .toString();
                await adapter.selectAccount(scope);
                if (!_active(epoch)) return;
                final resourceRuntime = ResourceSyncRuntime(
                  reconciler: ResourceReconciler(
                    ResourceSyncApi(api),
                    adapter,
                    Directory(
                      p.join(support.path, 'cloud', 'resource-scratch'),
                    ),
                  ),
                  diagnostics: diagnostics,
                  conflictSuffix: () {
                    final locale = ref
                        .read(appSettingsViewModelProvider)
                        .settings
                        .localePreference;
                    final chinese = switch (locale) {
                      AppLocalePreference.zh => true,
                      AppLocalePreference.en => false,
                      AppLocalePreference.system =>
                        WidgetsBinding.instance.platformDispatcher.locales
                                .map((locale) => locale.languageCode)
                                .where(
                                  (language) =>
                                      language == 'zh' || language == 'en',
                                )
                                .firstOrNull ==
                            'zh',
                    };
                    return chinese ? ' (此设备)' : ' (this device)';
                  },
                  onSignInRequired: onSignInRequired,
                  changes: adapter.watch(),
                );
                _resources = resourceRuntime;
                resourceRuntime.setEnabled(
                  ref.read(resourceSyncEnabledProvider).value == true,
                );
              }
            } on Object {
              diagnostics.info(
                'cloud.resources.pass',
                context: {'outcome': 'stopped', 'code': 'startup'},
              );
            }
          }
          if (!_active(epoch)) return;
          final label = (await device()).name;
          if (!_active(epoch)) return;
          await ref.read(workspaceSnapshotProvider.future);
          if (!_active(epoch)) return;
          final identity = await CloudDeviceIdentity.load(support.path);
          if (!_active(epoch)) return;

          final store = FileSyncStateStore(
            supportDirectory: support.path,
            origin: origin,
            accountId: accountId,
            // Application Support is already unique to this local Device.
            deviceId: 'local-macos',
            onDiagnostic: (code) => diagnostics.info(
              'cloud.state.recovered',
              context: {'code': code.name},
            ),
          );
          // A crash after recording off but before cleanup must resume cleanup
          // before a new enrollment can use this account's old cursors.
          if (savedEpoch != null && savedEpoch <= 0) await store.clearAccount();
          late final CloudSyncRuntime runtime;
          runtime = CloudSyncRuntime(
            accountId: accountId,
            masterEnabled: api.syncEpoch != null,
            remoteOff: savedEpoch == -1,
            saveActivations: (value) =>
                prefs.setBool('agent_skills.cloud.activations.$scope', value),
            saveNotes: (value) =>
                prefs.setBool('agent_skills.cloud.notes.$scope', value),
            saveEpoch: (value) async {
              await store.clearAccount(clearScope: false);
              await prefs.setInt(epochKey, value);
            },
            savePendingUploads: (ids) =>
                prefs.setStringList(pendingUploadsKey, ids.toList()),
            pendingUploads: {
              if (savedEpoch != null && savedEpoch > 0)
                ...?await prefs.getStringList(pendingUploadsKey),
            },
            purge: (remote) async {
              await prefs.setInt(epochKey, remote ? -1 : 0);
              await prefs.remove(pendingUploadsKey);
              await store.clearAccount();
              if (_active(epoch)) restart();
            },
            rebaselineTagsOnStart: explicitSignIn,
            reconciler: Reconciler(
              api: api,
              state: store,
              isEligible: store.eligible,
              onTransfer: (name, upload) => runtime.transfer(name, upload),
              onDownloadPlan: (count) => runtime.planDownloads(count),
              activationsEnabled:
                  await prefs.getBool(
                    'agent_skills.cloud.activations.$scope',
                  ) ??
                  true,
              onActivationReceived: (id, agent, enabled) =>
                  runtime.onActivationReceived(id, agent, enabled),
              notesEnabled:
                  await prefs.getBool('agent_skills.cloud.notes.$scope') ??
                  true,
              workspace: WorkspaceSyncAdapter(
                repository: repository,
                deviceLabel: label,
                deviceIdentity: identity,
                agentMembers: (catalog) => deviceAgentMemberIds(
                  catalog,
                  ref.read(appSettingsViewModelProvider).settings,
                ),
                activationMethod: () =>
                    ref.read(globalActivationMethodProvider),
                onReceived: (id) => runtime.onReceived(id),
                onApplying: (id, applying) => runtime.onApplying(id, applying),
              ),
              scratchDirectory: p.join(support.path, 'cloud', 'scratch'),
              onEntitlementsChanged: (_, billing) {
                if (_active(epoch) && identical(_current, runtime)) {
                  ref
                      .read(entitlementsProvider.notifier)
                      .apply(accountId, billing);
                }
              },
            ),
            diagnostics: diagnostics,
            onSignInRequired: onSignInRequired,
            onFeedCheck: _resources?.check,
          );
          if (!_active(epoch)) {
            await runtime.close();
            return;
          }
          skillRuntime = runtime;
          _current = runtime;
          state = (runtime: runtime, startupFailed: false);
          runtime.start();
        } on Object {
          // Native or local storage errors may contain paths or account data.
          diagnostics.info('cloud.sync.stopped', context: {'code': 'startup'});
          if (_active(epoch)) state = (runtime: null, startupFailed: true);
        }
      });
    }

    _restart = () {
      final accountId = ref
          .read(cloudSignInViewModelProvider)
          .value
          ?.verifiedAccount
          ?.id;
      if (accountId != null) changeAccount(accountId, explicitSignIn: false);
    };

    // Listen for account identity changes without rebuilding when Settings
    // updates the same verified account or when a Workspace snapshot arrives.
    ref.listen(cloudSignInViewModelProvider, (previous, current) {
      final accountId = current.value?.verifiedAccount?.id;
      if (previous?.value?.verifiedAccount?.id != accountId) {
        changeAccount(
          accountId,
          explicitSignIn: current.value?.explicitSignIn ?? false,
        );
      }
    });
    final initial = ref.read(cloudSignInViewModelProvider).value;
    if (initial?.verifiedAccount case final account?) {
      changeAccount(account.id, explicitSignIn: initial!.explicitSignIn);
    }
    ref.listen(workspaceSnapshotProvider.select((s) => s.value?.revision), (
      previous,
      revision,
    ) {
      if (previous != null && revision != null && previous != revision) {
        _current?.onWorkspaceCommitted();
      }
    });

    List<ConnectivityResult>? lastConnection;
    final connection = Connectivity().onConnectivityChanged.listen((results) {
      final connected = !results.contains(ConnectivityResult.none);
      final previous = lastConnection;
      lastConnection = results;
      if (connected &&
          (previous?.contains(ConnectivityResult.none) == true ||
              ref.read(cloudSignInViewModelProvider).value?.phase ==
                  CloudSignInPhase.offline)) {
        _trigger((sync) => sync.onReconnect());
      }
    }, onError: (Object _) {});
    _wakeChannel.setMethodCallHandler((call) async {
      if (call.method == 'wake') _trigger((sync) => sync.onWake());
    });

    final signIn = ref.read(cloudSignInViewModelProvider.notifier);
    Future<void>? closeFuture;
    Future<void> drain() async {
      _closing = true;
      _epoch++;
      _wakeChannel.setMethodCallHandler(null);
      final old = _current;
      final oldResources = _resources;
      _current = null;
      _resources = null;
      await connection.cancel();
      await Future.wait([
        if (old != null) old.close(),
        if (oldResources != null) oldResources.close(),
      ]);
      await _transition;
    }

    Future<void> close() => closeFuture ??= drain();

    Future<void> beforeClose() {
      signIn.stopSessionChecks();
      return close();
    }

    local.addBeforeClose(beforeClose);
    ref.onDispose(() {
      unawaited(
        close().whenComplete(() => local.removeBeforeClose(beforeClose)),
      );
    });
    return _idle;
  }

  bool _active(int epoch) => ref.mounted && !_closing && _epoch == epoch;

  void onForeground() => _trigger((sync) => sync.onForeground());

  void _trigger(void Function(CloudSyncRuntime) trigger) {
    if (!ref.mounted || _closing || ref.read(cloudOriginProvider) == null) {
      return;
    }
    final sync = _current;
    if (sync != null) {
      trigger(sync);
    } else if (ref.read(cloudSignInViewModelProvider).value?.phase ==
        CloudSignInPhase.offline) {
      unawaited(_refreshSession());
    }
  }

  Future<void> _refreshSession() {
    if (!ref.mounted || _closing) return Future.value();
    return ref
        .read(cloudSignInViewModelProvider.notifier)
        .refreshSession(automatic: true);
  }
}

/// The live account owner is the sole writer of credentials.
final class _AccountSessionStore implements CloudSessionStore {
  const _AccountSessionStore(this._store, this._accountId);

  final CloudSessionStore _store;
  final String _accountId;

  @override
  Future<StoredCloudSession?> read(CloudServiceOrigin origin) async {
    final session = await _store.read(origin);
    return session?.account?.id == _accountId ? session : null;
  }

  @override
  Future<void> delete(CloudServiceOrigin origin) async {}

  @override
  Future<void> write(StoredCloudSession session) async {
    throw StateError('cloud_session_read_only');
  }
}
