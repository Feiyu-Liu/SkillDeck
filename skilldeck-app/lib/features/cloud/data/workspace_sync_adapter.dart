import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skills_cloud/skills_cloud.dart' as cloud;
import 'package:skills_manager/features/cloud/data/cloud_device_identity.dart';
import 'package:skills_manager/features/skills/data/repositories/skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/models/activation_location_group.dart'
    show universalAgentId;
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/models/workspace_review.dart';
import 'package:skills_manager/features/skills/models/workspace_sync.dart';

/// A failed read is distinct from an absent Skill or an empty change set.
final class WorkspaceSyncReadFailure implements Exception {
  const WorkspaceSyncReadFailure(this.code);

  final cloud.WorkspaceFailureCode code;

  @override
  String toString() => 'Workspace sync read failed: ${code.name}';
}

final class WorkspaceSyncAdapter
    implements cloud.SyncWorkspace, cloud.ActivationSyncWorkspace {
  WorkspaceSyncAdapter({
    required SkillsWorkspaceRepository repository,
    required String deviceLabel,
    required CloudDeviceIdentity deviceIdentity,
    void Function(String skillId, bool applying)? onApplying,
    this.onReceived,
    this.activationMethod,
    this.agentMembers,
    String Function(String)? locationKey,
  }) : _repository = repository,
       _deviceLabel = deviceLabel,
       _deviceIdentity = deviceIdentity,
       _onApplying = onApplying,
       _locationKey =
           locationKey ??
           (Platform.isWindows
               ? p.windows.canonicalize
               : (location) => location);

  final SkillsWorkspaceRepository _repository;
  final void Function(String skillId)? onReceived;
  final WorkspaceActivationMethod Function()? activationMethod;
  final Set<String> Function(List<WorkspaceAgentInfo>)? agentMembers;
  final String _deviceLabel;
  final CloudDeviceIdentity _deviceIdentity;
  final String Function(String) _locationKey;
  final void Function(String skillId, bool applying)? _onApplying;
  Future<List<WorkspaceAgentInfo>>? _agentsForPass;
  Future<List<WorkspaceActivationTarget>>? _targetsForPass;
  bool _inActivationPass = false;

  Future<T> withActivationPass<T>(Future<T> Function() work) async {
    if (_inActivationPass) throw StateError('activation_pass_reentered');
    _inActivationPass = true;
    try {
      return await work();
    } finally {
      _agentsForPass = null;
      _targetsForPass = null;
      _inActivationPass = false;
    }
  }

  Future<List<WorkspaceAgentInfo>> _inspectAgents() async =>
      _read(await _repository.inspectAgents().completed);

  Future<List<WorkspaceActivationTarget>> _inspectTargets() async => _read(
    await _repository
        .inspectActivationTargets(scope: WorkspaceScope.global)
        .completed,
  );

  @override
  String? slotKeyForName(String declaredName) =>
      _repository.deriveSlotKey(declaredName);

  @override
  Future<List<cloud.WorkspaceSkill>> listSkills() => _inspect(null);

  @override
  Future<cloud.WorkspaceSkill?> inspectRevisionSelections(
    String managedSkillId,
  ) async => (await _inspect(WorkspaceSkillId(managedSkillId))).firstOrNull;

  Future<List<cloud.WorkspaceSkill>> _inspect(WorkspaceSkillId? skillId) async {
    var snapshot = _repository.current ?? await _refresh();
    // Heads and provenance must describe the same Workspace commit.
    for (var attempt = 0; attempt < 2; attempt++) {
      final ids = skillId == null
          ? {for (final item in snapshot.skills) item.id}
          : {skillId};
      final selection = _read(
        await _repository.inspectRevisionSelections(ids).completed,
      );
      if (selection.revision == snapshot.revision) {
        return [
          for (final entry in selection.heads.entries)
            if (snapshot.findSkillById(entry.key) case final skill?)
              _skill(skill, entry.value),
        ];
      }
      snapshot = _repository.current ?? snapshot;
      if (snapshot.revision != selection.revision) snapshot = await _refresh();
    }
    throw const WorkspaceSyncReadFailure(
      cloud.WorkspaceFailureCode.staleSnapshot,
    );
  }

  Future<SkillsWorkspaceSnapshot> _refresh() async =>
      _read(await _repository.refresh());

  @override
  Future<List<cloud.WorkspaceActivationGroup>> activationGroups(
    String skillId,
  ) async {
    final catalog = await (_inActivationPass
        ? (_agentsForPass ??= _inspectAgents())
        : _inspectAgents());
    final members =
        agentMembers?.call(catalog) ??
        {
          for (final agent in catalog)
            if (agent.detectedGlobally) agent.id,
        };
    final available = {
      for (final agent in catalog)
        if (agent.isBuiltIn &&
            agent.detectedGlobally &&
            agent.id != 'universal' &&
            members.contains(agent.id))
          agent.id: agent.displayName,
    };
    final targets = await (_inActivationPass
        ? (_targetsForPass ??= _inspectTargets())
        : _inspectTargets());
    final snapshot = _repository.current ?? await _refresh();
    final skill = snapshot.findSkillById(WorkspaceSkillId(skillId));
    if (skill == null) return [];
    final active = {
      for (final activation in skill.activations)
        if (activation.scope == WorkspaceScope.global)
          _locationKey(activation.location): activation.location,
    };
    final groups = <String, ({String location, Map<String, String> agents})>{};
    Map<String, String> agentsAt(String location) {
      final key = _locationKey(location);
      return groups
          .putIfAbsent(
            key,
            () => (location: active[key] ?? location, agents: {}),
          )
          .agents;
    }

    for (final target in targets) {
      final name = available[target.agentId];
      if (name != null &&
          target.scope == WorkspaceScope.global &&
          target.location.isNotEmpty) {
        agentsAt(target.location)[target.agentId] = name;
      }
    }
    // The Universal convention is a shared folder rather than an installed
    // Agent. It syncs under its own key, so a device where none of its member
    // Agents is detected still follows, and publishes, that folder's choice.
    for (final target in targets) {
      if (target.agentId == universalAgentId &&
          target.scope == WorkspaceScope.global &&
          target.location.isNotEmpty) {
        agentsAt(target.location)[universalAgentId] = target.displayName;
      }
    }
    return [
      for (final entry in groups.entries)
        cloud.WorkspaceActivationGroup(
          entry.value.location,
          entry.value.agents,
          active.containsKey(entry.key),
        ),
    ];
  }

  @override
  Future<cloud.ActivationApplyResult> applyActivation(
    String skillId,
    cloud.WorkspaceActivationGroup group,
    bool enabled,
  ) async {
    final ids = {WorkspaceSkillId(skillId)};
    if (!enabled) {
      final result = await _repository
          .deactivate(skillIds: ids, locations: {group.location})
          .completed;
      return result is WorkspaceCompleted
          ? cloud.ActivationApplyResult.applied
          : cloud.ActivationApplyResult.retry;
    }
    var agentIds = {
      for (final id in group.agents.keys)
        if (id != universalAgentId) id,
    };
    if (agentIds.isEmpty) {
      // Only the Universal key: activate through one real Agent that reaches
      // the folder, as the App does for an undetected location.
      final targets = await (_inActivationPass
          ? (_targetsForPass ??= _inspectTargets())
          : _inspectTargets());
      final groupKey = _locationKey(group.location);
      final reaching = [
        for (final target in targets)
          if (target.scope == WorkspaceScope.global &&
              _locationKey(target.location) == groupKey &&
              target.agentId != universalAgentId)
            target.agentId,
      ]..sort();
      if (reaching.isEmpty) return cloud.ActivationApplyResult.retry;
      agentIds = {reaching.first};
    }
    final result = await _repository
        .activate(
          skillIds: ids,
          scope: WorkspaceScope.global,
          agentIds: agentIds,
          activationMethod:
              activationMethod?.call() ?? WorkspaceActivationMethod.automatic,
        )
        .completed;
    return switch (result) {
      WorkspaceCompleted(value: WorkspaceActivationCompleted()) =>
        cloud.ActivationApplyResult.applied,
      WorkspaceCompleted(value: WorkspaceActivationTakeoverRequired()) =>
        cloud.ActivationApplyResult.occupied,
      _ => cloud.ActivationApplyResult.retry,
    };
  }

  @override
  Future<cloud.WorkspaceMetadataSnapshot> inspectMetadata() async {
    final snapshot = _repository.current ?? await _refresh();
    return cloud.WorkspaceMetadataSnapshot(
      revision: snapshot.revision.toString(),
      skills: {
        for (final skill in snapshot.skills)
          skill.id.value: cloud.WorkspaceSkillMetadata(
            favorite: skill.isFavorite,
            note: skill.note,
            tagIds: skill.personalTagIds,
          ),
      },
      tags: {
        for (final tag in snapshot.personalTags)
          tag.id: cloud.WorkspaceTag(
            id: tag.id,
            name: tag.name,
            normalizedName: tag.normalizedName,
            color: tag.color,
          ),
      },
    );
  }

  @override
  String tagClientKey(String localTagId) =>
      _deviceIdentity.tagCreationKey(localTagId);

  @override
  Future<cloud.WorkspaceApply> applyMetadata({
    required String managedSkillId,
    required String expectedRevision,
    required bool favorite,
    required String? note,
    required Set<String> tagIds,
  }) async {
    final id = WorkspaceSkillId(managedSkillId);
    final selection = await _repository.inspectRevisionSelections({
      id,
    }).completed;
    final WorkspaceRevisionSelections current;
    try {
      current = _read(selection);
    } on WorkspaceSyncReadFailure catch (error) {
      return cloud.WorkspaceApplyFailed(error.code);
    }
    if (current.revision.toString() != expectedRevision) {
      return const cloud.WorkspaceApplyFailed(
        cloud.WorkspaceFailureCode.staleSnapshot,
      );
    }
    final head = current.heads[id];
    if (head == null) {
      return const cloud.WorkspaceApplyFailed(
        cloud.WorkspaceFailureCode.skillNotFound,
      );
    }
    return _apply(
      () => WorkspaceRemoteMetadata(
        skillId: id,
        expectedRevision: current.revision,
        expectedEffective: head.effective,
        favorite: favorite,
        note: note,
        tagIds: tagIds,
      ),
      managedSkillId: managedSkillId,
    );
  }

  @override
  Future<cloud.WorkspaceTagApply> ensureTag({
    required String expectedRevision,
    required String name,
    required String? color,
  }) => _applyTag(
    expectedRevision,
    (revision) => WorkspaceRemoteTagEnsure(revision, name, color),
  );

  @override
  Future<cloud.WorkspaceTagApply> updateTag({
    required String expectedRevision,
    required String localTagId,
    required String name,
    required String? color,
  }) => _applyTag(
    expectedRevision,
    (revision) => WorkspaceRemoteTagUpdate(revision, localTagId, name, color),
  );

  @override
  Future<cloud.WorkspaceTagApply> deleteTag({
    required String expectedRevision,
    required String localTagId,
  }) => _applyTag(
    expectedRevision,
    (revision) => WorkspaceRemoteTagDelete(revision, localTagId),
  );

  @override
  Future<cloud.WorkspaceTagApply> renameTags({
    required String expectedRevision,
    required Map<String, String> names,
  }) => _applyTag(
    expectedRevision,
    (revision) => WorkspaceRemoteTagRenameMany(revision, names),
  );

  Future<cloud.WorkspaceTagApply> _applyTag(
    String expectedRevision,
    WorkspaceRemoteTag Function(int revision) change,
  ) async {
    final revision = int.tryParse(expectedRevision);
    if (revision == null || revision < 0) {
      return const cloud.WorkspaceTagApplyFailed(
        cloud.WorkspaceFailureCode.staleSnapshot,
      );
    }
    return switch (await _repository
        .applyRemoteState(change(revision))
        .completed) {
      WorkspaceCompleted(:final value) => cloud.WorkspaceTagApplied(
        localTagId: value.tagId,
      ),
      WorkspaceFailed(:final failure) => cloud.WorkspaceTagApplyFailed(
        _failureCode(failure),
      ),
      WorkspaceCommittedPending() => const cloud.WorkspaceTagApplyFailed(
        cloud.WorkspaceFailureCode.operationFailed,
      ),
    };
  }

  @override
  Future<cloud.WorkspaceChanges> inspectCommittedChanges(String? cursor) async {
    final since = cursor == null ? 0 : int.tryParse(cursor);
    if (since == null || since < 0) {
      throw const WorkspaceSyncReadFailure(
        cloud.WorkspaceFailureCode.staleSnapshot,
      );
    }
    final changes = _read(
      await _repository.inspectCommittedChanges(since).completed,
    );
    if (changes.resetRequired) {
      final restored = _read(
        await _repository.inspectCommittedChanges(0).completed,
      );
      final snapshot = await _refresh();
      return cloud.WorkspaceChanges(
        skillIds: {
          for (final id in restored.skillIds) id.value,
          for (final skill in snapshot.skills) skill.id.value,
        },
        cursor: restored.revision.toString(),
        vocabularyChanged: true,
      );
    }
    return cloud.WorkspaceChanges(
      skillIds: changes.skillIds.map((id) => id.value),
      cursor: changes.revision.toString(),
      vocabularyChanged: changes.vocabularyChanged,
    );
  }

  @override
  Future<cloud.WorkspaceExport> exportRevisionPack(
    String managedSkillId,
    String destination,
  ) async => switch (await _repository
      .exportRevisionPack(WorkspaceSkillId(managedSkillId), destination)
      .completed) {
    WorkspaceCompleted(:final value) => cloud.WorkspaceExported(
      effective: value.effective,
      upstream: value.upstream,
    ),
    WorkspaceFailed(:final failure) => cloud.WorkspaceExportFailed(
      _failureCode(failure),
    ),
    WorkspaceCommittedPending() => const cloud.WorkspaceExportFailed(
      cloud.WorkspaceFailureCode.operationFailed,
    ),
  };

  @override
  Future<cloud.WorkspaceApply> applyContent({
    required String managedSkillId,
    required String expectedEffective,
    bool stageAsCandidate = false,
    String? expectedSourceEpoch,
    required String effective,
    required String? upstream,
    required String packPath,
    ({cloud.PortableSource source, String expectedReleaseId})? storeRelease,
  }) => _apply(
    () => WorkspaceRemoteContent(
      stageAsCandidate: stageAsCandidate,
      skillId: WorkspaceSkillId(managedSkillId),
      expectedEffective: expectedEffective,
      expectedSourceEpoch: expectedSourceEpoch,
      heads: (effective: effective, upstream: upstream),
      packPath: packPath,
      storeRelease: storeRelease == null
          ? null
          : (
              source: _localSource(storeRelease.source).cloudRelease!,
              expectedReleaseId: storeRelease.expectedReleaseId,
            ),
    ),
    managedSkillId: managedSkillId,
  );

  @override
  Future<cloud.WorkspaceApply> install({
    required String packPath,
    required String effective,
    required String? upstream,
    required cloud.PortableSource source,
  }) => _apply(
    () => WorkspaceRemoteInstall(
      heads: (effective: effective, upstream: upstream),
      packPath: packPath,
      source: _localSource(source),
    ),
  );

  @override
  Future<cloud.WorkspaceApply> remove({
    required String managedSkillId,
    required String expectedEffective,
    String? expectedSourceEpoch,
  }) => _apply(
    () => WorkspaceRemoteRemoval(
      WorkspaceSkillId(managedSkillId),
      expectedEffective,
      expectedSourceEpoch: expectedSourceEpoch,
    ),
    managedSkillId: managedSkillId,
  );

  @override
  Future<cloud.WorkspaceApply> replaceSource({
    required String managedSkillId,
    required String expectedEffective,
    String? expectedSourceEpoch,
    required String packPath,
    required String effective,
    required String? upstream,
    required cloud.PortableSource source,
  }) => _apply(
    () => WorkspaceRemoteSourceReplacement(
      skillId: WorkspaceSkillId(managedSkillId),
      expectedEffective: expectedEffective,
      expectedSourceEpoch: expectedSourceEpoch,
      heads: (effective: effective, upstream: upstream),
      packPath: packPath,
      source: _localSource(source),
    ),
    managedSkillId: managedSkillId,
  );

  Future<cloud.WorkspaceApply> _apply(
    WorkspaceRemoteChange Function() request, {
    String? managedSkillId,
  }) async {
    final WorkspaceRemoteChange change;
    try {
      change = request();
    } on ArgumentError {
      return const cloud.WorkspaceApplyFailed(
        cloud.WorkspaceFailureCode.invalidSkill,
      );
    }
    if (managedSkillId != null) _onApplying?.call(managedSkillId, true);
    try {
      final completion = await _repository.applyRemoteState(change).completed;
      if (completion case WorkspaceCompleted(:final value)) {
        final changed = switch (value.kind) {
          WorkspaceRemoteResultKind.fastForwarded ||
          WorkspaceRemoteResultKind.merged ||
          WorkspaceRemoteResultKind.installed ||
          WorkspaceRemoteResultKind.removed ||
          WorkspaceRemoteResultKind.sourceReplaced ||
          WorkspaceRemoteResultKind.metadataApplied => true,
          _ => false,
        };
        final id = value.skillId?.value ?? managedSkillId;
        if (changed && id != null) onReceived?.call(id);
      }
      return switch (completion) {
        WorkspaceCompleted(:final value) => switch (value.kind) {
          WorkspaceRemoteResultKind.noChange => cloud.WorkspaceNoChange(
            sourceEpoch: value.sourceEpoch,
          ),
          WorkspaceRemoteResultKind.fastForwarded =>
            const cloud.WorkspaceFastForwarded(),
          WorkspaceRemoteResultKind.merged => cloud.WorkspaceMerged(
            value.effective!,
          ),
          WorkspaceRemoteResultKind.conflicted =>
            const cloud.WorkspaceConflicted(),
          WorkspaceRemoteResultKind.draftResolutionRequired =>
            change is WorkspaceRemoteContent
                ? await _contentDraftGuard(change.skillId)
                : const cloud.WorkspaceDraftRequired(),
          WorkspaceRemoteResultKind.slotOccupied => cloud.WorkspaceSlotOccupied(
            value.skillId!.value,
          ),
          WorkspaceRemoteResultKind.installed => cloud.WorkspaceInstalled(
            value.skillId!.value,
            sourceEpoch: value.sourceEpoch,
          ),
          WorkspaceRemoteResultKind.removed => const cloud.WorkspaceRemoved(),
          WorkspaceRemoteResultKind.sourceReplaced =>
            cloud.WorkspaceSourceReplaced(sourceEpoch: value.sourceEpoch),
          WorkspaceRemoteResultKind.metadataApplied =>
            const cloud.WorkspaceNoChange(),
          WorkspaceRemoteResultKind.tagApplied =>
            const cloud.WorkspaceApplyFailed(
              cloud.WorkspaceFailureCode.operationFailed,
            ),
        },
        WorkspaceFailed(:final failure) => cloud.WorkspaceApplyFailed(
          _failureCode(failure),
        ),
        WorkspaceCommittedPending() => const cloud.WorkspaceApplyFailed(
          cloud.WorkspaceFailureCode.operationFailed,
        ),
      };
    } finally {
      if (managedSkillId != null) _onApplying?.call(managedSkillId, false);
    }
  }

  Future<cloud.WorkspaceApply> _contentDraftGuard(
    WorkspaceSkillId skillId,
  ) async {
    final review = await _repository
        .inspectUpdateCandidateResolution(skillId)
        .completed;
    return switch (review) {
      WorkspaceCompleted(:final value)
          when value?.origin == WorkspaceUpdateCandidateOrigin.revisionMerge =>
        const cloud.WorkspaceConflicted(),
      WorkspaceCompleted() => const cloud.WorkspaceDraftRequired(),
      WorkspaceFailed(:final failure) => cloud.WorkspaceApplyFailed(
        _failureCode(failure),
      ),
      WorkspaceCommittedPending() => const cloud.WorkspaceApplyFailed(
        cloud.WorkspaceFailureCode.operationFailed,
      ),
    };
  }

  cloud.WorkspaceSkill _skill(
    WorkspaceSkill skill,
    WorkspaceSelectedRevisions heads,
  ) {
    try {
      return cloud.WorkspaceSkill(
        id: skill.id.value,
        effective: heads.effective,
        upstream: heads.upstream,
        source: _portableSource(skill),
        declaredName: skill.declaredName,
        slotKey: skill.slotKey,
        sourceEpoch: heads.sourceEpoch,
      );
    } on ArgumentError {
      throw const WorkspaceSyncReadFailure(
        cloud.WorkspaceFailureCode.invalidSkill,
      );
    }
  }

  cloud.PortableSource _portableSource(WorkspaceSkill skill) {
    final source = skill.source;
    return switch (source.kind) {
      WorkspaceSourceKind.git when !_localGit(source.locator) =>
        cloud.PortableSource.git(
          locator: source.locator,
          ref: source.ref,
          repositorySubpath: source.repositorySubpath,
          skillPath: source.skillPath,
        ),
      WorkspaceSourceKind.wellKnown => cloud.PortableSource.wellKnown(
        locator: source.locator,
        skillPath: source.skillPath,
      ),
      WorkspaceSourceKind.git ||
      WorkspaceSourceKind.local ||
      WorkspaceSourceKind.adoptedSnapshot => cloud.PortableSource.deviceBound(
        originSourceType: source.kind == WorkspaceSourceKind.adoptedSnapshot
            ? 'adoptedSnapshot'
            : 'local',
        originDeviceLabel: _deviceLabel,
        displayLabel: _deviceBoundDisplayLabel(
          source.locator,
          skill.declaredName,
        ),
        originSourceId: _deviceIdentity.sourceIdFor([
          source.kind.name,
          source.locator,
          source.ref,
          source.repositorySubpath,
          source.skillPath,
          source.adoptedContentHash,
        ]),
      ),
      WorkspaceSourceKind.cloudRelease => _portableRelease(
        source.cloudRelease!,
      ),
      WorkspaceSourceKind.syncedOrigin when source.syncedOrigin != null =>
        cloud.PortableSource.deviceBound(
          originSourceType: source.syncedOrigin!.originKind.name,
          originDeviceLabel: source.syncedOrigin!.deviceLabel,
          displayLabel: source.syncedOrigin!.displayLabel,
          originSourceId: source.syncedOrigin!.sourceId,
        ),
      WorkspaceSourceKind.syncedOrigin => throw ArgumentError(
        'Missing synced origin provenance',
      ),
    };
  }
}

