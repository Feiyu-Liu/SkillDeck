part of 'revision_preparation_service.dart';

/// Materializes the verified tree in memory, so only normal Workspace history
/// is written and install takeover can retain the tree without owning disk state.
Future<SourceAcquisitionResult<AcquiredSource>> acquireReleasePack(
  CloudReleaseSourceDescriptor source,
  ReleasePack pack,
  CancellationToken token, {
  required WorkspaceLayout layout,
  required RevisionWorkerRuntime revisions,
}) async {
  SourceAcquisitionFailure<AcquiredSource> fail(
    SourceAcquisitionFailureCode code, [
    String? reason,
  ]) => SourceAcquisitionFailure(
    code: token.isCancelled
        ? SourceAcquisitionFailureCode.operationCancelled
        : code,
    context: {if (reason != null && !token.isCancelled) 'reason': reason},
  );

  try {
    if (!path.isAbsolute(pack.packPath) ||
        pack.packPath.contains('\u0000') ||
        await FileSystemEntity.type(pack.packPath) !=
            FileSystemEntityType.file) {
      return fail(SourceAcquisitionFailureCode.ioFailure, 'packUnreadable');
    }
    if (token.isCancelled) {
      return fail(SourceAcquisitionFailureCode.operationCancelled);
    }

    final stagingRoot = Directory(layout.revisionStoresRoot);
    await stagingRoot.create(recursive: true);
    final work = await stagingRoot.createTemp(
      WorkspaceLayout.revisionPackTemporaryPrefix,
    );
    try {
      final store = path.join(work.path, 'release.git');
      final objects = path.join(work.path, 'objects');
      await revisions.createStore(store);
      await Directory(path.join(objects, 'pack')).create(recursive: true);
      final revision = RevisionObjectId(pack.revision.value);
      final staged = await revisions.stageRevisionPack(
        repositoryPath: store,
        stagingObjectsPath: objects,
        packPath: pack.packPath,
        revisions: [revision],
      );
      final name = staged.packName;
      if (name == null) {
        return switch (staged.failure) {
          RevisionPackStageFailure.malformed => fail(
            SourceAcquisitionFailureCode.archiveInvalid,
            'packMalformed',
          ),
          RevisionPackStageFailure.incomplete || null => fail(
            SourceAcquisitionFailureCode.sourceUnavailable,
            'packIncomplete',
          ),
          RevisionPackStageFailure.unreadable => fail(
            SourceAcquisitionFailureCode.ioFailure,
            'packUnreadable',
          ),
        };
      }
      _throwIfCancelled(token);
      for (final extension in ['pack', 'idx']) {
        final filename = 'pack-$name.$extension';
        await File(
          path.join(objects, 'pack', filename),
        ).rename(path.join(store, 'objects', 'pack', filename));
      }
      final tree = await revisions.readTree(store, revision);
      final frontmatter = _frontmatter(tree);
      if (frontmatter == null || !_isCanonicalSkillTree(tree, token)) {
        return fail(SourceAcquisitionFailureCode.invalidSkill);
      }
      final slotKey = deriveSlotKeyValue(frontmatter.declaredName).value;
      if (slotKey == null) {
        return fail(SourceAcquisitionFailureCode.unsupportedSkillName);
      }
      return SourceAcquisitionSuccess(
        value: AcquiredSource(
          canonicalSource: source,
          skills: [
            AcquiredSourceSkill(
              provenance: source,
              declaredName: frontmatter.declaredName,
              description: frontmatter.description,
              slotKey: slotKey,
              skillPath: '',
              frontmatter: frontmatter.values,
              tree: tree,
            ),
          ],
        ),
      );
    } finally {
      await work.delete(recursive: true);
    }
  } on ManagedRemoteStoreCancelled {
    return fail(SourceAcquisitionFailureCode.operationCancelled);
  } on FileSystemException {
    return fail(SourceAcquisitionFailureCode.ioFailure);
  } on RevisionEngineException catch (error) {
    return fail(
      error.code == RevisionEngineFailureCode.verificationFailed
          ? SourceAcquisitionFailureCode.invalidSkill
          : SourceAcquisitionFailureCode.ioFailure,
    );
  }
}
