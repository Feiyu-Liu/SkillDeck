import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../skilldeck_protocol.dart';
import '../client/app_launcher.dart';
import 'command_catalog.dart';
import 'command_line.dart';
import 'exit_code.dart';
import 'human_output.dart';
import 'version.dart';
import 'mcp_server.dart';

Future<int> runSkilldeck(
  List<String> arguments, {
  required Map<String, String> environment,
  required bool isWindows,
  required StringSink out,
  required StringSink err,
  String? cwd,
  AppLauncher? appLauncher,
  Stream<void>? interrupts,
  bool resourcesEnabled = resourceLibraryEnabled,
  bool gatewayEnabled = gatewayToolsEnabled,
  Stream<List<int>>? input,
}) async {
  var json = arguments.contains('--json');
  var command = '';
  var wasInterrupted = false;
  StreamSubscription<void>? signalSubscription;
  Map<String, Object?> requestArguments = const {};
  void emit(CommandResult result, {String? human}) {
    if (json) {
      out.writeln(
        jsonEncode(
          result.ok &&
                  (result.command.startsWith('tool.') ||
                      result.command.startsWith('resource.'))
              ? result.data
              : result.toOutputJson(),
        ),
      );
    } else if (!result.ok) {
      final terminal = result.data['result'];
      if (result.results.isNotEmpty ||
          result.error?.code == 'ambiguousSource' ||
          result.error?.code == 'ambiguousResource' ||
          result.error?.code == 'waitTimedOut') {
        out.writeln(renderHumanResult(result, arguments: requestArguments));
      } else if (result.command == 'tag delete' &&
              result.data.containsKey('deletedCount') ||
          (result.command.startsWith('approvals ') &&
              terminal is Map &&
              terminal['command'] == 'tag delete')) {
        final summary = renderHumanResult(result, arguments: requestArguments);
        if (summary.isNotEmpty) out.writeln(summary);
      }
      err.writeln(result.error!.message);
    } else {
      final text =
          human ?? renderHumanResult(result, arguments: requestArguments);
      if (result.command == 'resource.remove') return;
      if (result.command == 'resource.get' && result.data['kind'] == 'text' ||
          result.command == 'show' && result.data.containsKey('document')) {
        out.write(text);
      } else {
        out.writeln(text);
      }
    }
  }

  try {
    final parsed = parseSkilldeckCommandLine(
      arguments,
      cwd: cwd ?? Directory.current.path,
      isWindows: isWindows,
      resourcesEnabled: resourcesEnabled,
      gatewayEnabled: gatewayEnabled,
    );
    json = parsed.json;
    command = parsed.command;
    if (!resourcesEnabled && command.startsWith('resource.')) {
      final failure = CommandResult.failure(
        command,
        'resourceUnavailable',
        resourceFailureMessages['resourceUnavailable']!,
      );
      emit(failure);
      return commandExitCode(failure);
    }
    if (command == 'help' || command == 'version') {
      emit(
        CommandResult(
          ok: true,
          command: command,
          data: command == 'version'
              ? {'cliVersion': cliVersion}
              : helpCatalog(
                  parsed.helpCommand,
                  resourcesEnabled,
                  gatewayEnabled,
                ),
        ),
        human: command == 'version'
            ? cliVersion
            : helpText(parsed.helpCommand, resourcesEnabled, gatewayEnabled),
      );
      return CliExitCode.success.value;
    }
    final runDirectory = commandHostRunDirectory(
      environment: environment,
      isWindows: isWindows,
    );
    if (command == 'mcp') {
      await serveSkilldeckMcp(
        input: input ?? stdin,
        resourcesEnabled: resourcesEnabled,
        gatewayEnabled: gatewayEnabled,
        output: out,
        launcher: appLauncher ?? AppLauncher(runDirectory: runDirectory),
      );
      return CliExitCode.success.value;
    }
    final interrupted = Completer<void>();
    try {
      signalSubscription = (interrupts ?? ProcessSignal.sigint.watch()).listen((
        _,
      ) {
        wasInterrupted = true;
        if (!interrupted.isCompleted) interrupted.complete();
      });
    } on Object {
      // Best effort on platforms without signal support.
    }
    requestArguments = parsed.requestArguments;
    final launcher = appLauncher ?? AppLauncher(runDirectory: runDirectory);
    Future<CommandResult> execute() async {
      final submitted = await launcher.execute(
        CommandRequest(command: command, arguments: parsed.requestArguments),
        noLaunch: parsed.noLaunch,
        cancelled: interrupted.future,
        onStarting: json
            ? null
            : () => err.writeln('Starting SkillDeck in the background…'),
      );
      final wait = parsed.gatewayWait;
      if (wait == null ||
          !submitted.ok ||
          submitted.data['jobId'] is! String ||
          interrupted.isCompleted) {
        return submitted;
      }
      return _waitForGatewayJob(
        launcher,
        submitted,
        wait,
        parsed.gatewayOut,
        interrupted.future,
      );
    }

    final executing = execute();
    final result = await Future.any([
      executing,
      interrupted.future.then(
        (_) => CommandResult.failure(
          command,
          'operationCancelled',
          'The command was cancelled.',
        ),
      ),
    ]);
    if (interrupted.isCompleted) {
      emit(
        CommandResult.failure(
          command,
          'operationCancelled',
          'The command was cancelled.',
        ),
      );
      return CliExitCode.cancelled.value;
    }
    if (!result.ok && result.command.startsWith('tool.')) {
      final code = gatewayFailureMessages.containsKey(result.error!.code)
          ? result.error!.code
          : 'gatewayUnavailable';
      final safe = code == 'waitTimedOut'
          ? result
          : CommandResult.failure(
              result.command,
              code,
              gatewayFailureMessages[code]!,
            );
      emit(safe);
      return commandExitCode(safe);
    }
    emit(result);
    return commandExitCode(result);
  } on InvalidResourceValue {
    emit(
      CommandResult.failure(
        'resource.add',
        'invalidValue',
        resourceFailureMessages['invalidValue']!,
      ),
    );
    return CliExitCode.usage.value;
  } on FormatException {
    // Never echo parser exception text: it can contain arbitrary arguments.
    if (command.isEmpty) {
      command = arguments.where(commandCatalog.containsKey).firstOrNull ?? '';
    }
    emit(
      CommandResult.failure(
        command,
        'usage',
        'Usage: skilldeck <command> [refs] [options]. Run skilldeck help.',
      ),
    );
    return CliExitCode.usage.value;
  } on ClientFailure catch (failure) {
    if (wasInterrupted) {
      emit(
        CommandResult.failure(
          command,
          'operationCancelled',
          'The command was cancelled.',
        ),
      );
      return CliExitCode.cancelled.value;
    }
    emit(CommandResult.failure(command, failure.code.name, failure.message));
    return switch (failure.code) {
      ClientFailureCode.appUnavailable ||
      ClientFailureCode.appNotInstalled ||
      ClientFailureCode.appLaunchTimeout ||
      ClientFailureCode.protocolMismatch ||
      ClientFailureCode.missingHome => CliExitCode.appUnavailable.value,
      _ => CliExitCode.failed.value,
    };
  } on Object {
    if (wasInterrupted) {
      emit(
        CommandResult.failure(
          command,
          'operationCancelled',
          'The command was cancelled.',
        ),
      );
      return CliExitCode.cancelled.value;
    }
    emit(
      CommandResult.failure(command, 'internalError', 'The command failed.'),
    );
    return CliExitCode.failed.value;
  } finally {
    await signalSubscription?.cancel();
  }
}

