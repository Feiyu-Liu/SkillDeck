import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
// Use the locked Windows plugins' test hooks to isolate both real disk stores.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_windows/shared_preferences_windows.dart';
import 'package:skills_manager/features/translation/data/repositories/app_translation_repository.dart';
import 'package:skills_manager/features/translation/data/services/translation_credential_store.dart';
import 'package:skills_manager/features/translation/data/services/translation_settings_store.dart';
import 'package:skills_manager/features/translation/models/translation_settings.dart';
import 'package:skills_translation/skills_translation.dart';

class _TestPaths extends PathProviderWindows {
  _TestPaths(this.root);
  final Directory root;

  @override
  Future<String> getApplicationSupportPath() async => root.path;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Windows reloads translation settings and credential, translates once and caches Markdown',
    (tester) async {
      expect(Platform.isWindows, isTrue);
      final root = await Directory.systemTemp.createTemp('t112-');
      addTearDown(() => root.delete(recursive: true));
      final paths = _TestPaths(root);
      final oldPaths = PathProviderPlatform.instance;
      final oldPreferences = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() {
        PathProviderPlatform.instance = oldPaths;
        SharedPreferencesAsyncPlatform.instance = oldPreferences;
      });
      PathProviderPlatform.instance = paths;
      expect((await getApplicationSupportDirectory()).path, root.path);

      AppTranslationRepository reopen() {
        // Windows preferences cache their first read and own a separate path provider.
        SharedPreferencesAsyncPlatform.instance =
            SharedPreferencesAsyncWindows()..pathProvider = paths;
        return AppTranslationRepository(
          settingsStore: SharedPreferencesTranslationSettingsStore(),
          credentialStore: SecureTranslationCredentialStore(),
          cache: FileTranslationCache(
            rootDirectory: Directory(p.join(root.path, 'cache')),
          ),
        );
      }

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final dummy = 'fixture-${server.port}';
      var calls = 0;
      var authorized = false;
      server.listen((request) async {
        calls++;
        authorized =
            request.headers.value(HttpHeaders.authorizationHeader) ==
            'Bearer $dummy';
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/chat/completions');
        expect(body['model'], 'fixture-model');
        expect(jsonEncode(body['messages']), contains('Hello'));
        final response = request.response;
        response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        for (final done in [false, true]) {
          final chunk = {
            'id': 'chatcmpl-test',
            'object': 'chat.completion.chunk',
            'created': 1,
            'model': 'fixture-model',
            'choices': [
              {
                'index': 0,
                'delta': done
                    ? <String, String>{}
                    : {'role': 'assistant', 'content': '# Bonjour'},
                'finish_reason': done ? 'stop' : null,
              },
            ],
          };
          response.write('data: ${jsonEncode(chunk)}\n\n');
        }
        response.write('data: [DONE]\n\n');
        await response.close();
      });

      final profile = TranslationProviderProfile(
        provider: AppTranslationProviderKind.openAICompatible,
        protocol: AppOpenAIProtocol.chatCompletions,
        endpoint: 'http://127.0.0.1:${server.port}/v1',
        model: 'fixture-model',
        targetLanguage: 'fr',
      );
      final saved = await reopen().saveProfile(
        profile,
        replacementApiKey: dummy,
      );
      final id = saved.activeProfile.credentialId!;
      addTearDown(() async {
        const credentials = SecureTranslationCredentialStore();
        await credentials.delete(id);
        expect(await credentials.read(id) == null, isTrue);
      });
      final repository = reopen();
      final loaded = (await repository.loadSettings()).activeProfile;
      expect(loaded.toJson(), profile.copyWith(credentialId: id).toJson());
      expect(
        await SecureTranslationCredentialStore().read(id) == dummy,
        isTrue,
      );

      final document = SourceDocument(
        slotKey: 'fixture',
        contentHash: 'first',
        documentIdentifier: 'SKILL.md',
        content: '# Hello',
      );
      final session = await repository.start(
        request: document,
        profile: loaded,
      );
      final result = await session.result;
      expect(calls, 1);
      expect(authorized, isTrue);
      expect(result, isA<CompletedTranslation>());
      expect(
        (result as CompletedTranslation).translatedContent.trim(),
        '# Bonjour',
      );
      final cached = await reopen().readCached(
        request: document,
        targetLanguage: 'fr',
      );
      expect(cached?.translatedContent, result.translatedContent);
    },
  );
}
