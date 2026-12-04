import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_cloud/skills_cloud.dart'
    show ApiNotFound, CloudApiSuccess, StoreChannel;
import 'package:skills_manager/app/app_router.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/command_host/presentation/command_line_approval.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/workspace_finalization_coordinator.dart';
import 'package:skills_manager/features/skills/workspace_snapshot_providers.dart';
import 'package:skills_manager/l10n/app_failure_l10n.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/diagnostics/app_diagnostics.dart';
import 'package:skills_manager/shared/navigation/app_routes.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/shared/widgets/app_dialog.dart';
import 'package:skills_manager/shared/widgets/app_dialog_motion.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/store_repository.dart';
import '../store_providers.dart';

final _storeLink = RegExp(r'^skilldeck://store/([a-z][a-z0-9-]{2,63})/?$');

String? parseStoreDeepLink(String raw) {
  final match = _storeLink.firstMatch(raw);
  return match?.end == raw.length ? match?.group(1) : null;
}

final storeWebLinkProvider = Provider<StreamController<String>>((ref) {
  final links = StreamController<String>.broadcast(sync: true);
  ref.onDispose(() => unawaited(links.close()));
  return links;
});

class StoreDeepLinkHost extends ConsumerStatefulWidget {
  const StoreDeepLinkHost({super.key});

  @override
  ConsumerState<StoreDeepLinkHost> createState() => _StoreDeepLinkHostState();
}

class _StoreDeepLinkHostState extends ConsumerState<StoreDeepLinkHost> {
  static const _channel = MethodChannel('skilldeck/store_links');
  late final GoRouter _router;
  late final StreamSubscription<String> _webLinks;
  late final ValueNotifier<Route<dynamic>?> _top;
  ValueNotifier<String>? _visible;
  Route<dynamic>? _sheetRoute;
  String? _pending;
  WorkspaceSkillId? _selectAfterClosing;
  bool _adding = false, _scheduled = false;
  int _events = 0;

