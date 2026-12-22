import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale, PlatformDispatcher;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show PlatformException;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';
import 'package:skills_manager/features/settings/settings_providers.dart';
import 'package:skills_manager/features/skills/skills_providers.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';

import 'data/store_repository.dart';
import 'data/store_check_runtime.dart';

final storeAppVersionProvider = FutureProvider<String>(
  (ref) async => (await PackageInfo.fromPlatform()).version,
);

final storeWebOriginDefineProvider = Provider<String>(
  (ref) => isStagingBuild
      ? stagingWebsiteOrigin
      : const String.fromEnvironment(
          'SKILLDECK_STORE_WEB_ORIGIN',
          defaultValue: kDebugMode ? 'http://localhost:3000' : '',
        ),
);

final storeWebViewSupportedProvider = Provider<bool>((ref) => Platform.isMacOS);

final storeBrowserSupportedProvider = Provider<bool>(
  (ref) => Platform.isWindows,
);

final openStoreBrowserProvider = Provider<Future<void> Function(Uri)>((ref) {
  return (url) async {
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } on PlatformException {
      // As with Store plans, the browser may be unavailable.
    }
  };
});

/// The Web Store also needs Cloud for Add to SkillDeck.
final storeWebOriginProvider = Provider<Uri?>((ref) {
  if (!ref.watch(storeWebViewSupportedProvider) &&
      !ref.watch(storeBrowserSupportedProvider)) {
    return null;
  }
  if (ref.watch(cloudOriginProvider) == null) return null;
  final configured = ref.watch(storeWebOriginDefineProvider);
  try {
    return Uri.parse(CloudServiceOrigin.parse(configured).toString());
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
});

final storePublicApiProvider = Provider<StoreApi?>((ref) {
  final origin = ref.watch(cloudOriginProvider);
  if (origin == null) return null;
  final client = ref.watch(cloudHttpClientProvider);
  if (client == null) return null;
  return StoreApi(
    CloudApi(
      origin: origin,
      client: client,
      sessions: ref.watch(cloudSessionStoreProvider),
    ),
  );
});

final entitlementsProvider = NotifierProvider<StoreEntitlements, Set<String>>(
  StoreEntitlements.new,
);

final class StoreEntitlements extends Notifier<Set<String>> {
  String? _accountId;
  int _generation = 0;
  bool _known = false;
  BillingAccount? billing;

  bool knownFor(String id) => _known && _accountId == id;

  @override
  Set<String> build() {
    final initial = ref.read(cloudSignInViewModelProvider).value;
    _accountId = initial?.verifiedAccount?.id;
    final initialEntitlements = initial?.initialEntitlements;
    _known = initialEntitlements != null;
    ref.listen(cloudSignInViewModelProvider, (_, next) {
      final value = next.value;
      final id = value?.verifiedAccount?.id;
      if (_accountId == id) return;
      _accountId = id;
      billing = null;
      _known = value?.initialEntitlements != null;
      _generation++;
      state = Set.unmodifiable(value?.initialEntitlements ?? const <String>[]);
      if (id != null) {
        unawaited(refresh());
      }
    });
    if (_accountId != null) {
      unawaited(Future<void>.microtask(refresh));
    }
    return Set.unmodifiable(initialEntitlements ?? const <String>[]);
  }

  void apply(String accountId, BillingAccount value) {
    if (accountId != _accountId) return;
    _generation++;
    billing = value;
    _known = true;
    state = Set.unmodifiable(value.entitlements);
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final id = _accountId;
    final origin = ref.read(cloudOriginProvider);
    final client = ref.read(cloudHttpClientProvider);
    if (id == null || origin == null || client == null) return;
    final generation = ++_generation;
    final result = await CloudApi(
      origin: origin,
      client: client,
      sessions: ref.read(cloudAccountSessionStoreProvider(id)),
    ).readEntitlements();
    if (!ref.mounted || generation != _generation || id != _accountId) return;
    if (result case CloudApiSuccess<BillingAccount>(:final value)) {
      apply(id, value);
    }
  }
}

/// The origin that Store Releases installed through this App carry.
final storeOriginProvider = Provider<String?>(
  (ref) => ref.watch(cloudOriginProvider)?.toString(),
);

final storeRepositoryProvider = Provider<StoreRepository?>((ref) {
  final api = ref.watch(storePublicApiProvider);
  final origin = ref.watch(cloudOriginProvider);
  if (api == null || origin == null) return null;
  final client = ref.watch(cloudHttpClientProvider);
  if (client == null) return null;
  return StoreRepository(
    api: api,
    origin: origin,
    authenticatedApi: (id) => StoreApi(
      CloudApi(
        origin: origin,
        client: client,
        sessions: ref.read(cloudAccountSessionStoreProvider(id)),
      ),
    ),
    workspace: ref.watch(skillsWorkspaceRepositoryProvider),
    appVersion: () => ref.read(storeAppVersionProvider.future),
    locale: () => switch (ref
        .read(appSettingsViewModelProvider)
        .settings
        .localePreference) {
      AppLocalePreference.zh => 'zh',
      AppLocalePreference.en => 'en',
      AppLocalePreference.system =>
        PlatformDispatcher.instance.locales
            .firstWhere(
              (locale) => const {'en', 'zh'}.contains(locale.languageCode),
              orElse: () => const Locale('en'),
            )
            .languageCode,
    },
    accountId: () =>
        ref.read(cloudSignInViewModelProvider).value?.verifiedAccount?.id,
    entitlements: () => ref.read(entitlementsProvider),
    cacheDirectory: getApplicationCacheDirectory,
  );
});

final storeChannelsProvider = FutureProvider.autoDispose
    .family<
      CloudApiResult<({List<StoreChannel> channels, String? cursor})>,
      ({String? cursor, int limit, String? category})
    >((ref, query) async {
      final repository = ref.watch(storeRepositoryProvider);
      return await repository?.api.listChannels(
            cursor: query.cursor,
            limit: query.limit,
            category: query.category,
          ) ??
          const ApiUnavailable(CloudFailureCode.protocol);
    });

final storeChannelProvider = FutureProvider.autoDispose
    .family<CloudApiResult<StoreChannel>, String>(
      (ref, id) async =>
          await ref.watch(storeRepositoryProvider)?.api.readChannel(id) ??
          const ApiUnavailable(CloudFailureCode.protocol),
    );

final storeChannelBySlugProvider = FutureProvider.autoDispose
    .family<CloudApiResult<StoreChannel>, String>(
      (ref, slug) async =>
          await ref
              .watch(storeRepositoryProvider)
              ?.api
              .readChannelBySlug(slug) ??
          const ApiUnavailable(CloudFailureCode.protocol),
    );

final storeReleasesProvider = FutureProvider.autoDispose
    .family<
      CloudApiResult<({List<StoreReleaseSummary> releases, String? cursor})>,
      ({String channelId, String? cursor, int limit})
    >(
      (ref, query) async =>
          await ref
              .watch(storeRepositoryProvider)
              ?.api
              .listReleases(
                query.channelId,
                cursor: query.cursor,
                limit: query.limit,
              ) ??
          const ApiUnavailable(CloudFailureCode.protocol),
    );

final storeReleaseProvider = FutureProvider.autoDispose
    .family<
      CloudApiResult<StoreRelease>,
      ({String channelId, String releaseId})
    >(
      (ref, id) async =>
          await ref
              .watch(storeRepositoryProvider)
              ?.api
              .readRelease(id.channelId, id.releaseId) ??
          const ApiUnavailable(CloudFailureCode.protocol),
    );

final storeMediaProvider = FutureProvider.autoDispose
    .family<
      CloudApiResult<({Uint8List bytes, String contentType})>,
      PackDigest
    >(
      (ref, digest) async =>
          await ref.watch(storeRepositoryProvider)?.api.readMedia(digest) ??
          const ApiUnavailable(CloudFailureCode.protocol),
    );

Map<WorkspaceSkillId, InstalledStoreSkill> _installedStoreSkills(
  SkillsWorkspaceSnapshot? snapshot,
  CloudServiceOrigin? origin,
) => {
  if (snapshot != null && origin != null)
    for (final skill in snapshot.skills)
      if (skill.source.cloudRelease case final source?
          when source.origin == origin.toString())
        skill.id: (channelId: source.channelId, releaseId: source.releaseId),
};

final storeCheckRuntimeProvider = Provider<StoreCheckRuntime?>((ref) {
  final repository = ref.watch(storeRepositoryProvider);
  if (repository == null) return null;
  final check = StoreCheckRuntime(
    api: repository.api,
    origin: repository.origin.toString(),
    appVersion: repository.appVersion,
    stateFile: () async => File(
      p.join(
        (await getApplicationSupportDirectory()).path,
        'cloud',
        'store_state.json',
      ),
    ),
  );
  ref.listen(workspaceSnapshotProvider, (_, snapshot) {
    check.setInstalled(
      _installedStoreSkills(snapshot.value, repository.origin).values.toSet(),
    );
  }, fireImmediately: true);
  ref.onDispose(() => unawaited(check.close()));
  unawaited(
    repository.prepareDownloads().then<void>((_) {}, onError: (Object _) {}),
  );
  return check;
});

final _storeCheckResultsProvider =
    StreamProvider<Map<InstalledStoreSkill, StoreSkillCheck>>(
      (ref) =>
          ref.watch(storeCheckRuntimeProvider)?.watch() ??
          Stream.value(const {}),
    );

final storeSkillStatusProvider =
    Provider<Map<WorkspaceSkillId, StoreSkillCheck>>((ref) {
      final installed = _installedStoreSkills(
        ref.watch(workspaceSnapshotProvider).value,
        ref.watch(cloudOriginProvider),
      );
      final observations =
          ref.watch(_storeCheckResultsProvider).value ?? const {};
      return Map.unmodifiable({
        for (final entry in installed.entries)
          entry.key: ?observations[entry.value],
      });
    });
