@OnPlatform({'windows': Timeout(Duration(minutes: 5))})
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_cloud/cloud_file_io.dart';
import 'package:skills_cloud/skills_cloud.dart' hide WorkspaceSkill;
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/data/cloud_device_identity.dart';
import 'package:skills_manager/features/cloud/data/file_sync_state_store.dart';
import 'package:skills_manager/features/cloud/data/workspace_sync_adapter.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/command_host/data/command_host_dispatcher.dart';
import 'package:skills_manager/features/command_host/data/write_command_handlers.dart';
import 'package:skills_manager/features/skills/agent_root_ownership_coordinator.dart';
import 'package:skills_manager/features/skills/data/repositories/diagnostic_skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/data/repositories/ownership_gated_skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/data/repositories/package_skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/data/repositories/skills_workspace_repository.dart';
import 'package:skills_manager/features/skills/data/services/agent_root_ownership_repair_service.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/models/workspace_review.dart';
import 'package:skills_manager/features/skills/models/workspace_sync.dart';
import 'package:skills_manager/features/updates/skill_update_status_coordinator.dart';
import 'package:skills_manager/features/store/data/store_repository.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/failures/app_failure_reporter.dart';
import 'package:skills_workspace/skills_workspace.dart' as backend;

import '../../../support/fake_skills_workspace_repository.dart';
import '../../../support/skill_drift_test_support.dart';
import '../../../support/recording_app_diagnostic_sink.dart';

