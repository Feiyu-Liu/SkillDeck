import 'dart:async';
import 'dart:convert';

import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skilldeck_cli/src/client/app_launcher.dart';
import 'package:skilldeck_cli/src/client/command_host_client.dart';
import 'package:test/test.dart';

void main() {
  for (final (failure, signedIn) in [
    (null, false),
    (null, true),
    (ClientFailureCode.appNotInstalled, false),
    (ClientFailureCode.unauthorized, false),
  ]) {
    test(
      'MCP lifecycle and sanitized tool result ($failure, signed in: $signedIn)',
      () async {
        final input = StreamController<List<int>>();
        final out = StringBuffer(), err = StringBuffer();
        var connects = 0;
        final host = _Host(signedIn: signedIn);
        var launches = 0;
        final running = runSkilldeck(
          ['mcp'],
          environment: {'HOME': '/unused'},
          isWindows: false,
          out: out,
          err: err,
          input: input.stream,
          appLauncher: AppLauncher(
            runDirectory: '/unused',
            operatingSystem: 'macos',
            startProcess: (_, _, {required mode, required timeout}) async {
              launches++;
              return 0;
            },
            connect: ({timeout}) async {
              connects++;
              if (failure != null) throw ClientFailure(failure);
              return host;
            },
          ),
        );
        void send(Map<String, Object?> message) =>
            input.add(utf8.encode('${jsonEncode(message)}\n'));
        Future<Map> response(int id) async {
          final timer = Stopwatch()..start();
          while (timer.elapsed < const Duration(seconds: 3)) {
            for (final line in const LineSplitter().convert(out.toString())) {
              final value = jsonDecode(line) as Map;
              expect(value['jsonrpc'], '2.0');
              if (value['id'] == id) return value;
            }
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          fail('MCP did not answer request $id');
        }

        send({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2025-06-18',
            'capabilities': {},
            'clientInfo': {'name': 'test', 'version': '1'},
          },
        });
        final initialized = await response(1);
        expect(initialized['result']['serverInfo'], {
          'name': 'skilldeck',
          'version': '0.1.0',
        });
        send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
        send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list', 'params': {}});
        final tools = (await response(2))['result']['tools'] as List;
        expect(tools.map((tool) => tool['name']), [
          'list_skills',
          if (signedIn) ...['job_status', 'fixture_echo', 'fixture_job'],
        ]);
        expect(tools.first['annotations']['readOnlyHint'], isTrue);
        expect(
          launches,
          0,
          reason: 'Initialization and discovery never launch the App',
        );
        send({'jsonrpc': '2.0', 'id': 3, 'method': 'ping'});
        expect((await response(3))['result'], {});
        send({
          'jsonrpc': '2.0',
          'id': 4,
          'method': 'tools/call',
          'params': {'name': 'list_skills', 'arguments': {}},
        });
        final result = (await response(4))['result'] as Map;
        if (failure == null) {
          final expected = {
            'skills': [
              {
                'name': 'Review',
                'description': 'Review changes',
                'agents': ['claude-code', 'codex'],
              },
            ],
          };
          expect(result['structuredContent'], expected);
          expect(jsonDecode(result['content'][0]['text'] as String), expected);
          expect(host.requests.map((request) => request.command), [
            'tool.list',
            'list',
          ]);
          expect(host.closed, isTrue);
        } else {
          expect(result['isError'], isTrue);
          expect(
            result['content'][0]['text'],
            failure == ClientFailureCode.appNotInstalled
                ? "SkillDeck couldn't be opened. Open SkillDeck and try again."
                : "SkillDeck couldn't answer. Try again.",
          );
        }
        expect(connects, 2);
        if (signedIn) {
          final echo = tools.firstWhere(
            (tool) => tool['name'] == 'fixture_echo',
          );
          expect(echo['inputSchema'], _schema);
          expect(echo['description'], 'Echo a fixture. Costs 1 credit.');
          for (final (id, text) in [(5, 'hello'), (6, 'reject')]) {
            send({
              'jsonrpc': '2.0',
              'id': id,
              'method': 'tools/call',
              'params': {
                'name': 'fixture_echo',
                'arguments': {'text': text},
              },
            });
            final call = (await response(id))['result'] as Map;
            expect(host.requests.last.command, 'tool.call');
            expect(host.requests.last.arguments, {
              'name': 'fixture_echo',
              'input': {'text': text},
            });
            if (id == 5) {
              expect(call['content'][0]['text'], 'hello');
              expect(call['structuredContent'], {
                'result': 'hello',
                'credits': 1,
              });
            } else {
              expect(call['isError'], isTrue);
              expect(
                call['content'][0]['text'],
                gatewayFailureMessages['invalidInput'],
              );
            }
          }
        }
        if (signedIn) {
          for (final (id, name, arguments, command) in [
            (7, 'fixture_job', <String, Object?>{}, 'tool.call'),
            (
              8,
              'job_status',
              <String, Object?>{'jobId': 'job_fixture'},
              'tool.job',
            ),
          ]) {
            send({
              'jsonrpc': '2.0',
              'id': id,
              'method': 'tools/call',
              'params': {'name': name, 'arguments': arguments},
            });
            final result = (await response(id))['result'] as Map;
            expect(result['structuredContent']['jobId'], 'job_fixture');
            expect(host.requests.last.command, command);
            expect(host.requests.last.arguments.containsKey('out'), isFalse);
          }
        }
        expect(out.toString(), isNot(contains('/private')));
        expect(out.toString(), isNot(contains('secret')));
        expect(err.toString(), isEmpty);
        await input.close();
        expect(await running.timeout(const Duration(seconds: 3)), 0);
      },
    );
  }
}

