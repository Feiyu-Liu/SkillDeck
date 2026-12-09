import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_note_review.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_skill_sync.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/presentation/widgets/activation_location_label.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/notifications/app_notification.dart';
import 'package:skills_manager/shared/notifications/app_notification_controller.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';

void main() {
  for (final locale in ['en', 'zh']) {
    for (final names in [
      (null, null),
      ('Studio', 'Laptop'),
      ('Studio', null),
      (null, 'Laptop'),
      ('Studio', 'Studio'),
    ]) {
      testWidgets(
        '$locale note titles $names and resolved read-only versions',
        (tester) async {
          final service = FakeCloudService();
          addTearDown(service.client.close);
          final runtime = CloudSyncRuntime(
            accountId: 'account',
            reconciler: Reconciler(
              api: CloudApi(
                client: service.client,
                origin: CloudServiceOrigin.parse('https://cloud.example.test'),
                sessions: InMemoryCloudSessionStore(),
              ),
              workspace: FakeSyncWorkspace(),
              state: InMemorySyncStateStore(),
              scratchDirectory: '',
            ),
            diagnostics: AppDiagnostics.disabled(),
            onSignInRequired: () {},
          );
          addTearDown(() => unawaited(runtime.close()));
          final updates = StreamController<CloudSyncState>()
            ..add(
              CloudSyncState(
                accountId: 'account',
                metadataAttention: {
                  'skill': SyncMetadataAttention(
                    MetadataAttentionReason.noteConflict,
                    note: CloudNote(
                      'Synced text',
                      3,
                      conflict: CloudNoteConflict(
                        CloudNoteCandidate(
                          'Synced text',
                          names.$1 == null
                              ? null
                              : CloudNoteDevice(names.$1, 'macos'),
                        ),
                        CloudNoteCandidate(
                          'Other text',
                          names.$2 == null
                              ? null
                              : CloudNoteDevice(names.$2, 'macos'),
                        ),
                      ),
                    ),
                    localNote: 'Local text',
                    hasUnsubmittedLocalNote: true,
                  ),
                },
              ),
            );
          addTearDown(() => unawaited(updates.close()));
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                cloudSyncRuntimeProvider.overrideWithValue(runtime),
                cloudSyncStateProvider.overrideWith((ref) => updates.stream),
              ],
              child: CupertinoApp(
                locale: Locale(locale),
                localizationsDelegates: appLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: CupertinoPageScaffold(
                  child: CloudSkillSyncTile(
                    skillId: WorkspaceSkillId('skill'),
                    enabled: true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          // The conflict and its action sit at the end of the status line,
          // aligned with the source card's own action.
          final review = find.byKey(const Key('cloud-note-review'));
          expect(
            tester.getTopRight(review).dx,
            tester.getTopRight(find.byType(CloudSkillSyncTile)).dx,
          );
          expect(
            tester.getTopLeft(review).dx,
            greaterThan(
              tester.getTopRight(find.byKey(const Key('cloud-sync-row'))).dx,
            ),
          );
          // Its explanation reads into the button on the same line.
          final explanation = find
              .descendant(
                of: find.byType(CloudNoteReviewAction),
                matching: find.byType(Text),
              )
              .first;
          expect(
            tester.getTopRight(explanation).dx,
            lessThan(tester.getTopLeft(review).dx),
          );
          expect(
            tester.getCenter(explanation).dy,
            moreOrLessEquals(tester.getCenter(review).dy, epsilon: 1),
          );
          await tester.tap(review);
          await tester.pumpAndSettle();
          final l10n = AppLocalizations.of(
            tester.element(find.byKey(const Key('cloud-note-resolution-text'))),
          );
          final acceptedTitle = names.$1 == null || names.$1 == names.$2
              ? l10n.cloudNoteCloudVersion
              : l10n.cloudNoteFromDevice(names.$1!);
          final incomingTitle = names.$2 == null
              ? l10n.cloudNoteFromAnotherDevice
              : l10n.cloudNoteFromDevice(names.$2!);
          expect(acceptedTitle, isNot(incomingTitle));
          expect(find.text(acceptedTitle), findsOneWidget);
          expect(find.text(incomingTitle), findsOneWidget);
          expect(find.text(l10n.cloudNoteLocalVersion), findsOneWidget);
          expect(find.text(l10n.cloudNoteUseVersion), findsNWidgets(3));
          updates.add(const CloudSyncState(accountId: 'account'));
          await tester.pumpAndSettle();
          expect(find.text(l10n.cloudNoteConflictGone), findsOneWidget);
          expect(find.text(l10n.cloudNoteUseVersion), findsNothing);
          expect(find.text('Synced text'), findsOneWidget);
          expect(find.text('Other text'), findsOneWidget);
          expect(find.text('Local text'), findsOneWidget);
        },
      );
    }
  }

  testWidgets(
    'each Skill status and attention reason renders in both languages',
    (tester) async {
      const ids = ['device', 'synced', 'waiting', 'applying'];
      final fake = FakeCloudService();
      addTearDown(fake.client.close);
      final runtime = CloudSyncRuntime(
        accountId: 'account',
        reconciler: Reconciler(
          api: CloudApi(
            client: fake.client,
            origin: CloudServiceOrigin.parse('https://cloud.example.test'),
            sessions: InMemoryCloudSessionStore(),
          ),
          workspace: FakeSyncWorkspace(),
          state: InMemorySyncStateStore(),
          scratchDirectory: '',
        ),
        diagnostics: AppDiagnostics.disabled(),
        onSignInRequired: () {},
      );
      addTearDown(() => unawaited(runtime.close()));
      CloudSyncState state({required bool waiting}) => CloudSyncState(
        accountId: runtime.accountId,
        links: const {
          'synced': SyncLink(managedSkillId: 'synced', lineageId: 'id'),
          'waiting': SyncLink(managedSkillId: 'waiting', clientKey: 'key'),
        },
        applying: const {'applying'},
        outcomes: {
          for (final reason in AttentionReason.values)
            reason.name: SyncNeedsAttention(reason),
        },
        metadataAttention: const {
          'incomingDraft': SyncMetadataAttention(
            MetadataAttentionReason.noteConflict,
            note: CloudNote('Cloud text', 3),
          ),
          'synced': SyncMetadataAttention(MetadataAttentionReason.noteTooLarge),
        },
        metadataWaitingSkillIds: waiting
            ? const {'synced', 'incomingDraft'}
            : const {},
        bootstrapCompleted: true,
      );
      var edits = 0;
      for (final (locale, labels) in [
        (
          'en',
          [
            'Device Only',
            'Synced',
            'Waiting to Upload',
            'Syncing',
            'Sync Conflict',
            'Name Conflict',
            "Another device updated this Skill. You have a Draft here, so the update is waiting.",
            "This Skill was also changed on another device.",
            "Another device removed this Skill. You have an unpublished Draft here.",
            "This Skill is too large to sync. Make it smaller, or stop syncing it.",
            "A synced Skill has the same name as this Skill.",
            "This Skill is no longer in your SkillDeck Cloud library.",
            "Another device switched this Skill to a new source. Changes on this device haven't synced.",
            "Choose note",
            "This note is too long to sync. Shorten it to sync it.",
            'Edit note',
          ],
        ),
        (
          'zh',
          [
            '仅此设备',
            '已同步',
            '等待上传',
            '正在同步',
            '同步冲突',
            '名称冲突',
            "另一台设备更新了此 Skill。这里有草稿，所以更新还在等待。",
            "此 Skill 在另一台设备上也被修改了",
            "另一台设备已删除此 Skill，这里还有未发布的草稿。",
            "此 Skill 太大，无法同步。请减小它的体积，或停止同步。",
            "有一个已同步的 Skill 与此 Skill 同名。",
            "此 Skill 已不在你的 SkillDeck Cloud 资料库中。",
            "另一台设备把此 Skill 换成了新的来源，这台设备上的更改还没有同步。",
            "选择备注",
            "备注太长，无法同步。缩短后即可同步。",
            '编辑备注',
          ],
        ),
      ]) {
        final updates = StreamController<CloudSyncState>()
          ..add(state(waiting: true));
        addTearDown(() => unawaited(updates.close()));
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(locale),
            overrides: [
              cloudSyncRuntimeProvider.overrideWithValue(runtime),
              cloudSyncStateProvider.overrideWith((ref) => updates.stream),
            ],
            child: CupertinoApp(
              locale: Locale(locale),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: appLocalizationsDelegates,
              home: CupertinoPageScaffold(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      CloudSkillSyncMark(
                        skillId: WorkspaceSkillId('incomingDraft'),
                      ),
                      CloudSkillSyncMark(skillId: WorkspaceSkillId('synced')),
                      for (final id in [
                        ...ids,
                        ...AttentionReason.values.map((r) => r.name),
                      ])
                        CloudSkillSyncTile(
                          skillId: WorkspaceSkillId(id),
                          enabled: true,
                          onEditNote: () => edits++,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final label in labels) {
          expect(find.text(label), findsOneWidget);
        }
        expect(
          find.bySemanticsLabel(
            locale == 'en'
                ? "This note was also edited on another device."
                : "备注在另一台设备上也被修改了。",
          ),
          findsNWidgets(2),
        );
        final pending = locale == 'en'
            ? 'Favorites, notes, or tags are waiting to sync.'
            : '收藏、备注或标签正在等待同步。';
        expect(find.text(pending), findsNWidgets(2));
        final pendingMarks = find.descendant(
          of: find.byType(CloudSkillSyncMark),
          matching: find.bySemanticsLabel(pending),
        );
        expect(pendingMarks, findsNWidgets(2));
        updates.add(state(waiting: false));
        await tester.pumpAndSettle();
        expect(find.text(pending), findsNothing);
        expect(pendingMarks, findsNothing);
        for (final label in labels) {
          expect(find.text(label), findsOneWidget);
        }
        await tester.tap(find.byKey(const Key('cloud-note-edit')));
        await tester.pump();
      }
      expect(edits, 2);
    },
  );

  testWidgets('the sync toggle turns on as soon as it is pressed', (
    tester,
  ) async {
    final service = FakeCloudService();
    addTearDown(service.client.close);
    final release = Completer<void>();
    final local = FakeSyncWorkspace();
    final skill = local.seed(
      source: PortableSource.git(locator: 'https://example.invalid/skill'),
      name: 'skill',
    );
    final runtime = CloudSyncRuntime(
      accountId: 'account',
      reconciler: Reconciler(
        api: CloudApi(
          client: service.client,
          origin: CloudServiceOrigin.parse('https://cloud.example.test'),
          sessions: InMemoryCloudSessionStore(),
        ),
        workspace: local,
        state: InMemorySyncStateStore(),
        scratchDirectory: '',
      ),
      diagnostics: AppDiagnostics.disabled(),
      onSignInRequired: () {},
    );
    addTearDown(() => unawaited(runtime.close()));
    final updates = StreamController<CloudSyncState>()
      ..add(
        const CloudSyncState(accountId: 'account', bootstrapCompleted: true),
      );
    addTearDown(() => unawaited(updates.close()));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cloudSyncRuntimeProvider.overrideWithValue(runtime),
          cloudSyncStateProvider.overrideWith((ref) => updates.stream),
        ],
        child: CupertinoApp(
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NeoButtonTheme(
            data: SkillsButtonTheme.neo,
            child: CupertinoPageScaffold(
              child: Column(
                children: [
                  CloudSkillSyncButton(
                    skillId: WorkspaceSkillId(skill.id),
                    enabled: true,
                  ),
                  CloudSkillSyncTile(
                    skillId: WorkspaceSkillId(skill.id),
                    enabled: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('cloud-sync-toggle'));
    AppIconButton button() => tester.widget<AppIconButton>(toggle);
    final palette = AppPalette.of(tester.element(toggle));
    expect(button().icon, LucideIcons.cloudOff);
    expect(button().foregroundColor, palette.textSecondary);
    expect(button().tooltip, 'Sync to other devices');
    expect(find.text('Device Only'), findsOneWidget);

    // Hold the runtime queue, as an in-flight Feed Check or upload would.
    final busy = runtime.runAction((_) => release.future);
    await tester.tap(toggle);
    await tester.pump();
    expect(button().icon, LucideIcons.cloudUpload);
    expect(button().foregroundColor, palette.info);
    expect(button().tooltip, 'Stop syncing to other devices');
    expect(find.text('Waiting to Upload'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(toggle));
    expect(
      container.read(appNotificationControllerProvider)?.notification.message,
      AppNotificationMessage.cloudSkillSyncOn,
    );
    // A queued action can wait behind a running upload, so the button stays
    // pressable and a second press changes the person's mind at once.
    expect(button().onPressed, isNotNull);
    await tester.tap(toggle);
    await tester.pump();
    expect(button().icon, LucideIcons.cloudOff);
    expect(find.text('Device Only'), findsOneWidget);
    expect(
      container.read(appNotificationControllerProvider)?.notification.message,
      AppNotificationMessage.cloudSkillSyncOff,
    );

    // Once the action settles, the published state is the source of truth.
    await tester.runAsync(() async {
      release.complete();
      await busy;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(button().icon, LucideIcons.cloudOff);
    expect(find.text('Device Only'), findsOneWidget);
  });

  test('home paths are shown from ~', () {
    expect(
      homeRelativePath('/Users/me/.claude/skills', home: '/Users/me'),
      '~/.claude/skills',
    );
    expect(homeRelativePath('/Users/me', home: '/Users/me'), '~');
    expect(
      homeRelativePath('/Users/meg/.claude', home: '/Users/me'),
      '/Users/meg/.claude',
    );
    expect(homeRelativePath('/project/.cursor', home: '/'), '/project/.cursor');
  });

  testWidgets(
    'note review shows the third candidate and retains the chosen text on failure',
    (tester) async {
      final service = FakeCloudService();
      addTearDown(service.client.close);
      final runtime = CloudSyncRuntime(
        accountId: 'account',
        reconciler: Reconciler(
          api: CloudApi(
            client: service.client,
            origin: CloudServiceOrigin.parse('https://cloud.example.test'),
            sessions: InMemoryCloudSessionStore(),
          ),
          workspace: FakeSyncWorkspace(),
          state: InMemorySyncStateStore(),
          scratchDirectory: '',
        ),
        diagnostics: AppDiagnostics.disabled(),
        onSignInRequired: () {},
      );
      addTearDown(() => unawaited(runtime.close()));
      const state = CloudSyncState(
        accountId: 'account',
        metadataAttention: {
          'skill': SyncMetadataAttention(
            MetadataAttentionReason.noteConflict,
            note: CloudNote(
              'Cloud candidate',
              3,
              conflict: CloudNoteConflict(
                CloudNoteCandidate(
                  'Cloud candidate',
                  CloudNoteDevice('Studio', 'macos'),
                ),
                CloudNoteCandidate(
                  'Other candidate',
                  CloudNoteDevice('Laptop', 'macos'),
                ),
              ),
            ),
            localNote: 'First local draft',
            hasUnsubmittedLocalNote: true,
          ),
        },
      );
      final updates = StreamController<CloudSyncState>()..add(state);
      addTearDown(() => unawaited(updates.close()));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cloudSyncRuntimeProvider.overrideWithValue(runtime),
            cloudSyncStateProvider.overrideWith((ref) => updates.stream),
          ],
          child: CupertinoApp(
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CupertinoPageScaffold(
              child: CloudSkillSyncTile(
                skillId: WorkspaceSkillId('skill'),
                enabled: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cloud-note-review')));
      await tester.pumpAndSettle();
      expect(find.text('Cloud candidate'), findsOneWidget);
      expect(find.text('Other candidate'), findsOneWidget);
      expect(find.text('First local draft'), findsOneWidget);
      expect(find.text("On this device"), findsOneWidget);

      final field = find.byKey(const Key('cloud-note-resolution-text'));
      expect(
        tester.widget<CupertinoTextField>(field).controller!.text,
        'Cloud candidate\n\nOther candidate\n\nFirst local draft',
      );
      expect(tester.widget<CupertinoTextField>(field).minLines, 4);
      expect(
        tester.getRect(field).bottom,
        lessThan(
          tester.getRect(find.byKey(const Key('cloud-note-resolve'))).top,
        ),
      );
      await tester.enterText(field, 'My chosen wording');
      updates.add(
        const CloudSyncState(
          accountId: 'account',
          metadataAttention: {
            'skill': SyncMetadataAttention(
              MetadataAttentionReason.noteConflict,
              note: CloudNote(
                'Latest synced text',
                4,
                conflict: CloudNoteConflict(
                  CloudNoteCandidate('Latest synced text', null),
                  CloudNoteCandidate('New incoming text', null),
                ),
              ),
            ),
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest synced text'), findsOneWidget);
      expect(
        tester.widget<CupertinoTextField>(field).controller!.text,
        'My chosen wording',
      );
      expect(
        tester
            .widget<AppButton>(find.byKey(const Key('cloud-note-resolve')))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('cloud-note-resolve')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "Couldn't save the note. Check your connection and try again.",
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<CupertinoTextField>(field).controller!.text,
        'My chosen wording',
      );
      updates.add(
        const CloudSyncState(
          accountId: 'account',
          metadataAttention: {
            'skill': SyncMetadataAttention(
              MetadataAttentionReason.noteConflict,
              note: CloudNote('Changed after failure', 5),
            ),
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This note changed on another device. The versions above are up to date, and your text is kept.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          "Couldn't save the note. Check your connection and try again.",
        ),
        findsNothing,
      );
      expect(
        tester.widget<CupertinoTextField>(field).controller!.text,
        'My chosen wording',
      );
      updates.add(const CloudSyncState(accountId: 'account'));
      await tester.pumpAndSettle();
      expect(
        find.text("This conflict was resolved on another device."),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AppButton>(find.byKey(const Key('cloud-note-resolve')))
            .onPressed,
        isNotNull,
      );
      expect(field, findsNothing);
    },
  );
}
