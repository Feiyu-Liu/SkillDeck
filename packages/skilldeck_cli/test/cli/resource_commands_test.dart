import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/command_line.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skilldeck_cli/src/client/app_launcher.dart';
import 'package:skilldeck_cli/src/client/command_host_client.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('resource-cli-');
    addTearDown(() => temp.delete(recursive: true));
  });
  SkilldeckCommandLine parse(List<String> args) => parseSkilldeckCommandLine(
    ['resource', ...args],
    resourcesEnabled: true,
    cwd: temp.path,
    isWindows: Platform.isWindows,
  );
  Future<({int exit, String out, String err})> run(
    List<String> args,
    CommandResult Function(CommandRequest) respond,
  ) async {
    final out = StringBuffer(), err = StringBuffer();
    final result = await runSkilldeck(
      ['resource', ...args],
      resourcesEnabled: true,
      environment: {'HOME': temp.path, 'USERPROFILE': temp.path},
      isWindows: Platform.isWindows,
      cwd: temp.path,
      out: out,
      err: err,
      appLauncher: AppLauncher(
        runDirectory: temp.path,
        connect: ({timeout}) async => _Reply(respond),
      ),
    );
    return (exit: result, out: out.toString(), err: err.toString());
  }

  test(
    'disabled resource commands fail before reading files or connecting',
    () async {
      final out = StringBuffer();
      final code = await runSkilldeck(
        [
          'resource',
          'add',
          '--kind',
          'text',
          '--name',
          'x',
          '--text-file',
          'missing',
          '--json',
        ],
        environment: const {},
        isWindows: false,
        out: out,
        err: StringBuffer(),
      );
      expect(code, 1);
      expect(
        jsonDecode(out.toString())['error']['code'],
        'resourceUnavailable',
      );
    },
  );

  test('resource.add sends a normalized Windows path to the host', () {
    final parsed = parseSkilldeckCommandLine(
      [
        'resource',
        'add',
        'assets/logo.png',
        '--kind',
        'logo',
        '--name',
        'Logo',
      ],
      resourcesEnabled: true,
      cwd: r'C:\My Work',
      isWindows: true,
    );
    expect(parsed.requestArguments['path'], r'C:\My Work\assets\logo.png');
  });

  test(
    'parses filters, absolute paths, text files and font metadata',
    () async {
      expect(
        parse(['list', '--kind', 'logo', '--tag', 'x', '--tag', 'y'])
            .requestArguments,
        {
          'kind': 'logo',
          'tags': ['x', 'y'],
        },
      );
      expect(
        parse(['add', 'logo.png', '--kind', 'logo', '--name', 'Logo'])
            .requestArguments['path'],
        p.join(temp.path, 'logo.png'),
      );
      expect(parse(['get', 'name', '--out', '.']).requestArguments, {
        'ref': 'name',
        'out': temp.path,
      });
      await File(p.join(temp.path, 'text')).writeAsString('First\nSecond');
      expect(
        parse([
          'add',
          '--kind',
          'text',
          '--name',
          'Text',
          '--text-file',
          'text',
        ]).requestArguments['text'],
        'First\nSecond',
      );
      final font = parse([
        'add',
        'font.ttf',
        '--kind',
        'font',
        '--name',
        'Font',
        '--family',
        'Test Family',
        '--style',
        'Bold',
      ]).requestArguments;
      expect(font['family'], 'Test Family');
      expect(font['style'], 'Bold');
    },
  );

  test('rejects incompatible resource flags', () {
    for (final args in [
      ['list', '--kind', 'other'],
      ['add', '--kind', 'image', '--name', 'Logo'],
      ['add', 'file', '--kind', 'color', '--name', 'C', '--hex', '#123456'],
      ['add', 'file', '--kind', 'text', '--name', 'T', '--text', 'x'],
      ['add', 'file', '--kind', 'logo', '--name', 'L', '--hex', '#123456'],
      ['add', 'file', '--kind', 'logo', '--name', 'L', '--role', 'primary'],
      [
        'add',
        '--kind',
        'text',
        '--name',
        'T',
        '--text',
        'x',
        '--text-file',
        'file',
      ],
      ['add', 'file', '--kind', 'image', '--name', 'I', '--text-file', 'file'],
      ['add', 'file', '--kind', 'image', '--name', 'I', '--text', 'text'],
      ['add', 'file', '--kind', 'font', '--name', 'F', '--family', 'Only'],
      ['add', 'file', '--kind', 'logo', '--name', 'L', '--family', 'Other'],
    ]) {
      expect(() => parse(args), throwsFormatException, reason: args.join(' '));
    }
  });

  test(
    'oversized and malformed UTF-8 text files fail before contacting the host',
    () async {
      for (final bytes in [
        List.filled(16 * 1024 + 1, 65),
        [0xff],
      ]) {
        await File(p.join(temp.path, 'text')).writeAsBytes(bytes);
        final result = await run([
          'add',
          '--kind',
          'text',
          '--name',
          'T',
          '--text-file',
          'text',
          '--json',
        ], (_) => throw StateError('unexpected request'));
        expect(result.exit, 2);
        expect(jsonDecode(result.out)['error']['code'], 'invalidValue');
      }
    },
  );

  test('prints human and JSON results for all four operations', () async {
    const summary = {
      'id': 'one',
      'kind': 'text',
      'name': 'Snippet',
      'description': 'Useful',
      'tags': ['brand'],
    };
    for (final (args, data, human) in [
      (
        ['list'],
        {
          'resources': [summary],
        },
        'one  text  Snippet  brand\n  Useful\n',
      ),
      (
        ['get', 'one'],
        {
          ...summary,
          'value': {'text': 'Hello\nWorld'},
        },
        'Hello\nWorld',
      ),
      (
        ['get', 'logo'],
        {'kind': 'logo', 'path': 'exported.png'},
        'exported.png\n',
      ),
      (
        ['get', 'color'],
        {
          'kind': 'color',
          'value': {'hex': '#FF0000', 'role': 'primary'},
        },
        '#FF0000 primary\n',
      ),
      (
        ['add', '--kind', 'text', '--name', 'N', '--text', 'T'],
        summary,
        'one\n',
      ),
      (['remove', 'one'], {'resourceId': 'one'}, ''),
    ]) {
      CommandResult reply(CommandRequest r) =>
          CommandResult(ok: true, command: r.command, data: data);
      final plain = await run(args, reply);
      expect(plain.exit, 0);
      expect(plain.out, human);
      expect(plain.err, isEmpty);
      expect(jsonDecode((await run([...args, '--json'], reply)).out), data);
    }
  });

  test('prints typed errors and the ambiguous matches on stdout', () async {
    for (final entry in resourceFailureMessages.entries) {
      CommandResult reply(CommandRequest r) => CommandResult(
        ok: false,
        command: r.command,
        error: CommandError(
          code: entry.key,
          message: entry.value,
          details: {
            if (entry.key == 'ambiguousResource')
              'matches': [
                {'id': 'a', 'kind': 'text', 'name': 'Sample'},
              ],
          },
        ),
      );
      final result = await run(['get', 'Sample'], reply);
      expect(result.exit, switch (entry.key) {
        'resourceUnavailable' => 1,
        'resourceNotFound' => 5,
        _ => 2,
      });
      expect(result.err.trim(), entry.value);
      expect(
        result.out,
        entry.key == 'ambiguousResource' ? 'a  text  Sample\n' : '',
      );
      expect(
        jsonDecode(
          (await run(['get', 'Sample', '--json'], reply)).out,
        )['error']['code'],
        entry.key,
      );
    }
    final pending = await run([
      'remove',
      'one',
      '--json',
    ], (r) => CommandResult.failure(r.command, 'approvalPending', 'Pending.'));
    expect(jsonDecode(pending.out)['error']['code'], 'approvalPending');
  });
}

final class _Reply implements CommandHostConnection {
  _Reply(this.respond);
  final CommandResult Function(CommandRequest) respond;
  @override
  Future<CommandResult> execute(CommandRequest request) async =>
      respond(request);
  @override
  Future<void> close() async {}
}