void main() {
  late Directory temporary;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('cloud-adapter-');
    addTearDown(() async {
      if (Platform.isWindows) {
        // Revision Stores and Git fixtures contain read-only files.
        await Process.run('attrib', [
          '-R',
          p.join(temporary.path, '*'),
          '/S',
          '/D',
          '/L',
        ]);
      } else {
        await Process.run('chmod', ['-R', 'u+w', temporary.path]);
      }
      await retryWindowsFileOperation(() => temporary.delete(recursive: true));
    });
  });

  test(
    'Agent catalog and targets are read once for N Skills per pass',
    () async {
      final seed = driftWidgetSnapshot().skills.single;
      final ids = ['first', 'second', 'third'];
      final repository = FakeSkillsWorkspaceRepository(
        snapshot: SkillsWorkspaceSnapshot(
          revision: 1,
          projectRoots: const [],
          skills: [
            for (final id in ids)
              WorkspaceSkill(
                id: WorkspaceSkillId(id),
                slotKey: id,
                declaredName: id,
                displayName: id,
                description: id,
                source: seed.source,
                currentRevision: seed.currentRevision,
                activations: const [],
              ),
          ],
        ),
        globalTargets: const [
          WorkspaceActivationTarget(
            agentId: 'codex',
            displayName: 'Codex',
            scope: WorkspaceScope.global,
            location: '/isolated/codex',
            detected: true,
          ),
        ],
      );
      addTearDown(repository.dispose);
      final adapter = WorkspaceSyncAdapter(
        repository: repository,
        deviceLabel: 'test',
        deviceIdentity: await CloudDeviceIdentity.load(temporary.path),
      );
      Future<void> pass() => adapter.withActivationPass(() async {
        for (final id in ids) {
          expect((await adapter.activationGroups(id)).single.agents.keys, [
            'codex',
          ]);
        }
      });
      await pass();
      expect(repository.agentInspections, 1);
      expect(repository.targetInspections, hasLength(1));
      await pass();
      expect(repository.agentInspections, 2);
      expect(repository.targetInspections, hasLength(2));
    },
  );

  test(
    'Windows unifies activation locations and keeps the stored path',
    () async {
      const installed = r'C:\Users\A\.agents\skills';
      const equivalent = r'c:\users\a\.agents\skills\';
      final seed = driftWidgetSnapshot().skills.single;
      final repository = FakeSkillsWorkspaceRepository(
        snapshot: SkillsWorkspaceSnapshot(
          revision: 1,
          projectRoots: const [],
          skills: [
            WorkspaceSkill(
              id: seed.id,
              slotKey: seed.slotKey,
              declaredName: seed.declaredName,
              displayName: seed.displayName,
              description: seed.description,
              source: seed.source,
              currentRevision: seed.currentRevision,
              activations: [
                SkillActivationLocation(
                  location: installed,
                  scope: WorkspaceScope.global,
                  mode: WorkspaceActivationMode.copy,
                  agentIds: ['codex'],
                ),
              ],
            ),
          ],
        ),
        globalTargets: const [
          WorkspaceActivationTarget(
            agentId: 'codex',
            displayName: 'Codex',
            scope: WorkspaceScope.global,
            location: equivalent,
            detected: true,
          ),
          WorkspaceActivationTarget(
            agentId: 'universal',
            displayName: 'Universal',
            scope: WorkspaceScope.global,
            location: installed,
            detected: false,
          ),
        ],
      );
      addTearDown(repository.dispose);
      final identity = await CloudDeviceIdentity.load(temporary.path);
      final adapter = WorkspaceSyncAdapter(
        repository: repository,
        deviceLabel: 'Fixture',
        deviceIdentity: identity,
        locationKey: p.windows.canonicalize,
      );
      final group = (await adapter.activationGroups(seed.id.value)).single;
      expect(group.location, installed);
      expect(group.agents.keys, unorderedEquals(['codex', 'universal']));
      expect(group.enabled, isTrue);
      expect(
        await adapter.applyActivation(seed.id.value, group, false),
        ActivationApplyResult.applied,
      );
      expect(repository.deactivations.single.locations, {installed});
      expect(
        await adapter.applyActivation(
          seed.id.value,
          WorkspaceActivationGroup(installed, {
            'universal': 'Universal',
          }, false),
          true,
        ),
        ActivationApplyResult.applied,
      );
      expect(repository.activations.single.agentIds, {'codex'});

      final exact = WorkspaceSyncAdapter(
        repository: repository,
        deviceLabel: 'Fixture',
        deviceIdentity: identity,
        locationKey: (location) => location,
      );
      expect(await exact.activationGroups(seed.id.value), hasLength(2));
    },
  );

  group('the Universal folder syncs under its own key', () {
    const universal = WorkspaceActivationTarget(
      agentId: 'universal',
      displayName: 'Universal',
      scope: WorkspaceScope.global,
      location: '/isolated/.agents/skills',
      detected: false,
    );
    WorkspaceActivationTarget member(String id, {bool detected = false}) =>
        WorkspaceActivationTarget(
          agentId: id,
          displayName: id,
          scope: WorkspaceScope.global,
          location: universal.location,
          detected: detected,
        );

    Future<(FakeSkillsWorkspaceRepository, WorkspaceSyncAdapter, String)> open(
      List<WorkspaceActivationTarget> targets,
    ) async {
      final seed = driftWidgetSnapshot().skills.single;
      final repository = FakeSkillsWorkspaceRepository(
        snapshot: SkillsWorkspaceSnapshot(
          revision: 1,
          projectRoots: const [],
          skills: [
            WorkspaceSkill(
              id: WorkspaceSkillId('skill'),
              slotKey: 'skill',
              declaredName: 'skill',
              displayName: 'skill',
              description: 'skill',
              source: seed.source,
              currentRevision: seed.currentRevision,
              activations: const [],
            ),
          ],
        ),
        globalTargets: targets,
      );
      addTearDown(repository.dispose);
      final adapter = WorkspaceSyncAdapter(
        repository: repository,
        deviceLabel: 'test',
        deviceIdentity: await CloudDeviceIdentity.load(temporary.path),
      );
      return (repository, adapter, 'skill');
    }

    test(
      'without a detected member the folder is the Universal key alone',
      () async {
        final (_, adapter, id) = await open([
          universal,
          member('codex'),
          member('amp'),
        ]);
        final group = (await adapter.activationGroups(id)).single;
        expect(group.location, universal.location);
        expect(group.agents, {'universal': 'Universal'});
      },
    );

    test('detected members share the folder with the Universal key', () async {
      final (_, adapter, id) = await open([
        universal,
        member('codex', detected: true),
        member('amp'),
      ]);
      final group = (await adapter.activationGroups(id)).single;
      expect(group.agents.keys, unorderedEquals(['codex', 'universal']));
    });

    test('applying the Universal key activates through a real Agent', () async {
      final (repository, adapter, id) = await open([
        universal,
        member('gemini-cli'),
        member('amp'),
      ]);
      final group = (await adapter.activationGroups(id)).single;
      expect(
        await adapter.applyActivation(id, group, true),
        ActivationApplyResult.applied,
      );
      expect(repository.activations.single.agentIds, {'amp'});
      expect(repository.activations.single.scope, WorkspaceScope.global);
      expect(
        await adapter.applyActivation(id, group, false),
        ActivationApplyResult.applied,
      );
      expect(repository.deactivations.single.locations, {universal.location});
    });

    test('a Universal key with no Agent reaching its folder retries', () async {
      final (repository, adapter, id) = await open([universal]);
      final group = (await adapter.activationGroups(id)).single;
      expect(
        await adapter.applyActivation(id, group, true),
        ActivationApplyResult.retry,
      );
      expect(repository.activations, isEmpty);
    });
  });

  test(
    'two Workspace activation projections preserve divergent unmanaged bytes',
    () async {
      final service = FakeCloudService(
        acceptRealPacks: true,
        supportsMetadata: true,
      );
      addTearDown(service.client.close);
      await verifyActivationSync(
        temporary,
        service.client,
        CloudServiceOrigin.parse('https://cloud.example.invalid'),
        service.session('owner', deviceName: 'A'),
        service.session('owner', deviceName: 'B'),
      );
    },
  );

  test(
    'Store Release Packs install, update and sync with their provenance',
    () async {
      final a = await _open(temporary, 'store-a');
      final b = await _open(temporary, 'store-b');
      final donor = await Directory(p.join(temporary.path, 'store-donor'))
          .create();
      final origin = CloudServiceOrigin.parse('https://store.example.test');
      final cloud = FakeCloudService(acceptRealPacks: true);
      addTearDown(cloud.client.close);
      final api = await _api(
        cloud.client,
        origin,
        cloud.session('store-owner'),
      );
      final store = StoreRepository(
        api: StoreApi(api),
        origin: origin,
        authenticatedApi: (_) => StoreApi(api),
        workspace: a.app,
        appVersion: () async => '1.1.7',
        locale: () => 'en',
        accountId: () => 'store-owner',
        entitlements: () => {},
        cacheDirectory: () async => temporary,
      );
      await _fixtureGit(donor, ['init', '--quiet', '--object-format=sha1']);
      await _fixtureStoreRelease(cloud, donor, 1);
      final installed = await store.installFromStore(
        'ch_fixture',
        scope: WorkspaceScope.global,
      );
      expect(installed, isA<StoreWorkspaceResult<WorkspaceInstallAttempt>>());
      final id = a.app.current!.skills.single.id;
      expect(
        a.app.current!.skills.single.source.cloudRelease?.releaseId,
        'rel_1',
      );
      final requestCount = cloud.requests.length;
      expect(await store.updateFromStore(id), isA<StoreUpToDate>());
      expect(
        cloud.requests.skip(requestCount).any((r) => r.path.endsWith('/pack')),
        isFalse,
      );

      final first = _reconciler(a, api);
      final second = _reconciler(
        b,
        await _api(cloud.client, origin, cloud.session('store-owner')),
      );
      expect(await first.startSyncing(id.value), isA<SkillSynced>());
      expect((await second.bootstrap()).installedSkillIds, hasLength(1));
      final otherId = b.app.current!.skills.single.id;
      expect(
        b.app.current!.skills.single.source.cloudRelease?.releaseId,
        'rel_1',
      );

      for (final releaseNumber in [2, 3]) {
        final before = await a.adapter.inspectRevisionSelections(id.value);
        await _fixtureStoreRelease(cloud, donor, releaseNumber);
        final updated = await store.updateFromStore(id);
        expect(
          (updated as StoreWorkspaceResult<WorkspaceMutationReceipt>)
              .completion,
          isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
        );
        final local = await a.adapter.inspectRevisionSelections(id.value);
        if (releaseNumber == 3) {
          expect(local?.upstream, before?.upstream);
          expect(local?.effective, before?.effective);
        }
        expect(await first.reconcileSkill(id.value), isA<SkillSynced>());
        expect((await second.feedCheck()).succeeded, isTrue);
        expect(
          b.app.current!.skills.single.source.kind,
          WorkspaceSourceKind.cloudRelease,
        );
        expect(
          b.app.current!.skills.single.source.cloudRelease?.releaseId,
          'rel_$releaseNumber',
        );
        final other = await b.adapter.inspectRevisionSelections(otherId.value);
        expect(other?.upstream, local?.upstream);
        expect(other?.effective, local?.effective);
      }
      await _editDraft(a, id.value, 'Local content\n');
      await _fixtureStoreRelease(cloud, donor, 4);
      final dirty = await store.updateFromStore(id);
      expect(
        (dirty as StoreWorkspaceResult<WorkspaceMutationReceipt>).completion,
        isA<WorkspaceFailed<WorkspaceMutationReceipt>>().having(
          (result) => result.failure.code,
          'code',
          WorkspaceErrorCode.dirtyDraftResolutionRequired,
        ),
      );
      await _publish(a, id.value, 'Local content\n');
      final conflict = await store.updateFromStore(id);
      expect(
        (conflict as StoreWorkspaceResult<WorkspaceMutationReceipt>).completion,
        isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
      );
      expect((await _candidateReview(a, id)).hasUnresolvedConflicts, isTrue);
      expect(
        a.app.current!.skills.single.source.cloudRelease?.releaseId,
        'rel_3',
      );
      expect((await store.prepareDownloads()).listSync(), isEmpty);
    },
  );

  for (final side in WorkspaceUpdateCandidateSide.values) {
    test(
      'published history after Sync conflict choosing ${side.name}',
      () async {
        final a = await _open(temporary, 'history-a');
        var b = await _open(temporary, 'history-b');
        final service = FakeCloudService(acceptRealPacks: true);
        addTearDown(service.client.close);
        final origin = CloudServiceOrigin.parse('https://cloud.example.test');
        final ra = _reconciler(
          a,
          await _api(service.client, origin, service.session('history')),
        );
        final bApi = await _api(
          service.client,
          origin,
          service.session('history'),
        );
        final bState = InMemorySyncStateStore();
        var rb = _reconciler(b, bApi, state: bState);
        final id = await _install(a, await _source(temporary, 'history'));
        await _publish(a, id, 'common base');
        expect(await ra.startSyncing(id), isA<SkillSynced>());
        final bId = (await rb.bootstrap()).installedSkillIds.single;
        await _publish(a, id, 'incoming version');
        await _publish(b, bId, 'local version');
        final incomingHash =
            a.app.current!.skills.single.currentRevision.contentHash;
        final localHash =
            b.app.current!.skills.single.currentRevision.contentHash;
        expect(await ra.reconcileSkill(id), isA<SkillSynced>());
        await rb.feedCheck();
        final appId = WorkspaceSkillId(bId);
        final initialReview = await _candidateReview(b, appId);
        expect(
          initialReview.origin,
          WorkspaceUpdateCandidateOrigin.revisionMerge,
        );
        expect(initialReview.hasUnresolvedConflicts, isTrue);
        expect(
          (await rb.reconcileSkill(bId) as SyncNeedsAttention).reason,
          AttentionReason.syncMergeConflict,
          reason: 'A repeat check must preserve the conflict review action',
        );
        await b.app.close();
        b = await _open(temporary, 'history-b');
        rb = _reconciler(b, bApi, state: bState);
        expect(
          (await rb.reconcileSkill(bId) as SyncNeedsAttention).reason,
          AttentionReason.syncMergeConflict,
          reason: 'A new Workspace session must recover candidate origin',
        );
        final review = await _candidateReview(b, appId);
        expect(review.origin, WorkspaceUpdateCandidateOrigin.revisionMerge);
        expect(review.hasUnresolvedConflicts, isTrue);
        expect(
          await b.app
              .resolveUpdateCandidateConflicts(review: review, side: side)
              .completed,
          isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>(),
        );
        expect(
          (await rb.reconcileSkill(bId) as SyncNeedsAttention).reason,
          AttentionReason.syncMergeConflict,
        );
        final readyToPublish = await _candidateReview(b, appId);
        expect(
          readyToPublish.origin,
          WorkspaceUpdateCandidateOrigin.revisionMerge,
        );
        expect(readyToPublish.hasUnresolvedConflicts, isFalse);
        expect(
          await b.app.publishUpdateCandidate(appId).completed,
          isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
        );
        // The public history query delegates to WorkspaceHistoryReader.readPublishedHistory.
        final history = _backendValue(
          await b.repository
              .inspectPublishedHistory(
                backend.PublishedHistoryRequest(
                  managedSkillId: backend.ManagedSkillId(bId),
                ),
              )
              .completed,
        );
        final hashes = history.revisions
            .map((entry) => entry.contentHash)
            .toList();
        expect(hashes, contains(localHash));
        expect(
          hashes,
          contains(
            side == WorkspaceUpdateCandidateSide.current
                ? localHash
                : incomingHash,
          ),
        );
        if (side == WorkspaceUpdateCandidateSide.current) {
          expect(hashes, isNot(contains(incomingHash)));
        }
      },
    );
  }

  test('an upstream candidate keeps the incoming Draft guard', () async {
    final a = await _open(temporary, 'upstream-a');
    final b = await _open(temporary, 'upstream-b');
    final service = FakeCloudService(acceptRealPacks: true);
    addTearDown(service.client.close);
    final origin = CloudServiceOrigin.parse('https://cloud.example.test');
    final ra = _reconciler(
      a,
      await _api(service.client, origin, service.session('upstream')),
    );
    final rb = _reconciler(
      b,
      await _api(service.client, origin, service.session('upstream')),
    );
    final source = await _source(temporary, 'upstream');
    final sourceBody = File(p.join(source, 'body.md'));
    await sourceBody.writeAsString('upstream base');
    final id = await _install(a, source);
    await _publish(a, id, 'local customization');
    expect(await ra.startSyncing(id), isA<SkillSynced>());
    final bId = (await rb.bootstrap()).installedSkillIds.single;

    await sourceBody.writeAsString('upstream change');
    _backendValue(
      await a.repository
          .update(
            backend.UpdateRequest(
              managedSkillIds: {backend.ManagedSkillId(id)},
            ),
          )
          .completed,
    );
    final review = await _candidateReview(a, WorkspaceSkillId(id));
    expect(review.origin, WorkspaceUpdateCandidateOrigin.sourceUpdate);
    expect(review.hasUnresolvedConflicts, isTrue);

    await _publish(b, bId, 'remote content change');
    expect(await rb.reconcileSkill(bId), isA<SkillSynced>());
    await ra.feedCheck();
    expect(
      (await ra.reconcileSkill(id) as SyncNeedsAttention).reason,
      AttentionReason.incomingDraft,
    );
  });

  test(
    'renamed Mac keeps source identity and bootstrap links without replacement',
    () async {
      final a = await _open(temporary, 'rename-A');
      final b = await _open(temporary, 'rename-B');
      final source = await _source(temporary, 'rename-source');
      final id = await _install(a, source);
      final service = FakeCloudService(acceptRealPacks: true);
      addTearDown(service.client.close);
      final origin = CloudServiceOrigin.parse('https://cloud.example.invalid');
      final aApi = await _api(
        service.client,
        origin,
        service.session('owner', deviceName: 'A'),
      );
      final bSync = _reconciler(
        b,
        await _api(
          service.client,
          origin,
          service.session('owner', deviceName: 'B'),
        ),
      );
      final state = InMemorySyncStateStore();
      final original = Reconciler(
        api: aApi,
        workspace: a.adapter,
        state: state,
        scratchDirectory: a.scratch,
      );
      expect(await original.startSyncing(id), isA<SkillSynced>());
      await bSync.bootstrap();
      final before = (await a.adapter.inspectRevisionSelections(id))!;
      final bBefore = (await b.adapter.listSkills()).single;
      final identity = await CloudDeviceIdentity.load(
        p.join(temporary.path, 'support-rename-A'),
      );
      final renamedAdapter = WorkspaceSyncAdapter(
        repository: a.app,
        deviceLabel: 'Renamed Mac',
        deviceIdentity: identity,
      );
      final renamed = (await renamedAdapter.inspectRevisionSelections(id))!;
      expect(
        renamed.source.toJson()['originSourceId'],
        before.source.toJson()['originSourceId'],
      );
      expect(renamed.source, isNot(before.source));
      final sync = Reconciler(
        api: aApi,
        workspace: renamedAdapter,
        state: state,
        scratchDirectory: a.scratch,
      );
      service.requests.clear();
      expect(await sync.reconcileSkill(id), isA<SkillSynced>());
      expect((await state.links()).single.generation, 1);
      expect(
        service.requests.where((request) => request.method != 'GET'),
        isEmpty,
      );
      await bSync.feedCheck();
      final bAfter = (await b.adapter.listSkills()).single;
      expect(bAfter.effective, bBefore.effective);
      expect(bAfter.sourceEpoch, bBefore.sourceEpoch);
      final reset = Reconciler(
        api: aApi,
        workspace: renamedAdapter,
        state: InMemorySyncStateStore(),
        scratchDirectory: a.scratch,
      );
      final bootstrap = await reset.bootstrap();
      expect(bootstrap.completed, isTrue);
      expect(bootstrap.installedSkillIds, isEmpty);
      expect(await renamedAdapter.listSkills(), hasLength(1));
      await _publish(a, id, 'publish after rename');
      expect(
        (await renamedAdapter.inspectRevisionSelections(id))!.source
            .toJson()['originSourceId'],
        before.source.toJson()['originSourceId'],
      );
      expect(await sync.reconcileSkill(id), isA<SkillSynced>());
      expect((await state.links()).single.generation, 1);
      await bSync.feedCheck();
      expect(
        (await b.adapter.listSkills()).single.source
            .toJson()['originDeviceLabel'],
        'rename-A',
      );
      final renamedRead = WorkspaceSyncAdapter(
        repository: _RenamedSourceRead(a.app, 'Renamed Skill'),
        deviceLabel: 'Renamed Mac',
        deviceIdentity: identity,
      );
      final priorRead = WorkspaceSyncAdapter(
        repository: _RenamedSourceRead(a.app, 'Original Skill'),
        deviceLabel: 'Renamed Mac',
        deviceIdentity: identity,
      );
      final priorSkill = (await priorRead.inspectRevisionSelections(id))!;
      final renamedSkill = (await renamedRead.inspectRevisionSelections(id))!;
      expect(renamedSkill.declaredName, 'Renamed Skill');
      expect(renamedSkill.source.toJson()['displayLabel'], 'Renamed Skill');
      expect(priorSkill.source.toJson()['displayLabel'], 'Original Skill');
      expect(
        renamedSkill.source.toJson()['originSourceId'],
        priorSkill.source.toJson()['originSourceId'],
      );
      expect(renamedSkill.source.sameSourceAs(priorSkill.source), isTrue);
    },
  );

  test(
    'real Workspaces sync a publish, wait behind a Draft, then replace Source',
    () async {
      final a = await _open(temporary, 'a');
      final b = await _open(temporary, 'b');
      final service = FakeCloudService(acceptRealPacks: true);
      addTearDown(service.client.close);
      final origin = CloudServiceOrigin.parse('https://cloud.example.com');
      final ra = _reconciler(
        a,
        await _api(service.client, origin, service.session('account')),
      );
      final rb = _reconciler(
        b,
        await _api(service.client, origin, service.session('account')),
      );
      final sourcePath = await _source(temporary, 'first');
      final id = await _install(a, sourcePath);
      await _publish(a, id, 'version one');
      final first = (await a.adapter.inspectRevisionSelections(id))!;

      expect(await ra.startSyncing(id), isA<SkillSynced>());
      final bootstrap = await rb.bootstrap();
      expect(bootstrap.completed, isTrue);
      final bId = bootstrap.installedSkillIds.single;
      final received = (await b.adapter.inspectRevisionSelections(bId))!;
      final remoteId = (await ra.state.links()).single.lineageId!;
      final remote =
          await ra.api.readLineage(remoteId) as CloudApiSuccess<Lineage>;
      expect(received.source, PortableSource.fromJson(remote.value.source));
      expect(received.source, first.source);
      expect(received.source.isDeviceBound, isTrue);
      expect(received.source.toJson().toString(), isNot(contains(sourcePath)));
      expect(received.effective, first.effective);
      expect(b.adapter.slotKeyForName(received.declaredName), received.slotKey);

      await _editDraft(b, bId, 'local draft');
      await _publish(a, id, 'version two');
      final second = (await a.adapter.inspectRevisionSelections(id))!;
      expect(second.effective, isNot(first.effective));
      await ra.checkLocalChanges();
      await rb.feedCheck();
      expect(
        rb.outcomes[bId],
        isA<SyncNeedsAttention>().having(
          (outcome) => outcome.reason,
          'reason',
          AttentionReason.incomingDraft,
        ),
      );
      expect(
        (await b.adapter.inspectRevisionSelections(bId))!.effective,
        first.effective,
      );
      _backendValue(
        await b.repository
            .discardDraft(
              backend.DiscardDraftRequest(
                managedSkillId: backend.ManagedSkillId(bId),
              ),
            )
            .completed,
      );
      expect(await rb.reconcileSkill(bId), isA<SkillSynced>());
      expect(
        (await b.adapter.inspectRevisionSelections(bId))!.effective,
        second.effective,
      );

      final replacementParent = await Directory(
        p.join(temporary.path, 'other-parent'),
      ).create();
      final replacementPath = await _source(replacementParent, 'first');
      await File(p.join(replacementPath, 'different.md'))
          .writeAsString('new source bytes');
      final receipt = await a.app
          .replaceSource(
            skillId: WorkspaceSkillId(id),
            source: SkillSourceInput(
              kind: WorkspaceSourceKind.local,
              locator: replacementPath,
            ),
            expectedRevision: a.app.current!.revision,
          )
          .completed;
      expect(receipt, isA<WorkspaceCompleted<WorkspaceMutationReceipt>>());
      final replaced = (await a.adapter.inspectRevisionSelections(id))!;
      expect(
        replaced.source.toJson()['displayLabel'],
        first.source.toJson()['displayLabel'],
      );
      expect(replaced.source, isNot(first.source));
      await ra.checkLocalChanges();
      await rb.feedCheck();
      expect(replaced.effective, isNot(second.effective));
      expect(
        (await b.adapter.inspectRevisionSelections(bId))!.effective,
        replaced.effective,
      );
      expect(
        (await b.adapter.inspectRevisionSelections(bId))!.source,
        replaced.source,
      );
      expect(
        (await ra.api.readLineage(
          remoteId,
        ) as CloudApiSuccess<Lineage>).value.generation,
        2,
      );

      var previousA = replaced;
      var previousB = (await b.adapter.inspectRevisionSelections(bId))!;
      for (final generation in [3, 4]) {
        if (generation == 3) {
          await File(p.join(replacementPath, 'different.md'))
              .writeAsString('changed bytes at the same address');
        }
        final receipt = await a.app
            .replaceSource(
              skillId: WorkspaceSkillId(id),
              source: SkillSourceInput(
                kind: WorkspaceSourceKind.local,
                locator: replacementPath,
              ),
              expectedRevision: a.app.current!.revision,
            )
            .completed;
        expect(receipt, isA<WorkspaceCompleted<WorkspaceMutationReceipt>>());
        final reset = (await a.adapter.inspectRevisionSelections(id))!;
        expect(reset.source, previousA.source);
        expect(reset.sourceEpoch, isNot(previousA.sourceEpoch));
        if (generation == 3) {
          expect(reset.effective, isNot(previousA.effective));
        } else {
          expect(reset.effective, previousA.effective);
          final path = p.join(temporary.path, 'identical-source-reset.pack');
          expect(
            await a.adapter.exportRevisionPack(id, path),
            isA<WorkspaceExported>(),
          );
          final stale = isA<WorkspaceApplyFailed>().having(
            (result) => result.code,
            'code',
            WorkspaceFailureCode.staleSnapshot,
          );
          expect(
            await a.adapter.applyContent(
              managedSkillId: id,
              expectedEffective: previousA.effective,
              expectedSourceEpoch: previousA.sourceEpoch,
              effective: reset.effective,
              upstream: reset.upstream,
              packPath: path,
            ),
            stale,
          );
          expect(
            await a.adapter.remove(
              managedSkillId: id,
              expectedEffective: previousA.effective,
              expectedSourceEpoch: previousA.sourceEpoch,
            ),
            stale,
          );
          expect(
            (await a.adapter.inspectRevisionSelections(id))!.sourceEpoch,
            reset.sourceEpoch,
          );
        }
        await ra.checkLocalChanges();
        await rb.feedCheck();
        final applied = (await b.adapter.inspectRevisionSelections(bId))!;
        final observed =
            await ra.api.readLineage(remoteId) as CloudApiSuccess<Lineage>;
        expect(observed.value.generation, generation);
        expect(observed.value.source, reset.source.toJson());
        expect(applied.effective, reset.effective);
        expect(applied.sourceEpoch, isNot(previousB.sourceEpoch));
        expect((await ra.state.links()).single.sourceEpoch, reset.sourceEpoch);
        expect(
          (await rb.state.links()).single.sourceEpoch,
          applied.sourceEpoch,
        );
        previousA = reset;
        previousB = applied;
      }

      final traced = a.sink.events.where(
        (event) => event.event == 'operation.started',
      );
      final names = traced.map((event) => event.operationKey);
      expect(
        names,
        containsAll([
          'inspectRevisionSelections',
          'inspectCommittedChanges',
          'exportRevisionPack',
        ]),
      );
      expect(
        b.sink.events.where(
          (event) =>
              event.event == 'operation.started' &&
              event.operationKey == 'applyRemoteState',
        ),
        hasLength(6),
      );
    },
  );

  test(
    'real packs keep Git, Well-known and Adopted portable provenance',
    () async {
      final a = await _open(temporary, 'source');
      final id = await _install(a, await _source(temporary, 'fixture'));
      final packPath = p.join(temporary.path, 'fixture.pack');
      final pack =
          await a.adapter.exportRevisionPack(id, packPath) as WorkspaceExported;
      final sources = [
        PortableSource.git(
          locator: 'https://example.com/repository.git',
          ref: 'branch',
          repositorySubpath: 'catalog',
          skillPath: 'other/fixture',
        ),
        PortableSource.wellKnown(
          locator: 'https://example.com/.well-known/skills/index.json',
          skillPath: 'some/fixture',
        ),
        PortableSource.deviceBound(
          originSourceType: 'adoptedSnapshot',
          originDeviceLabel: 'Origin',
          displayLabel: 'Adopted example',
        ),
      ];
      for (final entry in sources.indexed) {
        final (index, source) = entry;
        final target = await _open(temporary, 'target-$index');
        if (index == 0) {
          final invalidPath = p.join(temporary.path, 'invalid.pack');
          await File(invalidPath).writeAsString('invalid pack');
          expect(
            await target.adapter.install(
              packPath: invalidPath,
              effective: pack.effective,
              upstream: pack.upstream,
              source: source,
            ),
            isA<WorkspaceApplyFailed>().having(
              (failure) => failure.code,
              'code',
              WorkspaceFailureCode.invalidPack,
            ),
          );
        }
        final installed = await target.adapter.install(
          packPath: packPath,
          effective: pack.effective,
          upstream: source.isAdoptedSnapshot ? null : pack.upstream,
          source: source,
        ) as WorkspaceInstalled;
        final observed = await target.adapter.inspectRevisionSelections(
          installed.managedSkillId,
        );
        expect(observed!.source, source);
        expect(observed.effective, pack.effective);
        expect(
          target.sink.events.where(
            (event) =>
                event.event == 'operation.started' &&
                event.operationKey == 'applyRemoteState',
          ),
          hasLength(index == 0 ? 2 : 1),
        );
      }
    },
  );

  test(
    'a local Git acquisition uploads a label without its repository path',
    () async {
      final a = await _open(temporary, 'local-git');
      final source = await _source(temporary, 'local-repository');
      for (final args in [
        ['init'],
        ['add', 'SKILL.md'],
        [
          '-c',
          'user.email=fixture@example.com',
          '-c',
          'user.name=Fixture',
          'commit',
          '-m',
          'Fixture',
        ],
      ]) {
        final result = await Process.run('git', args, workingDirectory: source);
        expect(result.exitCode, 0);
      }
      final id = await _install(a, source, kind: WorkspaceSourceKind.git);
      final skill = (await a.adapter.inspectRevisionSelections(id))!;
      expect(skill.source.toJson(), containsPair('originSourceType', 'local'));
      expect(skill.source.toJson()['originDeviceLabel'], 'local-git');
      expect(skill.source.toJson()['displayLabel'], 'source-local-repository');
      expect(
        skill.source.toJson()['originSourceId'],
        matches('^[0-9a-f]{64}\$'),
      );
      expect(skill.source.toJson().values, isNot(contains(source)));
    },
  );

  test('ownership refusal stays a typed adapter failure and retains Feed Check progress', () async {
    final a = await _open(temporary, 'gate-a');
    final ownership = FakeSkillsWorkspaceRepository();
    addTearDown(ownership.dispose);
    final agentRoot = await Directory(p.join(temporary.path, 'test-agent'))
        .create();
    final b = await _open(
      temporary,
      'gate-b',
      ownershipRepository: ownership,
      agents: [
        backend.AgentDefinition(
          id: 'test-agent',
          displayName: 'Test Agent',
          platforms: {
            for (final platform in backend.DesktopPlatform.values)
              platform: backend.AgentPlatformDefinition(
                globalSkillsPath: agentRoot.path,
                detectionPaths: [
                  backend.AgentDetectionPath.absolute(agentRoot.path),
                ],
              ),
          },
        ),
      ],
    );
    final service = FakeCloudService(acceptRealPacks: true);
    addTearDown(service.client.close);
    final origin = CloudServiceOrigin.parse('https://cloud.example.com');
    final ra = _reconciler(
      a,
      await _api(service.client, origin, service.session('account')),
    );
    final rb = _reconciler(
      b,
      await _api(service.client, origin, service.session('account')),
    );
    final id = await _install(a, await _source(temporary, 'gated'));
    expect(await ra.startSyncing(id), isA<SkillSynced>());
    final bId = (await rb.bootstrap()).installedSkillIds.single;
    // Activate while the audit is clean, then invalidate its cached approval.
    expect(
      await b.app
          .activate(
            skillIds: {WorkspaceSkillId(bId)},
            scope: WorkspaceScope.global,
            agentIds: {'test-agent'},
            activationMethod: WorkspaceActivationMethod.copy,
          )
          .completed,
      isA<WorkspaceCompleted<WorkspaceActivationAttempt>>(),
    );
    expect(
      b.app.current!.findSkillById(WorkspaceSkillId(bId))!.activations,
      hasLength(1),
    );
    b.coordinator.invalidate();
    ownership.ownershipAudit = WorkspaceAgentRootOwnershipAudit(
      supported: true,
      examinedRootCount: 1,
      issues: [
        WorkspaceAgentRootOwnershipIssue(
          rootPath: agentRoot.path,
          agentIds: {'test-agent'},
          roles: {WorkspaceAgentSkillRootRole.canonicalActivation},
          reason: WorkspaceAgentRootOwnershipIssueReason.ownerMismatch,
          repairable: false,
        ),
      ],
    );
    final original = (await b.adapter.inspectRevisionSelections(bId))!
        .effective;
    expect(
      await b.adapter.remove(managedSkillId: bId, expectedEffective: original),
      isA<WorkspaceApplyFailed>().having(
        (failure) => failure.code,
        'code',
        WorkspaceFailureCode.operationFailed,
      ),
    );
    final cursor = await rb.state.feedCursor();
    final lineage = (await ra.state.links()).single.lineageId!;
    expect(await ra.api.remove(lineage), isA<CloudApiSuccess<Lineage>>());
    await expectLater(
      rb.feedCheck(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'cloud_workspace_contract',
        ),
      ),
    );
    expect(await rb.state.feedCursor(), cursor);
    expect(
      (await b.adapter.inspectRevisionSelections(bId))!.effective,
      original,
    );
  });

  test('T96 downloaded A Skill and metadata stay private after B batch confirmation', () async {
    final mac = await _open(temporary, 'shared');
    final donor = await _open(temporary, 'donor');
    final service = FakeCloudService(
      acceptRealPacks: true,
      supportsMetadata: true,
    );
    addTearDown(service.client.close);
    final origin = CloudServiceOrigin.parse('https://cloud.example.test');
    final a = await _api(service.client, origin, service.session('A'));
    final b = await _api(service.client, origin, service.session('B'));
    final source = await _install(donor, await _source(temporary, 'private-a'));
    final donorSync = _reconciler(donor, a);
    expect(await donorSync.startSyncing(source), isA<SkillSynced>());
    Reconciler scoped(CloudApi api, String account) {
      final state = FileSyncStateStore(
        supportDirectory: mac.scratch,
        origin: origin,
        accountId: account,
        deviceId: 'shared',
        onDiagnostic: (_) => fail('invalid state'),
      );
      return Reconciler(
        api: api,
        workspace: mac.adapter,
        state: state,
        isEligible: state.eligible,
        scratchDirectory: mac.scratch,
      );
    }

    final owner = scoped(a, 'A');
    final local = (await owner.bootstrap()).installedSkillIds.single;
    final ownerLink = (await owner.state.links()).single.lineageId;
    final cursor = await owner.state.feedCursor();
    expect(cursor, isNotNull);
    final skillId = WorkspaceSkillId(local);
    _appValue(
      await mac.app
          .saveNote(skillId: skillId, note: 'A private note')
          .completed,
    );
    final tag = _appValue(
      await mac.app.createPersonalTag(name: 'A tag').completed,
    );
    _appValue(
      await mac.app
          .assignPersonalTag(skillId: skillId, tagId: tag.id)
          .completed,
    );
    final other = scoped(b, 'B');
    expect((await other.bootstrap()).completed, isTrue);
    await other.checkLocalChanges();
    Future<LibraryPage> library() async => (await b.listLibrary(
      includeMetadata: true,
    ) as CloudApiSuccess<LibraryPage>).value;
    expect((await library()).lineages, isEmpty);
    final runtime = CloudSyncRuntime(
      accountId: 'B',
      reconciler: other,
      diagnostics: AppDiagnostics.disabled(),
      onSignInRequired: () => fail('auth'),
    );
    addTearDown(runtime.close);
    expect(await runtime.startDeviceOnlySkills([local]), isEmpty);
    await other.checkLocalChanges();
    final page = await library();
    expect(page.lineages, isEmpty);
    expect(page.metadata, isEmpty);
    expect(
      page.tagVocabulary!.tags.values.map((tag) => tag.name),
      isNot(contains('A tag')),
    );
    expect(mac.app.current!.skills.single.activations, isEmpty);
    expect((await owner.state.links()).single.lineageId, ownerLink);
    expect(await owner.state.feedCursor(), cursor);
  });

  test('App runtimes debounce real publishes and synchronize across two Workspaces', () async {
    final a = await _open(temporary, 'runtime-a');
    final b = await _open(temporary, 'runtime-b');
    final service = FakeCloudService(acceptRealPacks: true);
    addTearDown(service.client.close);
    final origin = CloudServiceOrigin.parse('https://cloud.example.test');
    final apiA = await _api(service.client, origin, service.session('account'));
    final apiB = await _api(service.client, origin, service.session('account'));
    final aClock = _RuntimeClock(), bClock = _RuntimeClock();
    final aRuntime = CloudSyncRuntime(
      accountId: 'account',
      reconciler: _reconciler(a, apiA),
      diagnostics: AppDiagnostics(sink: a.sink),
      onSignInRequired: () => fail('Authorized device asked to sign in'),
      createTimer: aClock.create,
    );
    final bRuntime = CloudSyncRuntime(
      accountId: 'account',
      reconciler: _reconciler(b, apiB),
      diagnostics: AppDiagnostics(sink: b.sink),
      onSignInRequired: () => fail('Authorized device asked to sign in'),
      createTimer: bClock.create,
    );
    addTearDown(aRuntime.close);
    addTearDown(bRuntime.close);
    final id = await _install(a, await _source(temporary, 'runtime'));
    await _nextSyncState(aRuntime, aRuntime.start);
    expect(
      await aRuntime.runAction((sync) => sync.startSyncing(id)),
      isA<SkillSynced>(),
    );
    final bBoot = await _nextSyncState(bRuntime, bRuntime.start);
    final bId = bBoot.installedSkillIds.single;
    final before = (await b.adapter.inspectRevisionSelections(bId))!.effective;
    final writesBefore = service.requests
        .where((r) => r.path.endsWith('/head'))
        .length;
    final revisions = a.app.snapshots.listen(
      (_) => aRuntime.onWorkspaceCommitted(),
    );
    addTearDown(revisions.cancel);
    await _publish(a, id, 'runtime revision');
    expect(
      service.requests.where((r) => r.path.endsWith('/head')),
      hasLength(writesBefore),
    );
    final aAfter = await _nextSyncState(
      aRuntime,
      () => aClock.fire(const Duration(seconds: 2)),
    );
    expect(aAfter.skill(id).status, CloudSkillSyncStatus.synced);
    expect(
      service.requests.where((r) => r.path.endsWith('/head')),
      hasLength(writesBefore + 1),
    );
    final bAfter = await _nextSyncState(bRuntime, bRuntime.onForeground);
    expect(bAfter.skill(bId).status, CloudSkillSyncStatus.synced);
    final received = (await b.adapter.inspectRevisionSelections(bId))!
        .effective;
    expect(received, isNot(before));
    expect(
      received,
      (await a.adapter.inspectRevisionSelections(id))!.effective,
    );
    expect(b.app.current!.skills.single.activations, isEmpty);

    for (final trigger in [
      bRuntime.onReconnect,
      bRuntime.onWake,
      () => bClock.fire(const Duration(minutes: 2)),
    ]) {
      final reads = service.requests.where((r) => r.path == '/v0/feed').length;
      await _nextSyncState(bRuntime, trigger);
      expect(
        service.requests.where((r) => r.path == '/v0/feed'),
        hasLength(reads + 1),
      );
    }

    await _publish(a, id, 'device A conflict');
    await _publish(b, bId, 'device B conflict');
    await _nextSyncState(
      aRuntime,
      () => aClock.fire(const Duration(seconds: 2)),
    );
    final conflicted = await _nextSyncState(bRuntime, bRuntime.onForeground);
    expect(
      conflicted.skill(bId).attention?.reason,
      AttentionReason.syncMergeConflict,
    );
    final localId = WorkspaceSkillId(bId);
    final prepublish = (await b.adapter.inspectRevisionSelections(bId))!
        .effective;
    final inspected = await bRuntime.runAction(
      (_) => b.app.inspectUpdateCandidateResolution(localId).completed,
    );
    final review =
        (inspected as WorkspaceCompleted<WorkspaceUpdateCandidateReview?>)
            .value!;
    expect(review.hasUnresolvedConflicts, isTrue);
    final resolved = await bRuntime.runAction(
      (_) => b.app
          .resolveUpdateCandidateConflicts(
            review: review,
            side: WorkspaceUpdateCandidateSide.incoming,
          )
          .completed,
    );
    expect(resolved, isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>());
    expect(
      (await b.adapter.inspectRevisionSelections(bId))!.effective,
      prepublish,
    );
    expect(
      await bRuntime.runAction((sync) async {
        expect(
          await b.app.publishUpdateCandidate(localId).completed,
          isA<WorkspaceCompleted<WorkspaceMutationReceipt>>(),
        );
        return sync.reconcileSkill(bId);
      }),
      isA<SkillSynced>(),
    );
    final aAfterMerge = await _nextSyncState(aRuntime, aRuntime.onForeground);
    expect(aAfterMerge.skill(id).status, CloudSkillSyncStatus.synced);
    expect(
      (await a.adapter.inspectRevisionSelections(id))!.effective,
      (await b.adapter.inspectRevisionSelections(bId))!.effective,
    );
  });

  test(
    'metadata and vocabulary applies cannot overwrite intervening local edits',
    () async {
      final fixture = await _open(temporary, 'metadata-guard');
      final value = await _install(
        fixture,
        await _source(temporary, 'guarded'),
      );
      final tag = _appValue(
        await fixture.app.createPersonalTag(name: 'Ｓtraße').completed,
      );
      final old = await fixture.adapter.inspectMetadata();
      expect(old.tags[tag.id]?.normalizedName, 'STRAßE');
      final commandHost = CommandHostDispatcher(
        writeCommandHandlers(
          snapshot: () => fixture.app.current,
          repository: () => fixture.app,
          updates: () => const SkillUpdateStatus(),
          agents: () async => [],
          members: () async => {},
        ),
      );
      final edit = await commandHost.dispatch(
        CommandRequest(
          command: 'note',
          arguments: {
            'selection': SkillSelection(all: true).toJson(),
            'note': {'set': 'Edited here'},
          },
        ),
      );
      expect(edit.ok, isTrue);
      _appValue(
        await fixture.app
            .updatePersonalTag(tagId: tag.id, name: 'Local tag')
            .completed,
      );
      final before = await fixture.adapter.inspectMetadata();
      expect(
        await fixture.adapter.applyMetadata(
          managedSkillId: value,
          expectedRevision: old.revision,
          favorite: true,
          note: 'Cloud note',
          tagIds: {},
        ),
        isA<WorkspaceApplyFailed>().having(
          (result) => result.code,
          'code',
          WorkspaceFailureCode.staleSnapshot,
        ),
      );
      expect(
        await fixture.adapter.deleteTag(
          expectedRevision: old.revision,
          localTagId: tag.id,
        ),
        isA<WorkspaceTagApplyFailed>().having(
          (result) => result.code,
          'code',
          WorkspaceFailureCode.staleSnapshot,
        ),
      );
      final after = await fixture.adapter.inspectMetadata();
      expect(after.revision, before.revision);
      expect(after.skills[value]?.note, 'Edited here');
      expect(after.tags[tag.id]?.name, 'Local tag');
      final changes = await fixture.adapter.inspectCommittedChanges(
        old.revision,
      );
      expect(changes.vocabularyChanged, isTrue);
      expect(changes.skillIds, {value});
    },
  );

  final serviceOrigin = Platform.environment['SKILLDECK_CLOUD_TEST_ORIGIN'];
  test(
    'T96 live enable, receive, purge and reject a stale Mac',
    skip: serviceOrigin == null,
    () async {
      await verifyT96LiveSync(
        temporary,
        serviceOrigin!,
        Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN']!,
      );
    },
  );

  test(
    'M4-7 real service round-trips a Workspace pack',
    skip: serviceOrigin == null
        ? 'Set SKILLDECK_CLOUD_TEST_ORIGIN to opt in'
        : false,
    () async {
      final token = Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN'];
      if (token == null || token.isEmpty) {
        fail('No test Cloud session supplied');
      }
      final client = http.Client();
      addTearDown(client.close);
      final origin = CloudServiceOrigin.parse(serviceOrigin!);
      final a = await _open(temporary, 'a-live');
      final b = await _open(temporary, 'b-live');
      final ra = _reconciler(a, await _api(client, origin, token));
      final rb = _reconciler(b, await _api(client, origin, token));
      final id = await _install(a, await _source(temporary, 'real-roundtrip'));
      addTearDown(() => ra.stopSyncing(id));
      await _publish(a, id, 'upload a real native Git pack');
      expect(await ra.startSyncing(id), isA<SkillSynced>());
      final lineage = (await ra.state.links()).single;
      final bResult = await rb.bootstrap();
      expect(bResult.completed, isTrue);
      expect(bResult.outcomes[lineage.lineageId], isA<SkillSynced>());
      final target = (await rb.state.links()).singleWhere(
        (link) => link.lineageId == lineage.lineageId,
      );
      expect(
        (await b.adapter.inspectRevisionSelections(target.managedSkillId))!
            .effective,
        (await a.adapter.inspectRevisionSelections(id))!.effective,
      );
    },
  );

  test(
    'M6 real service reconciles metadata and protects notes on two Workspaces',
    skip: serviceOrigin == null
        ? 'Set SKILLDECK_CLOUD_TEST_ORIGIN to opt in'
        : false,
    () async {
      final token = Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN'];
      if (token == null || token.isEmpty) {
        fail('No test Cloud session supplied');
      }
      final client = http.Client();
      addTearDown(client.close);
      final origin = CloudServiceOrigin.parse(serviceOrigin!);
      final a = await _open(temporary, 'm6-a');
      final b = await _open(temporary, 'm6-b');
      final aApi = await _api(client, origin, token);
      final aSync = _reconciler(a, aApi);
      FileSyncStateStore stateB() => FileSyncStateStore(
        supportDirectory: temporary.path,
        origin: origin,
        accountId: 'fixture-account',
        deviceId: 'b',
        onDiagnostic: (code) => fail(code.name),
      );
      final hook = _MetadataClient(client);
      final bToken = Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN_B'];
      final bApi = await _api(hook, origin, bToken ?? token);
      Future<void> requireEmptyAccount(CloudApi api) async {
        final tags = await api.readTags();
        final library = await api.listLibrary();
        if (tags is! CloudApiSuccess<TagVocabulary> ||
            tags.value.tags.isNotEmpty ||
            library is! CloudApiSuccess<LibraryPage> ||
            library.value.next != null ||
            library.value.lineages.any(
              (lineage) =>
                  lineage.state == LineageState.live && lineage.head != null,
            )) {
          fail('The metadata test requires a dedicated empty Cloud account.');
        }
      }

      await requireEmptyAccount(aApi);
      if (bToken != null) await requireEmptyAccount(bApi);
      Reconciler syncB() => Reconciler(
        api: bApi,
        workspace: b.adapter,
        state: stateB(),
        scratchDirectory: b.scratch,
      );
      var bSync = syncB();
      final aId = await _install(
        a,
        await _source(temporary, 'm6-roundtrip', name: 'm6-synced'),
      );
      final aSkill = WorkspaceSkillId(aId);
      _appValue(
        await a.app.setFavorite(skillId: aSkill, isFavorite: true).completed,
      );
      Future<void> save(_Fixture fixture, String id, String note) async {
        _appValue(
          await fixture.app
              .saveNote(skillId: WorkspaceSkillId(id), note: note)
              .completed,
        );
      }

      await save(a, aId, 'Original note');
      final tag = _appValue(
        await a.app.createPersonalTag(name: 'Research').completed,
      );
      _appValue(
        await a.app.createPersonalTag(name: 'Unused local tag').completed,
      );
      _appValue(
        await a.app.assignPersonalTag(skillId: aSkill, tagId: tag.id).completed,
      );

      expect(await aSync.startSyncing(aId), isA<SkillSynced>());
      addTearDown(() => aSync.stopSyncing(aId));
      Future<void> sync(Reconciler reconciler) async {
        await reconciler.checkLocalChanges();
        await reconciler.feedCheck();
      }

      await sync(aSync);
      final lineage = (await aSync.state.links()).single.lineageId!;
      final bootstrap = await bSync.bootstrap();
      expect(bootstrap.completed, isTrue);
      final bId = bootstrap.installedSkillIds.single;
      await sync(bSync);
      var bMetadata = await b.adapter.inspectMetadata();
      expect(bMetadata.skills[bId]?.favorite, isTrue);
      expect(bMetadata.skills[bId]?.note, 'Original note');
      final bTag = bMetadata.skills[bId]!.tagIds.single;
      expect(bMetadata.tags[bTag]?.name, 'Research');
      expect(
        bMetadata.tags.values.map((record) => record.name),
        isNot(contains('Unused local tag')),
      );

      final localOnly = WorkspaceSkillId(
        await _install(
          b,
          await _source(temporary, 'm6-device-only', name: 'm6-device-only'),
        ),
      );
      _appValue(
        await b.app
            .assignPersonalTag(skillId: localOnly, tagId: bTag)
            .completed,
      );
      _appValue(
        await a.app.updatePersonalTag(tagId: tag.id, name: 'Reading').completed,
      );
      await sync(aSync);
      await sync(bSync);
      bMetadata = await b.adapter.inspectMetadata();
      expect(bMetadata.tags[bTag]?.name, 'Reading');
      expect(bMetadata.skills[localOnly.value]?.tagIds, {bTag});

      final priority = _appValue(
        await a.app.createPersonalTag(name: 'Priority').completed,
      );
      _appValue(
        await a.app
            .assignPersonalTag(skillId: aSkill, tagId: priority.id)
            .completed,
      );
      await sync(aSync);
      await sync(bSync);
      final bPriority = (await b.adapter.inspectMetadata()).tags.values
          .singleWhere((tag) => tag.name == 'Priority')
          .id;
      final vocabulary =
          (await aApi.readTags() as CloudApiSuccess<TagVocabulary>).value;
      final readingCloud = vocabulary.tags.values.singleWhere(
        (tag) => tag.name == 'Reading',
      );
      final priorityCloud = vocabulary.tags.values.singleWhere(
        (tag) => tag.name == 'Priority',
      );
      Future<CloudTag> rename(CloudTag tag, String name) async =>
          (await aApi.renameTag(
            tag.id,
            expectedVersion: tag.nameVersion,
            name: name,
          ) as CloudApiSuccess<CloudTag>).value;
      final temporaryName = await rename(readingCloud, 'Intermediate');
      await rename(priorityCloud, 'Reading');
      await rename(temporaryName, 'Priority');
      await sync(bSync);
      bMetadata = await b.adapter.inspectMetadata();
      expect(bMetadata.tags[bTag]?.name, 'Priority');
      expect(bMetadata.tags[bPriority]?.name, 'Reading');
      expect(bMetadata.skills[bId]?.tagIds, {bTag, bPriority});
      expect(bMetadata.skills[localOnly.value]?.tagIds, {bTag});
      await sync(aSync);

      await save(a, aId, 'Accepted note');
      await save(b, bId, 'Offline note');
      bSync = syncB();
      await sync(aSync);
      await sync(bSync);
      final pair = bSync.metadataAttention[bId]!.note!.conflict!;
      expect(
        [pair.accepted.text, pair.incoming.text],
        ['Accepted note', 'Offline note'],
      );
      await save(b, bId, 'Third local candidate');
      await sync(bSync);
      final review = bSync.metadataAttention[bId]!;
      expect(review.hasUnsubmittedLocalNote, isTrue);
      expect(review.localNote, 'Third local candidate');

      const selected = 'Accepted note\n\nThird local candidate';
      hook.failResolution = true;
      expect(
        await bSync.resolveNoteConflict(
          bId,
          expectedVersion: review.note!.version,
          expectedLocalNote: review.localNote,
          value: selected,
        ),
        isNot(isA<SkillSynced>()),
      );
      expect((await b.adapter.inspectMetadata()).skills[bId]?.note, selected);
      final current = bSync.metadataAttention[bId]!;
      expect(current.localNote, selected);
      hook.beforeResolve = () => save(b, bId, 'Edit while resolving');
      await bSync.resolveNoteConflict(
        bId,
        expectedVersion: current.note!.version,
        expectedLocalNote: current.localNote,
        value: selected,
      );
      final remoteNote = await aApi.readNote(lineage);
      expect(remoteNote, isA<CloudApiSuccess<CloudNote>>());
      expect((remoteNote as CloudApiSuccess<CloudNote>).value.value, selected);
      expect(
        (await b.adapter.inspectMetadata()).skills[bId]?.note,
        'Edit while resolving',
      );
      expect(bSync.metadataAttention[bId]?.localNote, 'Edit while resolving');

      final beforeDeletion = a.app.current!.revision;
      final deleted = _appValue(
        await a.app.deletePersonalTags([tag.id, priority.id]).completed,
      );
      expect(deleted.revision, beforeDeletion + 1);
      final changes = await a.adapter.inspectCommittedChanges(
        beforeDeletion.toString(),
      );
      expect(changes.vocabularyChanged, isTrue);
      expect(changes.skillIds, {aId});

      await sync(aSync);
      await sync(bSync);
      bMetadata = await b.adapter.inspectMetadata();
      expect(bMetadata.tags.containsKey(bTag), isFalse);
      expect(bMetadata.tags.containsKey(bPriority), isFalse);
      expect(bMetadata.skills[bId]?.tagIds, isEmpty);
      expect(bMetadata.skills[localOnly.value]?.tagIds, isEmpty);
    },
  );
}

