import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:next_ui/next_ui.dart';
import 'package:skills_manager/features/skills/models/skill_source_link.dart';
import 'package:skills_manager/features/skills/models/skills_workspace.dart';
import 'package:skills_manager/features/skills/presentation/widgets/activation_location_label.dart';
import 'package:skills_manager/l10n/l10n.dart';
import 'package:skills_manager/shared/notifications/app_notification.dart';
import 'package:skills_manager/shared/notifications/app_notification_controller.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';
import 'package:skills_manager/shared/widgets/app_tooltip.dart';

/// A Skill's source: a kind tile, a short name that copies the full address,
/// and where the source lives, with an optional action at the end.
class SkillSourceLinkValue extends ConsumerStatefulWidget {
  const SkillSourceLinkValue({required this.source, this.trailing, super.key});

  final SkillSourceProvenance? source;
  final Widget? trailing;

  @override
  ConsumerState<SkillSourceLinkValue> createState() =>
      _SkillSourceLinkValueState();
}

class _SkillSourceLinkValueState extends ConsumerState<SkillSourceLinkValue> {
  bool _copying = false;
  int _operation = 0;

  @override
  void didUpdateWidget(covariant SkillSourceLinkValue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source?.locator != widget.source?.locator ||
        oldWidget.source?.kind != widget.source?.kind) {
      _operation++;
      _copying = false;
    }
  }

  Future<void> _copy(String address) async {
    if (_copying) return;
    _copying = true;
    final operation = ++_operation;
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: address));
      copied = true;
    } on Object {
      // Clipboard errors can contain the original address. Do not log them.
    }
    if (!mounted || operation != _operation) return;
    _copying = false;
    final notifications = ref.read(appNotificationControllerProvider.notifier);
    if (copied) {
      notifications.success(AppNotificationMessage.sourceCopied);
    } else {
      notifications.error(AppNotificationMessage.sourceCopyFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = AppPalette.of(context);
    final typography = AppTypography.of(context);
    final source = widget.source;
    final kind = source?.kind;
    final link = SkillSourceLink.fromSource(source);
    final local =
        kind == WorkspaceSourceKind.local ||
        kind == WorkspaceSourceKind.adoptedSnapshot;
    final summary = link.summary(local: local);
    final kindLabel = switch (kind) {
      WorkspaceSourceKind.git => l10n.sourceKindGit,
      WorkspaceSourceKind.wellKnown => l10n.sourceKindUrl,
      WorkspaceSourceKind.local ||
      WorkspaceSourceKind.adoptedSnapshot => l10n.sourceKindLocal,
      WorkspaceSourceKind.cloudRelease => l10n.browserStoreSources,
      WorkspaceSourceKind.syncedOrigin => l10n.workspaceSourceSynced,
      null => null,
    };
    final place = switch (summary.place) {
      final place? when local => homeRelativePath(place),
      final place => place,
    };
    final detail = kind == WorkspaceSourceKind.cloudRelease
        ? kindLabel
        : [?kindLabel, ?place].join(' · ');
    final style = typography.body.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: palette.textPrimary,
    );
    final managedName = switch (kind) {
      WorkspaceSourceKind.cloudRelease => _releaseName(source!.cloudRelease),
      WorkspaceSourceKind.syncedOrigin when link.copyText == null =>
        l10n.workspaceSourceSynced,
      _ => null,
    };
    final Widget name;
    if (managedName != null) {
      name = Text(
        managedName,
        key: const Key('skill-source-managed'),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    } else if (link.copyText == null) {
      name = Text(
        l10n.workspaceSourceUnavailable,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    } else {
      final label = link.label.isEmpty
          ? l10n.workspaceSourceAddress
          : link.label;
      final actionLabel = l10n.workspaceCopySource(label);
      final buttonTheme = NeoButtonTheme.of(context);
      name = AppTooltip(
        message: actionLabel,
        maxWidth: 480,
        maxLines: null,
        child: NeoButtonTheme(
          data: buttonTheme.copyWith(
            small: buttonTheme.small.copyWith(horizontalPadding: 4),
          ),
          child: AppButton(
            key: const Key('skill-source-link'),
            label: summary.name.isEmpty
                ? l10n.workspaceSourceAddress
                : summary.name,
            semanticsLabel: actionLabel,
            textStyle: style,
            style: NeoButtonVariant.ghost,
            size: NeoButtonSize.small,
            contentAlignment: MainAxisAlignment.start,
            onPressed: () => _copy(link.copyText!),
          ),
        ),
      );
    }
    final showDetail =
        detail != null &&
        detail.isNotEmpty &&
        !(kind == WorkspaceSourceKind.syncedOrigin && managedName != null);
    return Row(
      children: [
        _SourceKindTile(kind: kind),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The ghost button pads its label; pull it back into line.
              Transform.translate(
                offset: Offset(link.copyText == null ? 0 : -4, 0),
                child: name,
              ),
              if (showDetail)
                Text(
                  detail,
                  key: const Key('skill-source-detail'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typography.caption,
                ),
            ],
          ),
        ),
        if (widget.trailing case final trailing?) ...[
          const SizedBox(width: 12),
          trailing,
        ],
      ],
    );
  }
}

class _SourceKindTile extends StatelessWidget {
  const _SourceKindTile({required this.kind});

  final WorkspaceSourceKind? kind;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final icon = switch (kind) {
      WorkspaceSourceKind.git => LucideIcons.gitBranch,
      WorkspaceSourceKind.wellKnown => LucideIcons.link,
      WorkspaceSourceKind.local ||
      WorkspaceSourceKind.adoptedSnapshot => LucideIcons.folderOpen,
      WorkspaceSourceKind.cloudRelease => LucideIcons.store,
      WorkspaceSourceKind.syncedOrigin => LucideIcons.cloud,
      null => LucideIcons.box,
    };
    return Container(
      key: const Key('skill-source-kind-tag'),
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: AppCorners.smooth(
        color: palette.surface,
        radius: AppRadii.md,
        side: BorderSide(color: palette.border),
      ),
      child: Icon(icon, size: 18, color: palette.textPrimary),
    );
  }
}

String _releaseName(WorkspaceCloudReleaseSource? release) {
  final label = release?.displayLabel.trim() ?? '';
  return label.isNotEmpty ? label : release?.slug ?? '';
}
