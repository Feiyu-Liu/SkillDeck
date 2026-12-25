// Captures the README screenshots from the real macOS App window. The Library
// is a curated set of public Skills; no user Workspace or preference is opened.
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:next_ui/next_ui.dart' show MyTopProgressiveBlur;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:skills_manager/features/library/personal_tag_palette.dart';
import 'package:skills_manager/features/settings/presentation/view_models/appearance_mode.dart';
import 'package:skills_manager/features/skills/models/installed_skill.dart';
import 'package:skills_manager/features/skills/models/skill_acquisition.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/presentation/view_models/skill_browser_view_model.dart';
import 'package:skills_manager/features/skills/presentation/view_models/skill_list_layout.dart';
import 'package:skills_manager/features/translation/models/translation_settings.dart';
import 'package:skills_translation/skills_translation.dart';
import 'package:window_manager/window_manager.dart';

import '../test/support/fake_app_translation_repository.dart';
import '../test/support/fake_skill_acquisition_repository.dart';
import '../test/support/fake_skill_browser_repository.dart';
import '../test/support/fake_skills_workspace_repository.dart';
import '../test/support/skills_manager_test_app.dart';

const _library = String.fromEnvironment('README_LIBRARY');
const _output = String.fromEnvironment('README_OUTPUT');
const _only = String.fromEnvironment('README_ONLY');