T _appValue<T>(WorkspaceCompletion<T> result) =>
    (result as WorkspaceCompleted<T>).value;

final class _MetadataClient extends http.BaseClient {
  _MetadataClient(this._delegate);

  final http.Client _delegate;
  Future<void> Function()? beforeResolve;
  bool failResolution = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/metadata/note/resolve')) {
      if (failResolution) {
        failResolution = false;
        return http.StreamedResponse(const Stream.empty(), 503);
      }
      final action = beforeResolve;
      beforeResolve = null;
      await action?.call();
    }
    return _delegate.send(request);
  }
}

Future<CloudSyncState> _nextSyncState(
  CloudSyncRuntime runtime,
  void Function() trigger,
) {
  final result = runtime.watch().skip(1).firstWhere((state) => !state.checking);
  trigger();
  return result;
}

final class _RuntimeClock {
  final _timers = <Duration, _RuntimeTimer>{};

  Timer create(Duration duration, void Function() fire) =>
      _timers[duration] = _RuntimeTimer(fire);

  void fire(Duration duration) => _timers[duration]!.fire();
}

final class _RuntimeTimer implements Timer {
  _RuntimeTimer(this._callback);
  final void Function() _callback;

  @override
  bool isActive = true;
  @override
  int tick = 0;

  @override
  void cancel() => isActive = false;

