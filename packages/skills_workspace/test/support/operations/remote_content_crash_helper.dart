import 'package:skills_workspace/src/application/backup/control_plane_backup_service.dart';
import 'package:skills_workspace/src/composition/destructive_recovery_maintenance.dart';
import 'package:skills_workspace/src/composition/operation_recovery_backup_maintenance.dart';
import 'package:skills_workspace/src/platform/filesystem/control_plane_backup_durability.dart';
import 'package:skills_workspace/src/application/destructive/destructive_operation_planner.dart';
import 'package:skills_workspace/src/application/destructive/destructive_operation_models.dart';
import 'package:skills_workspace/src/application/operations/operation_models.dart';
import 'package:skills_workspace/src/application/ports/destructive_operation_ports.dart';
import 'package:skills_workspace/src/composition/destructive_recovery_entries.dart';
import 'package:skills_workspace/src/composition/remote_source_replacement_command.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_destructive_planning_state.dart';
import 'dart:io';
import 'package:skills_workspace/src/composition/update_command_handlers.dart';
import 'package:skills_workspace/src/application/update/update_planner.dart';

import 'package:path/path.dart' as path;
import 'package:skills_workspace/skills_workspace.dart';
import 'package:skills_workspace/src/api/composite_command_dispatcher.dart';
import 'package:skills_workspace/src/application/drafts/draft_snapshot_coordinator.dart';
import 'package:skills_workspace/src/application/operations/operation_coordinator.dart';
import 'package:skills_workspace/src/application/operations/operation_plan_assembler.dart';
import 'package:skills_workspace/src/application/revision_store/managed_skill_revision_access_gate.dart';
import 'package:skills_workspace/src/application/runtime/workspace_snapshot_publisher.dart';
import 'package:skills_workspace/src/composition/operation_revision_reference_maintenance.dart';
import 'package:skills_workspace/src/composition/candidate_conflict_commands.dart';
import 'package:skills_workspace/src/composition/remote_content_command.dart';
import 'package:skills_workspace/src/composition/revision_operation_plans.dart';
import 'package:skills_workspace/src/composition/revision_preparation_service.dart';
import 'package:skills_workspace/src/composition/revision_worker_task_executor.dart';
import 'package:skills_workspace/src/infrastructure/activation/activation_target_expectation.dart';
import 'package:skills_workspace/src/infrastructure/activation/file_system_activation_occupancy_probe.dart';
import 'package:skills_workspace/src/infrastructure/activation/file_system_update_slot_migration_inspector.dart';
import 'package:skills_workspace/src/infrastructure/content/direct_revision_content_worker.dart';
import 'package:skills_workspace/src/infrastructure/content/file_system_published_artifact_inspector.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_committed_revision_roots.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_draft_update_state.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_operation_control_plane.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_revision_pointer_reader.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_revision_reference_reconciliation.dart';
import 'package:skills_workspace/src/infrastructure/database/drift_update_draft_inspection.dart';
import 'package:skills_workspace/src/infrastructure/database/workspace_database.dart';
import 'package:skills_workspace/src/infrastructure/database/workspace_snapshot_reader.dart';
import 'package:skills_workspace/src/infrastructure/identity/uuid_workspace_identities.dart';
import 'package:skills_workspace/src/infrastructure/revision_store_update_candidate_content.dart';
import 'package:skills_workspace/src/infrastructure/source/application_source_payload_adapter.dart';
import 'package:skills_workspace/src/infrastructure/workspace_layout.dart';
import 'package:skills_workspace/src/native/revision_worker/revision_worker_runtime.dart';
import 'package:skills_workspace/src/platform/activation/workspace_activation_location_identity.dart';
import 'package:skills_workspace/src/platform/filesystem/durable_workspace_filesystem.dart';
import 'package:skills_workspace/src/platform/filesystem/file_system_published_artifact_metadata_observer.dart';
import 'package:skills_workspace/src/platform/filesystem/posix_filesystem_primitives.dart';
import 'package:skills_workspace/src/platform/filesystem/windows_filesystem_primitives.dart';
import 'package:skills_workspace/src/platform/filesystem/workspace_file_lock.dart';
import 'package:skills_workspace/src/platform/filesystem/workspace_path_identity.dart';
import 'package:skills_workspace/src/platform/operations/filesystem_operation_recovery.dart';
import 'package:skills_workspace/src/platform/operations/operation_recovery_bundle.dart';

