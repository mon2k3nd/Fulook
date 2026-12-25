import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

enum _ProComparisonFilter { all, proOnly, freeOnly }

enum ProTierAvailability { included, limited, unavailable }

class ProFeatureRowData {
  final String title;
  final String? detail;
  final ProTierAvailability freeAvailability;
  final String? freeLabel;
  final String? proLabel;

  const ProFeatureRowData({
    required this.title,
    this.detail,
    required this.freeAvailability,
    this.freeLabel,
    this.proLabel,
  });

  bool get isProUpgrade => freeAvailability != ProTierAvailability.included;
  bool get isIncludedInFree => freeAvailability == ProTierAvailability.included;
}

class ProFeatureCategoryData {
  final String id;
  final IconData icon;
  final String title;
  final List<ProFeatureRowData> items;

  const ProFeatureCategoryData({
    required this.id,
    required this.icon,
    required this.title,
    required this.items,
  });
}

typedef _ProHighlightItem = ({
  IconData icon,
  String title,
  String subtitle,
});

/// Clean, high-clarity Fulook Pro details & plan screen opened from Settings.
///
/// Leads with the 6 core Pro benefits and plan cards, keeps the full Free-vs-Pro
/// matrix cleanly collapsible on demand, places legal links inside the scroll
/// body, and keeps the bottom CTA dock ultra-slim (~68px + safe area).
class FulookProComparisonScreen extends StatefulWidget {
  const FulookProComparisonScreen({super.key});