  void fire() {
    expect(isActive, isTrue);
    cancel();
    tick++;
    _callback();
  }
}

Future<void> verifyActivationSync(
  Directory temporary,
  http.Client client,
  CloudServiceOrigin origin,
  String tokenA,
  String tokenB, {
  bool live = false,
}) async {
  for (final slug in ['first', 'second']) {
    await Directory(p.join(temporary.path, 'home-$slug', '.codex'))
        .create(recursive: true);
  }
  await Directory(p.join(temporary.path, 'home-first', '.claude'))
      .create(recursive: true);
  final custom = await Directory(
    p.join(temporary.path, 'home-first', '.custom', 'skills'),
  ).create(recursive: true);
  final a = await _open(
    temporary,
    'first',
    agents: [
      backend.AgentDefinition(
        id: 'private-agent',
        displayName: 'Private Agent',
        platforms: {
          for (final platform in backend.DesktopPlatform.values)
            platform: backend.AgentPlatformDefinition(
              globalSkillsPath: custom.path,
              detectionPaths: [
                backend.AgentDetectionPath.absolute(custom.path),
              ],
            ),
        },
      ),
    ],
  );
  final b = await _open(temporary, 'second');
  final apiA = await _api(client, origin, tokenA),
      apiB = await _api(client, origin, tokenB);
  if (live) {
    final state =
        (await apiA.readSyncState()
                as CloudApiSuccess<({bool enabled, int epoch})>)
            .value;
    final epoch = state.enabled
        ? state.epoch
        : (await apiA.setSyncState(
            true,
            state.epoch,
          ) as CloudApiSuccess<({bool enabled, int epoch})>).value.epoch;
    apiA.syncEpoch = epoch;
    apiB.syncEpoch = epoch;
  }
  final first = _reconciler(a, apiA), second = _reconciler(b, apiB);
  final id = await _install(
    a,
    await _source(temporary, 'activation', name: 'pdf'),
  );
  final local = WorkspaceSkillId(id);
  expect((await first.bootstrap()).completed, isTrue);
  expect(await first.startSyncing(id), isA<SkillSynced>());
  final lineage = (await first.state.links()).single.lineageId!;
  Future<Map<String, CloudActivation>> entries() async =>
      (await apiA.readMetadata(
        lineage,
      ) as CloudApiSuccess<LineageMetadata>).value.activations!;
  final before = await entries();
  expect(before.keys, containsAll(['codex', 'claude-code']));
  expect(before['codex']!.enabled, isFalse);
  final project = await Directory(p.join(temporary.path, 'project')).create();
  _appValue(
    await a.app
        .registerProjectRoot(id: 'test-project', path: project.path)
        .completed,
  );
  _appValue(
    await a.app
        .activate(
          skillIds: {local},
          scope: WorkspaceScope.project,
          projectRootId: 'test-project',
          agentIds: {'codex'},
        )
        .completed,
  );
  final customActivation = await a.app
      .activate(
        skillIds: {local},
        scope: WorkspaceScope.global,
        agentIds: {'private-agent'},
        activationMethod: WorkspaceActivationMethod.copy,
      )
      .completed;
  if (customActivation case WorkspaceFailed(:final failure)) {
    fail('custom activation: ${failure.code.name}');
  }
  _appValue(customActivation);
  await first.checkLocalChanges();
  final afterLocalOnly = await entries();
  expect(afterLocalOnly.containsKey('private-agent'), isFalse);
  expect(afterLocalOnly['codex']!.version, before['codex']!.version);
  expect((await second.bootstrap()).completed, isTrue);
  final peer = b.app.current!.skills.single.id;
  final available = await b.adapter.activationGroups(peer.value);
  expect(
    available.expand((group) => group.agents.keys),
    isNot(contains('claude-code')),
  );
  final target = available.singleWhere(
    (group) => group.agents.containsKey('codex'),
  );
  expect(p.isWithin(temporary.path, target.location), isTrue);
  final file = File(p.join(target.location, 'pdf', 'SKILL.md'));
  await file.parent.create(recursive: true);
  await file.writeAsString('unmanaged peer content');
  _appValue(
    await a.app
        .activate(
          skillIds: {local},
          scope: WorkspaceScope.global,
          agentIds: {'codex', 'claude-code'},
        )
        .completed,
  );
  expect((await first.checkLocalChanges()).succeeded, isTrue);
  final enabled = await entries();
  expect(enabled['codex']!.enabled, isTrue);
  expect((await second.feedCheck()).succeeded, isTrue);
  expect(
    second.activationAttention[peer.value],
    ActivationAttentionReason.occupied,
  );
  expect(await file.readAsString(), 'unmanaged peer content');
  expect((await entries())['codex']!.version, enabled['codex']!.version);
  // The user moves their unmanaged folder aside, then retries the same entry.
  await file.parent.rename(p.join(temporary.path, 'preserved-unmanaged'));
  // The same retry can take over identical unmanaged content through the ordinary API.
  await file.parent.create(recursive: true);
  await File(p.join(temporary.path, 'source-activation', 'SKILL.md'))
      .copy(file.path);
  await second.reconcileSkill(peer.value);
  expect(second.activationAttention, isEmpty);
  expect(await file.readAsString(), contains('name: pdf'));
  expect(
    (await b.adapter.activationGroups(peer.value))
        .singleWhere((g) => g.agents.containsKey('codex'))
        .enabled,
    isTrue,
  );
  await second.checkLocalChanges();
  final after = await entries();
  for (final agent in ['codex', 'claude-code']) {
    expect(after[agent]!.version, enabled[agent]!.version);
  }
  final sourceGroup = (await a.adapter.activationGroups(id))
      .singleWhere((g) => g.agents.containsKey('codex'));
  _appValue(
    await a.app
        .deactivate(skillIds: {local}, locations: {sourceGroup.location})
        .completed,
  );
  await first.checkLocalChanges();
  await second.feedCheck();
  expect(await file.exists(), isFalse);
  expect((await entries())['codex']!.enabled, isFalse);
  expect(
    a.app.current!
        .findSkillById(local)!
        .activations
        .any((a) => a.scope == WorkspaceScope.project),
    isTrue,
  );
}

