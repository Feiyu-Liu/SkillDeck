import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_resources/skills_resources.dart';

import '../../resources/data/resource_repository.dart';
import 'command_host_dispatcher.dart';
import 'command_approval.dart';
import 'command_approval_registry.dart';

final class ResourceExportCache {
  ResourceExportCache(this.directory);
  final Future<Directory> Function() directory;

  Future<Directory> _root() async {
    final root = Directory(
      p.join((await directory()).path, 'resource-exports'),
    );
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await root.create(recursive: true);
    }
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException();
    }
    return root;
  }

  Future<Directory> create() async => (await _root()).createTemp('export-');

  Future<void> sweep() async {
    try {
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      await for (final entry in (await _root()).list(followLinks: false)) {
        if (entry is Directory &&
            RegExp(r'^export-[a-zA-Z0-9]+$').hasMatch(p.basename(entry.path)) &&
            (await entry.stat()).modified.isBefore(cutoff)) {
          await entry.delete(recursive: true);
        }
      }
    } on Exception {
      // The next sweep can retry a busy cache.
    }
  }
}

Map<String, Object?> _summary(Resource resource) => {
  'id': resource.id,
  'kind': resource.kind.name,
  'name': resource.name,
  'tags': resource.tags,
  'description': resource.description,
  'updatedAt': resource.updatedAt.toIso8601String(),
};

CommandResult resourceFailure(String command, ResourceFailureCode code) {
  final key = switch (code) {
    ResourceFailureCode.ioFailure => 'resourceUnavailable',
    ResourceFailureCode.notFound => 'resourceNotFound',
    _ => code.name,
  };
  return CommandResult.failure(command, key, resourceFailureMessages[key]!);
}

