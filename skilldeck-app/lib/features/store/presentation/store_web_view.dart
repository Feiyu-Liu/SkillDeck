import 'dart:async';

import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/app/staging_build.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/cloud/presentation/widgets/cloud_sign_in_dialog.dart';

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

enum StoreNavigation { embed, browser, handoff, ignore, signIn, blockFrame }

StoreNavigation storeNavigation(
  Uri origin,
  String raw, {
  required bool isMainFrame,
  Uri? accountOrigin,
  Uri? issuedHandoff,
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
  if (web && accountOrigin?.origin == target.origin) {
    if (target.path == '/web/sign-in') return StoreNavigation.signIn;
    if (target.path == '/app/store/handoff') {
      return target == issuedHandoff
          ? StoreNavigation.embed
          : StoreNavigation.ignore;
    }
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
  void Function(String) onStoreLink, {
  Uri? accountOrigin,
  Uri? issuedHandoff,
}) {
  // The staging website still emits the public Store scheme. Convert it
  // inside WKWebView and pass it directly to this App's install sheet.
  final raw =
      isStagingBuild &&
          origin.toString() == stagingWebsiteOrigin &&
          request.url.startsWith('skilldeck://')
      ? request.url.replaceFirst('skilldeck://', 'skilldeck-staging://')
      : request.url;
  final decision = storeNavigation(
    origin,
    raw,
    isMainFrame: request.isMainFrame,
    accountOrigin: accountOrigin,
    issuedHandoff: issuedHandoff,
  );
  if (decision == StoreNavigation.handoff) onStoreLink(raw);
  return decision;
}

String storeUserAgent(String defaultAgent, String version) =>
    '$defaultAgent SkillDeckApp/$version';

final storeWebViewContentProvider = Provider<Widget Function(Uri)>(
  (ref) =>
      (origin) => _StoreWebView(key: ValueKey(origin), origin: origin),
);

class StoreWebViewHost extends ConsumerStatefulWidget {
  const StoreWebViewHost({super.key});

  @override
  ConsumerState<StoreWebViewHost> createState() => _StoreWebViewHostState();
}

class _StoreWebViewHostState extends ConsumerState<StoreWebViewHost> {
  static const _resize = MethodChannel('skilldeck/store_live_resize');
  bool _resizing = false;

  @override
  void initState() {
    super.initState();
    _resize.setMethodCallHandler((call) async {
      if (call.method == 'resizing' && mounted) {
        setState(() => _resizing = call.arguments == true);
      }
    });
  }

  @override
  void dispose() {
    _resize.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final origin = ref.watch(storeWebOriginProvider);
    if (origin == null) return const SizedBox.shrink();
    // Keep WebKit navigation state while removing its platform-view layer.
    return Offstage(
      offstage: _resizing,
      child: ref.watch(storeWebViewContentProvider)(origin),
    );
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
  Uri? _handoff;
  int _generation = 0;
  Future<void> _loads = Future.value();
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
      accountOrigin: Uri.tryParse(ref.read(cloudOriginProvider).toString()),
      issuedHandoff: _handoff,
    )) {
      case StoreNavigation.embed:
        if (request.isMainFrame && target == _handoff) {
          _handoff = null;
        } else if (request.isMainFrame) {
          _current = target;
        }
        return NavigationDecision.navigate;
      case StoreNavigation.signIn:
        unawaited(showCloudSignInDialog(context, ref));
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

  Future<void> _load(Uri? target) {
    final generation = ++_generation;
    _handoff = null;
    _show(_PageState.loading);
    _loads = _loads.then((_) async {
      bool current() => mounted && generation == _generation;
      try {
        if (target == null || !current()) return;
        await _configure;
        if (!current()) return;
        final session = await ref.read(cloudSignInViewModelProvider.future);
        if (!current()) return;
        // Remove a previous account's cookies, local storage and cached pages
        // before allowing this view to show the next account or signed-out site.
        await _nativeView.invokeMethod<void>('clearWebsiteData');
        if (!current()) return;
        Uri destination = target;
        if (session.verifiedAccount != null) {
          final result = await ref
              .read(cloudSignInProvider)!
              .storeHandoff(
                target.path + (target.hasQuery ? '?${target.query}' : ''),
              );
          if (!current()) return;
          if (result is! EmailSignInSuccess<Uri>) {
            _show(_PageState.failed);
            return;
          }
          destination = result.value;
          _handoff = destination;
        }
        _current = target;
        await _syncNativeView();
        if (current()) await _controller.loadRequest(destination);
      } on Object {
        if (current()) _show(_PageState.failed);
      }
    });
    return _loads;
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
    ref.listen(cloudSignInViewModelProvider, (previous, next) {
      if (next.isLoading || next.value == null) return;
      final before = previous?.value;
      final after = next.value!;
      if (before != null &&
              before.verifiedAccount?.id != after.verifiedAccount?.id &&
              after.phase != CloudSignInPhase.signingOut ||
          before?.phase == CloudSignInPhase.signingOut &&
              after.phase == CloudSignInPhase.signedOut) {
        unawaited(_load(_current ?? _home));
      }
    });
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