Future<void> verifyT96LiveSync(
  Directory temporary,
  String serviceOrigin,
  String token,
) async {
  final client = http.Client();
  addTearDown(client.close);
  final origin = CloudServiceOrigin.parse(serviceOrigin);
  final a = await _open(temporary, 'epoch-a');
  final b = await _open(temporary, 'epoch-b');
  final id = await _install(a, await _source(temporary, 'epoch-skill'));
  final otherId = await _install(
    a,
    await _source(temporary, 'remote-occupied', name: 'occupied'),
  );
  final occupiedId = await _install(
    b,
    await _source(temporary, 'local-occupied', name: 'occupied'),
  );
  await _publish(a, otherId, 'remote occupied content');
  await _publish(b, occupiedId, 'local occupied content');
  final localOccupiedHash = b.app.current!
      .findSkillById(WorkspaceSkillId(occupiedId))!
      .currentRevision
      .contentHash;
  Future<CloudSyncRuntime> mac(_Fixture fixture, String device) async {
    final store = FileSyncStateStore(
      supportDirectory: fixture.scratch,
      origin: origin,
      accountId: 'owner',
      deviceId: device,
      onDiagnostic: (_) => fail('state'),
    );
    final api = await _api(client, origin, token);
    final runtime = CloudSyncRuntime(
      accountId: 'owner',
      masterEnabled: false,
      reconciler: Reconciler(
        api: api,
        workspace: fixture.adapter,
        state: store,
        isEligible: store.eligible,
        scratchDirectory: fixture.scratch,
      ),
      purge: (_) => store.clearAccount(),
      diagnostics: AppDiagnostics.disabled(),
      onSignInRequired: () => fail('unexpected auth'),
    );
    addTearDown(runtime.close);
    return runtime;
  }

  final first = await mac(a, 'a'), second = await mac(b, 'b');
  final cancel = Completer<void>();
  final initial = await first.preview(cancel.future);
  expect(initial.uploads, {id, otherId});
  expect(
    await first.enable(initial.epoch, initial.enabled, initial.uploads),
    isTrue,
  );
  await first.initialUploads;
  final download = await second.preview(cancel.future);
  expect(download.downloads, 1);
  expect(download.conflicts, 1);
  expect(
    await second.enable(download.epoch, download.enabled, download.uploads),
    isTrue,
  );
  await second.initialUploads;
  await second
      .watch()
      .firstWhere((state) => state.bootstrapCompleted)
      .timeout(const Duration(seconds: 20));
  final bId = b.app.current!.skills
      .singleWhere((skill) => skill.id.value != occupiedId)
      .id
      .value;
  final occupied = b.app.current!.findSkillById(WorkspaceSkillId(occupiedId))!;
  expect(occupied.currentRevision.contentHash, localOccupiedHash);
  expect(occupied.activations, isEmpty);
  Future<void> choose(
    _Fixture fixture,
    CloudSyncRuntime runtime,
    String id,
    WorkspaceUpdateCandidateSide side,
  ) async {
    final review = await _candidateReview(fixture, WorkspaceSkillId(id));
    _appValue(
      await fixture.app
          .resolveUpdateCandidateConflicts(
            review: review,
            side: side,
            wholeSkill: true,
          )
          .completed,
    );
    expect(await runtime.reconcileSkill(id), isA<SkillSynced>());
  }

  await choose(b, second, occupiedId, WorkspaceUpdateCandidateSide.current);
  expect(await first.reconcileSkill(otherId), isA<SkillSynced>());
  expect(
    a.app.current!
        .findSkillById(WorkspaceSkillId(otherId))!
        .currentRevision
        .contentHash,
    localOccupiedHash,
  );

  expect(
    (await b.adapter.inspectRevisionSelections(bId))!.effective,
    (await a.adapter.inspectRevisionSelections(id))!.effective,
  );
  await _publish(a, id, 'edit from first Mac');
  await _publish(b, bId, 'edit from second Mac');
  expect(await first.reconcileSkill(id), isA<SkillSynced>());
  final conflict = await second.reconcileSkill(bId);
  expect(
    conflict,
    isA<SyncNeedsAttention>().having(
      (reason) => reason.reason,
      'reason',
      AttentionReason.syncMergeConflict,
    ),
  );
  final chosenHash = a.app.current!
      .findSkillById(WorkspaceSkillId(id))!
      .currentRevision
      .contentHash;
  await choose(b, second, bId, WorkspaceUpdateCandidateSide.incoming);
  expect(await first.reconcileSkill(id), isA<SkillSynced>());
  expect(
    b.app.current!
        .findSkillById(WorkspaceSkillId(bId))!
        .currentRevision
        .contentHash,
    chosenHash,
  );
  expect(
    (await b.adapter.inspectRevisionSelections(bId))!.effective,
    (await a.adapter.inspectRevisionSelections(id))!.effective,
  );
  expect(await first.disable(), isTrue);
  second.syncNow();
  await second
      .watch()
      .firstWhere((state) => !state.running)
      .timeout(const Duration(seconds: 20));
  expect(second.masterEnabled, isFalse);
  expect(
    a.app.current!.skills.map((s) => s.id.value),
    containsAll([id, otherId]),
  );
  expect(
    b.app.current!.skills.map((s) => s.id.value),
    containsAll([bId, occupiedId]),
  );
  final api = await _api(client, origin, token);
  final off =
      (await api.readSyncState()
              as CloudApiSuccess<({bool enabled, int epoch})>)
          .value;
  expect(off.enabled, isFalse);
  final billing =
      (await api.readEntitlements() as CloudApiSuccess<BillingAccount>).value;
  expect(billing.syncUsedBytes, 0);
  cancel.complete();
}

