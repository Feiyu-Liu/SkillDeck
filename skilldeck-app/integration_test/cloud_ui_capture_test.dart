// Native, synthetic-data-only Cloud UI inventory. No production state is opened.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:next_ui/next_ui.dart' show MyTopProgressiveBlur;

import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:skills_manager/features/skills/activation_location_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:skills_cloud/skills_cloud.dart' as cloud;
import 'package:skills_cloud/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/settings/presentation/view_models/appearance_mode.dart';
import 'package:skills_manager/features/skills/device_agents_providers.dart';
import 'package:skills_manager/features/skills/models/installed_skill.dart';
import 'package:skills_manager/features/skills/presentation/view_models/skill_browser_view_model.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/theme/app_button_theme.dart';
import 'package:skills_manager/features/skills/models/workspace_review.dart';
import 'package:window_manager/window_manager.dart';
import 'package:skills_manager/features/settings/presentation/widgets/settings_layout.dart';

import '../test/support/fake_skill_browser_repository.dart';
import '../test/support/fake_skills_workspace_repository.dart';
import '../test/support/skills_manager_test_app.dart';

const _account = 'review-account';
final _origin = cloud.CloudServiceOrigin.parse('https://cloud.example.test');

final class _SessionStore implements cloud.CloudSessionStore {
  cloud.StoredCloudSession? session = cloud.StoredCloudSession(
    origin: _origin,
    token: 'synthetic-session',
    account: cloud.CloudAccount(
      id: _account,
      email: 'review@example.test',
      sessionExpiresAt: DateTime.utc(2027, 12),
    ),
  );
  bool failDelete = false;
  bool failRead = false;
  Completer<cloud.StoredCloudSession?>? reading;
  Completer<void>? deleting;
  @override
  Future<cloud.StoredCloudSession?> read(
    cloud.CloudServiceOrigin origin,
  ) async {
    if (failRead) throw StateError('synthetic_read_failure');
    return reading == null ? session : await reading!.future;
  }

  @override
  Future<void> write(cloud.StoredCloudSession value) async {
    session = value;
  }

  @override
  Future<void> delete(cloud.CloudServiceOrigin origin) async {
    if (failDelete) throw StateError('synthetic_failure');
    if (deleting != null) await deleting!.future;
    session = null;
  }
}

