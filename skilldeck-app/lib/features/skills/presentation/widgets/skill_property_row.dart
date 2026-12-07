import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:skills_manager/shared/theme/app_theme.dart';

/// One labelled row of the property card on a Skill's detail page: a fixed
/// label column, the value, and an optional action at the end.
class SkillPropertyRow extends StatelessWidget {
  const SkillPropertyRow({
    required this.label,
    required this.child,
    this.trailing,
    this.below,
    this.divider = true,
    super.key,
  });

  final String label;
  final Widget child;
  final Widget? trailing;

  /// Content under the value, such as actions that resolve a sync problem.
  final Widget? below;

  /// Draws the rule that separates this row from the one above it.
  final bool divider;

  static const labelWidth = 56.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: divider ? Border(top: BorderSide(color: palette.border)) : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Row(
          crossAxisAlignment: below == null
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: labelWidth,
              child: Padding(
                padding: EdgeInsets.only(top: below == null ? 0 : 3),
                child: Text(
                  label,
                  style: AppTypography.of(context).sectionLabel
                      .copyWith(color: palette.textSecondary),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 24),
                    child: Align(alignment: Alignment.centerLeft, child: child),
                  ),
                  if (below case final below?) ...[
                    const SizedBox(height: AppSpacing.sm),
                    below,
                  ],
                ],
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: AppSpacing.md),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}
