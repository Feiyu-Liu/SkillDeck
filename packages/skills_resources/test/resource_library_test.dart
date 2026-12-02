import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:skills_resources/skills_resources.dart';
import 'package:skills_resources/src/resource_file_store.dart';
import 'package:test/test.dart';

T success<T>(ResourceResult<T> result) => (result as ResourceSuccess<T>).value;

Matcher failsWith(ResourceFailureCode code) => isA<ResourceFailure<Object?>>()
    .having((result) => result.code, 'code', code);

const _png = [137, 80, 78, 71, 13, 10, 26, 10, 0];

void main() {
  late Directory temp;
  late Directory root;
  late ResourceLibrary library;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('skilldeck-resource-');
    root = Directory(p.join(temp.path, 'Resources'));
    library = success(await ResourceLibrary.open(root, maxFileBytes: 4096));
  });

  tearDown(() async {
    await library.close();
    await temp.delete(recursive: true);
  });

  File write(String name, List<int> bytes) =>
      File(p.join(temp.path, name))..writeAsBytesSync(bytes);

  Future<ResourceResult<Resource>> addFile(
    File source,
    ResourceKind kind, {
    String? family,
    String? style,
  }) => library.addFile(
    kind: kind,
    name: p.basename(source.path),
    file: ResourceFileInput(source, family: family, style: style),
  );

  Future<Resource> addText([
    String name = 'Company',
    String text = 'Snippet',
  ]) async =>
      success(await library.addText(name: name, value: ResourceText(text)));

  List<String> files([String folder = 'files']) =>
      Directory(p.join(root.path, folder))
          .listSync(followLinks: false)
          .map((entry) => p.basename(entry.path))
          .toList();

  Future<void> reopen() async {
    await library.close();
    library = success(await ResourceLibrary.open(root, maxFileBytes: 4096));
  }

  test(
    'adds, lists, filters, matches duplicate names, and reads by id',
    () async {
      final older = success(
        await library.addText(
          name: '  AbC公司  ',
          description: 'A plain description',
          tags: ['Brand', 'Memo'],
          value: const ResourceText('说明'),
        ),
      );
      final newer = success(
        await library.addColor(
          name: 'ABC公司',
          tags: ['brand'],
          value: const ResourceColor('#Fa1000cc', role: 'primary'),
        ),
      );

      expect(older.id, matches(r'^[A-Za-z0-9_-]{1,64}$'));
      expect(older.name, 'AbC公司');
      expect(older.version, 1);
      expect(older.updatedAt.isUtc, isTrue);
      expect(
        (success(await library.get(newer.id)).value as ResourceColor).role,
        'primary',
      );
      expect(success(await library.list()).map((r) => r.id), [
        newer.id,
        older.id,
      ]);
      expect(
        success(await library.list(tags: ['BRAND', 'memo'])).single.id,
        older.id,
      );
      expect(
        success(await library.list(kind: ResourceKind.color, tags: ['brand']))
            .single
            .id,
        newer.id,
      );
      expect(success(await library.findByName('  aBc公司 ')).map((r) => r.id), [
        newer.id,
        older.id,
      ]);
      expect(success(await library.findByName('missing')), isEmpty);
    },
  );

  test(
    'updates fields and value, clears description, and removes a Resource',
    () async {
      final before = success(
        await library.addText(
          name: 'Signature',
          description: 'original',
          tags: ['old'],
          value: const ResourceText('v1'),
        ),
      );
      final after = success(
        await library.update(
          before.id,
          name: '  New name  ',
          description: null,
          tags: ['fresh'],
          value: const ResourceText('v2'),
        ),
      );
      expect(after.id, before.id);
      expect(after.version, 2);
      expect(after.updatedAt.isBefore(before.updatedAt), isFalse);
      expect(after.kind, ResourceKind.text);
      expect(after.name, 'New name');
      expect(after.description, isNull);
      expect(after.tags, ['fresh']);
      expect((after.value as ResourceText).text, 'v2');

      expect(
        await library.update(before.id, value: const ResourceColor('#112233')),
        failsWith(ResourceFailureCode.invalidValue),
      );
      expect(success(await library.get(before.id)).version, 2);
      expect(await library.remove(before.id), isA<ResourceSuccess<void>>());
      expect(
        await library.get(before.id),
        failsWith(ResourceFailureCode.notFound),
      );
      expect(
        await library.remove(before.id),
        failsWith(ResourceFailureCode.notFound),
      );
      expect(
        await library.update(before.id, name: 'missing'),
        failsWith(ResourceFailureCode.notFound),
      );
      expect(
        await library.export(before.id, temp),
        failsWith(ResourceFailureCode.notFound),
      );
      expect(success(await library.list()), isEmpty);
      await reopen();
      expect(
        await library.get(before.id),
        failsWith(ResourceFailureCode.notFound),
      );
    },
  );

  test('measures names, descriptions and tags in Unicode scalars', () async {
    const glyph = '😀';
    final valid = success(
      await library.addText(
        name: glyph * 80,
        description: glyph * 500,
        tags: [glyph * 32, ...List.generate(15, (index) => 'tag-$index')],
        value: const ResourceText(''),
      ),
    );
    expect(valid.name.runes.length, 80);
    expect(valid.tags.length, 16);
    for (final name in ['   ', glyph * 81]) {
      expect(
        await library.addText(name: name, value: const ResourceText('')),
        failsWith(ResourceFailureCode.invalidName),
      );
    }
    expect(
      await library.update(valid.id, description: glyph * 501),
      failsWith(ResourceFailureCode.invalidValue),
    );
    for (final tags in [
      [''],
      ['Case', 'CASE'],
      [glyph * 33],
      List.generate(17, (index) => '$index'),
    ]) {
      expect(
        await library.update(valid.id, tags: tags),
        failsWith(ResourceFailureCode.invalidTags),
      );
    }
  });

  test('validates color syntax and text UTF-8 byte limits', () async {
    for (final hex in [
      'ffffff',
      '#12345',
      '#1234567',
      '#12345z',
      '#123456\n',
    ]) {
      expect(
        await library.addColor(name: 'Color', value: ResourceColor(hex)),
        failsWith(ResourceFailureCode.invalidValue),
      );
    }
    expect(
      await library.addColor(
        name: 'Color',
        value: const ResourceColor('#FFFFFF'),
      ),
      isA<ResourceSuccess<Resource>>(),
    );
    final atLimit = '😀' * 4096;
    expect(
      await library.addText(name: 'Text', value: ResourceText(atLimit)),
      isA<ResourceSuccess<Resource>>(),
    );
    expect(
      await library.addText(name: 'Text', value: ResourceText('${atLimit}x')),
      failsWith(ResourceFailureCode.invalidValue),
    );
  });

  test(
    'checks signatures and rejects a renamed PNG and SVG outside logos',
    () async {
      final renamed = write('fake.pdf', _png);
      expect(
        await addFile(renamed, ResourceKind.document),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      expect(
        await addFile(renamed, ResourceKind.image),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      final svg = write(
        'fixture.svg',
        utf8.encode(
          '<?xml version="1.0"?>\n<!-- export --><svg xmlns="http://www.w3.org/2000/svg"/>',
        ),
      );
      expect(
        await addFile(svg, ResourceKind.image),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      expect(
        (success(await addFile(svg, ResourceKind.logo)).value
                as ResourceFileValue)
            .contentType,
        'image/svg+xml',
      );
      final binary = write('binary.txt', [0, 6, 255]);
      expect(
        await addFile(binary, ResourceKind.document),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      final bogusJson = write('bad.json', utf8.encode('{broken'));
      expect(
        await addFile(bogusJson, ResourceKind.document),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      expect(files('staging'), isEmpty);
      expect(files(), hasLength(1));
    },
  );

  final cases = <(ResourceKind, String, List<int>, String)>[
    (ResourceKind.image, 'test.png', _png, 'image/png'),
    (ResourceKind.logo, 'test.jpg', [255, 216, 255, 224], 'image/jpeg'),
    (
      ResourceKind.logo,
      'test.webp',
      [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits],
      'image/webp',
    ),
    (ResourceKind.image, 'test.gif', 'GIF89a'.codeUnits, 'image/gif'),
    (
      ResourceKind.image,
      'test.heic',
      [0, 0, 0, 16, ...'ftypheic'.codeUnits],
      'image/heic',
    ),
    (ResourceKind.font, 'test.ttf', [0, 1, 0, 0], 'font/ttf'),
    (ResourceKind.font, 'test.otf', 'OTTO'.codeUnits, 'font/otf'),
    (ResourceKind.font, 'test.woff', 'wOFF'.codeUnits, 'font/woff'),
    (ResourceKind.font, 'test.woff2', 'wOF2'.codeUnits, 'font/woff2'),
    (
      ResourceKind.document,
      'test.pdf',
      '%PDF-1.7'.codeUnits,
      'application/pdf',
    ),
    (ResourceKind.document, 'test.md', '# Heading'.codeUnits, 'text/markdown'),
    (ResourceKind.document, 'test.txt', utf8.encode('Hello 世界'), 'text/plain'),
    (ResourceKind.document, 'test.csv', 'one,two\na,b\n'.codeUnits, 'text/csv'),
    (
      ResourceKind.document,
      'test.json',
      '{"text":"yes"}'.codeUnits,
      'application/json',
    ),
    for (final (extension, entry, mime) in [
      ('docx', 'word/document.xml', 'wordprocessingml.document'),
      ('pptx', 'ppt/presentation.xml', 'presentationml.presentation'),
      ('xlsx', 'xl/workbook.xml', 'spreadsheetml.sheet'),
    ])
      (
        ResourceKind.document,
        'test.$extension',
        ZipEncoder().encode(
          Archive()
            ..addFile(ArchiveFile.string('[Content_Types].xml', '<Types />'))
            ..addFile(ArchiveFile.string(entry, '<root />')),
        ),
        'application/vnd.openxmlformats-officedocument.$mime',
      ),
  ];
  for (final (kind, name, bytes, type) in cases) {
    test('detects $name as $type', () async {
      final font = kind == ResourceKind.font;
      final resource = success(
        await addFile(
          write(name, bytes),
          kind,
          family: font ? 'Example' : null,
          style: font ? 'Bold Italic' : null,
        ),
      );
      final value = resource.value as ResourceFileValue;
      expect(value.contentType, type);
      expect(value.fileName, name);
      expect(value.size, bytes.length);
      expect(value.sha256, matches(r'^[a-f0-9]{64}$'));
      if (font) {
        expect(value.family, 'Example');
        expect(value.style, 'Bold Italic');
      }
    });
  }

  test(
    'file validation returns size, missing-source and kind errors',
    () async {
      final tooBig = write('large.png', [
        ..._png,
        ...List.filled(4096 - _png.length + 1, 0),
      ]);
      expect(
        await addFile(tooBig, ResourceKind.image),
        failsWith(ResourceFailureCode.fileTooLarge),
      );
      expect(
        await addFile(
          File(p.join(temp.path, 'missing.png')),
          ResourceKind.image,
        ),
        failsWith(ResourceFailureCode.ioFailure),
      );
      expect(
        await addFile(write('font.ttf', [0, 1, 0, 0]), ResourceKind.font),
        failsWith(ResourceFailureCode.invalidValue),
      );
      expect(
        await addFile(tooBig, ResourceKind.color),
        failsWith(ResourceFailureCode.invalidValue),
      );
      expect(
        await addFile(
          write('exact.png', [..._png, ...List.filled(4096 - _png.length, 0)]),
          ResourceKind.image,
        ),
        isA<ResourceSuccess<Resource>>(),
      );
      expect(files('staging'), isEmpty);
      expect(ResourceLibrary.defaultMaxFileBytes, 50 * 1024 * 1024);
    },
  );

  test(
    'deduplicates file bytes, retains original names, and sweeps tombstones',
    () async {
      final first = success(
        await addFile(write('first.png', _png), ResourceKind.image),
      );
      final second = success(
        await addFile(write('second.png', _png), ResourceKind.logo),
      );
      expect(
        (first.value as ResourceFileValue).sha256,
        (second.value as ResourceFileValue).sha256,
      );
      expect((second.value as ResourceFileValue).fileName, 'second.png');
      expect(files(), hasLength(1));
      await library.remove(first.id);
      await reopen();
      expect(files(), hasLength(1));
      expect(success(await library.list()).single.id, second.id);
      await library.remove(second.id);
      await reopen();
      expect(files(), isEmpty);
      expect(success(await library.list()), isEmpty);
    },
  );

  test(
    'file update commits the new value, and a bad replacement keeps it',
    () async {
      final before = success(
        await addFile(write('first.png', _png), ResourceKind.image),
      );
      final replacement = write('new.png', [..._png, 42]);
      final next = success(
        await library.update(before.id, value: ResourceFileInput(replacement)),
      );
      final nextFile = next.value as ResourceFileValue;
      expect(next.id, before.id);
      expect(next.kind, before.kind);
      expect(next.version, 2);
      expect(
        nextFile.sha256,
        isNot((before.value as ResourceFileValue).sha256),
      );
      expect(
        await library.update(
          before.id,
          value: ResourceFileInput(write('bad.pdf', _png)),
        ),
        failsWith(ResourceFailureCode.unsupportedFileType),
      );
      await reopen();
      expect(files(), [nextFile.sha256]);
      expect(
        (success(await library.get(next.id)).value as ResourceFileValue)
            .fileName,
        'new.png',
      );
    },
  );

  test('exports without overwriting and rejects exporting a scalar', () async {
    final input = write('logo.png', _png);
    final image = success(await addFile(input, ResourceKind.logo));
    final scalar = await addText();
    final directory = Directory(p.join(temp.path, 'out'))..createSync();
    final outside = write('outside.png', [18]);
    final existing = File(p.join(directory.path, 'logo.png'))
      ..writeAsBytesSync([1, 2]);
    final occupied = Directory(p.join(directory.path, 'logo-1.png'))
      ..createSync();
    if (!Platform.isWindows) {
      Link(p.join(directory.path, 'logo-2.png')).createSync(outside.path);
    }

    final path = success(await library.export(image.id, directory));
    expect(p.basename(path), Platform.isWindows ? 'logo-2.png' : 'logo-3.png');
    expect(File(path).readAsBytesSync(), _png);
    expect(existing.readAsBytesSync(), [1, 2]);
    expect(occupied.existsSync(), isTrue);
    expect(outside.readAsBytesSync(), [18]);
    expect(input.readAsBytesSync(), _png);
    expect(
      await library.export(scalar.id, directory),
      failsWith(ResourceFailureCode.invalidValue),
    );
    expect(
      await library.export(image.id, root),
      failsWith(ResourceFailureCode.ioFailure),
    );
    expect(
      await library.export(image.id, Directory(p.join(temp.path, 'absent'))),
      failsWith(ResourceFailureCode.ioFailure),
    );
  });

  test('watch emits committed states for add, update, and remove', () async {
    final states = StreamIterator(library.watch());
    addTearDown(states.cancel);
    expect(await states.moveNext(), isTrue);
    expect(success(states.current), isEmpty);
    final created = await addText();
    expect(await states.moveNext(), isTrue);
    expect(success(states.current).single.version, 1);
    expect(
      await library.update(created.id, name: 'New'),
      isA<ResourceSuccess<Resource>>(),
    );
    expect(await states.moveNext(), isTrue);
    expect(success(states.current).single.name, 'New');
    await library.remove(created.id);
    expect(await states.moveNext(), isTrue);
    expect(success(states.current), isEmpty);
    await states.cancel();
  });

  test('a concurrent open and import agree on referenced files', () async {
    final source = write('current.png', _png);
    final (added, opened) = await (
      addFile(source, ResourceKind.image),
      ResourceLibrary.open(root),
    ).wait;
    final sibling = success(opened);
    addTearDown(sibling.close);
    final resource = success(added);
    expect(success(await sibling.get(resource.id)).id, resource.id);
    expect(files(), [(resource.value as ResourceFileValue).sha256]);
  });

  test('returns a typed IO failure when SQLite cannot open', () async {
    final broken = Directory(p.join(temp.path, 'broken'))..createSync();
    File(p.join(broken.path, 'resources.sqlite'))
        .writeAsStringSync('invalid database bytes' * 100);
    expect(
      await ResourceLibrary.open(broken),
      failsWith(ResourceFailureCode.ioFailure),
    );
  });

  test(
    'launch sweep leaves a link target outside the Library untouched',
    () async {
      final outside = write('outside.txt', 'private'.codeUnits);
      Link(p.join(root.path, 'staging', 'orphan')).createSync(outside.path);
      Link(p.join(root.path, 'files', 'orphan')).createSync(outside.path);
      await reopen();
      expect(outside.readAsStringSync(), 'private');
      expect(files(), isEmpty);
      expect(files('staging'), isEmpty);
    },
    skip: Platform.isWindows,
  );

  test('rejects a linked store without sweeping its target', () async {
    await library.close();
    final outside = Directory(p.join(temp.path, 'outside'))..createSync();
    final private = File(p.join(outside.path, 'private.txt'))
      ..writeAsStringSync('keep');
    Directory(p.join(root.path, 'files')).deleteSync();
    Link(p.join(root.path, 'files')).createSync(outside.path);
    expect(
      await ResourceLibrary.open(root),
      failsWith(ResourceFailureCode.ioFailure),
    );
    expect(private.readAsStringSync(), 'keep');
  }, skip: Platform.isWindows);

  for (final point in FileCommitPoint.values) {
    test('recovers after a process dies at ${point.name}', () async {
      final original = success(
        await addFile(write('original.png', _png), ResourceKind.image),
      );
      final source = write('new.png', [..._png, 13]);
      final process = await Process.start(
        Platform.resolvedExecutable,
        [
          'run',
          'test/support/crash_import.dart',
          root.path,
          source.path,
          point.name,
        ],
        environment: {'PUB_HOSTED_URL': 'https://pub.dev'},
      );
      // Drain both pipes before waiting for the exit status.
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.transform(utf8.decoder).join();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
      expect(exitCode, 91, reason: '${await stdout}\n${await stderr}');
      if (point == FileCommitPoint.copied) {
        expect(files('staging'), hasLength(1));
      } else {
        expect(files(), hasLength(2));
      }

      await reopen();
      expect(success(await library.list()).single.id, original.id);
      expect(files(), [(original.value as ResourceFileValue).sha256]);
      expect(files('staging'), isEmpty);
      expect(source.readAsBytesSync(), [..._png, 13]);
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}