final _home = Platform.environment['HOME']!;
const _agents = [
  ('claude-code', 'Claude Code', '.claude/skills'),
  ('codex', 'Codex', '.codex/skills'),
  ('cursor', 'Cursor', '.cursor/skills'),
  ('gemini-cli', 'Gemini CLI', '.gemini/skills'),
  ('github-copilot', 'GitHub Copilot', '.copilot/skills'),
  ('opencode', 'OpenCode', '.config/opencode/skills'),
];
const _agentSets = {
  'c': ['claude-code'],
  'cc': ['claude-code', 'codex'],
  'cx': ['claude-code', 'cursor'],
  'ccx': ['claude-code', 'codex', 'cursor'],
  'ccxg': ['claude-code', 'codex', 'cursor', 'gemini-cli'],
};
const _tags = {
  'agents': ('Agents', 6),
  'design': ('Design', 7),
  'frontend': ('Frontend', 5),
  'planning': ('Planning', 3),
  'testing': ('Testing', 4),
  'writing': ('Writing', 2),
};
const _zhTags = {
  'agents': '智能体',
  'design': '设计',
  'frontend': '前端',
  'planning': '规划',
  'testing': '测试',
  'writing': '写作',
};

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);
  final library =
      jsonDecode(File(_library).readAsStringSync()) as Map<String, Object?>;
  final entries = (library['skills']! as List).cast<Map<String, Object?>>();

  setUpAll(() async {
    binding.platformDispatcher.semanticsEnabledTestValue = false;
    await MyTopProgressiveBlur.precache();
    await windowManager.ensureInitialized();
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    await windowManager.setSize(const Size(1200, 780));
    await windowManager.center();
    // An occluded window gets no frames, so keep this one in front.
    await windowManager.setVisibleOnAllWorkspaces(
      true,
      visibleOnFullScreen: true,
    );
    await windowManager.setAlwaysOnTop(true);
    await windowManager.show();
    await windowManager.focus();
    await Directory(_output).create(recursive: true);
  });

  for (final locale in ['en', 'zh']) {
    for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
      for (final scene in [
        'library',
        'detail',
        'agents',
        'install',
        'updates',
      ]) {
        final name = '$scene-$locale-${mode.name}';
        if (_only.isNotEmpty && !RegExp(_only).hasMatch(name)) continue;
        testWidgets(name, (tester) async {
          SharedPreferencesAsyncPlatform.instance =
              InMemorySharedPreferencesAsync.empty();
          final zh = locale == 'zh';
          final now = DateTime.now().toUtc();
          final skills = [
            for (final (index, e) in entries.indexed) _skill(e, index, now),
          ];
          final snapshot = SkillsWorkspaceSnapshot(
            revision: 1,
            projectRoots: [
              SkillProjectRoot(id: 'web', path: '$_home/Projects/website'),
            ],
            skills: skills,
            personalTags: [
              for (final MapEntry(:key, :value) in _tags.entries)
                WorkspacePersonalTag(
                  id: key,
                  name: zh ? _zhTags[key]! : value.$1,
                  color: personalTagPalette[value.$2],
                  createdAt: now,
                  updatedAt: now,
                ),
            ],
          );
          final cache = MemoryTranslationCache();
          if (zh) {
            for (final e in entries) {
              await cache.saveOrReplace(
                _translated(
                  e,
                  e['zh']! as String,
                  TranslationScope.descriptionOnly,
                ),
              );
            }
            await cache.saveOrReplace(
              _translated(
                entries.firstWhere((e) => e['name'] == 'webapp-testing'),
                library['zhDoc']! as String,
                TranslationScope.fullDocument,
              ),
            );
          }
          final workspace = FakeSkillsWorkspaceRepository(
            snapshot: snapshot,
            documents: {
              for (final e in entries)
                e['name']! as String: e['doc']! as String,
            },
            globalTargets: [
              for (final (id, label, path) in _agents)
                WorkspaceActivationTarget(
                  agentId: id,
                  displayName: label,
                  detected: true,
                  location: '$_home/$path',
                  scope: WorkspaceScope.global,
                ),
            ],
            updateReports: [
              for (final e in entries)
                WorkspaceUpdateReport(
                  skillId: WorkspaceSkillId(e['name']! as String),
                  status: e['update'] == true
                      ? WorkspaceUpdateStatus.updateAvailable
                      : WorkspaceUpdateStatus.current,
                  currentContentHash: e['hash']! as String,
                  availableContentHash: e['update'] == true
                      ? 'f' * 64
                      : e['hash']! as String,
                ),
            ],
          );
          final acquisition =
              FakeSkillAcquisitionRepository(
                  agents: [
                    for (final (id, label, path) in _agents)
                      AgentOption(
                        id: id,
                        displayName: label,
                        location: '$_home/$path',
                      ),
                  ],
                )
                ..inspection = SkillSourceInspection(
                  source: const ResolvedSkillSource(
                    kind: SkillSourceKind.git,
                    value: 'https://github.com/anthropics/skills',
                  ),
                  candidates: [
                    for (final c
                        in (library['candidates']! as List)
                            .cast<Map<String, Object?>>())
                      SkillCandidate(
                        slotKey: c['name']! as String,
                        declaredName: c['name']! as String,
                        description: c['description']! as String,
                        skillPath: c['path']! as String,
                      ),
                  ],
                );
          final boundaryKey = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundaryKey,
              child: skillsManagerTestApp(
                browserRepository: FakeSkillBrowserRepository(
                  catalog: InstalledSkillCatalog(
                    revision: 1,
                    skills: [for (final s in skills) _installed(s)],
                  ),
                  documents: {
                    for (final e in entries)
                      e['name']! as String: e['doc']! as String,
                  },
                  additionalDocuments: {
                    for (final e in entries)
                      e['name']! as String: {
                        for (final f in (e['files']! as List).cast<String>())
                          if (f.endsWith('.md') && f != 'SKILL.md') f: '# $f',
                      },
                  },
                ),
                workspaceRepository: workspace,
                acquisitionRepository: acquisition,
                catalogAuthority:
                    SkillBrowserCatalogAuthority.workspaceSnapshot,
                translationRepository: fakeAppTranslationRepository(
                  cache: cache,
                ),
                initialSkillListLayout: SkillListLayout.cards,
                startupUpdateSweep: true,
                locale: Locale(locale),
                initialLocation: switch (scene) {
                  'detail' => '/installed/webapp-testing',
                  'agents' => '/installed/frontend-design?tab=settings',
                  'install' => '/installed/add',
                  'updates' => '/updates',
                  _ => '/installed',
                },
                overrides: [
                  initialAppearanceModeProvider.overrideWithValue(mode),
                ],
              ),
            ),
          );
          await _settle(tester);
          if (scene == 'install') {
            await tester.enterText(
              find.descendant(
                of: find.byKey(const Key('acquisition-dialog')),
                matching: find.byType(EditableText),
              ),
              'anthropics/skills',
            );
            await _settle(tester);
            final inspect = find.byKey(const Key('inspect-source'));
            if (inspect.evaluate().isNotEmpty) {
              await tester.tap(inspect);
              await _settle(tester);
            }
            await tester.tap(find.byKey(const Key('continue-acquisition')));
            await _settle(tester);
            for (final skill in ['algorithmic-art', 'theme-factory']) {
              final row = find.byKey(Key('candidate-$skill'));
              if (row.evaluate().isEmpty) continue;
              await tester.tap(row);
              await _settle(tester);
            }
          }
          FocusManager.instance.primaryFocus?.unfocus();
          await _settle(tester);
          await Future<void>.delayed(const Duration(milliseconds: 400));
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          final path = '$_output/$name.png';
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File(path).writeAsBytes(bytes!.buffer.asUint8List());
          await Future<void>.delayed(const Duration(milliseconds: 300));
          // The window's own outline, shadow, and title-bar buttons.
          final captured = _captureWindow(
            '$_output/frame-${mode.name}.png',
            '$_output/chrome-${mode.name}.png',
          );
          // ignore: avoid_print
          print('CAPTURE $name ok=$captured');
          expect(captured, isTrue);
        });
      }
    }
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i += 1) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