  /// Concise, user-friendly comparison inventory aligned 100% with runtime
  /// Pro gates.
  static List<ProFeatureCategoryData> buildCatalog() => [
        ProFeatureCategoryData(
          id: 'experience',
          icon: Icons.block_rounded,
          title: AppStrings.t('Trải nghiệm & Quảng cáo', 'Experience & Ads'),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Không quảng cáo 100% (không banner, không xen ngang)',
                '100% ad-free (no banners or interruptions)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                '3 giao diện sáng/tối & Nhắc nhở thời tiết 21:00',
                '3 themes & Daily 21:00 weather summary',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'stamp',
          icon: Icons.style_outlined,
          title: AppStrings.t('Tem GPS & Bản đồ mini', 'GPS Stamp & Mini-Map'),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                '4 kiểu tem, tọa độ, địa chỉ, la bàn, cao độ & ghi chú',
                '4 stamp layouts, coordinates, address, compass & notes',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Bản đồ mini trên ảnh & Ghim vị trí tùy chỉnh',
                'Mini-map on photos & Custom map pin',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chỉnh ngày giờ, địa chỉ & Tải Logo riêng',
                'Custom date/time, custom address & own brand logo',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Ẩn tem GPS hoặc ẩn từng dòng thông tin bắt buộc',
                'Hide GPS stamp or individual mandatory fields',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Cảm biến Áp suất khí quyển & Nhiệt độ trên tem',
                'Barometric pressure & temperature on stamp',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'scan_pdf',
          icon: Icons.picture_as_pdf_outlined,
          title: AppStrings.t('Quét tài liệu & PDF', 'Scan & PDF Reports'),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Quét tài liệu 1 trang, cắt góc & lưu ảnh quét',
                'Single-page document scan, crop & save image',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Quét nhiều trang liên tiếp & Xuất tệp PDF',
                'Multi-page document scanning & PDF export',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Xuất báo cáo PDF hiện trường từ Thư viện',
                'Export field PDF reports from Gallery',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'camera_gallery',
          icon: Icons.photo_library_outlined,
          title: AppStrings.t('Máy ảnh & Thư viện', 'Camera & Gallery'),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Chụp ảnh, quay 4K, 0.5× góc rộng & Trước–Sau',
                'Photo, 4K video, 0.5× ultrawide & Before–After',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Lưu song song ảnh gốc sạch không tem',
                'Save parallel unstamped original photo',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Đóng tem GPS lên ảnh cũ & Làm nét chuyên sâu',
                'Add GPS stamp to existing photos & Pro sharpen',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tạo Album quản lý ảnh theo dự án',
                'Custom project Albums',
              ),
              freeAvailability: ProTierAvailability.limited,
              freeLabel: AppStrings.t('1 album', '1 album'),
              proLabel: AppStrings.t('Không giới hạn', 'Unlimited'),
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'security_gps',
          icon: Icons.verified_user_outlined,
          title: AppStrings.t('Định vị & Xác thực', 'GPS & Verification'),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Bản đồ ảnh offline, chống giả GPS & xác thực từng ảnh',
                'Offline photo map, anti-fake GPS & per-photo verify',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Kiểm tra toàn vẹn hàng loạt & Đọc thông số ảnh nhập ngoài',
                'Batch library integrity audit & external photo inspection',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: Platform.isIOS
                  ? AppStrings.t(
                      'Cảm biến áp suất khí quyển & thời tiết hiện trường',
                      'Barometer pressure sensor & live field weather',
                    )
                  : AppStrings.t(
                      'Biểu đồ vệ tinh trực tiếp & cường độ tín hiệu GPS',
                      'Live satellite sky view & GPS signal radar',
                    ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
      ];

  static List<_ProHighlightItem> _buildHighlights() => [
        (
          icon: Icons.block_rounded,
          title: AppStrings.t('Không quảng cáo 100%', '100% Ad-Free'),
          subtitle: AppStrings.t(
            'Không banner, không quảng cáo làm gián đoạn lúc chụp.',
            'No banners or interruptions while working in the field.',
          ),
        ),
        (
          icon: Icons.map_outlined,
          title: AppStrings.t(
            'Bản đồ mini & Ghim vị trí tùy chỉnh',
            'Mini-Map & Custom Map Pin',
          ),
          subtitle: AppStrings.t(
            'Hiển thị bản đồ trên ảnh, chọn góc đặt và kéo ghim tự do.',
            'Show a live map on photos and drag the map pin anywhere.',
          ),
        ),
        (
          icon: Icons.tune_rounded,
          title: AppStrings.t(
            'Tùy biến Tem nâng cao & Logo riêng',
            'Custom Stamp, Date, Address & Logo',
          ),
          subtitle: AppStrings.t(
            'Chỉnh ngày giờ, địa chỉ, ẩn dòng tem, gắn logo công ty & áp suất.',
            'Edit date/time & address, hide stamp lines, add own logo & sensors.',
          ),
        ),
        (
          icon: Icons.picture_as_pdf_outlined,
          title: AppStrings.t(
            'Quét nhiều trang & Xuất báo cáo PDF',
            'Multi-Page Scan & PDF Reports',
          ),
          subtitle: AppStrings.t(
            'Gộp nhiều trang tài liệu thành 1 PDF và xuất báo cáo hiện trường.',
            'Combine multi-page scans and export field photo PDF reports.',
          ),
        ),
        (
          icon: Icons.photo_library_outlined,
          title: AppStrings.t(
            'Lưu ảnh gốc, Đóng tem ảnh cũ & Album',
            'Original Backup, Retro-Stamp & Albums',
          ),
          subtitle: AppStrings.t(
            'Giữ song song ảnh gốc không chữ, đóng tem lại & tạo album không giới hạn.',
            'Keep clean originals, stamp existing photos & unlimited albums.',
          ),
        ),
        (
          icon: Icons.verified_user_outlined,
          title: Platform.isIOS
              ? AppStrings.t(
                  'Kiểm tra hàng loạt & Cảm biến hiện trường',
                  'Batch Audit & Field Sensors',
                )
              : AppStrings.t(
                  'Kiểm tra hàng loạt & Biểu đồ vệ tinh',
                  'Batch Audit & Satellite Sky View',
                ),
          subtitle: Platform.isIOS
              ? AppStrings.t(
                  'Đối soát xác thực cả thư viện nhanh và ghi áp suất, thời tiết trực tiếp.',
                  'Verify your whole library at once and stamp live barometer & weather.',
                )
              : AppStrings.t(
                  'Đối soát xác thực cả thư viện nhanh và xem tín hiệu vệ tinh trực tiếp.',
                  'Verify your whole library at once and view live GPS satellites.',
                ),
        ),
      ];

  @override
  State<FulookProComparisonScreen> createState() =>
      _FulookProComparisonScreenState();
}

class _FulookProComparisonScreenState extends State<FulookProComparisonScreen> {
  int _selectedPlan = 1; // 0 = Monthly, 1 = Yearly (recommended), 2 = Lifetime
  bool _showFullMatrix = false;
  _ProComparisonFilter _filter = _ProComparisonFilter.proOnly;

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final media = MediaQuery.of(context);
    final plans = ProService.plans;
    final selectedPlan = plans[_selectedPlan.clamp(0, plans.length - 1)];
    final catalog = FulookProComparisonScreen.buildCatalog();
    final highlights = FulookProComparisonScreen._buildHighlights();
    final allItems = catalog.expand((cat) => cat.items).toList(growable: false);
    final totalCount = allItems.length;
    final proCount = allItems.where((e) => e.isProUpgrade).length;
    final freeCount = allItems.where((e) => e.isIncludedInFree).length;

    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final pro = ProService.instance;
        final isPro = pro.isPro;
        final selectedPrice =
            pro.priceForSku(selectedPlan.sku) ?? selectedPlan.fallbackPrice;