Future<CloudApi> _api(
  http.Client client,
  CloudServiceOrigin origin,
  String token,
) async {
  final sessions = InMemoryCloudSessionStore();
  await sessions.write(StoredCloudSession(origin: origin, token: token));
  return CloudApi(client: client, origin: origin, sessions: sessions);
}

Reconciler _reconciler(
  _Fixture fixture,
  CloudApi api, {
  InMemorySyncStateStore? state,
}) => Reconciler(
  api: api,
  workspace: fixture.adapter,
  state: state ?? InMemorySyncStateStore(),
  scratchDirectory: fixture.scratch,
);

Future<WorkspaceUpdateCandidateReview> _candidateReview(
  _Fixture fixture,
  WorkspaceSkillId id,
) async {
  final inspected = await fixture.app
      .inspectUpdateCandidateResolution(id)
      .completed;
  return (inspected as WorkspaceCompleted<WorkspaceUpdateCandidateReview?>)
      .value!;
}

typedef _Fixture = ({
  backend.SkillsRepository repository,
  OwnershipGatedSkillsWorkspaceRepository app,
  WorkspaceSyncAdapter adapter,
  RecordingAppDiagnosticSink sink,
  String scratch,
  AgentRootOwnershipCoordinator coordinator,
});

Future<_Fixture> _open(
  Directory temporary,
  String slug, {
  SkillsWorkspaceRepository? ownershipRepository,
  List<backend.AgentDefinition> agents = const [],
}) async {
  final location = p.join(temporary.path, slug);
  final home = await Directory(p.join(temporary.path, 'home-$slug')).create();
  final repository = backend.createSkillsRepository(
    backend.SkillsRepositoryConfiguration(
      rootPath: location,
      agentHomePath: home.path,
      additionalAgents: agents,
    ),
  );
  final raw = PackageSkillsWorkspaceRepository(backend: repository);
  final sink = RecordingAppDiagnosticSink();
  final diagnostics = AppDiagnostics(sink: sink);
  final diagnostic = DiagnosticSkillsWorkspaceRepository(
    delegate: raw,
    diagnostics: diagnostics,
    failureReporter: AppFailureReporter(diagnostics),
  );
  final coordinator = AgentRootOwnershipCoordinator(
    repository: ownershipRepository ?? diagnostic,
    repairService: _NoRepair(),
    reviewPresenter: _NoRepair(),
  );
  final app = OwnershipGatedSkillsWorkspaceRepository(
    delegate: diagnostic,
    coordinator: coordinator,
  );
  addTearDown(app.close);
  expect(await app.open(), isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>());
  final identity = await CloudDeviceIdentity.load(
    p.join(temporary.path, 'support-$slug'),
  );
  return (
    repository: repository,
    app: app,
    adapter: WorkspaceSyncAdapter(
      repository: app,
      deviceLabel: slug,
      deviceIdentity: identity,
    ),
    sink: sink,
    scratch: p.join(temporary.path, 'scratch-$slug'),
    coordinator: coordinator,
  );
}