cloud.PortableSource _portableRelease(WorkspaceCloudReleaseSource source) =>
    cloud.PortableSource.cloudRelease(
      origin: source.origin,
      channelId: source.channelId,
      releaseId: source.releaseId,
      slug: source.slug,
      displayLabel: source.displayLabel,
    );

bool _localGit(String locator) =>
    p.posix.isAbsolute(locator) ||
    p.windows.isAbsolute(locator) ||
    Uri.tryParse(locator)?.scheme == 'file';

String _deviceBoundDisplayLabel(String locator, String fallback) {
  final name = Uri.tryParse(locator)?.scheme == 'file'
      ? Uri.parse(locator).pathSegments.lastOrNull ?? ''
      : p.windows.isAbsolute(locator) && !p.posix.isAbsolute(locator)
      ? p.windows.basename(locator)
      : p.posix.basename(locator);
  return name.trim().isEmpty ||
          name.runes.length > 256 ||
          RegExp(r'[/\\:\x00-\x1f\x7f-\x9f]').hasMatch(name)
      ? fallback
      : name;
}

SkillSourceProvenance _localSource(cloud.PortableSource source) {
  final value = source.toJson();
  return switch (value['type']) {
    'git' => SkillSourceProvenance(
      kind: WorkspaceSourceKind.git,
      locator: value['locator'] as String,
      ref: value['ref'] as String?,
      repositorySubpath: value['repositorySubpath'] as String,
      skillPath: value['skillPath'] as String,
    ),
    'wellKnown' => SkillSourceProvenance(
      kind: WorkspaceSourceKind.wellKnown,
      locator: value['locator'] as String,
      skillPath: value['skillPath'] as String,
    ),
    'cloudRelease' => SkillSourceProvenance(
      kind: WorkspaceSourceKind.cloudRelease,
      locator: '',
      cloudRelease: (
        origin: value['origin'] as String,
        channelId: value['channelId'] as String,
        releaseId: value['releaseId'] as String,
        slug: value['slug'] as String,
        displayLabel: value['displayLabel'] as String,
      ),
    ),
    'deviceBound' => SkillSourceProvenance(
      kind: WorkspaceSourceKind.syncedOrigin,
      locator: '',
      syncedOrigin: (
        originKind: source.isAdoptedSnapshot
            ? WorkspaceSourceKind.adoptedSnapshot
            : WorkspaceSourceKind.local,
        deviceLabel: value['originDeviceLabel'] as String,
        displayLabel: value['displayLabel'] as String,
        sourceId: value['originSourceId'] as String?,
      ),
    ),
    _ => throw ArgumentError('Unsupported portable source type'),
  };
}

