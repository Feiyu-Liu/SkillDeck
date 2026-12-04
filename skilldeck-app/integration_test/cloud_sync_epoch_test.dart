import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/cloud/data/workspace_sync_adapter_test.dart'
    show verifyT96LiveSync;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => binding.platformDispatcher.semanticsEnabledTestValue = true);
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  final origin = Platform.environment['SKILLDECK_CLOUD_TEST_ORIGIN'];
  testWidgets('two native Workspaces observe an account-wide sync purge', (
    tester,
  ) async {
    final directory = await Directory.systemTemp.createTemp('t96-native-');
    addTearDown(() async {
      await Process.run('chmod', ['-R', 'u+w', directory.path]);
      await directory.delete(recursive: true);
    });
    await verifyT96LiveSync(
      directory,
      origin!,
      Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN']!,
    );
  }, skip: origin == null);
}