Future<String> _source(
  Directory temporary,
  String slug, {
  String name = 'cloud-fixture',
}) async {
  final source = await Directory(p.join(temporary.path, 'source-$slug'))
      .create();
  await File(p.join(source.path, 'SKILL.md')).writeAsString(
    '---\nname: $name\ndescription: Native pack sync fixture\n---\n# Fixture $slug\n',
  );
  return source.path;
}

Future<String> _install(
  _Fixture fixture,
  String source, {
  WorkspaceSourceKind kind = WorkspaceSourceKind.local,
}) async {
  final result = await fixture.app
      .install(
        WorkspaceInstallRequest(
          source: SkillSourceInput(kind: kind, locator: source),
          scope: WorkspaceScope.global,
          storeOnly: true,
        ),
      )
      .completed;
  if (result case WorkspaceFailed(:final failure)) {
    fail('Fixture install failed: ${failure.code.name}');
  }
  return ((result as WorkspaceCompleted<WorkspaceInstallAttempt>).value
          as WorkspaceInstallCompleted)
      .receipt
      .affectedSkillIds
      .single
      .value;
}

Future<void> _editDraft(_Fixture fixture, String id, String text) async {
  final draft = _backendValue(
    await fixture.repository
        .ensureDraft(
          backend.EnsureDraftRequest(
            managedSkillId: backend.ManagedSkillId(id),
          ),
        )
        .completed,
  );
  await File(p.join(draft.path, 'body.md')).writeAsString(text);
}

