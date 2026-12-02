import 'dart:convert';
import 'dart:io';

import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/command_line.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skilldeck_cli/src/client/app_launcher.dart';
import 'package:skilldeck_cli/src/client/command_host_client.dart';
import 'package:test/test.dart';

void main() {
  const args = ['tool', 'fixture_echo'];
  SkilldeckCommandLine parse(List<String> args, {String cwd = '/work'}) =>
      parseSkilldeckCommandLine(args, cwd: cwd, isWindows: false);

  test(
    'parses list, an inline call, and a quote from a relative file',
    () async {
      final temp = await Directory.systemTemp.createTemp('gateway-input-');
      addTearDown(() => temp.delete(recursive: true));
      await File('${temp.path}/input.json').writeAsString('{"text":"hello"}');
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
      ['--input', '{"text":"${'é' * 33000}"}'],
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
    CommandResult Function(CommandRequest) reply,
  ) async {
    final out = StringBuffer(), err = StringBuffer();
    final exit = await runSkilldeck(
      args,
      environment: {'HOME': '/unused'},
      isWindows: false,
      out: out,
      err: err,
      appLauncher: AppLauncher(
        runDirectory: '/unused',
        connect: ({timeout}) async => _Connection(reply),
      ),
    );
    return (exit: exit, out: out.toString(), err: err.toString());
  }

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

  const exitCodes = {
    'signInRequired': 5,
    'notAllowed': 5,
    'insufficientCredits': 5,
    'spendingLimitReached': 5,
    'invalidInput': 2,
    'toolNotFound': 2,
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
