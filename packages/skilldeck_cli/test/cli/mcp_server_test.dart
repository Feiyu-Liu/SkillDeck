import 'dart:async';
import 'dart:convert';

import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skilldeck_cli/src/cli/runner.dart';
import 'package:skilldeck_cli/src/client/app_launcher.dart';
import 'package:skilldeck_cli/src/client/command_host_client.dart';
import 'package:test/test.dart';

void main() {
  for (final failure in [
    null,
    ClientFailureCode.appNotInstalled,
    ClientFailureCode.unauthorized,
  ]) {
    test('MCP lifecycle and sanitized tool result: $failure', () async {
      final input = StreamController<List<int>>();
      final out = StringBuffer(), err = StringBuffer();
      var connects = 0;
      final host = _Host();
      final running = runSkilldeck(
        ['mcp'],
        environment: {'HOME': '/unused'},
        isWindows: false,
        out: out,
        err: err,
        input: input.stream,
        appLauncher: AppLauncher(
          runDirectory: '/unused',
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
      expect(tools, hasLength(1));
      expect(tools.single['name'], 'list_skills');
      expect(tools.single['annotations']['readOnlyHint'], isTrue);
      expect(
        connects,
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
        expect(host.requests.single.command, 'list');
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
      expect(connects, 1);
      expect(out.toString(), isNot(contains('/private')));
      expect(out.toString(), isNot(contains('secret')));
      expect(err.toString(), isEmpty);
      await input.close();
      expect(await running.timeout(const Duration(seconds: 3)), 0);
    });
  }
}

final class _Host implements CommandHostConnection {
  final requests = <CommandRequest>[];
  bool closed = false;
  @override
  Future<CommandResult> execute(CommandRequest request) async {
    requests.add(request);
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
