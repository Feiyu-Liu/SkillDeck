import 'package:skills_cloud/skills_cloud.dart';
import 'package:test/test.dart';

void main() {
  test('Cloud Release values round-trip and identify their Channel', () {
    final source = PortableSource.cloudRelease(
      origin: 'https://store.example.invalid:8443',
      channelId: 'ch_A1',
      releaseId: 'rel-1',
      slug: 'launch-video',
      displayLabel: 'Video: Launch / 发布',
    );
    final encoded = source.toJson();
    expect(encoded, {
      'version': 1,
      'type': 'cloudRelease',
      'origin': 'https://store.example.invalid:8443',
      'channelId': 'ch_A1',
      'releaseId': 'rel-1',
      'slug': 'launch-video',
      'displayLabel': 'Video: Launch / 发布',
    });
    expect(source.isDeviceBound, isFalse);
    expect(PortableSource.fromJson(encoded), source);
    final next = PortableSource.fromJson({...encoded, 'releaseId': 'rel-2'});
    expect(source.sameSourceAs(next), isTrue);
    expect(next, isNot(source));
    expect(
      source.sameSourceAs(
        PortableSource.fromJson({...encoded, 'channelId': 'ch_A2'}),
      ),
      isFalse,
    );

    for (final origin in [
      'http://localhost:8787',
      'http://127.0.0.1:8787',
      'http://[::1]:8787',
    ]) {
      expect(
        PortableSource.fromJson({...encoded, 'origin': origin})
            .toJson()['origin'],
        origin,
      );
    }
    final invalid = {
      'origin': [
        'http://example.com',
        'http://localhost.evil.com',
        'http://10.0.0.1',
        'https://@host',
        'http://@localhost:8787',
        'https://host/',
        'https://host/path',
        'https://host?',
        'https://host#',
        'https://person@host',
        'https://:password@host',
      ],
      'channelId': ['', '../ch', 'a' * 65, 'a\n'],
      'releaseId': ['', 'a' * 65, 'rel space'],
      'slug': ['ab', 'ABC', '3abcd', 'a.b', 'a' * 65],
      'displayLabel': [' ', 'a' * 257, 'skill\u009f'],
    };
    for (final field in invalid.entries) {
      for (final value in field.value) {
        expect(
          () => PortableSource.fromJson({...encoded, field.key: value}),
          throwsArgumentError,
          reason: field.key,
        );
      }
    }
  });

  test(
    'source identity ignores only labelled device-bound values with IDs',
    () {
      final source = PortableSource.deviceBound(
        originSourceType: 'local',
        originDeviceLabel: 'Mac',
        displayLabel: 'Skill',
        originSourceId: 'a' * 64,
      );
      PortableSource changed(Map<String, Object?> fields) =>
          PortableSource.fromJson({...source.toJson(), ...fields});
      final renamed = changed({
        'originDeviceLabel': 'Renamed Mac',
        'displayLabel': 'Renamed Skill',
      });
      expect(source.sameSourceAs(renamed), isTrue);
      expect(renamed.sameSourceAs(source), isTrue);
      expect(source == renamed, isFalse);
      expect(
        source.sameSourceAs(changed({'originSourceId': 'b' * 64})),
        isFalse,
      );
      expect(
        source.sameSourceAs(changed({'originSourceType': 'adoptedSnapshot'})),
        isFalse,
      );
      final legacy = changed({'originSourceId': null});
      expect(source.sameSourceAs(legacy), isFalse);
      expect(legacy.sameSourceAs(source), isFalse);
      expect(
        legacy.sameSourceAs(PortableSource.fromJson(legacy.toJson())),
        isTrue,
      );
      expect(
        legacy.sameSourceAs(
          PortableSource.fromJson({
            ...legacy.toJson(),
            'displayLabel': 'Other',
          }),
        ),
        isFalse,
      );
      for (final remote in [
        PortableSource.git(locator: 'https://example.com/repo'),
        PortableSource.wellKnown(locator: 'https://example.com/index'),
      ]) {
        expect(source.sameSourceAs(remote), isFalse);
        expect(
          remote.sameSourceAs(PortableSource.fromJson(remote.toJson())),
          isTrue,
        );
        expect(
          remote.sameSourceAs(
            PortableSource.fromJson({
              ...remote.toJson(),
              'locator': 'https://other.example/repo',
            }),
          ),
          isFalse,
        );
      }
    },
  );

  test('Device-Bound labels fit the Workspace Synced Origin domain', () {
    final maxLength = '⭐' * 256;
    final boundary = PortableSource.deviceBound(
      originSourceType: 'local',
      originDeviceLabel: '☀️ Mac',
      displayLabel: maxLength,
    );
    expect(PortableSource.fromJson(boundary.toJson()), boundary);
    for (final label in [
      '$maxLength⭐',
      'control\u007f',
      'control\u009f',
      'control\u001f',
      'root/part',
      r'root\part',
      'C:drive',
    ]) {
      expect(
        () => PortableSource.fromJson({
          ...boundary.toJson(),
          'displayLabel': label,
        }),
        throwsArgumentError,
      );
    }
  });

  test('opaque source identity distinguishes equal labels and legacy sources round-trip', () {
    final old = PortableSource.deviceBound(
      originSourceType: 'local',
      originDeviceLabel: 'Mac',
      displayLabel: 'skills',
    );
    final next = PortableSource.fromJson({
      ...old.toJson(),
      'originSourceId': 'a' * 64,
    });
    expect(old.toJson(), isNot(contains('originSourceId')));
    expect(PortableSource.fromJson(old.toJson()), old);
    expect(PortableSource.fromJson(next.toJson()), next);
    expect(next, isNot(old));
    expect(
      () => PortableSource.fromJson({
        ...old.toJson(),
        'originSourceId': '/tmp/source',
      }),
      throwsArgumentError,
    );
  });
}
