import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';
import 'package:skills_workspace/src/infrastructure/workspace_layout.dart';
import 'package:test/test.dart';

import '../support/drift_facade_fixture.dart';
import '../support/operations/remote_apply_test_support.dart';
import '../support/remote_revision_pack_fixture.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late DriftFacadeFixture fixture;
  late RemoteRevisionPackFixture donor;
  late SkillsRepository repository;
  late WorkspaceLayout layout;
  late ReleasePack basePack;

  CloudReleaseSourceDescriptor source(
    String release, {
    String channel = 'ch_example',
    String label = 'Example',
    String slug = 'example-skill',
  }) => CloudReleaseSourceDescriptor(
    origin: 'http://localhost:8787',
    channelId: channel,
    releaseId: release,
    slug: slug,
    displayLabel: label,
  );

  test('validates the Store provenance origin', () {
    CloudReleaseSourceDescriptor descriptor(String origin) =>
        CloudReleaseSourceDescriptor(
          origin: origin,
          channelId: 'ch',
          releaseId: 'rel',
          slug: 'example',
          displayLabel: 'Example',
        );
    for (final origin in [
      'https://example.com',
      'http://localhost:8787',
      'http://127.0.0.1:8787',
      'http://[::1]:8787',
    ]) {
      expect(descriptor(origin).origin, origin);
    }
    for (final origin in [
      'http://example.com',
      'http://localhost.evil.com',
      'http://10.0.0.1',
      'https://@host',
      'https://user@host',
      'http://@localhost:8787',
      'https://host/',
      'https://host/path',
      'https://host?',
      'https://host#',
    ]) {
      expect(() => descriptor(origin), throwsArgumentError, reason: origin);
    }
  });

  SkillsRepository receiver(WorkspaceLayout receiverLayout) {
    final result = createSkillsRepository(
      SkillsRepositoryConfiguration(
        rootPath: receiverLayout.rootPath,
        agentHomePath: fixture.agentHomePath,
      ),
    );
    addTearDown(() async {
      if (result.isOpen) await driftSuccess(result.close());
    });
    return result;
  }

  Iterable<Directory> temporaryPacks() {
    final root = Directory(layout.revisionStoresRoot);
    if (!root.existsSync()) return const [];
    return root.listSync().whereType<Directory>().where(
      (entry) => path
          .basename(entry.path)
          .startsWith(WorkspaceLayout.revisionPackTemporaryPrefix),
    );
  }

  setUp(() async {
    fixture = await DriftFacadeFixture.create(activate: false);
    donor = await RemoteRevisionPackFixture.create(fixture);
    basePack = ReleasePack(
      packPath: path.join(fixture.exportDirectory, 'base.pack'),
      revision: donor.base.effective,
    );
    layout = WorkspaceLayout(path.join(fixture.temporaryRoot.path, 'receiver'));
    repository = receiver(layout);
    await driftSuccess(repository.open());
    addTearDown(() => expect(temporaryPacks(), isEmpty));
  });

  SkillsOperation<InstallAttempt> install({
    SourceDescriptor? provenance,
    ReleasePack? pack,
  }) => repository.install(
    InstallRequest(
      source: provenance ?? source('rel_1'),
      releasePack: pack ?? basePack,
      activationSelection: const ActivationSelection.none(),
    ),
  );

  Future<ManagedSkillId> installed() async {
    expect(await driftSuccess(install()), isA<InstallCompleted>());
    return repository.snapshot.managedSkills.single.id;
  }

  Future<ReleasePack> release(Map<String, String> files) async {
    final incoming = await donor.incoming(files: files);
    return ReleasePack(
      packPath: incoming.packPath,
      revision: incoming.revision,
    );
  }

  SkillsOperation<MutationReport> update(
    ManagedSkillId id,
    ReleasePack pack, {
    CloudReleaseSourceDescriptor? descriptor,
  }) => repository.updateFromRelease(
    managedSkillId: id,
    source: descriptor ?? source('rel_2'),
    releasePack: pack,
  );

  Future<RevisionSelection> selection(ManagedSkillId id) async =>
      (await driftSuccess(
        repository.inspectRevisionSelections(
          InspectRevisionSelectionsRequest(managedSkillIds: {id}),
        ),
      )).selections[id]!;

  File installedFile(String relativePath) => File(
    path.join(
      layout.repositoryCopiesRoot,
      DriftFacadeFixture.skillName,
      relativePath,
    ),
  );

  Future<String> editNotes(ManagedSkillId id) async {
    final draft = await driftSuccess(
      repository.ensureDraft(EnsureDraftRequest(managedSkillId: id)),
    );
    await fixture.changeNotes(draft.path, 'My local notes\n');
    return draft.path;
  }

  test(
    'installs only the verified tree and syncs its provenance to a new Workspace',
    () async {
      final pack = await release({'notes.md': 'Release notes\n'});
      expect(await driftSuccess(install(pack: pack)), isA<InstallCompleted>());
      final skill = repository.snapshot.managedSkills.single;
      expect(skill.source, source('rel_1'));
      expect(await installedFile('notes.md').readAsString(), 'Release notes\n');
      final heads = await selection(skill.id);
      expect(heads.upstream, heads.effective);
      expect(heads.upstream, isNot(pack.revision));
      final packed = path.join(fixture.exportDirectory, 'sync.pack');
      final exported = await driftSuccess(
        repository.exportRevisionPack(
          ExportRevisionPackRequest(
            managedSkillId: skill.id,
            destinationPath: packed,
          ),
        ),
      );
      final second = receiver(
        WorkspaceLayout(path.join(fixture.temporaryRoot.path, 'device-b')),
      );
      await driftSuccess(second.open());
      expect(
        await driftSuccess(
          second.applyRemoteState(
            RemoteSkillInstall(
              source: skill.source,
              packPath: packed,
              effective: exported.effective,
              upstream: exported.upstream,
            ),
          ),
        ),
        isA<RemoteApplyInstalled>(),
      );
      expect(second.snapshot.managedSkills.single.source, source('rel_1'));
      expect(temporaryPacks(), isEmpty);
    },
  );

  test(
    'refuses malformed, incomplete, missing and unreadable pack inputs',
    () async {
      final malformed = await File(
        path.join(fixture.exportDirectory, 'bad.pack'),
      ).writeAsString('not a pack');
      final partial = await donor.incoming(
        files: {'notes.md': 'Incomplete\n'},
        omitParentClosure: true,
      );
      for (final (pack, code, reason) in [
        (
          ReleasePack(packPath: malformed.path, revision: basePack.revision),
          SkillsErrorCode.archiveInvalid,
          'packMalformed',
        ),
        (
          ReleasePack(packPath: partial.packPath, revision: partial.revision),
          SkillsErrorCode.revisionStoreCorrupt,
          'packIncomplete',
        ),
        (
          ReleasePack(
            packPath: basePack.packPath,
            revision: RevisionId('f' * 40),
          ),
          SkillsErrorCode.revisionStoreCorrupt,
          'packIncomplete',
        ),
        (
          ReleasePack(packPath: 'base.pack', revision: basePack.revision),
          SkillsErrorCode.ioFailure,
          'packUnreadable',
        ),
      ]) {
        await driftFailure(install(pack: pack), code, reason: reason);
        expect(repository.snapshot.managedSkills, isEmpty);
        expect(temporaryPacks(), isEmpty);
      }
    },
  );

  test(
    'requires a release pack and refuses source selection options',
    () async {
      for (final request in [
        InstallRequest(source: source('rel_1')),
        InstallRequest(
          source: source('rel_1'),
          releasePack: basePack,
          fullDepth: false,
        ),
        InstallRequest(
          source: source('rel_1'),
          releasePack: basePack,
          includeInternal: false,
        ),
        InstallRequest(
          source: source('rel_1'),
          releasePack: basePack,
          selectedSkillNames: {DriftFacadeFixture.skillName},
        ),
        InstallRequest(
          source: LocalSourceDescriptor(locator: fixture.sourcePath),
          releasePack: basePack,
        ),
      ]) {
        await driftFailure(
          repository.install(request),
          SkillsErrorCode.updateUnsupported,
        );
        expect(temporaryPacks(), isEmpty);
      }
    },
  );

  test('obeys the ordinary occupied Skill Slot rule', () async {
    final id = await installed();
    await driftFailure(
      install(provenance: source('rel_1', channel: 'other')),
      SkillsErrorCode.sourceReplacementRequired,
    );
    expect(repository.snapshot.managedSkills.single.id, id);
  });

  test(
    'reopen sweeps a verified pack interrupted before Install commits',
    () async {
      final before = repository.snapshot.revision;
      await driftSuccess(repository.close());
      await crashRemoteApply(
        [layout.rootPath, basePack.packPath, basePack.revision.value],
        committed: false,
        script: 'test/support/operations/release_install_crash_helper.dart',
      );
      expect(temporaryPacks(), hasLength(1));
      repository = receiver(layout);
      await driftSuccess(repository.open());
      expect(repository.snapshot.revision, before);
      expect(repository.snapshot.managedSkills, isEmpty);
      expect(temporaryPacks(), isEmpty);
      await installed();
    },
  );

  test(
    'checks report unsupported and direct Update cannot acquire the source',
    () async {
      final id = await installed();
      final checks = await driftSuccess(
        repository.checkUpdates(CheckUpdatesRequest()),
      );
      expect(checks.single.managedSkillId, id);
      expect(checks.single.status, UpdateStatus.updateUnsupported);
      await driftFailure(
        repository.update(UpdateRequest(managedSkillIds: {id})),
        SkillsErrorCode.updateUnsupported,
      );
      await driftFailure(
        repository.inspectSource(InspectSourceRequest(source: source('rel_1'))),
        SkillsErrorCode.updateUnsupported,
      );
    },
  );

  test(
    'updates to the release tree through ordinary revision selection',
    () async {
      final id = await installed();
      final before = await selection(id);
      final pack = await release({'notes.md': 'Upstream notes\n'});
      final updated = await driftSuccess(update(id, pack));
      expect(updated.affectedSkillIds, {id});
      expect(repository.snapshot.managedSkills.single.source, source('rel_2'));
      final after = await selection(id);
      expect(after.sourceEpoch, before.sourceEpoch);
      expect(after.upstream, isNot(anyOf(before.upstream, pack.revision)));
      expect(
        await installedFile('notes.md').readAsString(),
        'Upstream notes\n',
      );
    },
  );

  test(
    'keeps Local Customization when the release changes another file',
    () async {
      final id = await installed();
      await editNotes(id);
      await driftSuccess(
        repository.publishDraft(PublishDraftRequest(managedSkillId: id)),
      );
      await driftSuccess(
        update(id, await release({'upstream.txt': 'New file\n'})),
      );
      expect(repository.snapshot.managedSkills.single.source, source('rel_2'));
      expect(
        await installedFile('notes.md').readAsString(),
        'My local notes\n',
      );
      expect(await installedFile('upstream.txt').readAsString(), 'New file\n');
    },
  );

  test(
    'conflict keeps current provenance until the candidate is published after reopen',
    () async {
      final id = await installed();
      await editNotes(id);
      await driftSuccess(
        repository.publishDraft(PublishDraftRequest(managedSkillId: id)),
      );
      final before = await selection(id);
      await driftSuccess(
        update(id, await release({'notes.md': 'Upstream notes\n'})),
      );
      expect(repository.snapshot.managedSkills.single.source, source('rel_1'));
      expect((await selection(id)).upstream, before.upstream);
      await driftSuccess(repository.close());
      repository = receiver(layout);
      await driftSuccess(repository.open());
      final inspected = await driftSuccess(
        repository.inspectUpdateCandidate(
          InspectUpdateCandidateRequest(managedSkillId: id),
        ),
      );
      expect(inspected!.status, UpdateCandidateStatus.conflicted);
      expect(inspected.conflicts.single.path, 'notes.md');
      final draft = await driftSuccess(
        repository.inspectDraft(InspectDraftRequest(managedSkillId: id)),
      );
      await fixture.changeNotes(draft!.path, 'Resolved notes\n');
      await driftSuccess(
        repository.resolveUpdateConflict(
          ResolveUpdateConflictRequest(
            managedSkillId: id,
            path: 'notes.md',
            resolutionState: UpdateConflictResolutionState.resolved,
          ),
        ),
      );
      await driftSuccess(
        repository.publishUpdateCandidate(
          PublishUpdateCandidateRequest(managedSkillId: id),
        ),
      );
      expect(repository.snapshot.managedSkills.single.source, source('rel_2'));
      expect((await selection(id)).upstream, isNot(before.upstream));
      expect(
        await installedFile('notes.md').readAsString(),
        'Resolved notes\n',
      );
    },
  );

  test('refuses a Dirty Draft even when the pack cannot be read', () async {
    final id = await installed();
    await editNotes(id);
    await driftFailure(
      update(
        id,
        ReleasePack(packPath: 'missing.pack', revision: basePack.revision),
      ),
      SkillsErrorCode.dirtyDraftResolutionRequired,
    );
    expect(repository.snapshot.managedSkills.single.source, source('rel_1'));
  });

  test(
    'equal content advances only releaseId and a retry is unchanged',
    () async {
      final id = await installed();
      final before = await selection(id);
      final equal = await release({});
      final next = source(
        'rel_2',
        label: 'Changed title',
        slug: 'changed-slug',
      );
      final outcome = await update(id, equal, descriptor: next).completed;
      expect(
        outcome,
        isA<SkillsSuccess<MutationReport>>().having(
          (result) => result.changed,
          'changed',
          isTrue,
        ),
      );
      expect(repository.snapshot.managedSkills.single.source, source('rel_2'));
      final after = await selection(id);
      expect(after.upstream, before.upstream);
      expect(after.effective, before.effective);
      expect(after.sourceEpoch, before.sourceEpoch);
      final retried = await update(id, equal, descriptor: next).completed;
      expect(
        retried,
        isA<SkillsSuccess<MutationReport>>().having(
          (result) => result.changed,
          'changed',
          isFalse,
        ),
      );
    },
  );

  test(
    'refuses a different channel, a different source type and an invalid update pack',
    () async {
      final id = await installed();
      await driftFailure(
        update(id, basePack, descriptor: source('rel_2', channel: 'other')),
        SkillsErrorCode.updateUnsupported,
      );
      await driftFailure(
        fixture.repository.updateFromRelease(
          managedSkillId: fixture.managedSkillId,
          source: source('rel_2'),
          releasePack: basePack,
        ),
        SkillsErrorCode.updateUnsupported,
      );
      await driftFailure(
        update(
          id,
          ReleasePack(
            packPath: basePack.packPath,
            revision: RevisionId('f' * 40),
          ),
        ),
        SkillsErrorCode.revisionStoreCorrupt,
        reason: 'packIncomplete',
      );
      expect(repository.snapshot.managedSkills.single.source, source('rel_1'));
    },
  );
}
