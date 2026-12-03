import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:skills_manager/features/store/presentation/store_deep_link.dart';
import 'package:skills_manager/features/store/store_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

enum StoreNavigation { embed, browser, handoff, ignore, blockFrame }

StoreNavigation storeNavigation(
  Uri origin,
  String raw, {
  required bool isMainFrame,
}) {
  final target = Uri.tryParse(raw);
  final web =
      target != null &&
      (target.isScheme('http') || target.isScheme('https')) &&
      target.host.isNotEmpty &&
      target.userInfo.isEmpty;
  final sameOrigin = web && origin.origin == target.origin;
  if (!isMainFrame) {
    return sameOrigin ? StoreNavigation.embed : StoreNavigation.blockFrame;
  }
  if (parseStoreDeepLink(raw) != null) return StoreNavigation.handoff;
  if (!web) return StoreNavigation.ignore;
  final path = target.normalizePath().path;
  final inStore =
      path == '/skills' ||
      path.startsWith('/skills/') ||
      path == '/zh/skills' ||
      path.startsWith('/zh/skills/');
  return sameOrigin && inStore
      ? StoreNavigation.embed
      : StoreNavigation.browser;
}

StoreNavigation dispatchStoreNavigation(
  Uri origin,
  NavigationRequest request,
  void Function(String) onStoreLink,
) {
  final decision = storeNavigation(
    origin,
    request.url,
    isMainFrame: request.isMainFrame,
  );
  if (decision == StoreNavigation.handoff) onStoreLink(request.url);
  return decision;
}

String storeUserAgent(String defaultAgent, String version) =>
    '$defaultAgent SkillDeckApp/$version';

final storeWebViewContentProvider = Provider<Widget Function(Uri)>(
  (ref) =>
      (origin) => _StoreWebView(key: ValueKey(origin), origin: origin),
);

class StoreWebViewHost extends ConsumerWidget {
  const StoreWebViewHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final origin = ref.watch(storeWebOriginProvider);
    if (origin == null) return const SizedBox.shrink();
    return ref.watch(storeWebViewContentProvider)(origin);
  }
}

enum _PageState { loading, ready, failed }

class _StoreWebView extends ConsumerStatefulWidget {
  const _StoreWebView({required this.origin, super.key});

  final Uri origin;

  @override
  ConsumerState<_StoreWebView> createState() => _StoreWebViewState();
}

class _StoreWebViewState extends ConsumerState<_StoreWebView> {
  static const _nativeView = MethodChannel('skilldeck/store_web_view');

  late final WebViewController _controller = WebViewController();
  late final Future<void> _configure = _initialize();
  _PageState _state = _PageState.loading;
  Uri? _home;
  Uri? _current;
  bool _active = false;
  Brightness? _brightness;

  WebKitWebViewController get _webKit =>
      _controller.platform as WebKitWebViewController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    final brightness = MediaQuery.platformBrightnessOf(context);
    if (_active != active || _brightness != brightness) {
      _active = active;
      _brightness = brightness;
      if (_home != null) unawaited(_updateNativeView());
    }
    final path = Localizations.localeOf(context).languageCode == 'zh'
        ? '/zh/skills'
        : '/skills';
    final home = widget.origin.resolve(path);
    if (home == _home) return;
    _home = home;
    unawaited(_load(home));
  }

  Future<void> _initialize() async {
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    final defaultAgent = await _controller.getUserAgent();
    if (defaultAgent == null || defaultAgent.isEmpty) {
      throw StateError('store_user_agent');
    }
    final package = await PackageInfo.fromPlatform();
    await _controller.setUserAgent(
      storeUserAgent(defaultAgent, package.version),
    );
    await _webKit.setAllowsBackForwardNavigationGestures(true);
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: _navigate,
        onPageStarted: (_) => _show(_PageState.loading),
        onPageFinished: (_) {
          if (_state != _PageState.failed) _show(_PageState.ready);
        },
        onWebResourceError: (error) {
          // WKWebView reports a cancelled request when a link is intercepted.
          if (error.isForMainFrame != false && error.errorCode != -999) {
            _show(_PageState.failed);
          }
        },
      ),
    );
  }

  NavigationDecision _navigate(NavigationRequest request) {
    if (!mounted) return NavigationDecision.prevent;
    final target = Uri.tryParse(request.url);
    switch (dispatchStoreNavigation(
      widget.origin,
      request,
      ref.read(storeWebLinkProvider).add,
    )) {
      case StoreNavigation.embed:
        if (request.isMainFrame) _current = target;
        return NavigationDecision.navigate;
      case StoreNavigation.browser:
        unawaited(_openInBrowser(target!));
      case StoreNavigation.handoff:
      case StoreNavigation.blockFrame:
        break;
      case StoreNavigation.ignore:
        ref
            .read(appDiagnosticsProvider)
            .info('store.webview.navigation_ignored', context: {'count': 1});
    }
    return NavigationDecision.prevent;
  }

  Future<void> _openInBrowser(Uri target) async {
    try {
      await launchUrl(target, mode: LaunchMode.externalApplication);
    } on Object {
      if (mounted) {
        ref.read(appDiagnosticsProvider).info('store.webview.browser_failed');
      }
    }
  }

  Future<void> _load(Uri? target) async {
    if (target == null) {
      _show(_PageState.failed);
      return;
    }
    _current = target;
    _show(_PageState.loading);
    try {
      await _configure;
      if (mounted && _current == target) {
        await _syncNativeView();
        if (mounted && _current == target) {
          await _controller.loadRequest(target);
        }
      }
    } on Object {
      _show(_PageState.failed);
    }
  }

  Future<void> _syncNativeView() =>
      _nativeView.invokeMethod<void>('configure', {
        'id': _webKit.webViewIdentifier,
        'dark': _brightness == Brightness.dark,
        'active': _active,
        'radius': AppRadii.panel,
      });

  Future<void> _updateNativeView() async {
    try {
      await _configure;
      if (mounted) await _syncNativeView();
    } on Object {
      _show(_PageState.failed);
    }
  }

  void _show(_PageState next) {
    if (mounted && _state != next) setState(() => _state = next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(
          visible: _state == _PageState.ready,
          maintainState: true,
          child: WebViewWidget(controller: _controller),
        ),
        if (_state == _PageState.loading)
          const Center(child: CupertinoActivityIndicator()),
        if (_state == _PageState.failed)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.storeWebUnavailable, textAlign: TextAlign.center),
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label: l10n.storeWebRetry,
                    onPressed: () => unawaited(_load(_current ?? _home)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
