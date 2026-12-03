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

  @override
  Future<InitializeResult> initialize(InitializeRequest request) async {
    final initialized = await super.initialize(request);
    try {
      final catalog = await launcher.execute(
        CommandRequest(command: 'tool.list'),
        noLaunch: true,
      );
      if (catalog.ok) {
        final tools = catalog.data['tools'];
        if (tools is! List) return initialized;
        final registered = {'list_skills', 'job_status'};
        registerTool(
          Tool(
            name: 'job_status',
            description: 'Read a SkillDeck job status for free.',
            inputSchema: Schema.object(
              properties: {'jobId': Schema.string()},
              required: ['jobId'],
              additionalProperties: false,
            ),
            annotations: ToolAnnotations(readOnlyHint: true),
          ),
          (request) => _gatewayCommand('tool.job', {
            'jobId': request.arguments?['jobId'],
          }),
          validateArguments: false,
        );
        for (final item in tools) {
          if (item
              case {
                'name': final String name,
                'kind': 'instant' || 'job',
                'description': final String description,
                'inputSchema': final Map<String, Object?> schema,
              }
              when schema['type'] == 'object' && registered.add(name)) {
            registerTool(
              Tool(
                name: name,
                description: description,
                inputSchema: ObjectSchema.fromMap(schema),
              ),
              (request) => _gatewayCommand('tool.call', {
                'name': name,
                'input': request.arguments ?? const <String, Object?>{},
              }),
              // The service validates the complete JSON Schema and exposes a
              // stable message without printing the rejected input.
              validateArguments: false,
            );
          }
        }
      }
    } on Object {
      // App unavailable, so continue with the built-in Library tool.
    }
    return initialized;
  }

  Future<CallToolResult> _gatewayCommand(
    String command,
    Map<String, Object?> arguments,
  ) async {
    final String? code;
    try {
      final reply = await launcher.execute(
        CommandRequest(command: command, arguments: arguments),
      );
      if (reply.ok) {
        final value = reply.data.containsKey('result')
            ? reply.data['result']
            : reply.data;
        return CallToolResult(
          content: [
            TextContent(text: value is String ? value : jsonEncode(value)),
          ],
          structuredContent: reply.data,
        );
      }
      code = reply.error?.code;
    } on Object {
      return _gatewayFailure(null);
    }
    return _gatewayFailure(code);
  }

  CallToolResult _gatewayFailure(String? code) => CallToolResult(
    isError: true,
    content: [
      TextContent(
        text:
            gatewayFailureMessages[code] ??
            gatewayFailureMessages['gatewayUnavailable']!,
      ),
    ],
  );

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
