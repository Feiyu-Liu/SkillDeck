import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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
    for (final command in [
      'tool.list',
      'tool.quote',
      'tool.call',
      'tool.job',
    ]) {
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

  test('uploads a reference and saves job output with no overwrite or URL on the wire', () async {
    signedIn = true;
    const jobId = 'job_00000000-0000-4000-8000-000000000001';
    final signature = 'opaque.${'a' * 43}';
    final url = '$origin/v0/gateway/files/$signature';
    final directory = await Directory.systemTemp.createTemp('t76b-app-');
    addTearDown(() => directory.delete(recursive: true));
    final bytes = [137, 80, 78, 71, 13, 10, 26, 10];
    final source = await File(p.join(directory.path, 'source.png'))
        .writeAsBytes(bytes);
    final out = Directory(p.join(directory.path, 'renders'));
    final signedUrl = {
      'url': url,
      'contentType': 'image/png',
      'bytes': bytes.length,
    };
    service.gatewayTools['fixture_job'] = (_, input) {
      expect(input['uploadId'], startsWith('upload_'));
      return (202, {'jobId': jobId, 'status': 'queued', 'credits': 2});
    };
    service.gatewayJobs[jobId] = () => {
      'jobId': jobId,
      'tool': 'fixture_job',
      'status': 'succeeded',
      'credits': 2,
      'createdAt': '2026-12-03T00:00:00Z',
      'files': [signedUrl],
    };
    service.gatewayFiles[signature] = (bytes: bytes, contentType: 'image/png');
    final submission = await dispatcher.dispatch(
      CommandRequest(
        command: 'tool.call',
        arguments: {
          'name': 'fixture_job',
          'input': <String, Object?>{},
          'files': <String, Object?>{'uploadId': source.path},
        },
      ),
    );
    expect(submission.data, {'jobId': jobId, 'status': 'queued', 'credits': 2});
    expect(service.gatewayUploads.single, bytes);

    Future<CommandResult> job({String? directory}) => dispatcher.dispatch(
      CommandRequest(
        command: 'tool.job',
        arguments: {'jobId': jobId, 'out': ?directory},
      ),
    );

    final status = await job();
    expect(status.data['status'], 'succeeded');
    expect(jsonEncode(status.toOutputJson()), isNot(contains(signature)));
    expect(out.existsSync(), isFalse);
    expect(
      service.requests.where((item) => item.path.contains('/files/')),
      isEmpty,
    );

    await out.create();
    final existing = await File(p.join(out.path, '$jobId-1.png'))
        .writeAsString('keep');
    final exported = await job(directory: out.path);
    final path = (exported.data['savedFiles'] as List).single as String;
    expect(path, p.join(out.path, '$jobId-1-1.png'));
    expect(await File(path).readAsBytes(), bytes);
    expect(await existing.readAsString(), 'keep');
    expect(jsonEncode(exported.toOutputJson()), isNot(contains(signature)));

    signedUrl['bytes'] = bytes.length + 1;
    final failed = await job(directory: out.path);
    expect(failed.error?.code, 'gatewayUnavailable');
    expect(
      out.listSync().map((file) => file.path),
      unorderedEquals([existing.path, path]),
    );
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
