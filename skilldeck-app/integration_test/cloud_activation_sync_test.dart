import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:skills_cloud/skills_cloud.dart';

import '../test/features/cloud/data/workspace_sync_adapter_test.dart'
    show verifyActivationSync;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => binding.platformDispatcher.semanticsEnabledTestValue = true);
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  final endpoint = Platform.environment['SKILLDECK_CLOUD_TEST_ORIGIN'];
  testWidgets(
    'two native Workspaces share global Agent activation through a local Worker',
    (_) async {
      final uri = Uri.parse(endpoint!);
      expect(uri.scheme, 'http');
      expect(uri.host, '127.0.0.1');
      final directory = await Directory.systemTemp.createTemp('t97-native-');
      addTearDown(() async {
        await Process.run('chmod', ['-R', 'u+w', directory.path]);
        await directory.delete(recursive: true);
      });
      final client = http.Client();
      addTearDown(client.close);
      await verifyActivationSync(
        directory,
        client,
        CloudServiceOrigin.parse(endpoint),
        Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN_A']!,
        Platform.environment['SKILLDECK_CLOUD_TEST_TOKEN_B']!,
        live: true,
      );
    },
    skip: endpoint == null,
  );
}