Future<void> _publish(_Fixture fixture, String id, String text) async {
  await _editDraft(fixture, id, text);
  _backendValue(
    await fixture.repository
        .publishDraft(
          backend.PublishDraftRequest(
            managedSkillId: backend.ManagedSkillId(id),
          ),
        )
        .completed,
  );
}

T _backendValue<T>(backend.SkillsResult<T> result) => result.fold(
  onSuccess: (success) => success.value,
  onFailure: (failure) => throw StateError(failure.code.name),
  onCommittedFinalizationPending: (_) =>
      throw StateError('finalization pending'),
);

final class _NoRepair
    implements
        AgentRootOwnershipRepairService,
        AgentRootOwnershipReviewPresenter {
  @override
  Future<AgentRootOwnershipRepairOutcome> repair({
    required WorkspaceAgentRootOwnershipAudit audit,
    required Set<String> reviewedRootPaths,
  }) async => throw StateError('Ownership repair not part of this fixture');

  @override
  Future<Set<String>?> review(WorkspaceAgentRootOwnershipAudit audit) async =>
      throw StateError('Ownership review not part of this fixture');
}

// Read fixture only: Workspace intentionally forbids renaming via Draft publish.
// Empty locator exercises the adapter's declared-name display-label fallback.
final class _RenamedSourceRead implements SkillsWorkspaceRepository {
  _RenamedSourceRead(this.delegate, this.name);
  final SkillsWorkspaceRepository delegate;
  final String name;
  @override
  SkillsWorkspaceSnapshot get current {
    final original = delegate.current!;
    return SkillsWorkspaceSnapshot(
      revision: original.revision,
      projectRoots: original.projectRoots,
      skills: [
        for (final skill in original.skills)
          WorkspaceSkill(
            id: skill.id,
            slotKey: skill.slotKey,
            declaredName: name,
            displayName: skill.displayName,
            description: skill.description,
            source: const SkillSourceProvenance(
              kind: WorkspaceSourceKind.local,
              locator: '',
            ),
            currentRevision: skill.currentRevision,
            activations: skill.activations,
          ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  WorkspaceTask<WorkspaceRevisionSelections> inspectRevisionSelections(
    Set<WorkspaceSkillId> ids,
  ) => delegate.inspectRevisionSelections(ids);
}

Future<String> _fixtureGit(Directory directory, List<String> args) async {
  final result = await Process.run('git', [
    '-C',
    directory.path,
    '-c',
    'user.name=SkillDeck',
    '-c',
    'user.email=noreply@skilldeck.cc',
    '-c',
    'core.hooksPath=/dev/null',
    '-c',
    'commit.gpgSign=false',
    ...args,
  ]);
  if (result.exitCode != 0) {
    throw StateError('Fixture Git command failed: ${args.first}');
  }
  return (result.stdout as String).trim();
}

Future<void> _fixtureStoreRelease(
  FakeCloudService cloud,
  Directory donor,
  int n,
) async {
  await File(p.join(donor.path, 'SKILL.md')).writeAsString(
    '---\nname: store-fixture\ndescription: Native Store fixture\n---\nRelease ${n == 3 ? 2 : n}\n',
  );
  final contentVersion = n == 3 ? 2 : n;
  await File(p.join(donor.path, 'body.md'))
      .writeAsString('Release $contentVersion\n');
  await _fixtureGit(donor, ['add', 'SKILL.md', 'body.md']);
  await _fixtureGit(donor, [
    'commit',
    '--quiet',
    '--allow-empty',
    '-m',
    'Release $n',
  ]);
  final commit = await _fixtureGit(donor, ['rev-parse', 'HEAD']);
  final tree = await _fixtureGit(donor, ['rev-parse', 'HEAD^{tree}']);
  final prefix = p.join(donor.parent.path, 'store-pack-$n');
  final hash = await _fixtureGit(donor, ['pack-objects', '--all', prefix]);
  final bytes = await File('$prefix-$hash.pack').readAsBytes();
  final pack = {
    'sha256': sha256.convert(bytes).toString(),
    'size': bytes.length,
  };
  final date = '2026-12-0${n}T00:00:00Z';
  final releaseId = 'rel_$n';
  final release = <String, Object?>{
    'channelId': 'ch_fixture',
    'releaseId': releaseId,
    'version': '1.0.$n',
    'commit': commit,
    'state': 'available',
    'publishedAt': date,
    'withdrawnAt': null,
    'manifest': {
      'schema': 1,
      'name': 'store-fixture',
      'tree': tree,
      'entitlement': null,
      'minAppVersion': null,
    },
    'pack': pack,
    'archive': pack,
    'files': <Object?>[],
    'notes': {'en': 'Release $n'},
  };
  cloud.storeChannels['ch_fixture'] = {
    'channelId': 'ch_fixture',
    'slug': 'store-fixture',
    'tier': 'free',
    'version': n,
    'updatedAt': date,
    'latest': release,
    'listing': {
      'listed': true,
      'rank': 0,
      'categories': ['video'],
      'locales': {
        'en': {'title': 'Store Fixture', 'summary': 'Fixture', 'body': ''},
      },
      'media': <Object?>[],
    },
  };
  cloud.storeReleases[('ch_fixture', releaseId)] = release;
  cloud.storePacks[('ch_fixture', releaseId)] = bytes;
  cloud.storeChanges.add({'kind': 'channel', 'id': 'ch_fixture', 'version': n});
}
