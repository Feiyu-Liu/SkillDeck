import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'resource_file_type.dart';
import 'resource_models.dart';

enum FileCommitPoint { copied, moved, beforeCommit }

final class ResourceRejection implements Exception {
  const ResourceRejection(this.code);
  final ResourceFailureCode code;
}

final class ResourceFileStore {
  ResourceFileStore(this.root, this.maxFileBytes, this.onFileCommit)
    : _files = Directory(p.join(root.path, 'files')),
      _staging = Directory(p.join(root.path, 'staging'));

  final Directory root;
  final Directory _files;
  final Directory _staging;
  final int maxFileBytes;
  final void Function(FileCommitPoint)? onFileCommit;

  Future<void> prepare() async {
    for (final directory in [_files, _staging]) {
      final type = await _type(directory.path);
      if (type == FileSystemEntityType.notFound) {
        await directory.create();
      } else if (type != FileSystemEntityType.directory) {
        throw const ResourceRejection(ResourceFailureCode.ioFailure);
      }
    }
  }

  Future<void> sweep(Set<String> referenced) async {
    await prepare();
    for (final directory in [_staging, _files]) {
      await for (final child in directory.list(followLinks: false)) {
        if (directory == _files &&
            referenced.contains(p.basename(child.path))) {
          continue;
        }
        // These directories contain only library-owned objects. Remove links
        // as links and leave any unexpected directory trees untouched.
        if (child is! Directory) await child.delete();
      }
    }
  }

  Future<ResourceFileValue> import(
    ResourceKind kind,
    ResourceFileInput input,
  ) async {
    if (await FileSystemEntity.type(input.source.path) !=
        FileSystemEntityType.file) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    await prepare();
    final temporary = File(p.join(_staging.path, const Uuid().v4()));
    await temporary.create(exclusive: true);
    try {
      final (digest, size) = await _copyAndHash(input.source, temporary);
      onFileCommit?.call(FileCommitPoint.copied);
      final name = p.basename(input.source.path);
      if (!_safeName(name)) {
        throw const ResourceRejection(ResourceFailureCode.invalidValue);
      }
      final contentType = await detectResourceType(temporary, name, kind);
      if (contentType == null) {
        throw const ResourceRejection(ResourceFailureCode.unsupportedFileType);
      }
      final target = _digestFile(digest);
      final type = await _type(target.path);
      if (type == FileSystemEntityType.notFound) {
        await temporary.rename(target.path);
      } else if (type != FileSystemEntityType.file ||
          await target.length() != size) {
        throw const ResourceRejection(ResourceFailureCode.ioFailure);
      }
      onFileCommit?.call(FileCommitPoint.moved);
      return ResourceFileValue(
        sha256: digest,
        size: size,
        contentType: contentType,
        fileName: name,
        family: input.family,
        style: input.style,
      );
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<File?> verifiedFile(String sha, int size) async {
    if (await _type(_files.path) != FileSystemEntityType.directory) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    final file = _digestFile(sha);
    if (await _type(file.path) != FileSystemEntityType.file ||
        await file.length() != size) {
      return null;
    }
    final digest = await sha256.bind(file.openRead(0, size)).single;
    return digest.toString() == sha ? file : null;
  }

  Future<void> importSynced(ResourceFileValue value, File? downloaded) async {
    if (await verifiedFile(value.sha256, value.size) != null) return;
    await prepare();
    if (downloaded == null) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    final staging = File(p.join(_staging.path, const Uuid().v4()));
    await staging.create(exclusive: true);
    try {
      final (digest, size) = await _copyAndHash(downloaded, staging);
      if (digest != value.sha256 || size != value.size) {
        throw const ResourceRejection(ResourceFailureCode.invalidValue);
      }
      await staging.rename(_digestFile(digest).path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<String> export(ResourceFileValue value, Directory directory) async {
    final source = _digestFile(value.sha256);
    if (await _type(_files.path) != FileSystemEntityType.directory ||
        await _type(source.path) != FileSystemEntityType.file ||
        await source.length() != value.size ||
        !_safeName(value.fileName)) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    final resolved = await directory.resolveSymbolicLinks();
    if (p.equals(root.path, resolved) || p.isWithin(root.path, resolved)) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    final stem = p.basenameWithoutExtension(value.fileName);
    final ext = p.extension(value.fileName);
    for (var i = 0; ; i++) {
      final output = File(
        p.join(resolved, i == 0 ? value.fileName : '$stem-$i$ext'),
      );
      try {
        await output.create(exclusive: true);
      } on FileSystemException {
        if (await _type(output.path) != FileSystemEntityType.notFound) continue;
        rethrow;
      }
      try {
        final sink = output.openWrite();
        try {
          await sink.addStream(source.openRead());
        } finally {
          await sink.close();
        }
        return output.path;
      } on FileSystemException {
        await output.delete();
        rethrow;
      }
    }
  }

  Future<(String, int)> _copyAndHash(File source, File temporary) async {
    late Digest digest;
    final hash = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (digests) => digest = digests.single,
      ),
    );
    final output = await temporary.open(mode: FileMode.writeOnly);
    var size = 0;
    try {
      await for (final bytes in source.openRead()) {
        size += bytes.length;
        if (size > maxFileBytes) {
          throw const ResourceRejection(ResourceFailureCode.fileTooLarge);
        }
        hash.add(bytes);
        await output.writeFrom(bytes);
      }
      await output.flush();
      hash.close();
      return (digest.toString(), size);
    } finally {
      await output.close();
    }
  }

  File _digestFile(String digest) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) || digest.length != 64) {
      throw const ResourceRejection(ResourceFailureCode.ioFailure);
    }
    return File(p.join(_files.path, digest));
  }

  static bool _safeName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !RegExp(r'[/\\\x00]').hasMatch(name);

  static Future<FileSystemEntityType> _type(String path) =>
      FileSystemEntity.type(path, followLinks: false);
}