const _schema = {
  'type': 'object',
  'properties': {
    'text': {'type': 'string', 'maxLength': 1000},
  },
};

final class _Host implements CommandHostConnection {
  _Host({required this.signedIn});
  final bool signedIn;
  final requests = <CommandRequest>[];
  bool closed = false;
  @override
  Future<CommandResult> execute(CommandRequest request) async {
    requests.add(request);
    if (request.command == 'tool.list') {
      if (!signedIn) {
        return CommandResult.failure(request.command, 'signInRequired', 'fake');
      }
      return CommandResult(
        ok: true,
        command: request.command,
        data: {
          'tools': [
            {
              'name': 'fixture_echo',
              'kind': 'instant',
              'description': 'Echo a fixture. Costs 1 credit.',
              'inputSchema': _schema,
            },
            {
              'name': 'fixture_job',
              'kind': 'job',
              'description': 'Submit a fixture.',
              'inputSchema': _schema,
            },
          ],
        },
      );
    }
    if (request.command == 'tool.job' ||
        request.arguments['name'] == 'fixture_job') {
      return CommandResult(
        ok: true,
        command: request.command,
        data: {
          'jobId': 'job_fixture',
          'status': request.command == 'tool.job' ? 'succeeded' : 'queued',
          'credits': 2,
        },
      );
    }
    if (request.command == 'tool.call') {
      final text = (request.arguments['input'] as Map)['text'];
      if (text == 'reject') {
        return CommandResult.failure(
          request.command,
          'invalidInput',
          '/private/secret',
        );
      }
      return CommandResult(
        ok: true,
        command: request.command,
        data: {'result': text, 'credits': 1},
      );
    }
    return CommandResult(
      ok: true,
      command: request.command,
      data: {
        'skills': [
          {
            'name': 'Review',
            'description': 'Review changes',
            'source': {'locator': '/private/secret'},
            'note': 'secret',
            'activations': [
              {'agent': 'claude-code'},
              {'agent': 'codex'},
              {'agent': 'codex'},
            ],
          },
        ],
      },
    );
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