Map<String, CommandHostHandler> resourceCommandHandlers({
  required Future<ResourceRepository?> Function() repository,
  required ResourceExportCache cache,
  required CommandApprovalRegistry approvals,
}) {
  Future<CommandResult> handle(CommandRequest request) async {
    final command = request.command;
    CommandResult fail(ResourceFailureCode code) =>
        resourceFailure(command, code);
    CommandResult ok(Map<String, Object?> data) =>
        CommandResult(ok: true, command: command, data: data);
    final args = request.arguments;
    final repo = await repository();
    if (repo == null) return fail(ResourceFailureCode.ioFailure);
    final rawKind = args['kind'];
    final kind = ResourceKind.values.asNameMap()[rawKind];
    if (rawKind != null && kind == null) {
      return fail(ResourceFailureCode.invalidValue);
    }
    final rawTags = args['tags'] ?? const <String>[];
    if (rawTags is! List || rawTags.any((tag) => tag is! String)) {
      return fail(ResourceFailureCode.invalidTags);
    }
    final tags = rawTags.cast<String>();
    switch (command) {
      case 'resource.list':
        if (!args.keys.every(const {'kind', 'tags'}.contains)) {
          return fail(ResourceFailureCode.invalidValue);
        }
        return switch (await repo.list(kind: kind, tags: tags)) {
          ResourceSuccess(:final value) => ok({
            'resources': value.map(_summary).toList(),
          }),
          ResourceFailure(:final code) => fail(code),
        };
      case 'resource.get':
        final reference = args['ref'];
        final out = args['out'];
        final idOnly = args['idOnly'] ?? false;
        if (!args.keys.every(const {'ref', 'out', 'idOnly'}.contains) ||
            reference is! String ||
            idOnly is! bool ||
            out != null && (out is! String || !p.isAbsolute(out))) {
          return fail(ResourceFailureCode.invalidValue);
        }
        var found = await repo.get(reference);
        if (!idOnly &&
            found is ResourceFailure<Resource> &&
            found.code == ResourceFailureCode.notFound) {
          switch (await repo.findByName(reference)) {
            case ResourceFailure(:final code):
              return fail(code);
            case ResourceSuccess(:final value):
              if (value.isEmpty) return fail(ResourceFailureCode.notFound);
              if (value.length > 1) {
                return CommandResult(
                  ok: false,
                  command: command,
                  error: CommandError(
                    code: 'ambiguousResource',
                    message: resourceFailureMessages['ambiguousResource']!,
                    details: {
                      'matches': [
                        for (final r in value)
                          {'id': r.id, 'kind': r.kind.name, 'name': r.name},
                      ],
                    },
                  ),
                );
              }
              found = ResourceSuccess(value.single);
          }
        }
        if (found case ResourceFailure(:final code)) return fail(code);
        final r = (found as ResourceSuccess<Resource>).value;
        final data = _summary(r);
        switch (r.value) {
          case ResourceColor(:final hex, :final role):
            return ok({
              ...data,
              'value': {'hex': hex, 'role': ?role},
            });
          case ResourceText(:final text):
            return ok({
              ...data,
              'value': {'text': text},
            });
          case ResourceFileValue(
            :final contentType,
            :final size,
            :final family,
            :final style,
          ):
            try {
              final dir = out == null
                  ? await cache.create()
                  : await Directory(out as String).create(recursive: true);
              final exported = await repo.export(r.id, dir);
              if (exported case ResourceFailure(:final code)) {
                if (out == null) await dir.delete();
                return fail(code);
              }
              return ok({
                ...data,
                'path': (exported as ResourceSuccess<String>).value,
                'contentType': contentType,
                'size': size,
                'family': ?family,
                'style': ?style,
              });
            } on FileSystemException {
              return fail(ResourceFailureCode.ioFailure);
            }
        }
      case 'resource.remove':
        final id = args['resourceId'];
        final timeout = args['approvalTimeout'] ?? 90;
        if (id is! String ||
            timeout is! int ||
            timeout < 0 ||
            timeout > 600 ||
            !args.keys.every(
              const {'resourceId', 'approvalTimeout'}.contains,
            )) {
          return fail(ResourceFailureCode.invalidValue);
        }
        return switch (await repo.get(id)) {
          ResourceFailure(:final code) => fail(code),
          ResourceSuccess(:final value) => await approvals.request(
            command: command,
            subject: CommandApprovalRemoveResource(
              id,
              value.kind.name,
              value.name,
              value.version,
            ),
            items: const [],
            timeout: Duration(seconds: timeout),
          ),
        };
      case 'resource.add':
        final name = args['name'], description = args['description'];
        if (kind == null) return fail(ResourceFailureCode.invalidValue);
        if (name is! String) return fail(ResourceFailureCode.invalidName);
        if (description != null && description is! String) {
          return fail(ResourceFailureCode.invalidValue);
        }
        final allowed = {'kind', 'name', 'description', 'tags'};
        final ResourceResult<Resource> added;
        switch (kind) {
          case ResourceKind.color:
            allowed.addAll(['hex', 'role']);
            final hex = args['hex'], role = args['role'];
            if (hex is! String ||
                role != null && role is! String ||
                !args.keys.every(allowed.contains)) {
              return fail(ResourceFailureCode.invalidValue);
            }
            added = await repo.addColor(
              name: name,
              description: description as String?,
              tags: tags,
              value: ResourceColor(hex, role: role as String?),
            );
          case ResourceKind.text:
            allowed.add('text');
            final text = args['text'];
            if (text is! String || !args.keys.every(allowed.contains)) {
              return fail(ResourceFailureCode.invalidValue);
            }
            added = await repo.addText(
              name: name,
              description: description as String?,
              tags: tags,
              value: ResourceText(text),
            );
          default:
            allowed.add('path');
            final family = args['family'], style = args['style'];
            if (kind == ResourceKind.font) {
              allowed.addAll(['family', 'style']);
              if (family is! String ||
                  family.trim().isEmpty ||
                  style is! String ||
                  style.trim().isEmpty) {
                return fail(ResourceFailureCode.invalidValue);
              }
            }
            final path = args['path'];
            if (path is! String ||
                !p.isAbsolute(path) ||
                !args.keys.every(allowed.contains) ||
                await FileSystemEntity.type(path, followLinks: false) !=
                    FileSystemEntityType.file) {
              return fail(ResourceFailureCode.invalidValue);
            }
            added = await repo.addFile(
              kind: kind,
              name: name,
              description: description as String?,
              tags: tags,
              file: ResourceFileInput(
                File(path),
                family: family as String?,
                style: style as String?,
              ),
            );
        }
        return switch (added) {
          ResourceSuccess(:final value) => ok(_summary(value)),
          ResourceFailure(:final code) => fail(code),
        };
      default:
        return fail(ResourceFailureCode.invalidValue);
    }
  }

  return {
    for (final command in [
      'resource.list',
      'resource.get',
      'resource.add',
      'resource.remove',
    ])
      command: handle,
  };
}
