import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/command_catalog.dart';
import 'package:skilldeck_cli/src/cli/command_line.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skilldeck_cli/src/client/app_launcher.dart';
import 'package:skilldeck_cli/src/client/command_host_client.dart';
import 'package:test/test.dart';

void main() {
  const args = ['tool', 'fixture_echo'];
  SkilldeckCommandLine parse(List<String> args, {String? cwd}) =>
      parseSkilldeckCommandLine(
        args,
        cwd: cwd ?? (Platform.isWindows ? r'C:\work' : '/work'),
        isWindows: Platform.isWindows,
        gatewayEnabled: true,
      );

  test(
    'parses list, an inline call, and a quote from a relative file',
    () async {
      final temp = await Directory.systemTemp.createTemp('gateway-input-');
      addTearDown(() => temp.delete(recursive: true));
      await File(p.join(temp.path, 'input.json'))
          .writeAsString('{"text":"hello"}');
      final list = parse(['tool', 'list', '--json']);
      expect(list.command, 'tool.list');
      expect(list.requestArguments, isEmpty);
      expect(list.json, isTrue);
      final call = parse([...args, '--input', '{"opaque":[null,2]}']);
      expect(call.command, 'tool.call');
      expect(call.requestArguments, {
        'name': 'fixture_echo',
        'input': {
          'opaque': [null, 2],
        },
      });
      final quote = parse([
        ...args,
        '--input-file',
        'input.json',
        '--quote',
      ], cwd: temp.path);
      expect(quote.command, 'tool.quote');
      expect(quote.requestArguments, {
        'name': 'fixture_echo',
        'input': {'text': 'hello'},
      });
    },
  );

  test('rejects malformed, non-object, oversized and conflicting input', () {
    for (final options in [
      <String>[],
      ['--input', '!'],
      ['--input', '[1]'],
      ['--input', '{"text":"${'é' * 8200}"}'],
      ['--input', '{}', '--input-file', '/never-read'],
      ['--input-file', '/does-not-exist'],
      ['--input', '{}', '--out', 'renders'],
      ['--input', '{}', '--file', 'photo=missing'],
      ['--input', '{}', '--wait'],
    ]) {
      expect(() => parse([...args, ...options]), throwsFormatException);
    }
    expect(
      () => parse(['tool', 'list', '--input', '{}']),
      throwsFormatException,
    );
  });

  Future<({int exit, String out, String err})> run(
    List<String> args,
    CommandResult Function(CommandRequest) reply, {
    bool isWindows = false,
    String? cwd,
  }) async {
    final out = StringBuffer(), err = StringBuffer();
    final exit = await runSkilldeck(
      args,
      environment: {'HOME': '/unused', 'USERPROFILE': r'C:\unused'},
      isWindows: isWindows,
      gatewayEnabled: true,
      cwd: cwd,
      out: out,
      err: err,
      appLauncher: AppLauncher(
        runDirectory: '/unused',
        connect: ({timeout}) async => _Connection(reply),
      ),
    );
    return (exit: exit, out: out.toString(), err: err.toString());
  }

  test('tool is an unknown command until gateway tools ship', () async {
    for (final args in [
      ['tool', 'list', '--json'],
      ['tool', 'fixture_echo', '--input', '{}', '--json'],
      ['help', 'tool', '--json'],
    ]) {
      final out = StringBuffer(), err = StringBuffer();
      final exit = await runSkilldeck(
        args,
        environment: {'HOME': '/unused', 'USERPROFILE': r'C:\unused'},
        isWindows: false,
        out: out,
        err: err,
        appLauncher: AppLauncher(
          runDirectory: '/unused',
          connect: ({timeout}) async => fail('must not contact the App'),
        ),
      );
      expect(exit, 2);
      expect(jsonDecode(out.toString())['error']['code'], 'usage');
    }
    final hidden = helpCatalog();
    expect(hidden['commands'], isNot(contains('tool')));
    expect(hidden['errorCodes'], isNot(contains('insufficientCredits')));
    expect(helpText(), isNot(contains('gateway')));
    final shown = helpCatalog(null, false, true);
    expect(shown['commands'], contains('tool'));
    expect(shown['errorCodes'], contains('insufficientCredits'));
  });

  test('MCP does not query gateway tools until they ship', () async {
    final out = StringBuffer();
    final exit = await runSkilldeck(
      ['mcp'],
      environment: {'HOME': '/unused', 'USERPROFILE': r'C:\unused'},
      isWindows: false,
      out: out,
      err: StringBuffer(),
      input: Stream.value(
        utf8.encode(
          '${jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': {
              'protocolVersion': '2025-06-18',
              'capabilities': <String, Object?>{},
              'clientInfo': {'name': 'test', 'version': '1'},
            },
          })}\n',
        ),
      ),
      appLauncher: AppLauncher(
        runDirectory: '/unused',
        connect: ({timeout}) async => fail('must not contact the App'),
      ),
    );
    expect(exit, 0);
    expect(jsonDecode(out.toString())['result'], contains('serverInfo'));
  });

  test('prints text, a quote, and a JSON result data document', () async {
    CommandResult reply(CommandRequest request) => CommandResult(
      ok: true,
      command: request.command,
      data: switch (request.command) {
        'tool.quote' => {'credits': 3},
        'tool.list' => {
          'tools': [
            {'name': 'fixture_echo', 'description': 'Echo a fixture.'},
          ],
        },
        _ => {'result': 'hello', 'credits': 3},
      },
    );
    expect(
      (await run(['tool', 'list'], reply)).out,
      'fixture_echo  Echo a fixture.\n',
    );
    expect((await run([...args, '--input', '{}'], reply)).out, 'hello\n');
    expect(
      (await run([...args, '--input', '{}', '--quote'], reply)).out,
      '3 credits\n',
    );
    final json = await run([...args, '--input', '{}', '--json'], reply);
    expect(json.exit, 0);
    expect(json.err, isEmpty);
    expect(jsonDecode(json.out), {'result': 'hello', 'credits': 3});
  });

  test('resolves absolute and cwd-relative uploads and output paths', () async {
    final temp = await Directory.systemTemp.createTemp('jobs-');
    addTearDown(() => temp.delete(recursive: true));
    final inputs = await Directory(p.join(temp.path, 'my photos')).create();
    final photo = await File(p.join(inputs.path, 'photo 1.png'))
        .writeAsString('fixture');
    final mask = await File(p.join(inputs.path, 'mask.png'))
        .writeAsString('mask');
    final parsed = parse([
      'tool',
      'fixture_job',
      '--input',
      '{}',
      '--file',
      'uploadId=${p.join('my photos', 'photo 1.png')}',
      '--file',
      'maskId=${mask.path}',
      '--wait',
      '600',
      '--out',
      p.join('my renders', 'final'),
    ], cwd: temp.path);
    expect(parsed.gatewayWait, const Duration(seconds: 600));
    expect(parsed.gatewayOut, p.join(temp.path, 'my renders', 'final'));
    expect(parsed.requestArguments['files'], {
      'uploadId': photo.path,
      'maskId': mask.path,
    });
    expect(parse([...args, '--input', '{}']).gatewayWait, isNull);
    expect(
      parse(['tool', 'job', 'example', '--out', 'renders']).requestArguments,
      {
        'jobId': 'example',
        'out': Platform.isWindows ? r'C:\work\renders' : '/work/renders',
      },
    );
  });

  test('enforces 16 KiB on inline input without spawning a process', () {
    final atLimit = '{"text":"${'x' * (16 * 1024 - '{"text":""}'.length)}"}';
    expect(parse([...args, '--input', atLimit]).command, 'tool.call');
    expect(
      () => parse([...args, '--input', '$atLimit ']),
      throwsFormatException,
    );
  });

  test('Windows job --out preserves App-assigned collision suffixes', () async {
    const directory = r'D:\My Work\final renders';
    for (final out in [directory, r'..\final renders']) {
      final requests = <CommandRequest>[];
      final result = await run(
        ['tool', 'job', 'job_fixture', '--out', out],
        (request) {
          requests.add(request);
          return CommandResult(
            ok: true,
            command: request.command,
            data: {
              'jobId': 'job_fixture',
              'status': 'succeeded',
              'savedFiles': [
                r'D:\My Work\final renders\job_fixture-1-1.png',
                r'D:\My Work\final renders\job_fixture-2-2.png',
              ],
            },
          );
        },
        isWindows: true,
        cwd: r'D:\My Work\inputs',
      );
      expect(requests.single.command, 'tool.job');
      expect(requests.single.arguments, {
        'jobId': 'job_fixture',
        'out': directory,
      });
      expect(result.exit, 0);
      expect(result.err, isEmpty);
      expect(
        result.out,
        'job_fixture succeeded\n'
        '$directory\\job_fixture-1-1.png\n'
        '$directory\\job_fixture-2-2.png\n',
      );
    }
  });

  test(
    'job submission returns immediately unless --wait is supplied',
    () async {
      final requests = <CommandRequest>[];
      CommandResult reply(CommandRequest request) {
        requests.add(request);
        return CommandResult(
          ok: true,
          command: request.command,
          data: {
            'jobId': 'job_fixture',
            'status': request.command == 'tool.call' ? 'queued' : 'succeeded',
            'credits': 2,
            if (request.arguments['out'] != null)
              'savedFiles': ['/tmp/test.png'],
          },
        );
      }

      const call = ['tool', 'fixture_job', '--input', '{}'];
      expect((await run(call, reply)).out, 'job_fixture queued\n');
      expect(requests.map((r) => r.command), ['tool.call']);
      requests.clear();
      expect(
        (await run([...call, '--wait', '600', '--out', '/tmp'], reply)).out,
        'job_fixture succeeded\n/tmp/test.png\n',
      );
      expect(requests.map((r) => r.command), [
        'tool.call',
        'tool.job',
        'tool.job',
      ]);
      expect(requests[1].arguments, {'jobId': 'job_fixture'});
      expect(requests[2].arguments, {'jobId': 'job_fixture', 'out': '/tmp'});
    },
  );

  test('a pending job returns waitTimedOut with the job ID', () async {
    final result = await run(
      ['tool', 'fixture_job', '--input', '{}', '--wait', '1', '--json'],
      (request) => CommandResult(
        ok: true,
        command: request.command,
        data: {'jobId': 'job_fixture', 'status': 'queued', 'credits': 2},
      ),
    );
    expect(result.exit, 1);
    final document = jsonDecode(result.out) as Map;
    expect(document['error']['code'], 'waitTimedOut');
    expect(document['data']['jobId'], 'job_fixture');
  });

  for (final json in [false, true]) {
    test('waiting for a refunded job fails (json: $json)', () async {
      final requests = <CommandRequest>[];
      final result = await run(
        [
          'tool',
          'fixture_job',
          '--input',
          '{}',
          '--wait',
          '600',
          '--out',
          '/tmp',
          if (json) '--json',
        ],
        (request) {
          requests.add(request);
          return CommandResult(
            ok: true,
            command: request.command,
            data: {
              'jobId': 'job_fixture',
              'status': request.command == 'tool.call' ? 'queued' : 'refunded',
              'credits': 2,
            },
          );
        },
      );

      final message = gatewayFailureMessages['toolUnavailable']!;
      expect(result.exit, 1);
      expect(requests.map((request) => request.command), [
        'tool.call',
        'tool.job',
      ]);
      expect(requests.last.arguments, {'jobId': 'job_fixture'});
      if (json) {
        expect(result.err, isEmpty);
        final document = jsonDecode(result.out) as Map;
        expect(document['ok'], isFalse);
        expect(document['error'], {
          'code': 'toolUnavailable',
          'message': message,
          'details': {},
        });
      } else {
        expect(result.out, isEmpty);
        expect(result.err, '$message\n');
      }
    });
  }

  const exitCodes = {
    'signInRequired': 5,
    'notAllowed': 5,
    'insufficientCredits': 5,
    'spendingLimitReached': 5,
    'invalidInput': 2,
    'toolNotFound': 2,
    'jobNotFound': 2,
    'tooManyJobs': 1,
    'rateLimited': 1,
    'toolUnavailable': 1,
    'toolFailed': 1,
    'gatewayUnavailable': 1,
  };
  for (final entry in exitCodes.entries) {
    test('gateway exit ${entry.value} for ${entry.key}', () async {
      CommandResult reply(CommandRequest request) => CommandResult.failure(
        request.command,
        entry.key,
        'unexpected server text',
      );
      final human = await run([...args, '--input', '{}'], reply);
      expect(human.exit, entry.value);
      expect(human.out, isEmpty);
      expect(human.err.trim(), gatewayFailureMessages[entry.key]);
      final json = await run([...args, '--input', '{}', '--json'], reply);
      expect(json.exit, entry.value);
      expect(json.out, isNot(contains('unexpected server text')));
      expect(jsonDecode(json.out)['error']['code'], entry.key);
    });
  }
}

final class _Connection implements CommandHostConnection {
  _Connection(this.reply);
  final CommandResult Function(CommandRequest) reply;
  @override
  Future<CommandResult> execute(CommandRequest request) async => reply(request);
  @override
  Future<void> close() async {}
}