WorkspaceSkill _skill(String name) => WorkspaceSkill(
  id: WorkspaceSkillId(name == 'Review' ? 'skill-0' : name),
  slotKey: name,
  declaredName: name,
  displayName: name,
  description:
      'Reusable guidance for reviewing changes and preparing a release.',
  source: const SkillSourceProvenance(
    kind: WorkspaceSourceKind.git,
    locator: 'https://example.test/team/skills',
  ),
  currentRevision: SkillRevision(
    contentHash: 'a' * 64,
    fileCount: 1,
    byteSize: 120,
    acquiredAt: DateTime.utc(2026, 11, 28),
  ),
  activations: [],
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  setUpAll(() async {
    // Capture-only: rapid root replacement can crash Flutter 3.50 native AX traversal.
    binding.platformDispatcher.semanticsEnabledTestValue = false;
    await MyTopProgressiveBlur.precache();
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(800, 600));
    await windowManager.setOpacity(1);
    await windowManager.show();
    await Future<void>.delayed(const Duration(seconds: 1));
  });
  testWidgets(
    'capture Cloud states in the real App shell',
    (tester) async {
      final output = Directory(
        const String.fromEnvironment('SKILLDECK_CAPTURE_DIRECTORY'),
      );
      await output.create(recursive: true);
      const captureItem = String.fromEnvironment('SKILLDECK_CAPTURE_ITEM');
      const captureVariant = String.fromEnvironment(
        'SKILLDECK_CAPTURE_VARIANT',
      );
      final manifest = File('${output.path}/capture-inventory.json');
      final inventory = <Map<String, Object?>>[
        if (captureItem.isNotEmpty && await manifest.exists())
          for (final row in jsonDecode(await manifest.readAsString()) as List)
            if ((row as Map)['item'] != captureItem)
              Map<String, Object?>.from(row),
      ];
      final scenarios = <(String, String)>[
        for (final state in [
          'signed-in',
          'checking-session',
          'session-read-failed',
          'offline',
          'signing-out',
          'sign-out-failed',
          'metadata-unavailable',
          'exclusions-empty',
          'exclusions-two',
        ])
          ('settings', state),
        for (final state in [
          'device-only',
          'synced',
          'waiting',
          'applying',
          'attention',
          'metadata-waiting',
          'note-too-large',
        ])
          ('skill-row', state),
        for (final state in [
          'device-only',
          'synced',
          'waiting',
          'applying',
          ...cloud.AttentionReason.values.map((r) => r.name),
          'note-too-large',
        ])
          ('skill-detail', state),
        for (final frame in [
          'signed-out',
          'off',
          'enable',
          'on',
          'working',
          'disable',
          'received',
          'detail',
          'conflict',
        ])
          ('t96', frame),
        for (final state in [
          'legacy',
          'normal',
          'warning',
          'free-full',
          'pro-full',
          'enable-full',
          'enable-over',
        ])
          ('t98', state),
        ('t97', 'settings'),
        ('t97', 'received'),
        for (final name in ['inactive-with-skills', 'inactive-empty'])
          ('sync-all-and-inactive', name),
        ('notices', 'storage-limit'),
        ('notices', 'stopped'),
        ('new-device', 'three-skills'),
        ('new-device', 'loading-agents'),
        ('new-device', 'no-agents'),
        ('attention-actions', 'incomingDraft'),
        ('tag-limit', 'name'),
        ('tag-limit', 'vocabulary'),
        for (final name in [
          'removedWithDraft--remove',
          'sourceReplacedWithLocalChanges--acceptReplacement',
          'slotOccupied--replaceOccupied',
          'missingAfterReset--keepDeviceOnly',
          'tooLarge--stop',
        ])
          ('confirmation', name),
        ('conflict-review', 'syncMergeConflict'),
        ('incoming-review', 'incomingDraft'),
        ('incoming-review', 'incomingDraft--empty'),
        ('incoming-review', 'incomingDraft--binary'),
        ('note-review', 'two-texts'),
        ('note-review', 'empty-note'),
        ('note-review', 'named-device'),
        ('note-review', 'three-texts'),
      ];
      for (final locale in ['en', 'zh']) {
        for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
          for (final (item, state) in scenarios.where(
            (entry) => captureItem.isEmpty || entry.$1 == captureItem,
          )) {
            if (captureVariant.isNotEmpty &&
                !captureVariant
                    .split(',')
                    .contains('$state-$locale-${mode.name}')) {
              continue;
            }
            debugPrint('CLOUD_CAPTURE: $item/$state $locale ${mode.name}');
            final syncAllCapture = item == 'sync-all-and-inactive';
            final inactiveListCapture =
                syncAllCapture && state.startsWith('inactive-');
            final quota = item == 't98';
            final refused =
                quota && (state == 'free-full' || state == 'pro-full');
            final enableQuota = quota && state.startsWith('enable-');
            final pro = quota && state == 'pro-full';
            const mb = 1024 * 1024;
            final limit = (pro ? 2048 : 100) * mb;
            if (quota || syncAllCapture || item == 't96' || item == 't97') {
              SharedPreferencesAsyncPlatform.instance =
                  InMemorySharedPreferencesAsync.empty();
            }
            final service = FakeCloudService();
            final workspace = FakeSyncWorkspace();
            final local = workspace.seed(
              source: cloud.PortableSource.git(
                locator: 'https://example.test/team/skills',
              ),
              name: 'Review',
            );
            final scratch = await Directory.systemTemp.createTemp(
              'cloud-ui-capture-',
            );
            final syncStore = cloud.InMemorySyncStateStore();
            final cloudSessions = cloud.InMemoryCloudSessionStore();
            await cloudSessions.write(
              cloud.StoredCloudSession(
                origin: _origin,
                token: service.session(_account),
              ),
            );
            if (item == 't96' && ['enable', 'disable'].contains(state)) {
              final donor = FakeSyncWorkspace();
              final sync = cloud.Reconciler(
                api: cloud.CloudApi(
                  client: service.client,
                  origin: _origin,
                  sessions: cloudSessions,
                ),
                workspace: donor,
                state: cloud.InMemorySyncStateStore(),
                scratchDirectory: scratch.path,
              );
              for (final name in ['Review', 'Other Mac Skill']) {
                final skill = donor.seed(
                  source: cloud.PortableSource.git(
                    locator: 'https://example.test/other',
                  ),
                  name: name,
                );
                await sync.startSyncing(skill.id);
              }
              workspace.seed(
                source: cloud.PortableSource.git(
                  locator: 'https://example.test/local',
                ),
                name: 'Release',
              );
            }
            final runtime = CloudSyncRuntime(
              accountId: _account,
              masterEnabled:
                  !enableQuota &&
                  (item != 't96' ||
                      !['off', 'enable', 'signed-out'].contains(state)),
              reconciler: cloud.Reconciler(
                api: cloud.CloudApi(
                  client: refused
                      ? MockClient((request) async {
                          if (request.method == 'PUT' &&
                              request.url.path.contains('/packs/')) {
                            return http.Response(
                              '{"error":"storageLimitReached"}',
                              403,
                            );
                          }
                          final forwarded =
                              http.Request(request.method, request.url)
                                ..headers.addAll(request.headers)
                                ..bodyBytes = request.bodyBytes;
                          return http.Response.fromStream(
                            await service.client.send(forwarded),
                          );
                        })
                      : item != 't96' && !enableQuota
                      ? service.client
                      : MockClient((request) async {
                          if (request.url.path == '/v0/sync') {
                            return http.Response(
                              '{"state":"on","epoch":1}',
                              200,
                            );
                          }
                          return service.client.get(
                            request.url,
                            headers: request.headers,
                          );
                        }),
                  origin: _origin,
                  sessions: cloudSessions,
                ),
                workspace: workspace,
                state: syncStore,
                scratchDirectory: scratch.path,
              ),
              diagnostics: AppDiagnostics.disabled(),
              onSignInRequired: () {},
            );
            final store = _SessionStore()
              ..failDelete = state == 'sign-out-failed'
              ..failRead = state == 'session-read-failed';
            if (state == 'signed-out') store.session = null;
            if (state == 'checking-session') {
              store.reading = Completer<cloud.StoredCloudSession?>();
            }
            final targetLoading =
                Completer<
                  WorkspaceCompletion<List<WorkspaceActivationTarget>>
                >();
            if (state == 'signing-out') store.deleting = Completer<void>();
            final client = MockClient((request) async {
              if (state == 'offline') throw http.ClientException('offline');
              return http.Response(
                jsonEncode(
                  request.url.path.endsWith('get-session')
                      ? {
                          'user': {
                            'id': _account,
                            'email': quota || syncAllCapture
                                ? 'Test account'
                                : 'review@example.test',
                          },
                          'session': {'expiresAt': '2027-12-01T00:00:00Z'},
                        }
                      : request.url.path == '/v0/billing/account'
                      ? {
                          'plan': null,
                          'status': 'none',
                          'entitlements': [if (pro) 'pro'],
                          if (quota && state != 'legacy')
                            'syncLimitBytes': limit,
                          'syncUsedBytes': quota
                              ? switch (state) {
                                  'legacy' => 12000000,
                                  'normal' => 12 * mb,
                                  'warning' => 80 * mb,
                                  'enable-over' => limit + 12 * mb,
                                  _ => limit,
                                }
                              : 12000000,
                        }
                      : {'success': true},
                ),
                200,
              );
            });
            final names = item == 't97'
                ? ['pdf', 'release-notes']
                : !syncAllCapture
                ? ['Review', 'Release', 'Research']
                : switch (state) {
                    'switch-on' => const <String>[],
                    'confirm-one' => ['Review'],
                    'confirm-twelve' => [
                      for (var index = 1; index <= 12; index++) 'Skill $index',
                    ],
                    'inactive-with-skills' => ['Review', 'Release'],
                    _ => ['Release'],
                  };
            final skills = names
                .map(_skill)
                .map(
                  (skill) =>
                      item == 'conflict-review' && skill.id.value == 'skill-0'
                      ? skill.copyWith(
                          draft: WorkspaceDraftSummary(
                            purpose:
                                WorkspaceDraftPurpose.updateCandidateResolution,
                            path: scratch.path,
                            isDirty: true,
                            updatedAt: DateTime.utc(2026, 11, 28),
                          ),
                          updateCandidate: WorkspaceUpdateCandidateSummary(
                            status: WorkspaceUpdateCandidateStatus.conflicted,
                            conflictPaths: ['SKILL.md'],
                            createdAt: DateTime.utc(2026, 11, 28),
                          ),
                        )
                      : skill,
                )
                .toList();
            final repository = FakeSkillsWorkspaceRepository(
              snapshot: SkillsWorkspaceSnapshot(
                revision: 1,
                projectRoots: [],
                skills: skills,
                personalTags: item == 'tag-limit'
                    ? [
                        WorkspacePersonalTag(
                          id: 'review-tag',
                          name: 'Review',
                          createdAt: DateTime.utc(2026),
                          updatedAt: DateTime.utc(2026),
                        ),
                      ]
                    : const [],
              ),
              globalTargets: state == 'no-agents'
                  ? const []
                  : const [
                      WorkspaceActivationTarget(
                        agentId: 'claude-code',
                        displayName: 'Claude Code',
                        detected: true,
                        location: '/synthetic/agent',
                        scope: WorkspaceScope.global,
                      ),
                    ],
            );
            final reason = cloud.AttentionReason.values
                .where((r) => r.name == state.split('--').first)
                .firstOrNull;
            final note = cloud.CloudNote(
              state == 'empty-note' ? null : 'Keep changes small.',
              3,
              conflict: cloud.CloudNoteConflict(
                cloud.CloudNoteCandidate(
                  state == 'empty-note' ? null : 'Keep changes small.',
                  state == 'named-device'
                      ? const cloud.CloudNoteDevice('Studio', 'macos')
                      : null,
                ),
                cloud.CloudNoteCandidate(
                  'Add a focused test.',
                  state == 'named-device'
                      ? const cloud.CloudNoteDevice('Laptop', 'macos')
                      : null,
                ),
              ),
            );
            var lineage = 'lineage-review';
            if (item == 'incoming-review') {
              final remoteWorkspace = FakeSyncWorkspace();
              final seed = remoteWorkspace.seed(
                source: local.source,
                name: 'Review',
              );
              remoteWorkspace.publish(seed.id, {
                'SKILL.md': '---\nname: Review\n---\n# Improved guidance',
              });
              final remoteState = cloud.InMemorySyncStateStore();
              final sender = cloud.Reconciler(
                api: cloud.CloudApi(
                  client: service.client,
                  origin: _origin,
                  sessions: cloudSessions,
                ),
                workspace: remoteWorkspace,
                state: remoteState,
                scratchDirectory: scratch.path,
              );
              await sender.startSyncing(seed.id);
              lineage = (await remoteState.links()).single.lineageId!;
              await syncStore.put(
                cloud.SyncLink(managedSkillId: 'skill-0', lineageId: lineage),
              );
              repository.revisionPackDiffTask =
                  ({
                    required skillId,
                    required expectedEffective,
                    required incomingEffective,
                    required incomingUpstream,
                    required packPath,
                  }) => completedWorkspaceTask(
                    kind: WorkspaceOperationKind.inspectRevisionPackDiff,
                    value: WorkspaceRevisionPackDiff(
                      skillId: skillId,
                      from: expectedEffective,
                      to: incomingEffective,
                      files: state.endsWith('--empty')
                          ? const []
                          : [
                              (
                                path: state.endsWith('--binary')
                                    ? 'image.png'
                                    : 'SKILL.md',
                                previousPath: null,
                                status: WorkspaceDiffFileStatus.modified,
                                isBinary: state.endsWith('--binary'),
                                additions: 1,
                                deletions: 1,
                                hunks: [
                                  (
                                    header: '@@ -1 +1 @@',
                                    lines: [
                                      (
                                        kind: WorkspaceDiffLineKind.deletion,
                                        text: 'Review the change.',
                                        oldLineNumber: 1,
                                        newLineNumber: null,
                                      ),
                                      (
                                        kind: WorkspaceDiffLineKind.addition,
                                        text: 'Review the change and run the focused tests.',
                                        oldLineNumber: null,
                                        newLineNumber: 1,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                    ),
                  );
            }
            final actionRequest = Completer<void>();
            if (item == 'attention-actions') {
              await syncStore.put(
                const cloud.SyncLink(
                  managedSkillId: 'skill-0',
                  lineageId: 'lineage-review',
                ),
              );
              service.beforeRequest = (_) => actionRequest.future;
            }
            if (refused) {
              await runtime.startDeviceOnlySkills([local.id]);
              expect(
                (await runtime.watch().first).notice,
                CloudSyncNotice.storageLimit,
              );
            }
            final snapshot = CloudSyncState(
              accountId: _account,
              bootstrapCompleted: true,
              running:
                  (item == 't96' || item == 't97') && runtime.masterEnabled,
              checking: state == 'working',
              lastFeedCheck: item == 't96'
                  ? DateTime.now().subtract(const Duration(minutes: 2))
                  : null,
              transfer: state == 'working'
                  ? (current: 1, total: 3, name: 'Review', upload: true)
                  : null,
              receivedActivations: item == 't97' && state == 'received'
                  ? {(skill: 'pdf', agent: 'Codex'): true}
                  : const {},
              received: item == 't97' && state == 'received'
                  ? {'release-notes': 1}
                  : state == 'received'
                  ? {'skill-0': 1, 'Release': 1}
                  : const {},
              links: state == 'device-only' || syncAllCapture
                  ? const {}
                  : {
                      'skill-0': cloud.SyncLink(
                        managedSkillId: 'skill-0',
                        lineageId: lineage,
                      ),
                    },
              applying: state == 'applying' ? const {'skill-0'} : const {},
              outcomes: {
                if (state == 'conflict')
                  'skill-0': cloud.SyncNeedsAttention(
                    cloud.AttentionReason.syncMergeConflict,
                    deviceName: 'MacBook Pro',
                    remoteUpdatedAt: DateTime.utc(2026, 11, 29, 14, 10),
                  ),
                if (state == 'waiting')
                  'skill-0': const cloud.WaitingToUpload(),
                if (reason != null || state == 'attention')
                  'skill-0': cloud.SyncNeedsAttention(
                    reason ?? cloud.AttentionReason.incomingDraft,
                    deviceName: item == 'conflict-review'
                        ? 'MacBook Pro 16'
                        : null,
                    remoteUpdatedAt: item == 'conflict-review'
                        ? DateTime(2026, 12, 5, 14, 10)
                        : null,
                  ),
                if (reason == cloud.AttentionReason.slotOccupied)
                  'other-lineage': const cloud.SyncNeedsAttention(
                    cloud.AttentionReason.slotOccupied,
                    occupant: 'skill-0',
                  ),
              },
              metadataWaitingSkillIds: state == 'metadata-waiting'
                  ? const {'skill-0'}
                  : const {},
              metadataUnavailable: state == 'metadata-unavailable',
              vocabularyAttention: item == 'tag-limit'
                  ? {
                      'review-tag': state == 'name'
                          ? cloud.MetadataLimit.name
                          : cloud.MetadataLimit.vocabulary,
                    }
                  : const {},
              exclusions: state == 'exclusions-two'
                  ? const {'lineage-first', 'lineage-second'}
                  : const {},
              metadataAttention: {
                if (state == 'note-too-large')
                  'skill-0': const cloud.SyncMetadataAttention(
                    cloud.MetadataAttentionReason.noteTooLarge,
                  ),
                if (item == 'note-review')
                  'skill-0': cloud.SyncMetadataAttention(
                    cloud.MetadataAttentionReason.noteConflict,
                    note: note,
                    localNote: state == 'three-texts'
                        ? 'Also verify the release.'
                        : null,
                    hasUnsubmittedLocalNote: state == 'three-texts',
                  ),
              },
              installedSkillIds: item == 'new-device'
                  ? const {'skill-0', 'Release', 'Research'}
                  : const {},
              notice: item == 'notices'
                  ? (state == 'stopped'
                        ? CloudSyncNotice.stopped
                        : CloudSyncNotice.storageLimit)
                  : null,
            );
            final changes = StreamController<CloudSyncState>()..add(snapshot);
            final boundaryKey = GlobalKey();
            final browser = FakeSkillBrowserRepository(
              catalog: InstalledSkillCatalog(
                revision: 1,
                skills: [
                  for (final skill in skills)
                    InstalledSkill(
                      id: skill.id,
                      slotKey: skill.slotKey,
                      displayName: skill.displayName,
                      declaredName: skill.declaredName,
                      description: skill.description,
                      contentHash: skill.currentRevision.contentHash,
                      currentRevision: skill.currentRevision,
                      activationCount:
                          (item == 't97' && state == 'received') ||
                              item == 'skill-row' ||
                              (state == 'inactive-with-skills' &&
                                  skill.slotKey == 'Review')
                          ? 1
                          : 0,
                      activations:
                          (item == 't97' && state == 'received') ||
                              item == 'skill-row' ||
                              (state == 'inactive-with-skills' &&
                                  skill.slotKey == 'Review')
                          ? globalActivation()
                          : const [],
                      source: skill.source,
                    ),
                ],
              ),
              documents: {
                for (final skill in skills)
                  skill.slotKey:
                      '# ${skill.displayName}\n\nReview changes carefully.',
              },
            );
            final route =
                (item == 't96' &&
                        !['received', 'detail', 'conflict'].contains(state)) ||
                    (item == 't97' && state == 'settings') ||
                    quota ||
                    item == 'settings' ||
                    (syncAllCapture && !inactiveListCapture)
                ? '/settings?section=cloud'
                : (['detail', 'conflict'].contains(state) ||
                      item == 'skill-detail' ||
                      item == 'note-review' ||
                      item == 'confirmation' ||
                      item == 'conflict-review' ||
                      item == 'incoming-review' ||
                      item == 'attention-actions')
                ? '/installed/skill-0?tab=settings'
                : '/installed';
            await tester.pumpWidget(
              KeyedSubtree(
                key: UniqueKey(),
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: skillsManagerTestApp(
                    browserRepository: browser,
                    workspaceRepository: repository,
                    catalogAuthority:
                        item == 'new-device' || state == 'received'
                        ? SkillBrowserCatalogAuthority.workspaceSnapshot
                        : SkillBrowserCatalogAuthority.repository,
                    initialLocation: route,
                    locale: Locale(locale),
                    overrides: [
                      if (state == 'loading-agents')
                        activationTargetsProvider.overrideWith(
                          (ref, scope) => targetLoading.future,
                        ),
                      initialAppearanceModeProvider.overrideWithValue(mode),
                      cloudPlatformSupportedProvider.overrideWithValue(true),
                      cloudOriginDefineProvider.overrideWithValue(
                        _origin.toString(),
                      ),
                      cloudSessionStoreProvider.overrideWithValue(store),
                      cloudHttpClientProvider.overrideWithValue(client),
                      cloudSyncRuntimeProvider.overrideWithValue(runtime),
                      cloudSyncStateProvider.overrideWith(
                        (ref) => refused ? runtime.watch() : changes.stream,
                      ),
                      claimCloudActivationOfferProvider.overrideWithValue(
                        (_) async => true,
                      ),
                      deviceAgentMembersProvider.overrideWithValue(
                        const AsyncData({'claude-code'}),
                      ),
                    ],
                  ),
                ),
              ),
            );
            if (state == 'working') {
              await tester.pump(const Duration(milliseconds: 500));
              await tester.pump(const Duration(milliseconds: 500));
            } else {
              await tester.pumpAndSettle();
            }
            if (inactiveListCapture) {
              await tester.tap(find.byKey(const Key('scope-selector')));
              await tester.pumpAndSettle();
              expect(
                find.byKey(const Key('scope-option-inactive')),
                findsOneWidget,
              );
            }
            if (enableQuota ||
                (item == 't96' && ['enable', 'disable'].contains(state))) {
              await tester.tap(find.byKey(const Key('cloud-master')));
              await tester.pumpAndSettle();
            }
            if (item == 'skill-row') expect(find.text('Review'), findsWidgets);
            if (state == 'signing-out' || state == 'sign-out-failed') {
              await tester.tap(find.text(locale == 'en' ? 'Sign out' : '退出登录'));
              await tester.pump(const Duration(milliseconds: 500));
            }
            if (item == 'note-review') {
              await tester.ensureVisible(
                find.byKey(const Key('cloud-note-review')),
              );
              await tester.tap(find.byKey(const Key('cloud-note-review')));
              await tester.pumpAndSettle();
            }
            if (item == 'confirmation' ||
                item == 'conflict-review' ||
                item == 'incoming-review') {
              final action = item == 'confirmation'
                  ? state.split('--').last
                  : item == 'incoming-review'
                  ? 'reviewIncoming'
                  : 'reviewConflict';
              final button = find.byKey(Key('cloud-attention-$action'));
              await tester.ensureVisible(button);
              await tester.tap(button);
              await tester.pumpAndSettle();
            }
            if (item == 'tag-limit') {
              await tester.tap(find.byKey(const Key('skill-sort-button')));
              await tester.pumpAndSettle();
              final tag = find.byKey(const ValueKey('tag-filter-review-tag'));
              await tester.ensureVisible(tag);
              final mouse = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
                buttons: kSecondaryMouseButton,
              );
              await mouse.down(tester.getCenter(tag));
              await mouse.up();
              await tester.pumpAndSettle();
            }
            if (item == 'attention-actions') {
              final review = find.byKey(
                const Key('cloud-attention-reviewIncoming'),
              );
              await tester.ensureVisible(review);
              await tester.tap(review);
              await tester.pump();
            }
            Future<void> capture(String name) async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              final file = File(
                '${output.path}/$item/$name-$locale-${mode.name}.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              final text = tester
                  .widgetList<Text>(find.byType(Text))
                  .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
                  .where((s) => s.isNotEmpty)
                  .toSet()
                  .toList();
              text.addAll(
                tester
                    .widgetList<Icon>(find.byType(Icon))
                    .map((icon) => icon.semanticLabel)
                    .whereType<String>(),
              );
              inventory.add({
                'item': item,
                'state': name,
                'locale': locale,
                'appearance': mode.name,
                'text': text,
                'visibleActions': [
                  for (final button in tester.widgetList<AppButton>(
                    find.byType(AppButton).hitTestable(),
                  ))
                    {
                      'label': button.label,
                      'enabled': button.onPressed != null && !button.loading,
                      'style': button.style.name,
                    },
                ],
                'screenshot': '$item/$name-$locale-${mode.name}.png',
              });
            }

            if (item == 't97' && state == 'settings') {
              await tester.ensureVisible(
                find.text(locale == 'en' ? 'Agent activation' : 'Agent 启用状态'),
              );
              await tester.pumpAndSettle();
            }
            if (item == 't97' && state == 'received') {
              expect(
                find.textContaining(
                  locale == 'en'
                      ? 'pdf was enabled in Codex'
                      : 'pdf 已在 Codex 中启用',
                ),
                findsOneWidget,
              );
            }
            if (enableQuota || refused) {
              final notice = find.textContaining(
                locale == 'en' ? 'Cloud storage is full.' : '云端空间已满',
              );
              if (refused) {
                final row = find.descendant(
                  of: find.byType(SettingsRow),
                  matching: notice,
                );
                await tester.ensureVisible(row);
                expect(
                  find.text(locale == 'en' ? 'Upgrade' : '升级'),
                  pro ? findsNothing : findsOneWidget,
                );
              } else {
                expect(notice, findsOneWidget);
              }
              await tester.pumpAndSettle();
            }
            await capture(state);
            if (item == 'note-review' &&
                ['two-texts', 'three-texts', 'named-device'].contains(state)) {
              await tester.drag(
                find.text('Keep changes small.'),
                const Offset(0, -220),
              );
              await tester.pumpAndSettle();
              await capture('$state-scrolled');
            }
            if (item == 'attention-actions') {
              actionRequest.complete();
              await tester.pumpAndSettle();
              await capture('failed');
            }

            if (item == 'note-review' && state != 'empty-note') {
              final editor = find.byKey(
                const Key('cloud-note-resolution-text'),
              );
              await tester.ensureVisible(editor);
              await tester.enterText(editor, 'x' * 4097);
              await tester.pumpAndSettle();
              await capture('$state-too-large');
              await tester.enterText(editor, 'Reviewed note');
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const Key('cloud-note-resolve')));
              await tester.pumpAndSettle();
              await capture('$state-save-failed');
              changes.add(
                CloudSyncState(
                  accountId: _account,
                  metadataAttention: {
                    'skill-0': cloud.SyncMetadataAttention(
                      cloud.MetadataAttentionReason.noteConflict,
                      note: cloud.CloudNote(
                        'Updated on another Mac.',
                        4,
                        conflict: const cloud.CloudNoteConflict(
                          cloud.CloudNoteCandidate(
                            'Updated on another Mac.',
                            null,
                          ),
                          cloud.CloudNoteCandidate('Add a focused test.', null),
                        ),
                      ),
                      localNote: state == 'three-texts'
                          ? 'Also verify the release.'
                          : null,
                      hasUnsubmittedLocalNote: state == 'three-texts',
                    ),
                  },
                ),
              );
              await tester.pumpAndSettle();
              await capture('$state-versions-changed');
              changes.add(const CloudSyncState(accountId: _account));
              await tester.pumpAndSettle();
              await capture('$state-conflict-gone');
            }
            if (item == 'new-device' && state == 'three-skills') {
              final selection = find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics &&
                    widget.properties.label == 'Review Claude Code',
              );
              await tester.ensureVisible(selection);
              await tester.tap(selection);
              await tester.pumpAndSettle();
              await capture('some-selected');
              await tester.tap(
                find.byKey(const Key('cloud-new-device-activate')),
              );
              await tester.pumpAndSettle();
              expect(repository.activations.single.slotKeys, {'Review'});
              // The existing fake records activation requests but does not project them.
              repository.publish(
                SkillsWorkspaceSnapshot(
                  revision: 2,
                  projectRoots: [],
                  skills: [
                    for (final skill in skills)
                      if (skill.id.value == 'skill-0')
                        WorkspaceSkill(
                          id: skill.id,
                          slotKey: skill.slotKey,
                          declaredName: skill.declaredName,
                          displayName: skill.displayName,
                          description: skill.description,
                          source: skill.source,
                          currentRevision: skill.currentRevision,
                          activations: globalActivation(
                            location: '/synthetic/agent',
                            agentIds: const ['claude-code'],
                          ),
                        )
                      else
                        skill,
                  ],
                ),
              );
              await tester.pumpAndSettle();
              expect(find.text('Review'), findsWidgets);
              await capture('after-activating');
            }
            if (store.reading case final pending?) {
              pending.complete(null);
              await tester.pumpAndSettle();
            }
            if (state == 'loading-agents') {
              targetLoading.complete(WorkspaceCompleted(value: const []));
              await tester.pumpAndSettle();
            }
            if (store.deleting case final pending?) {
              pending.complete();
              await tester.pumpAndSettle();
            }
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            // Some Settings states never subscribe; closing an unlistened
            // single-subscription stream must not block the next capture.
            unawaited(changes.close());
            await runtime.close();
            await scratch.delete(recursive: true);
            await repository.close();
            service.client.close();
            client.close();
          }
        }
      }
      await File('${output.path}/capture-inventory.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(inventory));
    },
    semanticsEnabled: false,
    skip: !const bool.fromEnvironment('SKILLDECK_CLOUD_UI_CAPTURE'),
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
