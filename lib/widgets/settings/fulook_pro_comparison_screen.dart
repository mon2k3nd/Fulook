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

/// Full-screen exhaustive Free vs Pro comparison screen opened exclusively from
/// the Fulook Pro banner card on the root Settings screen.
class FulookProComparisonScreen extends StatefulWidget {
  const FulookProComparisonScreen({super.key});

  /// Complete inventory of every capability in Fulook (from major workflows
  /// down to individual utility controls), 100% aligned with runtime Pro gates.
  static List<ProFeatureCategoryData> buildCatalog() => [
        ProFeatureCategoryData(
          id: 'camera',
          icon: Icons.camera_alt_outlined,
          title: AppStrings.t(
            'Máy ảnh, Chụp ảnh & Quay video',
            'Camera, Photo & Video',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Chụp ảnh đóng tem GPS sắc nét, chống mờ nhòe',
                'Crisp, blur-free GPS stamped photo capture',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Quay video đóng tem GPS thời gian thực (720p / 1080p / 4K)',
                'Real-time GPS stamped video recording (720p / 1080p / 4K)',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tạm dừng & tiếp tục quay video',
                'Pause & resume video recording',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Giữ nút chụp để chụp liên tiếp (tối đa 30 ảnh) & Chụp nhanh 3×',
                'Hold-to-burst shooting (up to 30 shots) & 3× quick burst',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tỉ lệ khung hình 1:1, 4:3, 16:9 & Toàn màn hình (Full)',
                'Aspect ratios 1:1, 4:3, 16:9 & Full screen',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chất lượng ảnh linh hoạt (Nhanh / Cân bằng / Tối đa)',
                'Photo quality presets (Fast / Balanced / Max)',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chế độ chụp Trước – Sau (ảnh mờ đối chiếu & khớp cấu hình tem)',
                'Before – After Compare mode (overlay & stamp preset sync)',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Zoom mượt, Chạm lấy nét, Chỉnh sáng EV, Đèn Flash & Bù sáng Selfie',
                'Smooth zoom, Tap focus, EV exposure, Flash & Selfie fill light',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Hẹn giờ chụp (3s / 5s / 10s), Lưới bố cục (3×3 / Tâm điểm) & Thước cân bằng',
                'Self-timer (3s / 5s / 10s), Grid overlays (3×3 / Crosshair) & Spirit level',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chụp bằng nút Âm lượng, Lật gương camera trước & Chế độ Tay găng / Ngoài nắng',
                'Volume key shutter, Front mirror & Glove / Outdoor mode',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Lưu song song ảnh gốc không tem (Originals Backup)',
                'Save parallel unstamped original photo (Originals Backup)',
              ),
              detail: AppStrings.t(
                'Giữ thêm 1 bản ảnh gốc sạch không chữ song song bản đã đóng tem',
                'Keeps a clean unstamped original alongside every stamped photo',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'stamp',
          icon: Icons.style_outlined,
          title: AppStrings.t(
            'Tem GPS & Stamp Studio',
            'GPS Stamp & Stamp Studio',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                '4 kiểu bố cục tem (Hiện đại, Tối giản, Kỹ thuật, Nghiệm thu)',
                '4 stamp layouts (Modern, Minimal, Technical, Inspection)',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Đặt vị trí tem linh hoạt tại 4 góc khung hình',
                'Place stamp in any of the 4 frame corners',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tùy chỉnh tỉ lệ chữ (60–180%), độ mờ nền kính, màu thanh nhấn & đổ bóng',
                'Adjust text scale (60–180%), frosted backdrop, accent color & shadow',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Định dạng giờ 24h/12h, hiện giây (:ss) & hiện Thứ',
                '24h/12h clock, seconds (:ss) & weekday display',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Nhiều kiểu tọa độ GPS (Thập phân, Độ-Phút-Giây, UTM) & Tự động lấy địa chỉ',
                'Multiple GPS coordinate formats (Decimal, DMS, UTM) & Auto GPS address',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Thông số trên tem: Cao độ, Sai số GPS, Hướng la bàn & Khoảng cách mốc 0m',
                'Stamp telemetry: Altitude, GPS accuracy, Compass heading & 0m anchor distance',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Ghi chú hiện trường: Tên dự án (gắn vào tên tệp), Người chụp & Ghi chú nhanh',
                'Field notes: Project name (in filename), Photographer & Quick note',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Lưu & áp dụng Mẫu tem riêng (Custom Presets)',
                'Save & apply Custom Stamp Presets',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Bản đồ mini trên tem (4 hình dạng, 3 góc linh hoạt, cỡ & độ rõ)',
                'Mini map on stamp (4 shapes, 3 flexible corners, size & opacity)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chỉnh ghim bản đồ tùy ý (kéo thả bản đồ, nhập tọa độ, chọn điểm đã lưu)',
                'Custom map pin (interactive map drag, coordinates, saved places)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chỉnh ngày giờ tùy ý trên tem',
                'Custom stamp date & time',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chỉnh địa chỉ tùy ý trên tem',
                'Custom stamp address',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tải ảnh Logo thương hiệu / công ty riêng lên tem',
                'Upload custom brand / company logo on stamp',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Ẩn tem GPS hoặc ẩn từng mục bắt buộc (Ngày giờ, Địa chỉ, Logo, Mã SHA-256)',
                'Hide GPS stamp or mandatory fields (Date/Time, Address, Logo, SHA-256)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Hiển thị cảm biến Áp suất khí quyển (hPa) & Nhiệt độ môi trường (°C)',
                'Barometric pressure (hPa) & ambient temperature (°C) on stamp',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'scan_pdf',
          icon: Icons.picture_as_pdf_outlined,
          title: AppStrings.t(
            'Quét tài liệu & Báo cáo PDF',
            'Document Scan & PDF Reports',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Quét tài liệu đơn trang với nhận diện & kéo chỉnh 4 góc',
                'Single-page document scan with 4-corner perspective crop',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Bộ lọc quét (Rõ nét, Đen trắng, Ảnh gốc), Xoay 90° & Lưu ảnh quét có tem GPS',
                'Scan filters (Clear, B&W, Original), Rotate 90° & Save stamped scan',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Quét tài liệu nhiều trang liên tiếp (+ Thêm trang & sắp xếp thứ tự)',
                'Multi-page document scanning (+ Add pages & reorder)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Xuất tài liệu quét thành tệp PDF kèm mã xác thực SHA-256',
                'Export scanned documents to PDF with SHA-256 verification',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Xuất báo cáo PDF hiện trường (chọn nhiều ảnh hoặc tổng hợp trong ngày)',
                'Export field PDF reports (multi-select or daily summary)',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'location_gnss',
          icon: Icons.satellite_alt_outlined,
          title: AppStrings.t(
            'Định vị, Bản đồ Offline & Vệ tinh GNSS',
            'Location, Offline Maps & GNSS',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Tự động định vị địa chỉ ngoại tuyến & Ghim địa điểm đã lưu',
                'Offline address lookup & Pin saved places',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Đặt mốc đo khoảng cách 0m & La bàn HUD trực tiếp khi chụp',
                '0m distance anchor & Live HUD compass overlay',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tải sẵn bản đồ khu vực (zoom 14–16) & Dọn cache bản đồ',
                'Pre-download area map tiles (zoom 14–16) & Clear map cache',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Xem bản đồ vị trí toàn bộ ảnh đã chụp trong Thư viện',
                'Interactive map view of all geotagged photos in Gallery',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Kiểm tra tọa độ, sai số GPS, cao độ & Làm mới định vị',
                'Live GPS coordinates, accuracy, altitude & force refresh',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Bản đồ vệ tinh định vị trực tiếp & cường độ tín hiệu GPS',
                'Live satellite sky view & GPS signal strength',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'gallery',
          icon: Icons.photo_library_outlined,
          title: AppStrings.t(
            'Thư viện ảnh & Chỉnh sửa hậu kỳ',
            'Gallery & Post-Editing',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Xem ảnh/video, Lọc thông minh (Ảnh, Video, PDF, Yêu thích, Hôm nay, Dự án, Trước–Sau) & Tìm kiếm',
                'Media viewer, Smart filters (Photos, Videos, PDFs, Favorites, Today, Project, Compare) & Search',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chỉnh sửa cơ bản: Xoay 90°, Cắt tỉ lệ (1:1, 4:3, 16:9), Lật ngang & Ghi chú',
                'Basic editing: Rotate 90°, Aspect crop (1:1, 4:3, 16:9), Horizontal flip & Notes',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Chia sẻ, Sao chép tọa độ GPS, Khôi phục metadata nhúng & Dọn dung lượng',
                'Share, Copy GPS coordinates, Recover embedded metadata & Storage cleanup',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Tạo & quản lý Album tùy chỉnh',
                'Create & manage custom Albums',
              ),
              freeAvailability: ProTierAvailability.limited,
              freeLabel: AppStrings.t('1 album', '1 album'),
              proLabel: AppStrings.t('Không giới hạn', 'Unlimited'),
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Làm nét & tăng tương phản ảnh chuyên sâu',
                'Advanced photo sharpening & clarity boost',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Đóng tem GPS bổ sung lên ảnh đã chụp sẵn',
                'Add GPS stamp onto existing photos',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'security',
          icon: Icons.verified_user_outlined,
          title: AppStrings.t(
            'Bảo mật & Xác thực SHA-256',
            'Security & SHA-256 Integrity',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                'Tự động đóng dấu vân tay SHA-256 & niêm phong chống sửa trên từng ảnh/video',
                'Auto SHA-256 fingerprint & tamper-evident seal on every photo/video',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Kiểm tra toàn vẹn SHA-256 từng tệp ngay trong trình xem ảnh/video',
                'Single-file SHA-256 verification inside media viewer',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Phát hiện & cảnh báo GPS giả lập (Fake GPS) và sai lệch đồng hồ',
                'Mock GPS (Fake GPS) & system clock skew detection',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Kiểm định toàn vẹn SHA-256 hàng loạt toàn thư viện & Niêm phong tệp cũ',
                'Batch SHA-256 library integrity audit & seal legacy files',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Kiểm tra & đọc thông số gốc ảnh Fulook nhập từ ngoài thiết bị',
                'Inspect & extract metadata from external Fulook photos',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
        ProFeatureCategoryData(
          id: 'experience',
          icon: Icons.auto_awesome_outlined,
          title: AppStrings.t(
            'Giao diện, Thông báo & Trải nghiệm',
            'Appearance, Notifications & Experience',
          ),
          items: [
            ProFeatureRowData(
              title: AppStrings.t(
                '3 giao diện (Sáng dịu, Trắng sáng, Tối) & Đa ngôn ngữ theo hệ thống',
                '3 themes (Soft, White, Dark) & System-synced multi-language',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Thông báo tổng kết cuối ngày & Dự báo thời tiết ngày mai (21:00)',
                'Daily 21:00 photo summary & tomorrow’s weather forecast notification',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Âm thanh màn trập & Tự động kiểm tra cập nhật phiên bản mới',
                'Shutter sound toggle & Automatic app update checks',
              ),
              freeAvailability: ProTierAvailability.included,
            ),
            ProFeatureRowData(
              title: AppStrings.t(
                'Trải nghiệm sạch 100% không quảng cáo',
                '100% Ad-Free clean experience',
              ),
              freeAvailability: ProTierAvailability.unavailable,
            ),
          ],
        ),
      ];

  @override
  State<FulookProComparisonScreen> createState() =>
      _FulookProComparisonScreenState();
}

class _FulookProComparisonScreenState extends State<FulookProComparisonScreen> {
  int _selectedPlan = 1; // 0 = Monthly, 1 = Yearly, 2 = Lifetime
  _ProComparisonFilter _filter = _ProComparisonFilter.all;

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final media = MediaQuery.of(context);
    final isShortViewport = media.size.height < 540;
    final catalog = FulookProComparisonScreen.buildCatalog();
    final allItems = catalog.expand((cat) => cat.items).toList(growable: false);
    final totalCount = allItems.length;
    final proUpgradeCount = allItems.where((e) => e.isProUpgrade).length;
    final freeCount = allItems.where((e) => e.isIncludedInFree).length;
    final plans = ProService.plans;
    final selectedPlan = plans[_selectedPlan.clamp(0, plans.length - 1)];

    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final pro = ProService.instance;
        final isPro = pro.isPro;
        final selectedPrice =
            pro.priceForSku(selectedPlan.sku) ?? selectedPlan.fallbackPrice;

        final filteredCatalog = <ProFeatureCategoryData>[];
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
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildHeroCard(
                              c,
                              isPro: isPro,
                              totalCount: totalCount,
                              freeCount: freeCount,
                              proUpgradeCount: proUpgradeCount,
                            ),
                            const SizedBox(height: 14),
                            _buildFilterBar(
                              c,
                              totalCount: totalCount,
                              proUpgradeCount: proUpgradeCount,
                              freeCount: freeCount,
                            ),
                            const SizedBox(height: 14),
                            for (int i = 0; i < filteredCatalog.length; i++) ...[
                              if (i > 0) const SizedBox(height: 12),
                              _buildCategoryCard(c, filteredCatalog[i]),
                            ],
                            if (!isPro) ...[
                              const SizedBox(height: 18),
                              _buildPlansSection(c, pro, plans),
                            ],
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _buildBottomDock(
                  c,
                  pro: pro,
                  isPro: isPro,
                  plans: plans,
                  selectedPlan: selectedPlan,
                  selectedPrice: selectedPrice,
                  bottomInset: media.padding.bottom,
                  compact: isShortViewport,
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
      height: 52,
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 0.8),
        ),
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
                size: 20,
              ),
            ),
          ),
          Expanded(
            child: Text(
              AppStrings.t('So sánh Free & Pro', 'Compare Free & Pro'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: isPro ? c.skyDeep : c.bgControl,
                borderRadius: BorderRadius.circular(999),
                border: isPro ? null : Border.all(color: c.hairline),
              ),
              child: Text(
                isPro ? 'PRO' : 'FREE',
                style: TextStyle(
                  color: isPro ? c.onAccent : c.ink2,
                  fontSize: 10.5,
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

  Widget _buildHeroCard(
    FulookColors c, {
    required bool isPro,
    required int totalCount,
    required int freeCount,
    required int proUpgradeCount,
  }) {
    Widget statChip(String value, String label, {bool highlight = false}) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: isPro
                ? (highlight ? c.skyDeep.withValues(alpha: 0.14) : c.bgCard)
                : Colors.white.withValues(alpha: highlight ? 0.24 : 0.14),
            borderRadius: BorderRadius.circular(12),
            border: isPro ? Border.all(color: c.hairline) : null,
          ),
          child: Column(
            children: [
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isPro ? (highlight ? c.skyDeep : c.ink) : c.onAccent,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isPro
                      ? c.ink2
                      : c.onAccent.withValues(alpha: 0.88),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        gradient: isPro
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [c.skyDeep, c.sky],
              ),
        color: isPro ? c.skyTint : null,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isPro
              ? c.skyDeep.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.15),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: isPro
                      ? c.skyDeep.withValues(alpha: 0.14)
                      : Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  isPro
                      ? Icons.verified_rounded
                      : Icons.workspace_premium_rounded,
                  color: isPro ? c.skyDeep : c.onAccent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPro
                          ? AppStrings.t(
                              'Fulook Pro đang hoạt động',
                              'Fulook Pro is Active',
                            )
                          : AppStrings.t(
                              'Bảng tính năng đầy đủ Fulook',
                              'Complete Fulook Feature Matrix',
                            ),
                      style: TextStyle(
                        color: isPro ? c.ink : c.onAccent,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isPro
                          ? AppStrings.t(
                              'Toàn bộ $totalCount/$totalCount tính năng chuyên nghiệp đã sẵn sàng trên máy bạn.',
                              'All $totalCount/$totalCount professional features are unlocked on your device.',
                            )
                          : AppStrings.t(
                              'Liệt kê minh bạch từng tính năng nhỏ nhất giữa bản Miễn phí và Pro.',
                              'Every single capability transparently compared between Free and Pro.',
                            ),
                      style: TextStyle(
                        color: isPro
                            ? c.ink2
                            : c.onAccent.withValues(alpha: 0.90),
                        fontSize: 12,
                        height: 1.32,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              statChip('$totalCount', AppStrings.t('Tổng tính năng', 'Total')),
              const SizedBox(width: 8),
              statChip('$freeCount', AppStrings.t('Miễn phí', 'Free')),
              const SizedBox(width: 8),
              statChip(
                '+$proUpgradeCount',
                AppStrings.t('Nâng cấp Pro', 'Pro perks'),
                highlight: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(
    FulookColors c, {
    required int totalCount,
    required int proUpgradeCount,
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
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: active ? c.bgCard : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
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
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: c.hairline, width: 0.8),
      ),
      child: Row(
        children: [
          tab(
            key: const ValueKey('pro_filter_all'),
            label: AppStrings.t('Tất cả ($totalCount)', 'All ($totalCount)'),
            value: _ProComparisonFilter.all,
          ),
          tab(
            key: const ValueKey('pro_filter_pro_only'),
            label: AppStrings.t('Chỉ Pro ($proUpgradeCount)', 'Pro ($proUpgradeCount)'),
            value: _ProComparisonFilter.proOnly,
          ),
          tab(
            key: const ValueKey('pro_filter_free_only'),
            label: AppStrings.t('Miễn phí ($freeCount)', 'Free ($freeCount)'),
            value: _ProComparisonFilter.freeOnly,
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryCard(FulookColors c, ProFeatureCategoryData category) {
    return Container(
      key: ValueKey('pro_cat_${category.id}'),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 0.85),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 9),
            decoration: BoxDecoration(
              color: c.bgElevated,
              border: Border(
                bottom: BorderSide(color: c.hairline, width: 0.8),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(category.icon, size: 16, color: c.skyDeep),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    category.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SizedBox(
                  width: 54,
                  child: Text(
                    'Free',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SizedBox(
                  width: 62,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyDeep,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'PRO',
                        style: TextStyle(
                          color: c.onAccent,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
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
                thickness: 0.7,
                indent: 12,
                endIndent: 12,
                color: c.hairline.withValues(alpha: 0.75),
              ),
            _buildFeatureRow(c, category.items[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildFeatureRow(FulookColors c, ProFeatureRowData item) {
    final Widget freeCell;
    switch (item.freeAvailability) {
      case ProTierAvailability.included:
        freeCell = Icon(
          Icons.check_circle_rounded,
          size: 18,
          color: c.emerald,
        );
        break;
      case ProTierAvailability.limited:
        freeCell = Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: c.bgControl,
            borderRadius: BorderRadius.circular(6),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              item.freeLabel ?? AppStrings.t('Giới hạn', 'Limited'),
              maxLines: 1,
              style: TextStyle(
                color: c.ink2,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        break;
      case ProTierAvailability.unavailable:
        freeCell = Text(
          '—',
          style: TextStyle(
            color: c.muted,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        );
        break;
    }

    final Widget proCell = item.proLabel != null
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: c.skyTint,
              borderRadius: BorderRadius.circular(6),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                item.proLabel!,
                maxLines: 1,
                style: TextStyle(
                  color: c.skyDeep,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          )
        : Icon(
            Icons.check_circle_rounded,
            size: 18,
            color: c.skyDeep,
          );

    return Container(
      color: item.isProUpgrade
          ? c.skyTint.withValues(alpha: 0.24)
          : Colors.transparent,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 12.8,
                    fontWeight:
                        item.isProUpgrade ? FontWeight.w600 : FontWeight.w500,
                    height: 1.32,
                  ),
                ),
                if (item.detail != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.detail!,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11,
                      height: 1.28,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 54,
            child: Center(child: freeCell),
          ),
          SizedBox(
            width: 62,
            child: Center(child: proCell),
          ),
        ],
      ),
    );
  }

  Widget _buildPlansSection(
    FulookColors c,
    ProService pro,
    List<ProPlanOption> plans,
  ) {
    return Container(
      key: const ValueKey('pro_full_plans_section'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t('Chọn gói nâng cấp Fulook Pro', 'Choose your Fulook Pro plan'),
            style: TextStyle(
              color: c.ink,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            AppStrings.t(
              'Mở khóa ngay toàn bộ tính năng Pro và trải nghiệm không quảng cáo.',
              'Unlock every Pro capability and a 100% ad-free workflow.',
            ),
            style: TextStyle(color: c.ink2, fontSize: 12, height: 1.3),
          ),
          const SizedBox(height: 12),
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
                    horizontal: 12,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedPlan == i ? c.skyTint : c.bgElevated,
                    borderRadius: BorderRadius.circular(13),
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
                      const SizedBox(width: 10),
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
                                    fontSize: 14,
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
                                color: c.muted,
                                fontSize: 11.5,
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
                              fontSize: 13,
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
      ),
    );
  }

  Widget _buildBottomDock(
    FulookColors c, {
    required ProService pro,
    required bool isPro,
    required List<ProPlanOption> plans,
    required ProPlanOption selectedPlan,
    required String selectedPrice,
    required double bottomInset,
    required bool compact,
  }) {
    if (isPro) {
      return Container(
        padding: EdgeInsets.fromLTRB(16, 10, 16, bottomInset + 12),
        decoration: BoxDecoration(
          color: c.bgCard,
          border: Border(top: BorderSide(color: c.hairline, width: 0.8)),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Row(
              children: [
                Icon(Icons.verified_rounded, color: c.skyDeep, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppStrings.t(
                      'Bạn đang sở hữu đầy đủ quyền lợi Fulook Pro',
                      'You have full Fulook Pro access',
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
      padding: EdgeInsets.fromLTRB(16, compact ? 8 : 10, 16, bottomInset + 10),
      decoration: BoxDecoration(
        color: c.bgCard,
        border: Border(top: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...[
                Row(
                  children: [
                    for (int i = 0; i < plans.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedPlan = i);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: _selectedPlan == i
                                  ? c.skyTint
                                  : c.bgControl,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _selectedPlan == i
                                    ? c.skyDeep
                                    : c.hairline,
                                width: _selectedPlan == i ? 1.5 : 0.8,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                plans[i].title,
                                maxLines: 1,
                                style: TextStyle(
                                  color: _selectedPlan == i
                                      ? c.skyDeep
                                      : c.ink2,
                                  fontSize: 11.5,
                                  fontWeight: _selectedPlan == i
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
              ],
              FilledButton(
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
                  padding: const EdgeInsets.symmetric(vertical: 13),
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
                          'Nâng cấp ${selectedPlan.title} · $selectedPrice',
                          'Continue ${selectedPlan.title} · $selectedPrice',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
              const SizedBox(height: 2),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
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
                    ),
                    child: Text(
                      pro.isRestoring
                          ? AppStrings.t('Đang khôi phục...', 'Restoring...')
                          : AppStrings.t(
                              'Khôi phục giao dịch',
                              'Restore purchases',
                            ),
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ),
                  Text('·', style: TextStyle(color: c.muted)),
                  TextButton(
                    onPressed: () async {
                      HapticFeedback.selectionClick();
                      final opened = await LocationService.instance
                          .openExternalUrl(LocationService.privacyPolicyUrl);
                      if (!opened && mounted) {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: LocationService.privacyPolicyUrl,
                          ),
                        );
                        if (mounted) {
                          FulookFeedback.showInfo(
                            context,
                            AppStrings.t(
                              'Đã sao chép liên kết chính sách quyền riêng tư.',
                              'Privacy policy link copied.',
                            ),
                          );
                        }
                      }
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      AppStrings.t('Chính sách riêng tư', 'Privacy Policy'),
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ),
                  Text('·', style: TextStyle(color: c.muted)),
                  TextButton(
                    onPressed: () async {
                      HapticFeedback.selectionClick();
                      final opened = await LocationService.instance
                          .openExternalUrl(LocationService.termsOfUseUrl);
                      if (!opened && mounted) {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: LocationService.termsOfUseUrl,
                          ),
                        );
                        if (mounted) {
                          FulookFeedback.showInfo(
                            context,
                            AppStrings.t(
                              'Đã sao chép liên kết điều khoản sử dụng.',
                              'Terms of Use link copied.',
                            ),
                          );
                        }
                      }
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      AppStrings.t('Điều khoản sử dụng', 'Terms of Use'),
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ),
                ],
              ),
              Text(
                AppStrings.t(
                  'Gói tháng/năm tự động gia hạn qua Google Play hoặc App Store và có thể hủy bất cứ lúc nào trong phần quản lý gói thuê bao.',
                  'Monthly/yearly plans auto-renew via Google Play or the App Store and can be canceled anytime in your subscription settings.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: c.muted,
                  fontSize: 10.5,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