Future<void> main(List<String> arguments) async {
  final (workspace, operation, crashPoint, request) = switch (arguments) {
    [
      final workspace,
      'resolve' || 'whole' || 'whole-write-failure',
      final skill,
      final operation,
      final crashPoint,
    ] =>
      (workspace, operation, crashPoint, ManagedSkillId(skill)),
    [
      final workspace,
      'replace',
      final skill,
      final expected,
      final pack,
      final effective,
      final upstream,
      final operation,
      final crashPoint,
    ] =>
      (
        workspace,
        operation,
        crashPoint,
        RemoteSkillSourceReplacement(
          managedSkillId: ManagedSkillId(skill),
          expectedEffective: RevisionId(expected),
          packPath: pack,
          effective: RevisionId(effective),
          upstream: RevisionId(upstream),
          source: SyncedOriginSourceDescriptor(
            originSourceType: SyncedOriginSourceType.local,
            originDeviceLabel: 'Donor Device',
            displayLabel: 'Donor folder',
          ),
        ),
      ),
    [
      final workspace,
      'install',
      final pack,
      final effective,
      final upstream,
      final operation,
      final crashPoint,
    ] =>
      (
        workspace,
        operation,
        crashPoint,
        RemoteSkillInstall(
          packPath: pack,
          effective: RevisionId(effective),
          upstream: RevisionId(upstream),
          source: SyncedOriginSourceDescriptor(
            originSourceType: SyncedOriginSourceType.local,
            originDeviceLabel: 'Donor Device',
            displayLabel: 'Donor folder',
          ),
        ),
      ),
    [
      final workspace,
      final skill,
      final expected,
      final target,
      final operation,
      final crashPoint,
    ] =>
      (
        workspace,
        operation,
        crashPoint,
        RemoteSkillContent(
          managedSkillId: ManagedSkillId(skill),
          expectedEffective: RevisionId(expected),
          effective: RevisionId(target),
          upstream: RevisionId(target),
        ),
      ),
    _ => throw ArgumentError('Unexpected remote apply crash helper arguments.'),
  };
  final layout = WorkspaceLayout(workspace);
  final operationId = OperationId(operation);
  final database = WorkspaceDatabase.forFile(File(layout.databasePath));
  final primitives = Platform.isWindows
      ? const WindowsFilesystemPrimitives()
      : const PosixFilesystemPrimitives();
  final filesystem = PlatformDurableWorkspaceFilesystem.withPrimitives(
    primitives: primitives,
  );
  final runtime = RevisionWorkerRuntime(
    taskExecutor: executeComposedRevisionWorkerTask,
  );
  final snapshots = WorkspaceSnapshotPublisher(
    reader: WorkspaceSnapshotReader(database: database, layout: layout),
  );
  final owner = await WorkspaceFileLock(
    lockPath: layout.runtimeOwnershipLockPath,
    filesystem: filesystem,
  ).acquire();
  await runtime.start();
  try {
    await snapshots.publishInitial(
      await snapshots.readInitial(integrity: WorkspaceIntegrity()),
    );
    final access = ManagedSkillRevisionAccessGate();
    final drafts = DraftSnapshotCoordinator(
      filesystem: runtime,
      content: runtime,
    );
    final pointers = DriftRevisionPointerReader(database);
    final states = DriftDraftUpdateState(
      database: database,
      draftInspection: DriftUpdateDraftInspection(
        database: database,
        layout: layout,
        accessGate: access,
        storePath: layout.revisionStorePath,
        revisions: runtime,
        snapshots: drafts,
      ),
      candidateContent: RevisionStoreUpdateCandidateContent(
        accessGate: access,
        storePath: layout.revisionStorePath,
        pointers: pointers,
        revisionEngine: runtime,
      ),
    );
    final registry = OperationRecoverySpecRegistry();
    final publishedTarget = await filesystem.resolveMutationPath(
      switch (request) {
        final ManagedSkillId id =>
          arguments[1] == 'resolve'
              ? layout.draftPath(id)
              : layout.repositoryCopyPath(
                  snapshots.current.findSkill(id)!.slotKey,
                ),
        RemoteSkillContent(:final managedSkillId) => path.join(
          layout.revisionStorePath(managedSkillId),
          'objects',
        ),
        RemoteSkillInstall() ||
        RemoteSkillSourceReplacement() => layout.revisionStoresRoot,
        _ => throw UnsupportedError('Expected a revision pack request'),
      },
    );
    final recovery = FilesystemOperationRecovery(
      destructiveMaintenance: WorkspaceDestructiveRecoveryMaintenance(
        accessGate: access,
      ),
      backupMaintenance: WorkspaceOperationRecoveryBackupMaintenance(
        database: database,
        backups: ControlPlaneBackupService(
          database: database,
          durability: PlatformControlPlaneBackupDurability(filesystem),
          paths: ControlPlaneBackupPaths(
            workspaceRoot: layout.rootPath,
            primaryDatabasePath: layout.databasePath,
            backupRoot: layout.controlPlaneBackupsRoot,
            eligibilityPath: layout.backupEligibilityPath,
          ),
        ),
      ),
      layout: layout,
      filesystem: filesystem,
      registry: registry,
      draftSnapshots: runtime,
      manifestWorker: runtime,
      onMutationBarrier: (barrier, targetPath) {
        if (crashPoint == 'beforeCommit' &&
            barrier == DurablePathMutationBarrier.afterCandidatePublished &&
            (request is ManagedSkillId
                ? path.equals(publishedTarget, targetPath)
                : path.isWithin(publishedTarget, targetPath))) {
          if (arguments[1] == 'whole-write-failure') {
            throw const FileSystemException('injected write failure');
          }
          exit(71);
        }
      },
    );
    final operations = OperationCoordinator(
      writerLock: WorkspaceFileLock(
        lockPath: layout.operationWriterLockPath,
        filesystem: filesystem,
      ),
      controlPlane: DriftOperationControlPlane(database: database),
      recovery: recovery,
      referenceMaintenance: WorkspaceOperationRevisionReferenceMaintenance(
        reconciliation: DriftWorkspaceRevisionReferenceReconciliation(
          database: database,
          layout: layout,
          revisionEngine: runtime,
        ),
        snapshots: snapshots,
      ),
    );
    final plans = WorkspaceRevisionOperationPlans(
      assembler: OperationPlanAssembler(
        subjectIdentities: const UuidWorkspaceIdentities(),
        recoveryPlans: OperationRecoveryPlanFactory(registry: registry),
      ),
      recoverySpecs: registry,
      layout: layout,
      targetExpectations: ActivationTargetExpectationProbe(
        occupancyProbe: FileSystemActivationOccupancyProbe(
          repositoryCopyPathForSkill: (skill) =>
              layout.repositoryCopyPath(skill.slotKey),
          locationIdentity: WorkspaceActivationLocationIdentity(
            WorkspacePathIdentityResolver(primitives: primitives),
          ),
        ),
      ),
      artifactInspector: const FileSystemPublishedArtifactInspector(
        contentWorker: DirectRevisionContentWorker(),
        metadataObserver: FileSystemPublishedArtifactMetadataObserver(),
      ),
    );
    final preparation = WorkspaceRevisionPreparationService(
      readCommittedRoots: DriftCommittedRevisionRoots(database).readForBundle,
      revisions: runtime,
      layout: layout,
      filesystem: filesystem,
      drafts: drafts,
    );
    final context = SkillsCommandContext(
      operationId: operationId,
      cancellationToken: CancellationToken.none(),
      lockWaitPolicy: null,
      markBusinessCommitted: () {
        if (crashPoint == 'afterCommit') exit(72);
      },
      reportProgress: (_, {currentItem, completed = 0, total}) {},
    );
    if (request case final ManagedSkillId id) {
      final handlers = buildCandidateConflictCommands(
        snapshots: snapshots,
        states: states,
        access: access,
        operations: operations,
        preparation: preparation,
        plans: plans,
        runtime: runtime,
      );
      final reviewResult = await handlers
          .singleWhere(
            (handler) =>
                handler.kind ==
                WorkspaceOperationKind.inspectUpdateCandidateResolution,
          )
          .execute(id, context);
      final review =
          reviewResult.valueOrNull as UpdateCandidateResolutionReview;
      if (arguments[1].startsWith('whole')) {
        final result = await publishReviewedCandidate(
          request: PublishUpdateCandidateRequest.wholeSkill(
            managedSkillId: id,
            side: UpdateCandidateSide.incoming,
            reviewToken: review.token,
          ),
          context: context,
          snapshots: snapshots,
          operations: operations,
          candidates: UpdateCandidatePlanner(
            states: states,
            slotMigrations: FileSystemUpdateSlotMigrationInspector(
              repositoryCopyPathForSlot: layout.repositoryCopyPath,
            ),
            clock: DateTime.now,
          ),
          assembler: const UpdatePlanAssembler(),
          revisions: preparation,
          plans: plans,
        );
        if (arguments[1] == 'whole-write-failure' && result is SkillsFailure) {
          exit(71);
        }
        throw StateError('Expected whole-Skill fault');
      }
      final result = await handlers
          .singleWhere(
            (handler) =>
                handler.kind ==
                WorkspaceOperationKind.resolveUpdateCandidateConflicts,
          )
          .execute(
            ResolveUpdateCandidateConflictsRequest(
              managedSkillId: id,
              reviewToken: review.token,
              side: UpdateCandidateSide.incoming,
            ),
            context,
          );
      throw StateError(
        'Candidate resolution did not reach the crash point: $result',
      );
    }
    final command = buildRemoteContentCommand(
      handleLibrary: (_, _) => throw UnsupportedError('Content crash fixture'),
      handleRemoval: (_, _) => throw UnsupportedError('Content crash fixture'),
      handleReplacement: (request, context) => applyRemoteSourceReplacement(
        request: request,
        context: context,
        snapshots: snapshots,
        operations: operations,
        operationPlans: OperationPlanAssembler(
          subjectIdentities: const UuidWorkspaceIdentities(),
          recoveryPlans: OperationRecoveryPlanFactory(registry: registry),
        ),
        states: states,
        state: DriftDestructivePlanningState(
          database: database,
          draftInspection: DriftUpdateDraftInspection(
            database: database,
            layout: layout,
            accessGate: access,
            storePath: layout.revisionStorePath,
            revisions: runtime,
            snapshots: drafts,
          ),
        ),
        planner: DestructiveOperationPlanner(
          identities: const UuidWorkspaceIdentities(),
          replacementPreparation: _UnusedLocalReplacement(),
          recoveryEntries: WorkspaceDestructiveRecoveryEntries(
            database: database,
            layout: layout,
            revisions: runtime,
            filesystem: filesystem,
            recoverySpecs: registry,
          ),
          operationPlans: OperationPlanAssembler(
            subjectIdentities: const UuidWorkspaceIdentities(),
            recoveryPlans: OperationRecoveryPlanFactory(registry: registry),
          ),
          clock: () => DateTime.now().toUtc().microsecondsSinceEpoch,
        ),
        preparation: WorkspaceRevisionPreparationService(
          readCommittedRoots: DriftCommittedRevisionRoots(
            database,
          ).readForBundle,
          revisions: runtime,
          layout: layout,
          filesystem: filesystem,
          drafts: drafts,
        ),
        identities: const UuidWorkspaceIdentities(),
        sourcePayloads: const ApplicationSourcePayloadAdapter(),
        readPackHeads: pointers.readCurrentPackHeadsWithEpoch,
        runtime: runtime,
      ),
      snapshots: snapshots,
      operations: operations,
      states: states,
      slotMigrations: FileSystemUpdateSlotMigrationInspector(
        repositoryCopyPathForSlot: layout.repositoryCopyPath,
      ),
      preparation: preparation,
      plans: plans,
      runtime: runtime,
      access: access,
      identities: const UuidWorkspaceIdentities(),
      sourcePayloads: const ApplicationSourcePayloadAdapter(),
      readPackHeads: pointers.readCurrentPackHeadsWithEpoch,
    );
    final result = await command.execute(request, context);
    throw StateError('Remote apply did not reach the crash point: $result');
  } finally {
    await snapshots.close();
    await runtime.close();
    await database.close();
    await owner.release();
  }
}

final class _UnusedLocalReplacement
    implements SourceReplacementPreparationPort {
  @override
  Future<SourceReplacementPreparationResult> prepareSourceReplacement(
    SourceReplacementPreparationIntent intent, {
    required PreparedOperationEnvelope envelope,
    required CancellationToken cancellationToken,
  }) => throw UnsupportedError('Remote replacement must use the pack');
}
