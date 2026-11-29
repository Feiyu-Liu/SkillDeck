import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_manager/features/settings/data/skills_manager_runtime.dart';
import 'package:skills_manager/features/settings/models/app_settings.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/failures/app_failure_reporter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('M8 native Keychain namespaces and Agent catalogs are isolated', (
    tester,
  ) async {
    const key = 'm8-isolation-probe';
    final stores = [
      for (final device in ['a', 'b'])
        FlutterSecureStorage(
          mOptions: MacOsOptions(
            usesDataProtectionKeychain: false,
            accountName: 'skilldeck.m8.device-$device',
          ),
        ),
    ];
    // Only this disposable key is touched; never enumerate normal Keychain items.
    addTearDown(() async {
      for (final store in stores) {
        await store.delete(key: key);
      }
    });
    await stores[0].write(key: key, value: 'device-a');
    await stores[1].write(key: key, value: 'device-b');
    expect(await stores[0].read(key: key), 'device-a');
    expect(await stores[1].read(key: key), 'device-b');
    final temporary = await Directory.systemTemp.createTemp('m8-isolation-');
    addTearDown(() async {
      await temporary.delete(recursive: true);
    });
    for (final device in ['a', 'b']) {
      final home = p.join(temporary.path, device, 'agents');
      await Directory(p.join(home, '.claude', 'skills'))
          .create(recursive: true);
      final diagnostics = AppDiagnostics.disabled();
      final runtime = SkillsManagerRuntime(
        repositoryRoot: p.join(temporary.path, device, 'workspace'),
        agentHomePath: home,
        settings: const AppSettings(),
        diagnostics: diagnostics,
        failureReporter: AppFailureReporter(diagnostics),
      );
      try {
        expect(
          await runtime.workspace.open(),
          isA<WorkspaceCompleted<SkillsWorkspaceSnapshot>>(),
        );
        final result = await runtime.workspace
            .inspectActivationTargets(scope: WorkspaceScope.global)
            .completed;
        final targets =
            (result as WorkspaceCompleted<List<WorkspaceActivationTarget>>)
                .value;
        expect(targets, isNotEmpty);
        for (final target in targets) {
          expect(p.isWithin(home, target.location), isTrue);
        }
      } finally {
        await runtime.close();
      }
    }
  }, skip: !const bool.fromEnvironment('SKILLDECK_M8_ISOLATION'));
}