  @override
  void initState() {
    super.initState();
    _router = ref.read(skillsRouterProvider);
    _top = ref.read(skillsRootObserverProvider).top;
    _webLinks = ref.read(storeWebLinkProvider).stream.listen(_receive);
    _top.addListener(_schedule);
    _router.routeInformationProvider.addListener(_schedule);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') _receive(call.arguments);
    });
    unawaited(_listen());
  }

  Future<void> _listen() async {
    final events = _events;
    try {
      final pending = await _channel.invokeMethod<String>('listen');
      if (mounted && events == _events) _receive(pending);
    } on MissingPluginException {
      // Widget tests can run without the macOS Runner.
    } on PlatformException {
      // A platform channel failure has no user-facing state.
    }
  }

  void _receive(Object? raw) {
    if (raw is! String || _adding) return;
    final slug = parseStoreDeepLink(raw);
    if (slug == null) return;
    _events++;
    if (slug == _visible?.value) return;
    _pending = slug;
    _schedule();
  }

  void _schedule() {
    if (!mounted ||
        _scheduled ||
        (_pending == null && _selectAfterClosing == null)) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _showIfReady();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showIfReady() {
    final snapshot = ref.read(workspaceSnapshotProvider).value;
    final recovery = ref.read(workspaceFinalizationCoordinatorProvider);
    final top = _top.value;
    if (top == null ||
        snapshot == null ||
        snapshot.integrity == WorkspaceIntegrityStatus.corrupt ||
        recovery.pendingOperationIds.isNotEmpty ||
        ref.read(commandLineApprovalProvider) != null ||
        (top is PopupRoute<dynamic> && !identical(top, _sheetRoute))) {
      return;
    }

    final selected = _selectAfterClosing;
    if (selected != null && _visible == null) {
      _selectAfterClosing = null;
      _router.goNamed(
        AppRouteNames.skillDetail,
        pathParameters: {'skillId': selected.value},
      );
      _schedule();
      return;
    }
    final slug = _pending;
    if (slug == null || _adding) return;
    if (_visible case final visible?) {
      if (_sheetRoute?.isActive != true) return;
      _pending = null;
      visible.value = slug;
      return;
    }
    final path = _router.routeInformationProvider.value.uri.path;
    if (path != AppRoutePaths.installed && !path.startsWith('/installed/')) {
      _router.goNamed(AppRouteNames.installed);
      _schedule();
      return;
    }
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    _pending = null;
    final visible = _visible = ValueNotifier(slug);
    final route = AppDialogMotion.route<WorkspaceSkillId>(
      barrierDismissible: false,
      barrierColor: AppPalette.of(navigator.context).modalScrim,
      builder: (_) => ValueListenableBuilder(
        valueListenable: visible,
        builder: (_, slug, _) => StoreDeepLinkSheet(
          key: ValueKey(slug),
          slug: slug,
          onAdding: (adding) {
            _adding = adding;
            if (adding) _pending = null;
          },
        ),
      ),
    );
    _sheetRoute = route;
    unawaited(
      navigator.push(route).then((selected) async {
        await route.completed;
        visible.dispose();
        if (!mounted) return;
        _visible = null;
        _sheetRoute = null;
        _adding = false;
        _selectAfterClosing = selected;
        _schedule();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(workspaceSnapshotProvider, (_, _) => _schedule());
    ref.listen(workspaceFinalizationCoordinatorProvider, (_, _) => _schedule());
    ref.listen(commandLineApprovalProvider, (_, _) => _schedule());
    return const SizedBox.shrink();
  }

  @override
  void dispose() {
    unawaited(_webLinks.cancel());
    _channel.setMethodCallHandler(null);
    _top.removeListener(_schedule);
    _router.routeInformationProvider.removeListener(_schedule);
    super.dispose();
  }
}

class StoreDeepLinkSheet extends ConsumerStatefulWidget {
  const StoreDeepLinkSheet({
    required this.slug,
    required this.onAdding,
    super.key,
  });

  final String slug;
  final ValueChanged<bool> onAdding;

  @override
  ConsumerState<StoreDeepLinkSheet> createState() => _StoreDeepLinkSheetState();
}

class _StoreDeepLinkSheetState extends ConsumerState<StoreDeepLinkSheet> {
  bool _adding = false;
  StoreRefusal? _refusal;
  WorkspaceFailure? _failure;

  void _close([WorkspaceSkillId? selected]) {
    final route = ModalRoute.of(context);
    if (route == null) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop(selected);
    } else {
      navigator.removeRoute(route, selected);
    }
  }

  Future<void> _add(StoreChannel channel) async {
    if (_adding) return;
    final store = ref.read(storeRepositoryProvider);
    if (store == null) {
      setState(() => _refusal = StoreRefusal.unavailable);
      return;
    }
    setState(() => _adding = true);
    widget.onAdding(true);
    final diagnostics = ref.read(appDiagnosticsProvider);
    final workspace = store.workspace;
    WorkspaceSkill? installed() {
      final name = channel.latest?.manifest.name;
      if (name == null) return null;
      final slot = workspace.deriveSlotKey(name);
      return slot == null ? null : workspace.current?.findSkillBySlotKey(slot);
    }

    try {
      final outcome = await store.installFromStore(
        channel.channelId,
        scope: WorkspaceScope.global,
      );
      if (!mounted) return;
      switch (outcome) {
        case StoreRefused<WorkspaceInstallAttempt>(:final reason):
          setState(() => _refusal = reason);
        case StoreWorkspaceResult<WorkspaceInstallAttempt>(:final completion):
          switch (completion) {
            case WorkspaceCompleted(
              value: WorkspaceInstallCompleted(:final receipt),
            ):
              _close(receipt.affectedSkillIds.firstOrNull ?? installed()?.id);
            case WorkspaceFailed(:final failure):
              final duplicate = switch (failure.code) {
                WorkspaceErrorCode.duplicateSkillSlot ||
                WorkspaceErrorCode.sourceReplacementRequired => installed(),
                _ => null,
              };
              if (duplicate != null &&
                  duplicate.source.cloudRelease?.channelId ==
                      channel.channelId) {
                _close(duplicate.id);
              } else {
                setState(() => _failure = failure);
              }
            case WorkspaceCommittedPending():
              final router = ref.read(skillsRouterProvider);
              ref
                  .read(workspaceFinalizationCoordinatorProvider.notifier)
                  .register(
                    completion,
                    afterRecovery: () async {
                      final skillId = installed()?.id;
                      if (skillId == null) return false;
                      router.goNamed(
                        AppRouteNames.skillDetail,
                        pathParameters: {'skillId': skillId.value},
                      );
                      return true;
                    },
                  );
              _close();
            case WorkspaceCompleted(value: WorkspaceInstallTakeoverRequired()):
              setState(
                () => _failure = WorkspaceFailure(
                  code: WorkspaceErrorCode.externalConflict,
                  operation: WorkspaceOperationKind.install,
                ),
              );
          }
      }
    } on WorkspaceFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
    } catch (error) {
      AppDiagnostics.withoutDetails(
        () => diagnostics.unhandled(error: error, operationKey: 'store.add'),
      );
      if (mounted) setState(() => _refusal = StoreRefusal.unavailable);
    } finally {
      if (mounted) {
        setState(() => _adding = false);
        widget.onAdding(false);
      }
    }
  }

  Future<void> _openPlans() async {
    try {
      await launchUrl(
        Uri.https('skilldeck.cc', '/pricing'),
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException {
      // The system browser could not be opened.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).languageCode;
    final result = ref.watch(storeChannelBySlugProvider(widget.slug));
    final channel = switch (result.asData?.value) {
      CloudApiSuccess<StoreChannel>(:final value) => value,
      _ => null,
    };
    final text = channel == null
        ? null
        : storeListingText(channel.listing, locale);
    final refusal =
        _refusal ??
        switch (result.asData?.value) {
          ApiNotFound() => StoreRefusal.notFound,
          CloudApiSuccess<StoreChannel>() when text != null => null,
          _ => result.isLoading ? null : StoreRefusal.unavailable,
        };
    final error = _failure == null
        ? switch (refusal) {
            StoreRefusal.notFound => l10n.storeLinkNotFound,
            StoreRefusal.signInRequired => l10n.storeLinkSignInRequired,
            StoreRefusal.entitlementRequired =>
              l10n.storeLinkEntitlementRequired,
            StoreRefusal.needsNewerApp => l10n.storeLinkNeedsNewerApp,
            StoreRefusal.withdrawn => l10n.storeLinkWithdrawn,
            StoreRefusal.unavailable => l10n.storeLinkUnavailable,
            null => null,
          }
        : localizeAppFailure(l10n, _failure!);
    final title =
        error ??
        (text == null
            ? l10n.storeLinkOpening
            : l10n.storeLinkConfirmTitle(text.title));
    final signIn = refusal == StoreRefusal.signInRequired;
    final plans = refusal == StoreRefusal.entitlementRequired;

    return PopScope(
      canPop: !_adding,
      child: AppDialogScaffold(
        width: AppDialogWidths.confirm,
        onEscape: _adding ? null : _close,
        header: AppDialogHeader(
          title: title,
          subtitle: error == null ? text?.summary : null,
        ),
        footer: AppDialogFooter(
          equalWidth: true,
          actions: [
            AppButton(
              label: error == null ? l10n.commonCancel : l10n.commonClose,
              size: NeoButtonSize.large,
              fullWidth: true,
              onPressed: _adding ? null : _close,
            ),
            if ((channel != null && error == null) || signIn || plans)
              AppButton(
                label: signIn
                    ? l10n.cloudSignIn
                    : plans
                    ? l10n.storeLinkSeePlans
                    : l10n.agentsAddAction,
                style: NeoButtonVariant.primary,
                size: NeoButtonSize.large,
                fullWidth: true,
                loading: _adding,
                onPressed: _adding
                    ? null
                    : () {
                        if (signIn) {
                          final controller = ref.read(
                            cloudSignInViewModelProvider.notifier,
                          );
                          _close();
                          unawaited(controller.startSignIn(uiLocale: locale));
                        } else if (plans) {
                          _close();
                          unawaited(_openPlans());
                        } else {
                          unawaited(_add(channel!));
                        }
                      },
              ),
          ],
        ),
      ),
    );
  }
}
