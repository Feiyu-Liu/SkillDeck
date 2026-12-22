import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:skilldeck_cli/skilldeck_protocol.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/command_host/presentation/command_host_providers.dart';
import 'package:skills_manager/features/self_update/data/app_update_configuration.dart';
import 'package:skills_manager/features/store/presentation/store_deep_link.dart';
import 'package:skills_manager/features/store/presentation/store_web_view.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  const expectStaging = bool.fromEnvironment('EXPECT_STAGING');
  const userHome = '/Users/fixture';
  const productionLink = 'skilldeck://store/sample';
  const stagingLink = 'skilldeck-staging://store/sample';

  test('compile target preserves defaults or selects staging', () {
    expect(isStagingBuild, expectStaging);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final feed = loadAppUpdateConfiguration(
      feedUrl: 'https://updates.example/appcast.xml',
    );
    if (expectStaging) {
      expect(feed, isNull);
      expect(
        container.read(cloudOriginDefineProvider),
        'https://cloud-staging.skilldeck.cc',
      );
      expect(
        container.read(storeWebOriginDefineProvider),
        'https://staging.skilldeck.cc',
      );
      expect(parseStoreDeepLink(stagingLink), 'sample');
      expect(parseStoreDeepLink(productionLink), isNull);
    } else {
      expect(feed?.feedUrl.toString(), 'https://updates.example/appcast.xml');
      expect(container.read(cloudOriginDefineProvider), '');
      expect(
        container.read(storeWebOriginDefineProvider),
        'http://localhost:3000',
      );
      expect(parseStoreDeepLink(productionLink), 'sample');
      expect(parseStoreDeepLink(stagingLink), isNull);
    }
  });

  test(
    'staging requires its own bundle and defaults to its own Agent home',
    () {
      expect(
        stagingHome(
          staging: false,
          bundleIdentifier: 'com.feiyuliu.skilldeck',
          isMacOS: true,
          environment: const {'HOME': userHome},
          paths: p.posix,
        ),
        isNull,
      );
      for (final staging in [false, true]) {
        expect(
          () => stagingHome(
            staging: staging,
            bundleIdentifier: staging
                ? 'com.feiyuliu.skilldeck'
                : stagingBundleIdentifier,
            isMacOS: true,
            environment: const {'HOME': userHome},
            paths: p.posix,
          ),
          throwsStateError,
        );
      }
      final scratch = stagingHome(
        staging: true,
        bundleIdentifier: stagingBundleIdentifier,
        isMacOS: true,
        environment: const {'HOME': userHome},
        paths: p.posix,
      );
      expect(scratch, '/Users/fixture/.skilldeck-staging');
      expect(stagingAgentHome(scratch!), p.join(scratch, 'agents'));
      expect(
        stagingAgentHome(scratch, override: userHome),
        p.normalize(userHome),
      );
      expect(
        () => stagingAgentHome(scratch, override: 'relative'),
        throwsStateError,
      );
      expect(stagingAppDataOverride(override: ''), isNull);
      expect(
        stagingAppDataOverride(override: p.join(userHome, 'data', '..', 'app')),
        p.normalize(p.join(userHome, 'app')),
      );
      expect(
        () => stagingAppDataOverride(override: 'relative'),
        throwsStateError,
      );
      expect(stagingSecureStorage.mOptions.accountName, 'skilldeck.staging');
    },
  );

  test('Windows staging requires an absolute USERPROFILE', () {
    String? root({required bool staging, required Map<String, String> env}) =>
        stagingHome(
          staging: staging,
          isMacOS: false,
          bundleIdentifier: null,
          environment: env,
          paths: p.windows,
        );
    expect(root(staging: false, env: {}), isNull);
    expect(
      root(staging: true, env: const {'USERPROFILE': r'C:\Users\fixture'}),
      r'C:\Users\fixture\.skilldeck-staging',
    );
    expect(
      () => root(staging: true, env: const {'HOME': r'C:\Users\fixture'}),
      throwsStateError,
    );
    expect(
      () => root(staging: true, env: const {'USERPROFILE': 'relative'}),
      throwsStateError,
    );
  });

  test(
    'staging Command Host can listen separately from default CLI discovery',
    () {
      const environment = {'HOME': userHome};
      expect(
        CommandHostConfiguration(
          environment: environment,
          isWindows: false,
        ).runDirectory,
        '/Users/fixture/.skilldeck/run',
      );
      final configuration = CommandHostConfiguration(
        environment: environment,
        isWindows: false,
        runDirectoryOverride: '/Users/fixture/.skilldeck-staging/run',
      );
      expect(
        configuration.runDirectory,
        '/Users/fixture/.skilldeck-staging/run',
      );
      expect(
        configuration.runDirectory,
        isNot(
          commandHostRunDirectory(environment: environment, isWindows: false),
        ),
      );
    },
  );

  test(
    'the embedded staging Store hands off the website link inside the App',
    () {
      final links = <String>[];
      final disposition = dispatchStoreNavigation(
        Uri.parse('https://staging.skilldeck.cc'),
        const NavigationRequest(url: productionLink, isMainFrame: true),
        links.add,
      );
      expect(disposition, StoreNavigation.handoff);
      expect(links, [expectStaging ? stagingLink : productionLink]);
    },
  );
}
