import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_manager/features/translation/data/repositories/app_translation_repository.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_translation/skills_translation.dart';

/// A button that fetches the Provider's models and lets one be chosen.
///
/// Every opening calls [onFetch] again, so the list always belongs to the
/// endpoint and key now in the form.
class TranslationModelPicker extends StatefulWidget {
  const TranslationModelPicker({
    required this.selectedModel,
    required this.onFetch,
    required this.onSelected,
    super.key,
  });

  /// The model the form would use now.
  final String selectedModel;

  /// Null while the form cannot be used.
  final Future<AppTranslationModelsResult> Function()? onFetch;
  final ValueChanged<String> onSelected;

  @override
  State<TranslationModelPicker> createState() => _TranslationModelPickerState();
}

class _TranslationModelPickerState extends State<TranslationModelPicker> {
  static const _messageHeight = 148.0;
  static const _maximumHeight = 300.0;

  double _height = _messageHeight;

  void _fitTo(AppTranslationModelsResult? result) {
    final count = result?.models.length ?? 0;
    // One 38-point row per model below the search field and panel padding.
    final height = count == 0
        ? _messageHeight
        : (count * 38.0 + 54).clamp(_messageHeight, _maximumHeight);
    if (mounted && height != _height) setState(() => _height = height);
  }

  @override
  Widget build(BuildContext context) => MorphingMenuButton(
    key: const Key('translation-fetch-models'),
    icon: LucideIcons.refreshCw,
    label: context.l10n.translationFetchModels,
    enabled: widget.onFetch != null,
    enableDragResize: false,
    direction: MorphingMenuDirection.down,
    alignment: MorphingMenuAlignment.end,
    expandedWidth: 300,
    expandedHeight: _height,
    onExpandedChanged: (expanded) {
      if (expanded) _fitTo(null);
    },
    contentBuilder: (_, close) => _ModelPanel(
      selectedModel: widget.selectedModel,
      onFetch: widget.onFetch,
      onResult: _fitTo,
      onSelected: (model) {
        widget.onSelected(model);
        close();
      },
    ),
  );
}

class _ModelPanel extends StatefulWidget {
  const _ModelPanel({
    required this.selectedModel,
    required this.onFetch,
    required this.onResult,
    required this.onSelected,
  });

  final String selectedModel;
  final Future<AppTranslationModelsResult> Function()? onFetch;

  /// Reports each new state, with null for a running request.
  final ValueChanged<AppTranslationModelsResult?> onResult;
  final ValueChanged<String> onSelected;

  @override
  State<_ModelPanel> createState() => _ModelPanelState();
}

class _ModelPanelState extends State<_ModelPanel> {
  final _query = TextEditingController();

  /// Null while a request is running.
  AppTranslationModelsResult? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final result = await widget.onFetch?.call();
    // Closing the panel drops a late result.
    if (!mounted) return;
    setState(() => _result = result);
    widget.onResult(result);
  }

  void _retry() {
    setState(() => _result = null);
    widget.onResult(null);
    unawaited(_fetch());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final result = _result;
    if (result == null) {
      return _PanelMessage(
        key: const Key('translation-models-loading'),
        leading: const CupertinoActivityIndicator(radius: 9),
        text: l10n.translationModelsLoading,
      );
    }
    if (result.failureCode case final code?) {
      return _PanelMessage(
        key: const Key('translation-models-failure'),
        text: _failureText(context, code),
        onRetry: _retry,
      );
    }
    if (result.models.isEmpty) {
      return _PanelMessage(
        key: const Key('translation-models-empty'),
        text: l10n.translationModelsEmpty,
        onRetry: _retry,
      );
    }
    return _buildList(context, result.models);
  }

  Widget _buildList(BuildContext context, List<String> models) {
    final colors = AppPalette.of(context);
    final needle = _query.text.trim().toLowerCase();
    final matches = [
      for (final model in models)
        if (model.toLowerCase().contains(needle)) model,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoTextField(
          key: const Key('translation-models-search'),
          controller: _query,
          autofocus: true,
          placeholder: context.l10n.translationModelsSearch,
          style: AppTypography.of(context).control,
          prefix: Padding(
            padding: const EdgeInsets.only(left: AppSpacing.sm),
            child: Icon(
              LucideIcons.search,
              size: AppSizes.iconXs,
              color: colors.textMuted,
            ),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (matches.length == 1) widget.onSelected(matches.single);
          },
        ),
        const SizedBox(height: AppSpacing.xs),
        Expanded(
          child: matches.isEmpty
              ? _PanelMessage(text: context.l10n.translationModelsNoMatch)
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: matches.length,
                  itemBuilder: (context, index) => AppMorphingMenuOption(
                    key: ValueKey('translation-model-${matches[index]}'),
                    label: matches[index],
                    selected: matches[index] == widget.selectedModel,
                    onPressed: () => widget.onSelected(matches[index]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _PanelMessage extends StatelessWidget {
  const _PanelMessage({
    required this.text,
    this.leading,
    this.onRetry,
    super.key,
  });

  final String text;
  final Widget? leading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading case final leading?) ...[
            leading,
            const SizedBox(height: AppSpacing.sm),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppTypography.of(context).caption,
          ),
          if (onRetry case final onRetry?) ...[
            const SizedBox(height: AppSpacing.md),
            AppButton(
              key: const Key('translation-models-retry'),
              label: context.l10n.commonRetry,
              icon: LucideIcons.refreshCw,
              size: NeoButtonSize.small,
              onPressed: onRetry,
            ),
          ],
        ],
      ),
    ),
  );
}

String _failureText(BuildContext context, String code) {
  final l10n = context.l10n;
  return switch (code) {
    AppTranslationModelsResult.unsupported => l10n.translationModelsUnsupported,
    'credential_required' => l10n.translationTestFailedCredentialRequired,
    'credential_unavailable' => l10n.translationModelsAuthentication,
    'invalid_configuration' => l10n.translationModelsConfiguration,
    _ => switch (TranslationFailureCode.values.asNameMap()[code]) {
      TranslationFailureCode.authenticationFailed ||
      TranslationFailureCode.accessDenied =>
        l10n.translationModelsAuthentication,
      TranslationFailureCode.rateLimited =>
        l10n.translationTestFailedRateLimited,
      TranslationFailureCode.networkUnavailable ||
      TranslationFailureCode.providerUnavailable ||
      TranslationFailureCode.timedOut => l10n.translationTestFailedNetwork,
      TranslationFailureCode.requestRejected => l10n.translationModelsRejected,
      _ => l10n.translationModelsUnknown,
    },
  };
}