WorkspaceSkill _skill(Map<String, Object?> e, int index, DateTime now) {
  final name = e['name']! as String;
  final ids = _agentSets[e['agents']]!;
  return WorkspaceSkill(
    id: WorkspaceSkillId(name),
    slotKey: name,
    declaredName: name,
    displayName: name,
    description: e['description']! as String,
    createdAt: now.subtract(Duration(days: index * 3 + 1)),
    source: SkillSourceProvenance(
      kind: WorkspaceSourceKind.git,
      locator: 'https://github.com/${e['repo']}',
      ref: 'main',
      skillPath: e['path']! as String,
    ),
    currentRevision: SkillRevision(
      contentHash: e['hash']! as String,
      fileCount: (e['files']! as List).length,
      byteSize: e['bytes']! as int,
      acquiredAt: now.subtract(Duration(days: index * 3 + 1)),
      resolvedSourceRevision: e['revision']! as String,
    ),
    isFavorite: e['favorite']! as bool,
    personalTagIds: (e['tags']! as List).cast<String>(),
    activations: [
      for (final (id, _, path) in _agents)
        if (ids.contains(id))
          SkillActivationLocation(
            location: '$_home/$path',
            scope: WorkspaceScope.global,
            mode: WorkspaceActivationMode.symbolicLink,
            agentIds: [id],
          ),
    ],
  );
}

InstalledSkill _installed(WorkspaceSkill s) => InstalledSkill(
  id: s.id,
  slotKey: s.slotKey,
  displayName: s.displayName,
  declaredName: s.declaredName,
  description: s.description,
  contentHash: s.currentRevision.contentHash,
  currentRevision: s.currentRevision,
  createdAt: s.createdAt,
  activationCount: s.activations.length,
  activations: s.activations,
  source: s.source,
  isFavorite: s.isFavorite,
  personalTagIds: s.personalTagIds,
);

CompletedTranslation _translated(
  Map<String, Object?> e,
  String text,
  TranslationScope scope,
) => CompletedTranslation(
  slotKey: e['name']! as String,
  contentHash: e['hash']! as String,
  documentIdentifier: 'SKILL.md',
  targetLanguage: TargetLanguage(
    AppTranslationSettings.defaults().activeProfile.targetLanguage,
  ),
  translatedContent: text,
  provenance: TranslationProvenance(providerIdentifier: 'readme'),
  scope: scope,
);

// ── Own-window capture ───────────────────────────────────────────────────────
// A process may read back its own windows without Screen Recording access.

final class _CGRect extends Struct {
  @Double()
  external double x;
  @Double()
  external double y;
  @Double()
  external double w;
  @Double()
  external double h;
}

typedef _Ptr = Pointer<Void>;

