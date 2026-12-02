import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skilldeck_cli/skilldeck_cli.dart';
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_cloud/testing.dart';
import 'package:skills_manager/features/command_host/data/command_host_dispatcher.dart';
import 'package:skills_manager/features/command_host/data/command_host_server.dart';
import 'package:skills_manager/features/command_host/data/gateway_command_handlers.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';

void main() {
  const sensitiveInput = 'private-input';
  const sensitiveOutput = 'https://private.example.test/result?data=output';
  const sensitivePath = '/private/local/reference.png';
  final origin = CloudServiceOrigin.parse('https://cloud.example.test');
  late FakeCloudService service;
  late String token;
  late CommandHostDispatcher dispatcher;
  var signedIn = false;

  setUp(() async {
    service = FakeCloudService();
    addTearDown(service.client.close);
    token = service.session('fixture');
    final sessions = InMemoryCloudSessionStore();
    await sessions.write(StoredCloudSession(origin: origin, token: token));
    final api = GatewayApi(
      CloudApi(origin: origin, client: service.client, sessions: sessions),
    );
    signedIn = false;
    dispatcher = CommandHostDispatcher(
      gatewayCommandHandlers(() async => signedIn ? api : null),
    );
    service.gatewayTools['fixture_echo'] = (action, input) {
      expect(input, {'text': sensitiveInput, 'reference': sensitivePath});
      return (
        200,
        {'credits': 1, if (action == 'call') 'result': sensitiveOutput},
      );
    };
  });

  CommandRequest request(String command) => CommandRequest(
    command: command,
    arguments: command == 'tool.list'
        ? const {}
        : {
            'name': 'fixture_echo',
            'input': {'text': sensitiveInput, 'reference': sensitivePath},
          },
  );

  test('each signed-out command makes no HTTP request', () async {
    for (final command in ['tool.list', 'tool.quote', 'tool.call']) {
      final result = await dispatcher.dispatch(request(command));
      expect(result.error?.code, 'signInRequired');
      expect(result.error?.message, gatewayFailureMessages['signInRequired']);
    }
    expect(service.requests, isEmpty);
  });

  test(
    'lists, quotes and calls via the real socket without logging content',
    () async {
      signedIn = true;
      final dir = await Directory.systemTemp.createTemp('s76-');
      addTearDown(() => dir.delete(recursive: true));
      final logs = <String>[];
      final host = CommandHostServer(
        runDirectory: dir.path,
        isWindows: Platform.isWindows,
        appVersion: () async => '1.1.7',
        dispatcher: dispatcher,
        diagnostics: AppDiagnostics.debug(writer: logs.add),
      );
      addTearDown(host.stop);
      await host.start();
      final client = CommandHostClient(runDirectory: dir.path);
      final list = await client.execute(request('tool.list'));
      expect((list.data['tools'] as List).single['name'], 'fixture_echo');
      expect((await client.execute(request('tool.quote'))).data, {
        'credits': 1,
      });
      expect((await client.execute(request('tool.call'))).data, {
        'credits': 1,
        'result': sensitiveOutput,
      });
      await host.stop();
      final captured = logs.join('\n');
      expect(captured, contains('tool.call'));
      for (final secret in [
        token,
        sensitiveInput,
        sensitiveOutput,
        sensitivePath,
      ]) {
        expect(captured, isNot(contains(secret)));
      }
    },
  );

  test('local host refuses file extensions of the instant command', () async {
    signedIn = true;
    final result = await dispatcher.dispatch(
      CommandRequest(
        command: 'tool.call',
        arguments: {
          ...request('tool.call').arguments,
          'files': {'photo': sensitivePath},
        },
      ),
    );
    expect(result.error?.code, 'invalidInput');
    expect(service.requests, isEmpty);
  });

  for (final (status, code, expected) in [
    (400, 'invalidInput', 'invalidInput'),
    (402, 'insufficientCredits', 'insufficientCredits'),
    (403, 'notAllowed', 'notAllowed'),
    (403, 'spendingLimitReached', 'spendingLimitReached'),
    (404, 'notFound', 'toolNotFound'),
    (429, 'rateLimited', 'rateLimited'),
    (502, 'toolUnavailable', 'toolUnavailable'),
    (503, 'toolFailed', 'toolFailed'),
    (503, 'private-provider-text', 'gatewayUnavailable'),
  ]) {
    test('preserves the stable failure for $code', () async {
      signedIn = true;
      service.gatewayTools['fixture_echo'] = (_, _) =>
          (status, {'error': code});
      final result = await dispatcher.dispatch(request('tool.call'));
      expect(result.error?.code, expected);
      expect(result.error?.message, gatewayFailureMessages[expected]);
      expect(result.error?.details, isEmpty);
    });
  }
}
