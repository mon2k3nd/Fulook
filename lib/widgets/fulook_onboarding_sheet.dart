import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/theme/fulook_theme.dart';

Future<void> showFulookOnboarding(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => const FulookOnboardingDialog(),
  );
}

class _OnboardingSlide {
  final IconData icon;
  final String title;
  final String subtitle;

  const _OnboardingSlide({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

List<_OnboardingSlide> get _onboardingSlides => <_OnboardingSlide>[
      _OnboardingSlide(
        icon: Icons.gps_fixed_rounded,
        title: AppStrings.t('Tem GPS & Cao độ 0m', 'GPS Stamp & 0m Altitude'),
        subtitle: AppStrings.t(
          'Gắn tọa độ, địa chỉ, thời gian và cao độ 0m trực tiếp lên ảnh theo thời gian thực.',
          'Embed coordinates, address, timestamp, and 0m altitude onto photos in real time.',
        ),
      ),
      _OnboardingSlide(
        icon: Icons.verified_user_rounded,
        title: AppStrings.t('Chống giả mạo SHA-256', 'SHA-256 Tamper Protection'),
        subtitle: AppStrings.t(
          'Ký số SHA-256 giúp xác thực nguồn gốc và bảo vệ tính toàn vẹn của ảnh hiện trường.',
          'SHA-256 signing verifies origin and protects the integrity of field photos.',
        ),
      ),
      _OnboardingSlide(
        icon: Icons.document_scanner_rounded,
        title: AppStrings.t('Scan Tài liệu', 'Document Scan'),
        subtitle: AppStrings.t(
          'Tự nhận diện viền giấy, căn phẳng phối cảnh và xuất PDF nhiều trang sắc nét.',
          'Auto-detect document edges, flatten perspective, and export crisp multi-page PDFs.',
        ),
      ),
      _OnboardingSlide(
        icon: Icons.compare_rounded,
        title: AppStrings.t('So sánh Trước–Sau', 'Before–After Compare'),
        subtitle: AppStrings.t(
          'Chồng mờ ảnh gốc để căn đúng góc chụp và đối chiếu hiện trường Trước – Sau.',
          'Overlay the reference photo to align the exact angle and compare Before – After.',
        ),
      ),
      _OnboardingSlide(
        icon: Icons.map_rounded,
        title: AppStrings.t('Bản đồ Offline & Thư viện', 'Offline Map & Gallery'),
        subtitle: AppStrings.t(
          'Xem lại vị trí từng bức ảnh trên bản đồ và quản lý album ngay cả khi ngoại tuyến.',
          'Review every photo’s location on the map and manage albums even offline.',
        ),
      ),
    ];

class FulookOnboardingDialog extends StatefulWidget {
  const FulookOnboardingDialog({super.key});

  @override
  State<FulookOnboardingDialog> createState() => _FulookOnboardingDialogState();
}

class _FulookOnboardingDialogState extends State<FulookOnboardingDialog> {
  int _index = 0;

  void _next() {
    HapticFeedback.selectionClick();
    if (_index < _onboardingSlides.length - 1) {
      setState(() => _index++);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _prev() {
    if (_index <= 0) return;
    HapticFeedback.selectionClick();
    setState(() => _index--);
  }

  void _skip() {
    HapticFeedback.selectionClick();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final media = MediaQuery.sizeOf(context);
    final compact = media.height < 520 || media.width < 340;
    final slides = _onboardingSlides;
    final slide = slides[_index];
    final isLast = _index == slides.length - 1;

    return SafeArea(
      child: Center(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 20,
            vertical: compact ? 10 : 16,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              maxHeight: math.min(540.0, media.height * 0.88),
            ),
            child: Material(
              key: const ValueKey('fulook_onboarding_dialog'),
              color: c.bgElevated,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: c.hairline, width: 1.0),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 14 : 18,
                      compact ? 10 : 14,
                      compact ? 10 : 12,
                      4,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: c.bgControl,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: c.hairline),
                          ),
                          child: Text(
                            '${_index + 1}/${slides.length}',
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          key: const ValueKey('onboarding_skip_btn'),
                          onPressed: _skip,
                          style: TextButton.styleFrom(
                            foregroundColor: c.ink2,
                            minimumSize: const Size(48, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: Text(AppStrings.t('Bỏ qua', 'Skip')),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragEnd: (details) {
                        final vx = details.primaryVelocity ?? 0.0;
                        if (vx < -180) {
                          if (_index < slides.length - 1) _next();
                        } else if (vx > 180) {
                          _prev();
                        }
                      },
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 18 : 24,
                          compact ? 6 : 12,
                          compact ? 18 : 24,
                          compact ? 8 : 14,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: Column(
                            key: ValueKey('onboarding_slide_$_index'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: compact ? 56 : 72,
                                height: compact ? 56 : 72,
                                decoration: BoxDecoration(
                                  color: c.skyDeep.withValues(alpha: 0.12),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: c.skyDeep.withValues(alpha: 0.28),
                                    width: 1.2,
                                  ),
                                ),
                                child: Icon(
                                  slide.icon,
                                  size: compact ? 28 : 34,
                                  color: c.skyDeep,
                                ),
                              ),
                              SizedBox(height: compact ? 12 : 18),
                              Text(
                                slide.title,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: compact ? 17 : 20,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25,
                                ),
                              ),
                              SizedBox(height: compact ? 6 : 10),
                              Text(
                                slide.subtitle,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: compact ? 13 : 14,
                                  fontWeight: FontWeight.w400,
                                  height: 1.42,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 16 : 20,
                      compact ? 6 : 10,
                      compact ? 16 : 20,
                      compact ? 12 : 18,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(
                            slides.length,
                            (i) {
                              final active = i == _index;
                              return GestureDetector(
                                onTap: () => setState(() => _index = i),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  width: active ? 20 : 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? c.skyDeep
                                        : c.ink2.withValues(alpha: 0.28),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        SizedBox(height: compact ? 10 : 14),
                        SizedBox(
                          width: double.infinity,
                          height: compact ? 42 : 46,
                          child: FilledButton(
                            key: const ValueKey('onboarding_next_btn'),
                            onPressed: _next,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.skyDeep,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Text(
                              isLast
                                  ? AppStrings.t('Bắt đầu', 'Get Started')
                                  : AppStrings.t('Tiếp', 'Next'),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