bool _captureWindow(String path, String chromePath) {
  final lib = DynamicLibrary.process();
  final malloc = lib
      .lookupFunction<
        Pointer<Uint8> Function(SizeT),
        Pointer<Uint8> Function(int)
      >('malloc');
  Pointer<Uint8> cstr(String value) {
    final bytes = utf8.encode(value);
    final p = malloc(bytes.length + 1);
    p.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    return p;
  }

  final getClass = lib
      .lookupFunction<
        _Ptr Function(Pointer<Uint8>),
        _Ptr Function(Pointer<Uint8>)
      >('objc_getClass');
  final sel = lib
      .lookupFunction<
        _Ptr Function(Pointer<Uint8>),
        _Ptr Function(Pointer<Uint8>)
      >('sel_registerName');
  final send = lib
      .lookupFunction<_Ptr Function(_Ptr, _Ptr), _Ptr Function(_Ptr, _Ptr)>(
        'objc_msgSend',
      );
  final sendAt = lib
      .lookupFunction<
        _Ptr Function(_Ptr, _Ptr, Long),
        _Ptr Function(_Ptr, _Ptr, int)
      >('objc_msgSend');
  final sendInt = lib
      .lookupFunction<Long Function(_Ptr, _Ptr), int Function(_Ptr, _Ptr)>(
        'objc_msgSend',
      );
  final app = send(
    getClass(cstr('NSApplication')),
    sel(cstr('sharedApplication')),
  );
  final windows = send(app, sel(cstr('windows')));
  final count = sendInt(windows, sel(cstr('count')));
  var number = 0;
  var target = nullptr.cast<Void>();
  for (var i = 0; i < count; i += 1) {
    final window = sendAt(windows, sel(cstr('objectAtIndex:')), i);
    if (sendInt(window, sel(cstr('isVisible'))) & 0xff == 0) continue;
    number = sendInt(window, sel(cstr('windowNumber')));
    target = window;
    if (number > 0) break;
  }
  if (number <= 0) return false;

  // Colored title-bar buttons belong to the active App's main window.
  lib.lookupFunction<
    Void Function(_Ptr, _Ptr, Bool),
    void Function(_Ptr, _Ptr, bool)
  >('objc_msgSend')(app, sel(cstr('activateIgnoringOtherApps:')), true);
  sendAt(target, sel(cstr('makeKeyAndOrderFront:')), 0);

  // Ask AppKit to draw the frame view, which holds the title-bar buttons.
  final frameView = send(
    send(target, sel(cstr('contentView'))),
    sel(cstr('superview')),
  );
  final bounds = Struct.create<_CGRect>()
    ..x = 0
    ..y = 0
    ..w = 1200
    ..h = 780;
  final bitmap = lib
      .lookupFunction<
        _Ptr Function(_Ptr, _Ptr, _CGRect),
        _Ptr Function(_Ptr, _Ptr, _CGRect)
      >(
        'objc_msgSend',
      )(frameView, sel(cstr('bitmapImageRepForCachingDisplayInRect:')), bounds);
  lib.lookupFunction<
    Void Function(_Ptr, _Ptr, _CGRect, _Ptr),
    void Function(_Ptr, _Ptr, _CGRect, _Ptr)
  >('objc_msgSend')(
    frameView,
    sel(cstr('cacheDisplayInRect:toBitmapImageRep:')),
    bounds,
    bitmap,
  );
  final png =
      lib.lookupFunction<
        _Ptr Function(_Ptr, _Ptr, Long, _Ptr),
        _Ptr Function(_Ptr, _Ptr, int, _Ptr)
      >('objc_msgSend')(
        bitmap,
        sel(cstr('representationUsingType:properties:')),
        4,
        send(getClass(cstr('NSDictionary')), sel(cstr('dictionary'))),
      );
  final length = sendInt(png, sel(cstr('length')));
  File(chromePath).writeAsBytesSync(
    send(png, sel(cstr('bytes'))).cast<Uint8>().asTypedList(length),
  );

  final create = lib
      .lookupFunction<
        _Ptr Function(_CGRect, Uint32, Uint32, Uint32),
        _Ptr Function(_CGRect, int, int, int)
      >('CGWindowListCreateImage');
  final rect = Struct.create<_CGRect>()
    ..x = double.infinity
    ..y = double.infinity
    ..w = 0
    ..h = 0;
  // Including only this window, at the display's full resolution.
  final image = create(rect, 1 << 3, number, 1 << 3);
  if (image == nullptr) return false;
  final raw = cstr(path);
  final url = lib
      .lookupFunction<
        _Ptr Function(_Ptr, Pointer<Uint8>, Long, Bool),
        _Ptr Function(_Ptr, Pointer<Uint8>, int, bool)
      >(
        'CFURLCreateFromFileSystemRepresentation',
      )(nullptr, raw, utf8.encode(path).length, false);
  final type = lib
      .lookupFunction<
        _Ptr Function(_Ptr, Pointer<Uint8>, Uint32),
        _Ptr Function(_Ptr, Pointer<Uint8>, int)
      >('CFStringCreateWithCString')(nullptr, cstr('public.png'), 0x08000100);
  final io = DynamicLibrary.open(
    '/System/Library/Frameworks/ImageIO.framework/ImageIO',
  );
  final destination = io
      .lookupFunction<
        _Ptr Function(_Ptr, _Ptr, SizeT, _Ptr),
        _Ptr Function(_Ptr, _Ptr, int, _Ptr)
      >('CGImageDestinationCreateWithURL')(url, type, 1, nullptr);
  io.lookupFunction<
    Void Function(_Ptr, _Ptr, _Ptr),
    void Function(_Ptr, _Ptr, _Ptr)
  >('CGImageDestinationAddImage')(destination, image, nullptr);
  return io.lookupFunction<Bool Function(_Ptr), bool Function(_Ptr)>(
    'CGImageDestinationFinalize',
  )(destination);
}

typedef SizeT = UintPtr;
