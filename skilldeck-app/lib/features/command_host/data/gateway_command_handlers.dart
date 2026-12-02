import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_cloud/skills_cloud.dart';

import 'command_cancellation.dart';
import 'command_host_dispatcher.dart';

Map<String, CommandHostHandler> gatewayCommandHandlers(
  Future<GatewayApi?> Function() gateway,
) {
  Future<CommandResult> handle(CommandRequest request) async {
    GatewayFailure<Object> invalid() =>
        const GatewayFailure(GatewayError.invalidInput);
    final api = await gateway();
    if (api == null) {
      return CommandResult.failure(
        request.command,
        'signInRequired',
        gatewayFailureMessages['signInRequired']!,
      );
    }
    final args = request.arguments;
    final GatewayResult<Object?> response;
    switch (request.command) {
      case 'tool.list':
        response = args.isEmpty ? await api.listTools() : invalid();
      case 'tool.quote':
      case 'tool.call':
        final name = args['name'];
        final input = args['input'];
        if (name is! String || input is! Map<String, Object?>) {
          response = invalid();
        } else if (request.command == 'tool.quote') {
          response = args.length == 2
              ? await api.quote(name, input)
              : invalid();
        } else if (args.keys.every(const {'name', 'input', 'files'}.contains)) {
          response = await _call(api, name, input, args['files']);
        } else {
          response = invalid();
        }
      case 'tool.job':
        final id = args['jobId'];
        final out = args['out'];
        if (id is! String ||
            (out != null && (out is! String || !p.isAbsolute(out))) ||
            !args.keys.every(const {'jobId', 'out'}.contains)) {
          response = invalid();
        } else {
          response = await _job(api, id, out as String?);
        }
      default:
        response = invalid();
    }

    return switch (response) {
      GatewayFailure(:final code) => CommandResult.failure(
        request.command,
        gatewayFailureMessages.containsKey(code.name)
            ? code.name
            : 'gatewayUnavailable',
        gatewayFailureMessages[code.name] ??
            gatewayFailureMessages['gatewayUnavailable']!,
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
          GatewayInstant() => {
            'result': value.result,
            'credits': value.credits,
          },
          GatewaySubmission() => {
            'jobId': value.jobId,
            'status': value.status,
            'credits': value.credits,
          },
          Map<String, Object?>() => value,
          _ => throw StateError('Unexpected gateway result'),
        },
      ),
    };
  }

  return {
    for (final command in ['tool.list', 'tool.quote', 'tool.call', 'tool.job'])
      command: handle,
  };
}

Future<GatewayResult<GatewayCall>> _call(
  GatewayApi api,
  String name,
  Map<String, Object?> input,
  Object? files,
) async {
  if (!GatewayApi.isValidToolName(name)) {
    return const GatewayFailure(GatewayError.toolNotFound);
  }
  if (files == null) return api.call(name, input);
  const invalid = GatewayFailure<GatewayCall>(GatewayError.invalidInput);
  if (files is! Map<String, Object?>) return invalid;
  if (utf8.encode(jsonEncode(input)).length > GatewayApi.maxInputBytes) {
    return invalid;
  }

  final uploads = <String, ({File file, String type, int size})>{};
  try {
    for (final entry in files.entries) {
      final path = entry.value;
      if (entry.key.isEmpty || path is! String || !p.isAbsolute(path)) {
        return invalid;
      }
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.file) return invalid;
      final file = File(path);
      final size = await file.length();
      if (size <= 0 || size > GatewayApi.maxUploadBytes) return invalid;

      final source = await file.open();
      final String? mime;
      try {
        mime = _uploadMime(await source.read(16));
      } finally {
        await source.close();
      }
      if (mime == null) return invalid;
      uploads[entry.key] = (file: file, type: mime, size: size);
    }
  } on FileSystemException {
    return invalid;
  }
  // Upload IDs all have the same size. Refuse over-limit input before uploading.
  final merged = {
    ...input,
    for (final field in uploads.keys) field: 'upload_${'0' * 36}',
  };
  if (utf8.encode(jsonEncode(merged)).length > GatewayApi.maxInputBytes) {
    return invalid;
  }
  for (final entry in uploads.entries) {
    if (CommandCancellation.current?.isCancelled ?? false) return invalid;
    final spec = entry.value;
    switch (await api.upload(spec.file, spec.type, spec.size)) {
      case GatewaySuccess(:final value):
        merged[entry.key] = value;
      case GatewayFailure(:final code):
        return GatewayFailure(code);
    }
  }
  if (CommandCancellation.current?.isCancelled ?? false) return invalid;
  return api.call(name, merged);
}

