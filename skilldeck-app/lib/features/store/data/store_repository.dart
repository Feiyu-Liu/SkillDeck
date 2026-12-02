import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/skills/data/repositories/skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';

enum StoreRefusal {
  signInRequired,
  entitlementRequired,
  needsNewerApp,
  notFound,
  withdrawn,
  unavailable,
}

enum StoreTransferFailure {
  network,
  server,
  protocol,
  digest,
  tooLarge,
  localIo,
}

sealed class StoreOperationResult<T> {
  const StoreOperationResult();
}

final class StoreWorkspaceResult<T> extends StoreOperationResult<T> {
  const StoreWorkspaceResult(this.completion);

  final WorkspaceCompletion<T> completion;
}

final class StoreRefused<T> extends StoreOperationResult<T> {
  const StoreRefused(this.reason, {this.failure});

  final StoreRefusal reason;
  final StoreTransferFailure? failure;
}

final class StoreUpToDate
    extends StoreOperationResult<WorkspaceMutationReceipt> {
  const StoreUpToDate();
}

StoreListingText? storeListingText(StoreListing listing, String locale) =>
    listing.locales[locale] ??
    listing.locales['en'] ??
    listing.locales.values.firstOrNull;

final class StoreRepository {
  StoreRepository({
    required this.api,
    required this.origin,
    required this.authenticatedApi,
    required this.workspace,
    required this.appVersion,
    required this.locale,
    required this.accountId,
    required this.entitlements,
    required this.cacheDirectory,
  });

  final StoreApi api;
  final CloudServiceOrigin origin;
  final StoreApi Function(String) authenticatedApi;
  final SkillsWorkspaceRepository workspace;
  final Future<String> Function() appVersion;
  final String Function() locale;
  final String? Function() accountId;
  final Set<String> Function() entitlements;
  final Future<Directory> Function() cacheDirectory;
  Future<Directory>? _downloads;

  Future<Directory> prepareDownloads() async {
    final preparation = _downloads ??= _prepareDownloads();
    try {
      return await preparation;
    } on Object {
      if (identical(_downloads, preparation)) _downloads = null;
      rethrow;
    }
  }

  Future<Directory> _prepareDownloads() async {
    final directory = Directory(
      p.join((await cacheDirectory()).path, 'store-downloads'),
    );
    await directory.create(recursive: true);
    await for (final entry in directory.list(followLinks: false)) {
      await entry.delete(recursive: true);
    }
    return directory;
  }

  Future<StoreOperationResult<WorkspaceInstallAttempt>> installFromStore(
    String channelId, {
    required WorkspaceScope scope,
    String? projectRootId,
    Future<String?> Function()? resolveProjectRootId,
    Set<String> agentIds = const {},
    Future<WorkspaceCompletion<WorkspaceInstallAttempt>> Function(
      WorkspaceTask<WorkspaceInstallAttempt> Function() start,
    )?
    runInstall,
  }) async {
    final channel = await api.readChannel(channelId);
    if (channel is! CloudApiSuccess<StoreChannel>) return _refusal(channel);
    return _withPack(channel.value, (source) async {
      final resolvedRoot = resolveProjectRootId == null
          ? projectRootId
          : await resolveProjectRootId();
      WorkspaceTask<WorkspaceInstallAttempt> start() => workspace.install(
        WorkspaceInstallRequest(
          source: source,
          scope: scope,
          projectRootId: resolvedRoot,
          agentIds: agentIds,
          storeOnly: agentIds.isEmpty,
        ),
      );
      return runInstall == null ? start().completed : runInstall(start);
    });
  }

  Future<StoreOperationResult<WorkspaceMutationReceipt>> updateFromStore(
    WorkspaceSkillId skillId,
  ) async {
    final source = workspace.current
        ?.findSkillById(skillId)
        ?.source
        .cloudRelease;
    if (source == null || source.origin != origin.toString()) {
      return const StoreRefused(StoreRefusal.notFound);
    }
    final channel = await api.readChannel(source.channelId);
    if (channel is! CloudApiSuccess<StoreChannel>) return _refusal(channel);
    if (channel.value.latest?.releaseId == source.releaseId) {
      return const StoreUpToDate();
    }
    return _withPack(
      channel.value,
      (input) => workspace
          .updateFromRelease(skillId: skillId, source: input)
          .completed,
    );
  }

