import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

enum StoreNavigation { embed, browser, ignore }

StoreNavigation storeNavigation(Uri origin, Uri? target) {
  if (target == null ||
      !(target.isScheme('http') || target.isScheme('https')) ||
      target.host.isEmpty ||
      target.userInfo.isNotEmpty) {
    return StoreNavigation.ignore;
  }
  return origin.origin == target.origin
      ? StoreNavigation.embed
      : StoreNavigation.browser;
}

final storeWebViewContentProvider = Provider<Widget>(
  (ref) => const _StoreWebView(),
);

class StoreWebViewHost extends ConsumerWidget {
  const StoreWebViewHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      defaultTargetPlatform == TargetPlatform.macOS
      ? ref.watch(storeWebViewContentProvider)
      : const SizedBox.shrink();
}

enum _PageState { loading, ready, failed }

class _StoreWebView extends ConsumerStatefulWidget {
  const _StoreWebView();

  @override
  ConsumerState<_StoreWebView> createState() => _StoreWebViewState();
}

class _StoreWebViewState extends ConsumerState<_StoreWebView> {
  static const _configuredOrigin = String.fromEnvironment(
    'SKILLDECK_STORE_WEB_ORIGIN',
    defaultValue: 'http://localhost:3000',
  );

  late final WebViewController _controller = WebViewController();
  late final Uri? _origin = _parseOrigin();
  late final Future<void> _configure = _initialize();
  _PageState _state = _PageState.loading;
  Uri? _home;
  Uri? _current;

  static Uri? _parseOrigin() {
    final uri = Uri.tryParse(_configuredOrigin);
    if (uri == null || storeNavigation(uri, uri) != StoreNavigation.embed) {
      return null;
    }
    return Uri.parse(uri.origin);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final path = Localizations.localeOf(context).languageCode == 'zh'
        ? '/zh/skills'
        : '/skills';
    final home = _origin?.resolve(path);
    if (home == _home && home != null) return;
    _home = home;
    unawaited(_load(home));
  }

  Future<void> _initialize() async {
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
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
    switch (storeNavigation(_origin!, target)) {
      case StoreNavigation.embed:
        if (request.isMainFrame) _current = target;
        return NavigationDecision.navigate;
      case StoreNavigation.browser:
        unawaited(_openInBrowser(target!));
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
      if (mounted && _current == target) await _controller.loadRequest(target);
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
        if (_origin != null)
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
