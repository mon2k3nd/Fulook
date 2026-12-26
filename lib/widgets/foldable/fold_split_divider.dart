import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Resizable split divider between the Fold V2 side panel and camera region.
///
/// - Full 48dp accessible hit target centered on the visual hairline/handle.
/// - Exposes TalkBack custom actions (`1/3`, `2/5`, collapse, swap side).
/// - Never alters camera lifecycle while dragging.
class FoldSplitDivider extends StatefulWidget {
  const FoldSplitDivider({
    super.key,
    required this.decision,
    required this.onFractionChanged,
    required this.onFractionCommitted,
    required this.onCollapse,
    required this.onSwapSide,
  });

  final FoldLayoutDecision decision;
  final ValueChanged<double> onFractionChanged;
  final ValueChanged<double> onFractionCommitted;
  final VoidCallback onCollapse;
  final VoidCallback onSwapSide;

  @override
  State<FoldSplitDivider> createState() => _FoldSplitDividerState();
}

class _FoldSplitDividerState extends State<FoldSplitDivider> {
  bool _dragging = false;
  double _currentFraction = 0.36;

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final d = widget.decision;
    if (!d.canDragDivider) return const SizedBox.shrink();

    final availW = d.safeRect.width > 1.0 ? d.safeRect.width : 1.0;

    return Semantics(
      label: AppStrings.t('Thanh chia vùng màn hình', 'Split panel divider'),
      hint: AppStrings.t(
        'Kéo sang trái hoặc phải để đổi tỷ lệ bảng bên',
        'Drag left or right to resize side panel',
      ),
      customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
        CustomSemanticsAction(
          label: AppStrings.t('Tỷ lệ 1/3', '1/3 split'),
        ): () {
          final target = FoldLayoutPolicy.presetOneThird
              .clamp(d.minPanelFraction, d.maxPanelFraction);
          widget.onFractionChanged(target);
          widget.onFractionCommitted(target);
        },
        CustomSemanticsAction(
          label: AppStrings.t('Tỷ lệ 2/5', '2/5 split'),
        ): () {
          final target = FoldLayoutPolicy.presetTwoFifths
              .clamp(d.minPanelFraction, d.maxPanelFraction);
          widget.onFractionChanged(target);
          widget.onFractionCommitted(target);
        },
        CustomSemanticsAction(
          label: AppStrings.t('Thu gọn bảng bên', 'Collapse side panel'),
        ): widget.onCollapse,
        CustomSemanticsAction(
          label: AppStrings.t('Đổi cạnh bảng bên', 'Swap panel side'),
        ): widget.onSwapSide,
      },
      child: GestureDetector(
        key: const ValueKey('fold_v2_split_divider'),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) {
          HapticFeedback.selectionClick();
          _currentFraction = d.effectivePanelFraction;
          setState(() => _dragging = true);
        },
        onHorizontalDragUpdate: (details) {
          final sign = d.panelSide == FoldPanelSide.left ? 1.0 : -1.0;
          final next = (_currentFraction + (details.delta.dx * sign) / availW)
              .clamp(d.minPanelFraction, d.maxPanelFraction);
          _currentFraction = next;
          widget.onFractionChanged(next);
        },
        onHorizontalDragEnd: (_) {
          setState(() => _dragging = false);
          widget.onFractionCommitted(_currentFraction);
        },
        onHorizontalDragCancel: () {
          setState(() => _dragging = false);
          widget.onFractionCommitted(_currentFraction);
        },
        child: SizedBox(
          width: FoldLayoutPolicy.dividerTouchTargetWidth,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: _dragging ? 5.0 : 3.5,
              height: _dragging ? 56.0 : 38.0,
              decoration: BoxDecoration(
                color: _dragging
                    ? colors.ink.withValues(alpha: 0.72)
                    : colors.ink2.withValues(alpha: 0.34),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
