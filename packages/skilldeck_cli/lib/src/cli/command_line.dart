import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../../skilldeck_protocol.dart';
import 'command_catalog.dart';

final class SkilldeckCommandLine {
  const SkilldeckCommandLine({
    required this.command,
    required this.json,
    required this.requestArguments,
    this.helpCommand,
    this.noLaunch = false,
    this.gatewayWait,
    this.gatewayOut,
  });
  final String command;
  final bool json;
  final bool noLaunch;
  final Map<String, Object?> requestArguments;
  final String? helpCommand;
  final Duration? gatewayWait;
  final String? gatewayOut;
}

SkilldeckCommandLine parseSkilldeckCommandLine(
  List<String> arguments, {
  required String cwd,
  required bool isWindows,
  bool resourcesEnabled = resourceLibraryEnabled,
  bool gatewayEnabled = gatewayToolsEnabled,
}) {
  void common(ArgParser parser) => parser
    ..addFlag('json', negatable: false)
    ..addFlag('launch', defaultsTo: true)
    ..addOption('wait', defaultsTo: '30')
    ..addFlag('help', abbr: 'h', negatable: false);
  void configure(ArgParser parser, Map spec) {
    common(parser);
    for (final entry in (spec['flags'] as Map).entries) {
      if (commonFlags.containsKey(entry.key)) continue;
      final flag = entry.value as Map;
      if (flag['type'] == 'bool') {
        parser.addFlag(
          entry.key as String,
          negatable: flag['default'] == true,
          defaultsTo: flag['default'] == true,
        );
      } else if (flag['repeatable'] == true) {
        parser.addMultiOption(entry.key as String, splitCommas: false);
      } else {
        parser.addOption(entry.key as String);
      }
    }
    for (final entry in (spec['subcommands'] as Map? ?? {}).entries) {
      configure(
        parser.addCommand(
          entry.key as String,
          ArgParser(allowTrailingOptions: true),
        ),
        entry.value as Map,
      );
    }
  }

  final parser = ArgParser(allowTrailingOptions: true);
  common(parser);
  parser.addFlag('version', negatable: false);
  for (final entry in commandCatalog.entries) {
    if (!gatewayEnabled && entry.key == 'tool') continue;
    configure(
      parser.addCommand(entry.key, ArgParser(allowTrailingOptions: true)),
      entry.value,
    );
  }
  final parsed = parser.parse(arguments);
  final sub = parsed.command;
  final leaf = sub?.command ?? sub;
  final levels = [parsed, ?sub, if (sub?.command != null) sub!.command!];
  final json = levels.any((r) => r.flag('json'));
  for (final result in levels) {
    final wait = int.tryParse(result.option('wait')!);
    if (wait == null || wait < 0) throw const FormatException();
  }
  if (parsed.rest.isNotEmpty) throw const FormatException();
  SkilldeckCommandLine local(String command, [String? target]) =>
      SkilldeckCommandLine(
        command: command,
        json: json,
        requestArguments: const {},
        helpCommand: target,
      );
  if (parsed.flag('version')) return local('version');
  if (levels.any((r) => r.flag('help')) || sub?.name == 'help') {
    String? target = sub?.name;
    if (sub?.name == 'help') {
      if (sub!.rest.length > 1) throw const FormatException();
      target = sub.rest.firstOrNull;
    }
    if (!resourcesEnabled && target == 'resource') {
      return local('resource.help');
    }
    helpCatalog(target, resourcesEnabled, gatewayEnabled);
    return local('help', target);
  }
  if (sub == null ||
      leaf == null ||
      ['tag', 'approvals', 'source', 'resource'].contains(sub.name) &&
          sub.command == null) {
    throw const FormatException();
  }
  if (sub.command != null && sub.rest.isNotEmpty) throw const FormatException();
  final command = sub.command == null ? sub.name! : '${sub.name} ${leaf.name}';
  if (sub.name == 'resource') {
    if (!resourcesEnabled) return local('resource.${leaf.name}');
    final paths = p.Context(
      style: isWindows ? p.Style.windows : p.Style.posix,
      current: cwd,
    );
    final request = _resourceArguments(leaf, paths);
    return SkilldeckCommandLine(
      command: 'resource.${leaf.name}',
      json: json,
      requestArguments: request,
      noLaunch: levels.any((level) => !level.flag('launch')),
    );
  }
  if (sub.name == 'tool') {
    final explicitWait = levels
        .where((level) => level.wasParsed('wait'))
        .lastOrNull;
    final wait = explicitWait == null
        ? null
        : Duration(seconds: int.parse(explicitWait.option('wait')!));
    final inline = sub.option('input');
    final file = sub.option('input-file');
    final references = sub.multiOption('file');
    final quote = sub.flag('quote');
    final noLaunch = levels.any((level) => !level.flag('launch'));
    final paths = p.Context(
      style: isWindows ? p.Style.windows : p.Style.posix,
      current: cwd,
    );
    String? outputDirectory(String? value) {
      if (value == null) return null;
      if (value.trim().isEmpty) throw const FormatException();
      return paths.normalize(paths.absolute(value));
    }

    final out = outputDirectory(sub.option('out'));
    if (leaf.name == 'list' || leaf.name == 'job') {
      if (inline != null ||
          file != null ||
          references.isNotEmpty ||
          quote ||
          wait != null ||
          out != null) {
        throw const FormatException();
      }
      if (leaf.name == 'list') {
        if (leaf.rest.isNotEmpty) throw const FormatException();
        return SkilldeckCommandLine(
          command: 'tool.list',
          json: json,
          requestArguments: const {},
          noLaunch: noLaunch,
        );
      }
      if (leaf.rest.length != 1) throw const FormatException();
      final jobOut = outputDirectory(leaf.option('out'));
      return SkilldeckCommandLine(
        command: 'tool.job',
        json: json,
        noLaunch: noLaunch,
        requestArguments: {'jobId': leaf.rest.single, 'out': ?jobOut},
      );
    }
    if (leaf.rest.length != 1 ||
        (inline == null) == (file == null) ||
        (out != null && wait == null) ||
        (quote && (wait != null || references.isNotEmpty))) {
      throw const FormatException();
    }
    final bytes = inline == null
        ? _readToolInput(paths.absolute(file!))
        : utf8.encode(inline);
    if (bytes.length > _maxToolInputBytes) throw const FormatException();
    final input = jsonDecode(utf8.decode(bytes));
    if (input is! Map<String, Object?>) throw const FormatException();
    final name = leaf.rest.single;
    if (_gatewayToolName.firstMatch(name)?.end != name.length) {
      throw const FormatException();
    }
    final files = <String, Object?>{};
    for (final reference in references) {
      final equals = reference.indexOf('=');
      if (equals <= 0 || equals == reference.length - 1) {
        throw const FormatException();
      }
      final key = reference.substring(0, equals);
      if (files.containsKey(key)) throw const FormatException();
      final absolute = paths.normalize(
        paths.absolute(reference.substring(equals + 1)),
      );
      if (FileSystemEntity.typeSync(absolute, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FormatException();
      }
      files[key] = absolute;
    }
    return SkilldeckCommandLine(
      command: quote ? 'tool.quote' : 'tool.call',
      json: json,
      noLaunch: noLaunch,
      requestArguments: {
        'name': name,
        'input': input,
        if (files.isNotEmpty) 'files': files,
      },
      gatewayWait: wait,
      gatewayOut: out,
    );
  }
  if (command == 'mcp') {
    if (leaf.rest.isNotEmpty || json || levels.any((r) => !r.flag('launch'))) {
      throw const FormatException();
    }
    return local('mcp');
  }
  final approvalControl = sub.name == 'approvals';
  final destructive =
      command == 'remove' ||
      command == 'tag delete' ||
      command == 'source replace' ||
      command == 'source relink';
  final write =
      !approvalControl &&
      !['status', 'agents', 'list', 'show'].contains(command);
  final activation = command == 'activate' || command == 'deactivate';
  final tagAssignment = command == 'tag add' || command == 'tag remove';
  final request = <String, Object?>{};
  final paths = p.Context(
    style: isWindows ? p.Style.windows : p.Style.posix,
    current: cwd,
  );
  String sourceArgument(String source) {
    final localRelative =
        source == '.' ||
        source == '..' ||
        source.startsWith('./') ||
        source.startsWith('../') ||
        isWindows && (source.startsWith(r'.\') || source.startsWith(r'..\'));
    return localRelative ? paths.normalize(paths.absolute(source)) : source;
  }

  if (approvalControl) {
    if (leaf.rest.length != 1 || leaf.rest.single.trim().isEmpty) {
      throw const FormatException();
    }
    request['id'] = leaf.rest.single;
  } else if (command == 'tag delete') {
    final names = leaf.rest;
    final prefix = leaf.option('prefix');
    if (names.isEmpty == (prefix == null) ||
        names.any((name) => name.trim().isEmpty) ||
        prefix != null && prefix.trim().isEmpty) {
      throw const FormatException();
    }
    if (prefix == null) {
      request['tags'] = names;
    } else {
      request['prefix'] = prefix;
    }
  } else if (command == 'install') {
    if (leaf.rest.length != 1 || leaf.rest.single.trim().isEmpty) {
      throw const FormatException();
    }
    final source = leaf.rest.single;
    request['source'] = sourceArgument(source);
    final skills = leaf.multiOption('skill');
    final allSkills = leaf.flag('all-skills');
    final agents = leaf.multiOption('agent');
    final project = leaf.option('project');
    if (skills.isNotEmpty && allSkills || project != null && agents.isEmpty) {
      throw const FormatException();
    }
    request['skills'] = skills;
    request['allSkills'] = allSkills;
    request['agents'] = agents;
    if (project != null) {
      request['projectPath'] = paths.normalize(paths.absolute(project));
    }
  } else if (command == 'tag rename') {
    if (leaf.rest.length != 2) throw const FormatException();
    request['rename'] = {'from': leaf.rest[0], 'to': leaf.rest[1]};
  } else if (command != 'status' && command != 'agents') {
    final project = leaf.option('project');
    final projectPath = project == null
        ? null
        : paths.normalize(paths.absolute(project));
    final selection = SkillSelection(
      refs: leaf.rest,
      tags: tagAssignment ? [] : leaf.multiOption('tag'),
      untagged: leaf.flag('untagged'),
      favorite: leaf.flag('favorite'),
      sourcePrefix: leaf.option('source'),
      activeFor: leaf.option('active-for'),
      projectPath: activation ? null : projectPath,
      hasUpdate: leaf.flag('has-update'),
      all: leaf.flag('all'),
    );
    if (selection.isEmpty && command != 'source relink') {
      throw const FormatException();
    }
    if (!selection.isEmpty) request['selection'] = selection.toJson();
    if (command == 'source relink') {
      if (!leaf.flag('from-skills-lock')) throw const FormatException();
      request['fromSkillsLock'] = true;
    }
    if (command == 'source replace') {
      final to = leaf.option('to');
      final ref = leaf.option('ref');
      final skill = leaf.option('skill');
      if (to == null ||
          to.trim().isEmpty ||
          ref != null && ref.trim().isEmpty ||
          skill != null &&
              (skill.trim().isEmpty || selection.refs.toSet().length > 1)) {
        throw const FormatException();
      }
      request['to'] = sourceArgument(to);
      if (ref != null) request['ref'] = ref;
      if (skill != null) request['skill'] = skill;
    }
    if (activation) {
      final agents = leaf.multiOption('agent');
      if (agents.isEmpty) throw const FormatException();
      request['agents'] = agents;
      if (projectPath != null) request['projectPath'] = projectPath;
    }
    if (command == 'show' && leaf.option('document') != null) {
      request['document'] = leaf.option('document');
    }
    if (command == 'update') request['check'] = leaf.flag('check');
    if (command == 'favorite') request['favorite'] = !leaf.flag('off');
    if (command == 'note') {
      final note = leaf.option('set');
      if ((note != null) == leaf.flag('clear')) throw const FormatException();
      request['note'] = note == null ? {'clear': true} : {'set': note};
    }
    if (tagAssignment) {
      final tags = leaf.multiOption('tag');
      if (tags.isEmpty) throw const FormatException();
      request['tags'] = tags;
    }
  } else if (leaf.rest.isNotEmpty) {
    throw const FormatException();
  }
  if (write) {
    request['dryRun'] = leaf.flag('dry-run');
    if (!destructive ||
        command == 'source replace' ||
        command == 'source relink') {
      request['keepGoing'] = leaf.flag('keep-going');
    }
    request['wait'] = int.parse(
      levels
          .lastWhere((r) => r.wasParsed('wait'), orElse: () => parsed)
          .option('wait')!,
    );
  }
  if (destructive || command == 'approvals wait') {
    final seconds = int.tryParse(leaf.option('approval-timeout') ?? '90');
    if (seconds == null || seconds < 0 || seconds > 600) {
      throw const FormatException();
    }
    request['approvalTimeout'] = seconds;
  }
  return SkilldeckCommandLine(
    command: command,
    json: json,
    requestArguments: request,
    noLaunch: levels.any((r) => !r.flag('launch')),
  );
}

const _maxToolInputBytes = 16 * 1024;
final _gatewayToolName = RegExp(r'^[a-z0-9_]{1,64}$');

List<int> _readToolInput(String path) {
  try {
    final file = File(path);
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
      throw const FormatException();
    }
    final handle = file.openSync();
    try {
      return handle.readSync(_maxToolInputBytes + 1);
    } finally {
      handle.closeSync();
    }
  } on FileSystemException {
    throw const FormatException();
  }
}

final class InvalidResourceValue implements Exception {
  const InvalidResourceValue();
}

Map<String, Object?> _resourceArguments(ArgResults leaf, p.Context paths) {
  String absolute(String path) {
    if (path.trim().isEmpty) throw const FormatException();
    return paths.normalize(paths.absolute(path));
  }

  switch (leaf.name) {
    case 'list':
      final kind = leaf.option('kind');
      if (leaf.rest.isNotEmpty ||
          (kind != null && !resourceKinds.contains(kind))) {
        throw const FormatException();
      }
      return {'kind': ?kind, 'tags': leaf.multiOption('tag')};
    case 'get':
      if (leaf.rest.length != 1) throw const FormatException();
      final out = leaf.option('out');
      return {'ref': leaf.rest.single, if (out != null) 'out': absolute(out)};
    case 'remove':
      if (leaf.rest.length != 1) throw const FormatException();
      final timeout = int.tryParse(leaf.option('approval-timeout') ?? '90');
      if (timeout == null || timeout < 0 || timeout > 600) {
        throw const FormatException();
      }
      return {'resourceId': leaf.rest.single, 'approvalTimeout': timeout};
    case 'add':
      final kind = leaf.option('kind'), name = leaf.option('name');
      if (!resourceKinds.contains(kind) || name == null) {
        throw const FormatException();
      }
      final args = <String, Object?>{
        'kind': kind,
        'name': name,
        'tags': leaf.multiOption('tag'),
        'description': ?leaf.option('description'),
      };
      final family = leaf.option('family'), style = leaf.option('style');
      if (kind == 'font') {
        if (family == null ||
            family.trim().isEmpty ||
            style == null ||
            style.trim().isEmpty) {
          throw const FormatException();
        }
        args.addAll({'family': family, 'style': style});
      } else if (family != null || style != null) {
        throw const FormatException();
      }
      final hex = leaf.option('hex'), role = leaf.option('role');
      final text = leaf.option('text'), file = leaf.option('text-file');
      if (kind != 'color' && (hex != null || role != null) ||
          kind != 'text' && (text != null || file != null)) {
        throw const FormatException();
      }
      if (kind == 'color') {
        if (leaf.rest.isNotEmpty || hex == null) throw const FormatException();
        args.addAll({'hex': hex, 'role': ?role});
      } else if (kind == 'text') {
        if (leaf.rest.isNotEmpty || (text == null) == (file == null)) {
          throw const FormatException();
        }
        final String value;
        if (text != null) {
          value = text;
        } else {
          try {
            final path = absolute(file!);
            if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
              throw const InvalidResourceValue();
            }
            final handle = File(path).openSync();
            try {
              final bytes = handle.readSync(16 * 1024 + 1);
              if (bytes.length > 16 * 1024) throw const InvalidResourceValue();
              value = utf8.decode(bytes);
            } finally {
              handle.closeSync();
            }
          } on FileSystemException {
            throw const InvalidResourceValue();
          } on FormatException {
            throw const InvalidResourceValue();
          }
        }
        if (utf8.encode(value).length > 16 * 1024) {
          throw const InvalidResourceValue();
        }
        args['text'] = value;
      } else {
        if (leaf.rest.length != 1) throw const FormatException();
        args['path'] = absolute(leaf.rest.single);
      }
      return args;
    default:
      throw const FormatException();
  }
}