Future<CommandResult> _waitForGatewayJob(
  AppLauncher launcher,
  CommandResult submitted,
  Duration budget,
  String? out,
  Future<void> interrupted,
) async {
  const interval = Duration(seconds: 10);
  final elapsed = Stopwatch()..start();
  final id = submitted.data['jobId'] as String;
  final stop = Completer<void>();
  final deadline = Timer(budget, () {
    if (!stop.isCompleted) stop.complete();
  });
  unawaited(
    interrupted.then((_) {
      if (!stop.isCompleted) stop.complete();
    }),
  );
  var latest = submitted;
  try {
    while (!stop.isCompleted && elapsed.elapsed < budget) {
      final next = await Future.any([
        launcher
            .execute(
              CommandRequest(command: 'tool.job', arguments: {'jobId': id}),
              noLaunch: true,
              cancelled: stop.future,
            )
            .then<CommandResult?>(
              (result) => result,
              onError: (Object error, StackTrace stack) {
                if (stop.isCompleted) return null;
                Error.throwWithStackTrace(error, stack);
              },
            ),
        stop.future.then((_) => null),
      ]);
      if (next == null) break;
      if (!next.ok) return next;
      latest = next;
      switch (latest.data['status']) {
        case 'succeeded':
          return out == null
              ? latest
              : await launcher.execute(
                  CommandRequest(
                    command: 'tool.job',
                    arguments: {'jobId': id, 'out': out},
                  ),
                  noLaunch: true,
                  cancelled: interrupted,
                );
        case 'refunded':
          return CommandResult.failure(
            latest.command,
            'toolUnavailable',
            gatewayFailureMessages['toolUnavailable']!,
          );
      }
      final delay = Completer<void>();
      final timer = Timer(interval, delay.complete);
      await Future.any([delay.future, stop.future]);
      timer.cancel();
    }
    if (elapsed.elapsed < budget && !stop.isCompleted) await stop.future;
    return CommandResult(
      ok: false,
      command: 'tool.job',
      data: {'jobId': id, 'status': latest.data['status']},
      error: CommandError(
        code: 'waitTimedOut',
        message: gatewayFailureMessages['waitTimedOut']!,
      ),
    );
  } finally {
    deadline.cancel();
    if (!stop.isCompleted) stop.complete();
  }
}
