import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_cloud/skills_cloud.dart' as cloud;
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_new_device_notice.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/notifications/app_notification.dart';
import 'package:skills_manager/shared/notifications/app_notification_controller.dart';

import '../../../support/fake_skill_browser_repository.dart';
import '../../../support/fake_skills_workspace_repository.dart';
import '../../../support/skills_manager_test_app.dart';

void main() {
  for (final (name, skills, expected) in [
    ('a synced Skill on for no Agent', [_skill('First')], true),
    (
      'every synced Skill already on through Activation sync',
      [_skill('First', active: true)],
      false,
    ),
  ]) {
    testWidgets('new Device notice for $name', (tester) async {
      final service = FakeCloudService();
      final runtime = CloudSyncRuntime(
        accountId: 'owner',
        reconciler: cloud.Reconciler(
          api: cloud.CloudApi(
            client: service.client,
            origin: cloud.CloudServiceOrigin.parse(
              'https://cloud.example.test',
            ),
            sessions: cloud.InMemoryCloudSessionStore(),
          ),
          workspace: FakeSyncWorkspace(),
          state: cloud.InMemorySyncStateStore(),
          scratchDirectory: '',
        ),
        diagnostics: AppDiagnostics.disabled(),
        onSignInRequired: () {},
      );
      addTearDown(service.client.close);
      addTearDown(() => unawaited(runtime.close()));
      final offered = <String>{};

      await tester.pumpWidget(
        skillsManagerTestApp(
          browserRepository: FakeSkillBrowserRepository(),
          workspaceRepository: FakeSkillsWorkspaceRepository(
            snapshot: SkillsWorkspaceSnapshot(
              revision: 1,
              projectRoots: [],
              skills: skills,
            ),
          ),
          overrides: [
            cloudSyncRuntimeProvider.overrideWithValue(runtime),
            cloudSyncStateProvider.overrideWith(
              (ref) => Stream.value(
                const CloudSyncState(
                  accountId: 'owner',
                  bootstrapCompleted: true,
                  installedSkillIds: {'First'},
                ),
              ),
            ),
            claimCloudActivationOfferProvider.overrideWithValue(
              (accountId) async => offered.add(accountId),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(CloudNewDeviceNotice)),
      );
      final event = container.read(appNotificationControllerProvider);
      if (expected) {
        expect(
          event?.notification.message,
          AppNotificationMessage.syncedSkillsNotActivated,
        );
        expect(offered, {'owner'});
      } else {
        expect(event, isNull);
        expect(offered, isEmpty);
      }
      // No dialog asks for every Skill and Agent at once.
      expect(find.text('Your synced Skills are ready'), findsNothing);
    });
  }
}

WorkspaceSkill _skill(String name, {bool active = false}) => WorkspaceSkill(
  id: WorkspaceSkillId(name),
  slotKey: name,
  displayName: name,
  declaredName: name,
  description: '',
  source: const SkillSourceProvenance(
    kind: WorkspaceSourceKind.syncedOrigin,
    locator: '',
  ),
  currentRevision: SkillRevision(
    contentHash: 'sha',
    fileCount: 1,
    byteSize: 100,
    acquiredAt: DateTime.utc(2026),
  ),
  activations: [
    if (active)
      SkillActivationLocation(
        location: '/global/.agents/skills',
        scope: WorkspaceScope.global,
        mode: WorkspaceActivationMode.copy,
        agentIds: const ['codex'],
      ),
  ],
);