  Future<StoreOperationResult<T>> _withPack<T>(
    StoreChannel channel,
    Future<WorkspaceCompletion<T>> Function(SkillSourceInput) use,
  ) async {
    final latest = channel.latest;
    if (latest == null) return const StoreRefused(StoreRefusal.notFound);
    if (latest.state == StoreReleaseState.withdrawn) {
      return const StoreRefused(StoreRefusal.withdrawn);
    }
    if (latest.manifest.needsNewerApp(await appVersion())) {
      return const StoreRefused(StoreRefusal.needsNewerApp);
    }
    final pro = channel.tier == StoreTier.pro;
    final account = accountId();
    if (pro && account == null) {
      return const StoreRefused(StoreRefusal.signInRequired);
    }
    if (pro && !entitlements().contains('pro')) {
      return const StoreRefused(StoreRefusal.entitlementRequired);
    }
    final full = await api.readRelease(channel.channelId, latest.releaseId);
    if (full is! CloudApiSuccess<StoreRelease>) return _refusal(full);
    final release = full.value;
    if (release.summary.state == StoreReleaseState.withdrawn) {
      return const StoreRefused(StoreRefusal.withdrawn);
    }
    Directory? operation;
    try {
      operation = await (await prepareDownloads()).createTemp('release-');
      final packPath = p.join(operation.path, 'release.pack');
      if (pro && accountId() != account) {
        return const StoreRefused(StoreRefusal.signInRequired);
      }
      final download = await (pro ? authenticatedApi(account!) : api)
          .downloadReleasePack(
            channel: channel,
            release: release,
            path: packPath,
            sendSession: pro,
          );
      if (download is! CloudApiSuccess<String>) return _refusal(download);
      if (pro && accountId() != account) {
        return const StoreRefused(StoreRefusal.signInRequired);
      }
      final title = storeListingText(channel.listing, locale())?.title.trim();
      final label =
          title == null ||
              title.isEmpty ||
              RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(title)
          ? channel.slug
          : title;
      return StoreWorkspaceResult(
        await use(
          SkillSourceInput.cloudRelease(
            source: (
              origin: origin.toString(),
              channelId: channel.channelId,
              releaseId: release.summary.releaseId,
              slug: channel.slug,
              displayLabel: label,
            ),
            packPath: packPath,
            revision: release.summary.commit,
          ),
        ),
      );
    } on FileSystemException {
      return const StoreRefused(
        StoreRefusal.unavailable,
        failure: StoreTransferFailure.localIo,
      );
    } finally {
      if (operation != null) {
        try {
          await operation.delete(recursive: true);
        } on FileSystemException {
          // The next launch sweeps abandoned operation directories.
        }
      }
    }
  }

  StoreRefused<T> _refusal<T>(CloudApiResult<Object> result) =>
      switch (result) {
        ApiSignInRequired() => const StoreRefused(StoreRefusal.signInRequired),
        ApiEntitlementRequired() => const StoreRefused(
          StoreRefusal.entitlementRequired,
        ),
        ApiNotFound() => const StoreRefused(StoreRefusal.notFound),
        ApiReleaseWithdrawn() => const StoreRefused(StoreRefusal.withdrawn),
        ApiDigestMismatch() => const StoreRefused(
          StoreRefusal.unavailable,
          failure: StoreTransferFailure.digest,
        ),
        ApiPackTooLarge() => const StoreRefused(
          StoreRefusal.unavailable,
          failure: StoreTransferFailure.tooLarge,
        ),
        ApiUnavailable(:final code) => StoreRefused(
          StoreRefusal.unavailable,
          failure: switch (code) {
            CloudFailureCode.network => StoreTransferFailure.network,
            CloudFailureCode.server => StoreTransferFailure.server,
            CloudFailureCode.protocol => StoreTransferFailure.protocol,
          },
        ),
        _ => const StoreRefused(
          StoreRefusal.unavailable,
          failure: StoreTransferFailure.protocol,
        ),
      };
}
