import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:next_ui/next_ui.dart' show MyTopProgressiveBlur;
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/cloud_sync_providers.dart';
import 'package:skills_manager/features/cloud/data/cloud_sync_runtime.dart';
import 'package:skills_manager/features/settings/presentation/view_models/appearance_mode.dart';
import 'package:skills_manager/features/skills/models/installed_skill.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/presentation/view_models/skill_browser_view_model.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fake_skill_browser_repository.dart';
import '../test/support/skills_manager_test_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final path = env['SKILLDECK_CAPTURE_DIRECTORY']!;
  final state = env['SKILLDECK_CAPTURE_STATE']!;
  final locale = env['SKILLDECK_CAPTURE_LOCALE']!;
  final mode = AppearanceMode.values.byName(env['SKILLDECK_CAPTURE_MODE']!);
  final cloud = state == 'cloud' || state == 'cloud-signed-out';
  await MyTopProgressiveBlur.precache();
  await windowManager.ensureInitialized();
  await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
  await windowManager.setSize(const Size(800, 600));
  await windowManager.setOpacity(1);
  await windowManager.show();

  final output = await Directory(path).create(recursive: true);
  final origin = CloudServiceOrigin.parse('https://cloud.example.test');
  final sessions = InMemoryCloudSessionStore();
  if (state != 'cloud-signed-out') {
    await sessions.write(StoredCloudSession(origin: origin, token: 'fixture'));
  }
  final client = MockClient(
    (request) async => http.Response(
      jsonEncode(
        request.url.path == '/api/auth/get-session'
            ? {
                'user': {'id': 'review', 'email': 'review@example.test'},
                'session': {'expiresAt': '2099-01-01T00:00:00Z'},
              }
            : {'status': 'none', 'plan': null, 'entitlements': []},
      ),
      200,
    ),
  );

  final runtime = CloudSyncRuntime(
    accountId: 'review',
    reconciler: Reconciler(
      api: CloudApi(client: client, origin: origin, sessions: sessions),
      workspace: FakeSyncWorkspace(),
      state: InMemorySyncStateStore(),
      scratchDirectory: output.path,
    ),
    diagnostics: AppDiagnostics.disabled(),
    onSignInRequired: () {},
  );

  final skills = [
    for (final name in ['Review changes', 'Format notes', 'Check notes'])
      InstalledSkill(
        id: WorkspaceSkillId(name),
        slotKey: name,
        displayName: name,
        description: '',
        contentHash: 'a' * 64,
        activationCount: name == 'Review changes' ? 1 : 0,
        activations: name == 'Review changes' ? globalActivation() : const [],
      ),
  ];
  final key = GlobalKey();
  final app = skillsManagerTestApp(
    initialLocation: cloud ? '/settings?section=cloud' : '/installed',
    locale: Locale(locale),
    browserRepository: FakeSkillBrowserRepository(
      catalog: InstalledSkillCatalog(revision: 1, skills: skills),
    ),
    overrides: [
      initialAppearanceModeProvider.overrideWithValue(mode),
      cloudOriginProvider.overrideWithValue(cloud ? origin : null),
      cloudSessionStoreProvider.overrideWithValue(sessions),
      cloudHttpClientProvider.overrideWithValue(client),
      cloudSyncRuntimeProvider.overrideWithValue(cloud ? runtime : null),
      cloudSyncStateProvider.overrideWith(
        (ref) => Stream.value(
          CloudSyncState(
            accountId: 'review',
            running: true,
            bootstrapCompleted: true,
            lastFeedCheck: DateTime.now().subtract(const Duration(minutes: 2)),
          ),
        ),
      ),
    ],
  ) as ProviderScope;
  final container = ProviderContainer(overrides: app.overrides);
  if (state == 'installed-search') {
    container.read(skillSearchQueryProvider.notifier).setQuery('notes');
  }
  runApp(
    RepaintBoundary(
      key: key,
      child: UncontrolledProviderScope(container: container, child: app.child),
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 2));
  final menu = find.byKey(const Key('scope-selector'));
  if (!cloud && menu.evaluate().isEmpty) {
    stderr.writeln(
      find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .join(' / '),
    );
    exit(1);
  }
  if (state == 'installed-counts') {
    final trigger = find
        .descendant(of: menu, matching: find.byType(Semantics))
        .evaluate()
        .map((e) => e.widget as Semantics)
        .firstWhere((w) => w.properties.onTap != null);
    trigger.properties.onTap!();
  }
  final binding = WidgetsBinding.instance;
  for (var frame = 0; frame < 32; frame++) {
    binding.scheduleWarmUpFrame();
    await Future<void>.delayed(const Duration(milliseconds: 75));
  }
  final visible = switch (state) {
    'cloud-signed-out' => find.text(locale == 'en' ? 'Sign in' : '登录'),
    'cloud' => find.byKey(const Key('cloud-sync-now')),
    'installed-search' => find.byKey(const Key('installed-search-other-scope')),
    _ => find.text(locale == 'en' ? 'Inactive (2)' : '未激活 (2)'),
  };
  if (visible.evaluate().length != 1) {
    stderr.writeln(
      find
          .byType(Text)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .join(' / '),
    );
    exit(1);
  }
  final image =
      await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
          .toImage();
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  File('${output.path}/$state-$locale-${mode.name}.png')
      .writeAsBytesSync(bytes!.buffer.asUint8List());
  exit(0);
}
