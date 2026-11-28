import 'dart:async';
import 'dart:convert';

import 'package:dart_mcp/server.dart';
import 'package:dart_mcp/stdio.dart';

import '../../skilldeck_protocol.dart';
import '../client/app_launcher.dart';
import 'version.dart';

Future<void> serveSkilldeckMcp({
  required Stream<List<int>> input,
  required StringSink output,
  required AppLauncher launcher,
}) async {
  final outgoing = StreamController<List<int>>();
  final written = outgoing.stream.transform(utf8.decoder).forEach(output.write);
  final server = _SkilldeckMcpServer(
    stdioChannel(input: input, output: outgoing.sink),
    launcher,
  );
  await server.done;
  await written;
}

final class _SkilldeckMcpServer extends MCPServer with ToolsSupport {
  _SkilldeckMcpServer(super.channel, this.launcher)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'skilldeck', version: cliVersion),
      ) {
    registerTool(
      Tool(
        name: 'list_skills',
        description: 'List installed Skills and the Agents they are active in.',
        inputSchema: Schema.object(properties: {}, additionalProperties: false),
        annotations: ToolAnnotations(readOnlyHint: true),
      ),
      _listSkills,
    );
  }

  final AppLauncher launcher;

  Future<CallToolResult> _listSkills(CallToolRequest request) async {
    try {
      final result = await launcher.execute(
        CommandRequest(
          command: 'list',
          arguments: {'selection': SkillSelection(all: true).toJson()},
        ),
      );
      if (!result.ok) return _failure(false);
      final skills = [
        for (final raw in result.data['skills'] as List)
          {
            'name': (raw as Map)['name'] as String,
            'description': raw['description'] as String,
            'agents': {
              for (final activation in raw['activations'] as List)
                (activation as Map)['agent'] as String,
            }.toList(),
          },
      ];
      final data = <String, Object?>{'skills': skills};
      return CallToolResult(
        content: [TextContent(text: jsonEncode(data))],
        structuredContent: data,
      );
    } on ClientFailure catch (failure) {
      return _failure(switch (failure.code) {
        ClientFailureCode.appUnavailable ||
        ClientFailureCode.appNotInstalled ||
        ClientFailureCode.appLaunchTimeout => true,
        _ => false,
      });
    } on Object {
      return _failure(false);
    }
  }

  CallToolResult _failure(bool launch) => CallToolResult(
    isError: true,
    content: [
      TextContent(
        text: launch
            ? "SkillDeck couldn't be opened. Open SkillDeck and try again."
            : "SkillDeck couldn't answer. Try again.",
      ),
    ],
  );
}