String? _uploadMime(List<int> bytes) {
  bool matches(List<int> signature, [int start = 0]) =>
      bytes.length >= start + signature.length &&
      Iterable<int>.generate(signature.length)
          .every((i) => bytes[start + i] == signature[i]);
  if (matches(const [137, 80, 78, 71, 13, 10, 26, 10])) return 'image/png';
  if (matches(const [255, 216, 255])) return 'image/jpeg';
  if (matches('RIFF'.codeUnits) && matches('WEBP'.codeUnits, 8)) {
    return 'image/webp';
  }
  if (matches('ftyp'.codeUnits, 4)) {
    final brand = bytes.length >= 12
        ? String.fromCharCodes(bytes.skip(8).take(4))
        : '';
    if (const {
      'isom',
      'iso2',
      'mp41',
      'mp42',
      'avc1',
      'dash',
      'M4V ',
    }.contains(brand)) {
      return 'video/mp4';
    }
  }
  return null;
}

const _extensions = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/webp': 'webp',
  'video/mp4': 'mp4',
  'audio/mpeg': 'mp3',
  'audio/mp3': 'mp3',
  'audio/wav': 'wav',
  'audio/x-wav': 'wav',
};

Future<GatewayResult<Map<String, Object?>>> _job(
  GatewayApi api,
  String id,
  String? out,
) async {
  final reply = await api.readJob(id);
  if (reply is GatewayFailure<GatewayJob>) return GatewayFailure(reply.code);
  final job = (reply as GatewaySuccess<GatewayJob>).value;
  final paths = <String>[];
  if (out != null && job.files.isNotEmpty) {
    try {
      final directory = await Directory(out).create(recursive: true);
      for (final (index, file) in job.files.indexed) {
        if (CommandCancellation.current?.isCancelled ?? false) {
          throw const FileSystemException();
        }
        final path = await _reserve(
          directory.path,
          '${job.jobId}-${index + 1}',
          _extensions[file.contentType]!,
        );
        paths.add(path.path);
        final handle = await path.open(mode: FileMode.writeOnly);
        try {
          final saved = await api.downloadOutput(file, handle);
          if (saved is GatewayFailure<void>) throw const FileSystemException();
        } finally {
          await handle.close();
        }
      }
    } on FileSystemException {
      for (final path in paths) {
        try {
          await File(path).delete();
        } on FileSystemException {
          // Keep the failure typed even if the directory became unavailable.
        }
      }
      return const GatewayFailure(GatewayError.unavailable);
    }
  }

  return GatewaySuccess({
    'jobId': job.jobId,
    'tool': job.tool,
    'status': job.status,
    'credits': job.credits,
    'createdAt': job.createdAt,
    'finishedAt': ?job.finishedAt,
    if (job.status == 'succeeded')
      'files': [
        for (final file in job.files)
          {'contentType': file.contentType, 'bytes': file.bytes},
      ],
    if (out != null) 'savedFiles': paths,
  });
}

Future<File> _reserve(String directory, String stem, String extension) async {
  for (var suffix = 0; ; suffix++) {
    final basename = suffix == 0 ? stem : '$stem-$suffix';
    final file = File(p.join(directory, '$basename.$extension'));
    try {
      return await file.create(exclusive: true);
    } on FileSystemException {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        rethrow;
      }
    }
  }
}