T _read<T>(WorkspaceCompletion<T> completion) => switch (completion) {
  WorkspaceCompleted(:final value) => value,
  WorkspaceFailed(:final failure) => throw WorkspaceSyncReadFailure(
    _failureCode(failure),
  ),
  WorkspaceCommittedPending() => throw const WorkspaceSyncReadFailure(
    cloud.WorkspaceFailureCode.operationFailed,
  ),
};

cloud.WorkspaceFailureCode _failureCode(WorkspaceFailure failure) => switch ((
  failure.code,
  failure.context['reason'],
)) {
  (WorkspaceErrorCode.skillNotFound, _) =>
    cloud.WorkspaceFailureCode.skillNotFound,
  (WorkspaceErrorCode.staleSnapshot, _) =>
    cloud.WorkspaceFailureCode.staleSnapshot,
  (WorkspaceErrorCode.archiveInvalid, _) ||
  (
    _,
    'packMalformed' || 'packIncomplete',
  ) => cloud.WorkspaceFailureCode.invalidPack,
  (WorkspaceErrorCode.revisionStoreCorrupt, _) =>
    cloud.WorkspaceFailureCode.objectUnavailable,
  (
    WorkspaceErrorCode.invalidSkill || WorkspaceErrorCode.unsupportedSkillName,
    _,
  ) =>
    cloud.WorkspaceFailureCode.invalidSkill,
  (WorkspaceErrorCode.ioFailure, 'destinationUnavailable') =>
    cloud.WorkspaceFailureCode.destinationUnusable,
  (WorkspaceErrorCode.operationCancelled, _) =>
    cloud.WorkspaceFailureCode.cancelled,
  (WorkspaceErrorCode.ioFailure, _) => cloud.WorkspaceFailureCode.ioFailure,
  _ => cloud.WorkspaceFailureCode.operationFailed,
};
