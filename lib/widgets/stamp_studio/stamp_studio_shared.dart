import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/theme/fulook_theme.dart';

class StampStyleMeta {
  final int index;
  final String title;
  final String shortName;
  final String subtitle;

  const StampStyleMeta({
    required this.index,
    required this.title,
    required this.shortName,
    required this.subtitle,
  });
}

List<StampStyleMeta> get kStampStyles => [
  StampStyleMeta(
    index: 0,
    title: AppStrings.t('1. Hiện đại', '1. Modern'),
    shortName: AppStrings.t('Hiện đại', 'Modern'),
    subtitle: AppStrings.t(
      'Đồng hồ lớn, thanh nhấn màu và địa chỉ',
      'Large clock, accent bar, and address',
    ),
  ),
  StampStyleMeta(
    index: 1,
    title: AppStrings.t('2. Tối giản', '2. Minimal'),
    shortName: AppStrings.t('Tối giản', 'Minimal'),
    subtitle: AppStrings.t(
      'Một cột gọn nhẹ, ít che khung hình',
      'Compact single column, minimal frame coverage',
    ),
  ),
  StampStyleMeta(
    index: 2,
    title: AppStrings.t('3. Kỹ thuật', '3. Technical'),
    shortName: AppStrings.t('Kỹ thuật', 'Technical'),
    subtitle: AppStrings.t(
      'Chữ đơn cách hiển thị tọa độ, cao độ & la bàn',
      'Monospace coordinates, altitude & compass',
    ),
  ),
  StampStyleMeta(
    index: 3,
    title: AppStrings.t('4. Nghiệm thu', '4. Inspection'),
    shortName: AppStrings.t('Nghiệm thu', 'Inspection'),
    subtitle: AppStrings.t(
      'Thẻ dự án, người chụp & ghi chú',
      'Project card, inspector & field note',
    ),
  ),
  StampStyleMeta(
    index: 4,
    title: AppStrings.t('5. Bản đồ mini', '5. Mini Map'),
    shortName: AppStrings.t('Bản đồ mini', 'Mini Map'),
    subtitle: AppStrings.t(
      'Khung tọa độ mini kèm thông tin vị trí',
      'Mini map frame with location details',
    ),
  ),
];

const List<int> kAccentSwatches = [
  0xFFFFFFFF,
  0xFFFBBF24,
  0xFF38BDF8,
  0xFF10B981,
  0xFFF43F5E,
];

Widget stampInsetDivider(FulookColors c, {double indent = 4}) {
  return Divider(
    height: 1,
    thickness: 0.5,
    indent: indent,
    endIndent: 4,
    color: c.hairline,
  );
}

SliderThemeData stampSliderTheme(FulookColors c) {
  return SliderThemeData(
    activeTrackColor: c.skyDeep,
    inactiveTrackColor: c.bgControl,
    thumbColor: Colors.white,
    overlayColor: c.skyDeep.withValues(alpha: 0.14),
    trackHeight: 4,
    thumbShape: const RoundSliderThumbShape(
      enabledThumbRadius: 9.5,
      elevation: 2.0,
    ),
  );
}

class StampTactilePressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const StampTactilePressScale({
    super.key,
    required this.child,
    required this.onTap,
  });

  @override
  State<StampTactilePressScale> createState() => _StampTactilePressScaleState();
}

class _StampTactilePressScaleState extends State<StampTactilePressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: Duration(milliseconds: _pressed ? 80 : 160),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

class StampResetPill extends StatelessWidget {
  final FulookColors c;
  final String label;
  final VoidCallback onTap;

  const StampResetPill({
    super.key,
    required this.c,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return StampTactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
          decoration: BoxDecoration(
            color: c.bgControl,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.restart_alt_rounded, size: 13, color: c.skyText),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.skyText,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StampSectionLabel extends StatelessWidget {
  final FulookColors c;
  final String title;
  final Widget? trailing;

  const StampSectionLabel({
    super.key,
    required this.c,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Flexible(
              fit: FlexFit.loose,
              child: trailing!,
            ),
          ],
        ],
      ),
    );
  }
}

class StampCardContainer extends StatelessWidget {
  final FulookColors c;
  final Widget child;

  const StampCardContainer({
    super.key,
    required this.c,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: Colors.transparent, child: child);
  }
}

class StampSwitchRow extends StatelessWidget {
  final FulookColors c;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool compact;
  final bool showProBadge;

  const StampSwitchRow({
    super.key,
    required this.c,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.compact = false,
    this.showProBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final titleText = Text(
      title,
      style: TextStyle(
        color: c.ink,
        fontSize: compact ? 13 : 14,
        fontWeight: FontWeight.w500,
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          HapticFeedback.selectionClick();
          onChanged(!value);
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 50),
          child: Padding(
            padding: EdgeInsets.fromLTRB(4, compact ? 9 : 11, 4, compact ? 9 : 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showProBadge)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            titleText,
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.skyDeep,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'PRO',
                                style: TextStyle(
                                  color: c.onAccent,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        titleText,
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 11.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FulookIosSwitch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
