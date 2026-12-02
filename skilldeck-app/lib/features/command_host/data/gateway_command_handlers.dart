import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_cloud/skills_cloud.dart';

import 'command_host_dispatcher.dart';

Map<String, CommandHostHandler> gatewayCommandHandlers(
  Future<GatewayApi?> Function() gateway,
) {
  Future<CommandResult> handle(CommandRequest request) async {
    CommandResult failure(String code) => CommandResult.failure(
      request.command,
      code,
      gatewayFailureMessages[code]!,
    );

    final api = await gateway();
    if (api == null) return failure('signInRequired');
    final args = request.arguments;
    final name = args['name'];
    final GatewayResult<Object?> response;
    if (request.command == 'tool.list') {
      if (args.isNotEmpty) return failure('invalidInput');
      response = await api.listTools();
    } else {
      if (name is! String || args.length != 2 || !args.containsKey('input')) {
        return failure('invalidInput');
      }
      response = request.command == 'tool.quote'
          ? await api.quote(name, args['input'])
          : await api.call(name, args['input']);
    }
    return switch (response) {
      GatewayFailure(:final code) => failure(
        gatewayFailureMessages.containsKey(code.name)
            ? code.name
            : 'gatewayUnavailable',
      ),
      GatewaySuccess(:final value) => CommandResult(
        ok: true,
        command: request.command,
        data: switch (value) {
          List<GatewayTool>() => {
            'tools': [
              for (final tool in value)
                {
                  'name': tool.name,
                  'kind': tool.kind,
                  'description': tool.description,
                  'inputSchema': tool.inputSchema,
                  'priceRule': tool.priceRule,
                },
            ],
          },
          int() => {'credits': value},
          (:final result, :final credits) => {
            'result': result,
            'credits': credits,
          },
          _ => throw StateError('Unexpected gateway result'),
        },
      ),
    };
  }

  return {'tool.list': handle, 'tool.quote': handle, 'tool.call': handle};
}
