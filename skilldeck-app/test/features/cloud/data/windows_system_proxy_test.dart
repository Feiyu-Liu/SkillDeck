import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/cloud/data/windows_system_proxy.dart';

void main() {
  final cloud = Uri.parse(stagingCloudOrigin);
  const windows = WindowsInternetSettings(
    proxyEnabled: true,
    proxyServer: 'windows.example.test:8080',
    proxyOverride: 'api-*.example.test;<local>',
  );

  String resolve(
    Uri url, {
    Map<String, String> env = const {},
    WindowsInternetSettings? settings = windows,
  }) => resolveCloudProxy(url, environment: env, settings: settings);

  test('environment proxy takes precedence over WinINet, then direct', () {
    expect(
      resolve(
        cloud,
        env: const {
          'HTTPS_PROXY': 'http://upper.example.test:8888',
          'https_proxy': 'lower.example.test:8888',
        },
      ),
      'PROXY upper.example.test:8888',
    );
    expect(
      resolve(cloud, env: const {'https_proxy': 'lower.example.test:8888'}),
      'PROXY lower.example.test:8888',
    );
    expect(
      resolve(cloud, env: const {'HTTPS_PROXY': 'bad proxy'}),
      'PROXY windows.example.test:8080',
    );
    expect(resolve(cloud, settings: null), 'DIRECT');
  });

  test('local traffic and environment exclusions bypass every proxy', () {
    for (final host in [
      'localhost',
      'other.localhost',
      '127.10.2.3',
      '[::1]',
      '[::ffff:127.0.0.1]',
    ]) {
      expect(
        resolve(
          Uri.parse('https://$host'),
          env: const {'HTTPS_PROXY': 'proxy.example.test:8080'},
        ),
        'DIRECT',
        reason: host,
      );
    }
    for (final rule in ['*', 'unused.example.test,.SKILLDECK.CC', cloud.host]) {
      expect(resolve(cloud, env: {'no_proxy': rule}), 'DIRECT');
    }
    expect(
      resolve(cloud, env: const {'NO_PROXY': 'deck.cc'}),
      'PROXY windows.example.test:8080',
    );
  });

  test('WinINet supports anchored wildcard rules and single-label hosts', () {
    expect(resolve(Uri.https('api-private.example.test')), 'DIRECT');
    expect(resolve(Uri.https('DEVBOX')), 'DIRECT');
    expect(
      resolve(Uri.https('api-private.example.test.other')),
      'PROXY windows.example.test:8080',
    );
    expect(resolve(Uri.https('192.0.2.1')), 'PROXY windows.example.test:8080');
  });

  test('parses English reg.exe output and uses the requested proxy scheme', () {
    final settings = parseWindowsInternetSettings(_fixture('en'));
    expect(settings.proxyEnabled, isTrue);
    expect(resolve(cloud, settings: settings), 'PROXY proxy.example.test:8443');
    expect(
      resolve(Uri.http(cloud.host), settings: settings),
      'PROXY proxy.example.test:8080',
    );
    expect(
      resolve(Uri.https('docs.internal.example.test'), settings: settings),
      'DIRECT',
    );
  });

  test('parses Chinese reg.exe output and bypasses an unsupported PAC', () {
    final settings = parseWindowsInternetSettings(_fixture('zh'));
    expect(settings.proxyEnabled, isFalse);
    expect(settings.proxyOverride, '*.测试.example.test;<local>');
    expect(settings.hasAutoConfig, isTrue);
    expect(resolve(cloud, settings: settings), 'DIRECT');
    expect(
      resolve(
        cloud,
        settings: const WindowsInternetSettings(
          hasAutoConfig: true,
          proxyEnabled: true,
          proxyServer: 'windows.example.test:8080',
        ),
      ),
      'DIRECT',
    );
    expect(
      resolve(
        cloud,
        settings: settings,
        env: const {'HTTPS_PROXY': 'proxy.example.test:8080'},
      ),
      'PROXY proxy.example.test:8080',
    );
  });
}

String _fixture(String locale) =>
    File(p.join('test', 'fixtures', 'cloud', 'internet_settings_$locale.txt'))
        .readAsStringSync();