        final filteredCatalog = <ProFeatureCategoryData>[];
        if (_showFullMatrix) {
          for (final cat in catalog) {
            final matching = cat.items.where((item) {
              return switch (_filter) {
                _ProComparisonFilter.all => true,
                _ProComparisonFilter.proOnly => item.isProUpgrade,
                _ProComparisonFilter.freeOnly => item.isIncludedInFree,
              };
            }).toList(growable: false);
            if (matching.isNotEmpty) {
              filteredCatalog.add(
                ProFeatureCategoryData(
                  id: cat.id,
                  icon: cat.icon,
                  title: cat.title,
                  items: matching,
                ),
              );
            }
          }
        }

        return Scaffold(
          key: const ValueKey('pro_full_comparison_screen'),
          backgroundColor: c.bgChrome,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildHeader(c, isPro: isPro),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildHeroHeader(c, isPro: isPro),
                            const SizedBox(height: 16),
                            _buildHighlightsCard(c, highlights),
                            if (!isPro) ...[
                              const SizedBox(height: 18),
                              _buildPlansSection(c, pro, plans),
                            ],
                            const SizedBox(height: 14),
                            _buildMatrixToggle(
                              c,
                              totalCount: totalCount,
                              proCount: proCount,
                              freeCount: freeCount,
                              filteredCatalog: filteredCatalog,
                            ),
                            const SizedBox(height: 16),
                            _buildFooterLegalSection(c, pro: pro, isPro: isPro),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _buildSlimBottomBar(
                  c,
                  pro: pro,
                  isPro: isPro,
                  selectedPlan: selectedPlan,
                  selectedPrice: selectedPrice,
                  bottomInset: media.padding.bottom,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(FulookColors c, {required bool isPro}) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.7)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
              tooltip: AppStrings.t('Quay lại', 'Back'),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 19,
              ),
            ),
          ),
          Expanded(
            child: Text(
              'Fulook Pro',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isPro ? c.skyDeep : c.bgControl,
                borderRadius: BorderRadius.circular(999),
                border: isPro ? null : Border.all(color: c.hairline),
              ),
              child: Text(
                isPro ? 'PRO' : 'FREE',
                style: TextStyle(
                  color: isPro ? c.onAccent : c.ink2,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroHeader(FulookColors c, {required bool isPro}) {
    return Column(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: isPro
                ? c.emerald.withValues(alpha: 0.14)
                : c.skyDeep.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isPro
                  ? c.emerald.withValues(alpha: 0.32)
                  : c.skyDeep.withValues(alpha: 0.25),
            ),
          ),
          child: Icon(
            isPro ? Icons.verified_rounded : Icons.workspace_premium_rounded,
            color: isPro ? c.emerald : c.skyDeep,
            size: 28,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          isPro
              ? AppStrings.t(
                  'Fulook Pro đang hoạt động',
                  'Fulook Pro is Active',
                )
              : AppStrings.t(
                  'Nâng cấp lên Fulook Pro',
                  'Upgrade to Fulook Pro',
                ),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: c.ink,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 5),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            isPro
                ? AppStrings.t(
                    'Toàn bộ tính năng chuyên nghiệp và trải nghiệm không quảng cáo đã được mở khóa.',
                    'Every pro tool and the 100% ad-free experience are unlocked on this device.',
                  )
                : AppStrings.t(
                    'Gỡ bỏ quảng cáo và mở khóa trọn bộ công cụ bản đồ, tem nâng cao & xuất PDF.',
                    'Remove ads and unlock mini-maps, custom stamps, and PDF reports.',
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink2,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHighlightsCard(
    FulookColors c,
    List<_ProHighlightItem> highlights,
  ) {
    return Container(
      key: const ValueKey('pro_highlights_card'),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.hairline, width: 0.85),
      ),
      child: Column(
        children: [
          for (int i = 0; i < highlights.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.7,
                indent: 56,
                endIndent: 14,
                color: c.hairline.withValues(alpha: 0.75),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      highlights[i].icon,
                      size: 17,
                      color: c.skyDeep,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          highlights[i].title,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 13.8,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          highlights[i].subtitle,
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPlansSection(
    FulookColors c,
    ProService pro,
    List<ProPlanOption> plans,
  ) {
    return Column(
      key: const ValueKey('pro_full_plans_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            AppStrings.t('CHỌN GÓI PHÙ HỢP', 'CHOOSE YOUR PLAN'),
            style: TextStyle(
              color: c.muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
        for (int i = 0; i < plans.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              key: ValueKey('pro_full_plan_$i'),
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _selectedPlan = i);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: _selectedPlan == i ? c.skyTint : c.bgCard,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: _selectedPlan == i ? c.skyDeep : c.hairline,
                    width: _selectedPlan == i ? 1.8 : 0.9,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _selectedPlan == i
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 20,
                      color: _selectedPlan == i ? c.skyDeep : c.muted,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                plans[i].title,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (plans[i].badge != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _selectedPlan == i
                                        ? c.skyDeep
                                        : c.skyDeep.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    plans[i].badge!,
                                    style: TextStyle(
                                      color: _selectedPlan == i
                                          ? c.onAccent
                                          : c.skyDeep,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            plans[i].subtitle,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.8,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 118),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          pro.priceForSku(plans[i].sku) ??
                              plans[i].fallbackPrice,
                          maxLines: 1,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMatrixToggle(
    FulookColors c, {
    required int totalCount,
    required int proCount,
    required int freeCount,
    required List<ProFeatureCategoryData> filteredCatalog,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 0.85),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('pro_toggle_full_matrix_btn'),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _showFullMatrix = !_showFullMatrix);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  Icon(Icons.compare_arrows_rounded, size: 19, color: c.skyDeep),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.t(
                        'Xem bảng so sánh chi tiết Free & Pro',
                        'Compare Free & Pro in detail',
                      ),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _showFullMatrix
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: c.ink2,
                  ),
                ],
              ),
            ),
          ),
          if (_showFullMatrix) ...[
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: _buildFilterBar(
                c,
                totalCount: totalCount,
                proCount: proCount,
                freeCount: freeCount,
              ),
            ),
            for (int i = 0; i < filteredCatalog.length; i++) ...[
              _buildCategorySection(c, filteredCatalog[i]),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildFilterBar(
    FulookColors c, {
    required int totalCount,
    required int proCount,
    required int freeCount,
  }) {
    Widget tab({
      required Key key,
      required String label,
      required _ProComparisonFilter value,
    }) {
      final active = _filter == value;
      return Expanded(
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_filter == value) return;
            HapticFeedback.selectionClick();
            setState(() => _filter = value);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            decoration: BoxDecoration(
              color: active ? c.bgCard : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: active ? c.ink : c.ink2,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          tab(
            key: const ValueKey('pro_filter_pro_only'),
            label: AppStrings.t('Chỉ Pro ($proCount)', 'Pro ($proCount)'),
            value: _ProComparisonFilter.proOnly,
          ),
          tab(
            key: const ValueKey('pro_filter_free_only'),
            label: AppStrings.t('Miễn phí ($freeCount)', 'Free ($freeCount)'),
            value: _ProComparisonFilter.freeOnly,
          ),
          tab(
            key: const ValueKey('pro_filter_all'),
            label: AppStrings.t('Tất cả ($totalCount)', 'All ($totalCount)'),
            value: _ProComparisonFilter.all,
          ),
        ],
      ),
    );
  }

  Widget _buildCategorySection(FulookColors c, ProFeatureCategoryData category) {
    return Column(
      key: ValueKey('pro_cat_${category.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: c.bgElevated,
          padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
          child: Row(
            children: [
              Icon(category.icon, size: 15, color: c.skyDeep),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  category.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  'Free',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  'PRO',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.skyDeep,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (int i = 0; i < category.items.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 0.6,
              indent: 12,
              endIndent: 12,
              color: c.hairline.withValues(alpha: 0.65),
            ),
          _buildFeatureRow(c, category.items[i]),
        ],
      ],
    );
  }

  Widget _buildFeatureRow(FulookColors c, ProFeatureRowData item) {
    final Widget freeCell = switch (item.freeAvailability) {
      ProTierAvailability.included =>
        Icon(Icons.check_rounded, size: 17, color: c.emerald),
      ProTierAvailability.limited => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            item.freeLabel ?? AppStrings.t('Giới hạn', 'Limited'),
            style: TextStyle(
              color: c.ink2,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ProTierAvailability.unavailable =>
        Text('—', style: TextStyle(color: c.muted, fontSize: 13)),
    };

    final Widget proCell = item.proLabel != null
        ? FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              item.proLabel!,
              style: TextStyle(
                color: c.skyDeep,
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
          )
        : Icon(Icons.check_rounded, size: 17, color: c.skyDeep);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.title,
              style: TextStyle(
                color: c.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.32,
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(width: 48, child: Center(child: freeCell)),
          SizedBox(width: 56, child: Center(child: proCell)),
        ],
      ),
    );
  }

  Widget _buildFooterLegalSection(
    FulookColors c, {
    required ProService pro,
    required bool isPro,
  }) {
    Future<void> openPolicyLink(String url, String copiedMsg) async {
      HapticFeedback.selectionClick();
      final opened = await LocationService.instance.openExternalUrl(url);
      if (!opened && mounted) {
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) {
          FulookFeedback.showInfo(context, copiedMsg);
        }
      }
    }

    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          runSpacing: 0,
          children: [
            TextButton(
              key: const ValueKey('pro_full_restore_btn'),
              onPressed: (pro.isPurchasing || pro.isRestoring)
                  ? null
                  : () async {
                      HapticFeedback.selectionClick();
                      final msg = await pro.restorePurchases();
                      if (!mounted) return;
                      if (pro.hasPaidPro) {
                        FulookFeedback.showSuccess(context, msg);
                      } else {
                        FulookFeedback.showInfo(context, msg);
                      }
                    },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text(
                pro.isRestoring
                    ? AppStrings.t('Đang khôi phục...', 'Restoring...')
                    : AppStrings.t('Khôi phục giao dịch', 'Restore purchases'),
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ),
            Text('·', style: TextStyle(color: c.muted)),
            TextButton(
              onPressed: () => openPolicyLink(
                LocationService.privacyPolicyUrl,
                AppStrings.t(
                  'Đã sao chép liên kết chính sách quyền riêng tư.',
                  'Privacy policy link copied.',
                ),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text(
                AppStrings.t('Chính sách riêng tư', 'Privacy Policy'),
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ),
            Text('·', style: TextStyle(color: c.muted)),
            TextButton(
              onPressed: () => openPolicyLink(
                LocationService.termsOfUseUrl,
                AppStrings.t(
                  'Đã sao chép liên kết điều khoản sử dụng.',
                  'Terms of Use link copied.',
                ),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              ),
              child: Text(
                AppStrings.t('Điều khoản sử dụng', 'Terms of Use'),
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ),
          ],
        ),
        if (!isPro) ...[
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              Platform.isIOS
                  ? AppStrings.t(
                      'Gói tháng/năm tự động gia hạn qua App Store và có thể hủy bất cứ lúc nào trong Cài đặt tài khoản Apple.',
                      'Monthly/yearly plans auto-renew via the App Store and can be canceled anytime in your Apple Account settings.',
                    )
                  : AppStrings.t(
                      'Gói tháng/năm tự động gia hạn qua Google Play và có thể hủy bất cứ lúc nào trong phần quản lý gói thuê bao.',
                      'Monthly/yearly plans auto-renew via Google Play and can be canceled anytime in your subscription settings.',
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: c.muted,
                fontSize: 10.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Ultra-slim sticky bottom bar (~68px + safe area) with only the single
  /// primary upgrade action — never crowds or covers the screen.
  Widget _buildSlimBottomBar(
    FulookColors c, {
    required ProService pro,
    required bool isPro,
    required ProPlanOption selectedPlan,
    required String selectedPrice,
    required double bottomInset,
  }) {
    if (isPro) {
      return Container(
        padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 10),
        decoration: BoxDecoration(
          color: c.bgCard,
          border: Border(top: BorderSide(color: c.hairline, width: 0.7)),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Row(
              children: [
                Icon(Icons.verified_rounded, color: c.emerald, size: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppStrings.t(
                      'Bạn đang dùng Fulook Pro',
                      'Fulook Pro is active',
                    ),
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: (pro.isPurchasing || pro.isRestoring)
                      ? null
                      : () async {
                          HapticFeedback.selectionClick();
                          final msg = await pro.restorePurchases();
                          if (!mounted) return;
                          FulookFeedback.showInfo(context, msg);
                        },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    AppStrings.t('Kiểm tra lại', 'Re-verify'),
                    style: TextStyle(
                      color: c.skyDeep,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, bottomInset + 10),
      decoration: BoxDecoration(
        color: c.bgCard,
        border: Border(top: BorderSide(color: c.hairline, width: 0.7)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SizedBox(
            height: 48,
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('pro_full_upgrade_btn'),
              onPressed: (pro.isPurchasing || pro.isRestoring)
                  ? null
                  : () async {
                      HapticFeedback.mediumImpact();
                      final msg = await pro.purchaseSku(selectedPlan.sku);
                      if (!mounted) return;
                      if (msg != null) {
                        FulookFeedback.showWarning(context, msg);
                      }
                    },
              style: FilledButton.styleFrom(
                backgroundColor: c.skyDeep,
                foregroundColor: c.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: pro.isPurchasing
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation(c.onAccent),
                      ),
                    )
                  : Text(
                      AppStrings.t(
                        'Tiếp tục · ${selectedPlan.title} ($selectedPrice)',
                        'Continue · ${selectedPlan.title} ($selectedPrice)',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
