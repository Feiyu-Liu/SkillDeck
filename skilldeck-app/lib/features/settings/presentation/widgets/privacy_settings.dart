import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_manager/features/settings/presentation/view_models/analytics_preference.dart';
import 'package:skills_manager/features/settings/presentation/widgets/settings_layout.dart';
import 'package:skills_manager/l10n/l10n.dart';

/// The anonymous usage statistics switch.
///
/// Callers show it only when [analyticsAvailableProvider] is true, so builds
/// that can never send statistics do not offer a choice that does nothing.
class PrivacySettingsGroup extends ConsumerStatefulWidget {
  const PrivacySettingsGroup({super.key});

  @override
  ConsumerState<PrivacySettingsGroup> createState() =>
      _PrivacySettingsGroupState();
}

class _PrivacySettingsGroupState extends ConsumerState<PrivacySettingsGroup> {
  bool _saveFailed = false;

  Future<void> _select(bool enabled) async {
    setState(() => _saveFailed = false);
    final saved = await ref
        .read(analyticsPreferenceProvider.notifier)
        .select(enabled);
    if (!mounted) return;
    setState(() => _saveFailed = !saved);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final enabled = ref.watch(analyticsPreferenceProvider);
    return SettingsGroup(
      key: const Key('privacy-settings'),
      label: l10n.settingsPrivacyGroup,
      children: [
        SettingsRow(
          title: l10n.settingsAnalyticsTitle,
          description: l10n.settingsAnalyticsDescription,
          trailing: NeoSwitch(
            key: const Key('settings-analytics-switch'),
            value: enabled,
            onChanged: (value) => unawaited(_select(value)),
          ),
        ),
        if (_saveFailed)
          SettingsFootnote(
            l10n.settingsAnalyticsSaveFailed,
            key: const Key('settings-analytics-save-failed'),
            icon: LucideIcons.triangleAlert,
          ),
      ],
    );
  }
}
