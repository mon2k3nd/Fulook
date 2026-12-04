import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

/// Style metadata for the 5 high-craft FULOOK watermark templates.
class _StampStyleMeta {
  final int index;
  final String title;
  final String shortName;
  final String subtitle;

  const _StampStyleMeta({
    required this.index,
    required this.title,
    required this.shortName,
    required this.subtitle,
  });
}

const List<_StampStyleMeta> _kStampStyles = [
  _StampStyleMeta(
    index: 0,
    title: '1. Hiện đại (Editorial)',
    shortName: 'Hiện đại',
    subtitle: 'Đồng hồ lớn + thanh dọc màu nhấn + Ngày & Địa chỉ',
  ),
  _StampStyleMeta(
    index: 1,
    title: '2. Tối giản (Minimal)',
    shortName: 'Tối giản',
    subtitle: 'Một cột chữ tinh gọn, tối đa diện tích khung ảnh',
  ),
  _StampStyleMeta(
    index: 2,
    title: '3. Kỹ thuật (Telemetry)',
    shortName: 'Kỹ thuật',
    subtitle: 'Font Monospace, hiển thị tọa độ, cao độ & la bàn chi tiết',
  ),
  _StampStyleMeta(
    index: 3,
    title: '4. Nghiệm thu (Field Card)',
    shortName: 'Nghiệm thu',
    subtitle: 'Thẻ dự án có Mã hạng mục, Người chụp & Dấu SHA-256',
  ),
  _StampStyleMeta(
    index: 4,
    title: '5. Bản đồ mini (Offline Vector)',
    shortName: 'Bản đồ mini',
    subtitle: 'Nhúng trực tiếp khung bản đồ vị trí Offline vào trong ghim',
  ),
];

/// Accent bar color presets matching the FULOOK Offline Pro spec.
const List<int> _kAccentSwatches = [
  0xFF38BDF8, // Sky
  0xFFFBBF24, // Amber
  0xFFFFFFFF, // Pure White
  0xFF10B981, // Emerald
  0xFFF43F5E, // Rose
];

/// Screen 2: Studio Chỉnh sửa Ghim (Live interactive watermark studio).
/// Supports live real-time preview across all 5 styles, tamper-proof GNSS data
/// controls, editable fieldwork metadata, and corner/typography/glass styling.
class StampStudioScreen extends StatefulWidget {
  final File? previewPhotoFile;

  const StampStudioScreen({
    super.key,
    this.previewPhotoFile,
  });

  /// Human-readable style short name for external summary displays.
  static String styleShortName(int index) {
    final safeIdx = index.clamp(0, _kStampStyles.length - 1);
    return _kStampStyles[safeIdx].shortName;
  }

  @override
  State<StampStudioScreen> createState() => _StampStudioScreenState();
}

class _StampStudioScreenState extends State<StampStudioScreen> {
  final SettingsController _controller = SettingsController.instance;
  final LocationService _locationService = LocationService.instance;

  int _activeTab = 0; // 0: Kiểu dáng, 1: Dữ liệu, 2: Giao diện

  late final TextEditingController _projectController;
  late final TextEditingController _inspectorController;
  late final TextEditingController _noteController;

  final FocusNode _projectFocus = FocusNode();
  final FocusNode _inspectorFocus = FocusNode();
  final FocusNode _noteFocus = FocusNode();

  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;
  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<EnvironmentData>? _envSub;

  Position? _currentPosition;
  String? _currentAddress;
  double? _liveHeading;
  GnssSnapshot _currentGnss = const GnssSnapshot();
  EnvironmentData _currentEnv = const EnvironmentData();

  @override
  void initState() {
    super.initState();
    final initial = _controller.settings;
    _projectController = TextEditingController(text: initial.projectName);
    _inspectorController = TextEditingController(text: initial.inspectorName);
    _noteController = TextEditingController(text: initial.customNote);

    _controller.addListener(_onSettingsChanged);

    _currentPosition = _locationService.currentPosition;
    _currentAddress = _locationService.currentAddress;
    _liveHeading = _locationService.effectiveHeading(_currentPosition);
    _currentGnss = _locationService.currentGnss;
    _currentEnv = _locationService.currentEnvironment;

    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        setState(() {
          _currentPosition = pos;
          _liveHeading = _locationService.effectiveHeading(pos);
        });
      }
    });

    _addressSub = _locationService.addressStream.listen((addr) {
      if (mounted) {
        setState(() => _currentAddress = addr);
      }
    });

    _headingSub = _locationService.headingStream.listen((_) {
      if (mounted) {
        setState(() {
          _liveHeading = _locationService.effectiveHeading(_currentPosition);
        });
      }
    });

    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) {
        setState(() => _currentGnss = gnss);
      }
    });

    _envSub = _locationService.environmentStream.listen((env) {
      if (mounted) {
        setState(() => _currentEnv = env);
      }
    });

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _gnssSub?.cancel();
    _envSub?.cancel();
    _controller.removeListener(_onSettingsChanged);
    _projectController.dispose();
    _inspectorController.dispose();
    _noteController.dispose();
    _projectFocus.dispose();
    _inspectorFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _syncControllerIfUnfocused(
    TextEditingController controller,
    FocusNode focusNode,
    String targetValue,
  ) {
    if (!focusNode.hasFocus && controller.text != targetValue) {
      controller.value = TextEditingValue(
        text: targetValue,
        selection: TextSelection.collapsed(offset: targetValue.length),
      );
    }
  }

  void _onSettingsChanged() {
    final s = _controller.settings;
    _syncControllerIfUnfocused(_projectController, _projectFocus, s.projectName);
    _syncControllerIfUnfocused(
      _inspectorController,
      _inspectorFocus,
      s.inspectorName,
    );
    _syncControllerIfUnfocused(_noteController, _noteFocus, s.customNote);
    if (mounted) {
      setState(() {});
    }
  }

  void _showGnssLockedToast() {
    HapticFeedback.lightImpact();
    final c = context.fulook;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 2400),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        backgroundColor: c.isDark ? const Color(0xFF1E293B) : const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: const Row(
          children: [
            Icon(Icons.lock_rounded, color: Color(0xFF38BDF8), size: 17),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Giờ & Địa chỉ được khóa tự động từ vệ tinh GNSS để chống giả mạo',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _cycleCoordinateFormat() {
    HapticFeedback.selectionClick();
    _controller.updateSettings(
      coordinateFormat: _controller.settings.coordinateFormat.next,
    );
  }

  void _applyAndClose() {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    _controller.updateSettings(
      projectName: _projectController.text,
      inspectorName: _inspectorController.text,
      customNote: _noteController.text,
    );
    Navigator.of(context).pop(true);
  }

  void _closeStudio() {
    HapticFeedback.lightImpact();
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _controller.settings;
    final media = MediaQuery.of(context);
    final size = media.size;
    final viewInsets = media.viewInsets;
    final isLandscapeSplit = size.width > size.height && size.width >= 560;
    final isKeyboardOpen = viewInsets.bottom > 100;

    return Scaffold(
      backgroundColor: c.bgElevated,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Column(
            children: [
              _buildHeader(c),
              Expanded(
                child: isLandscapeSplit
                    ? _buildLandscapeBody(c, settings, media)
                    : _buildPortraitBody(c, settings, media, isKeyboardOpen),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(FulookColors c) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 1),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              onPressed: _closeStudio,
              tooltip: 'Đóng',
              padding: EdgeInsets.zero,
              icon: Icon(Icons.close_rounded, color: c.ink, size: 22),
            ),
          ),
          Expanded(
            child: Text(
              'Studio Chỉnh sửa Ghim',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
            ),
          ),
          TextButton(
            onPressed: _applyAndClose,
            style: TextButton.styleFrom(
              foregroundColor: c.skyText,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(56, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Áp dụng',
              style: TextStyle(
                color: c.skyText,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortraitBody(
    FulookColors c,
    SettingsModel settings,
    MediaQueryData media,
    bool isKeyboardOpen,
  ) {
    final bottomPad = isKeyboardOpen
        ? 12.0
        : math.max(media.padding.bottom, 16.0) + 12.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final targetPreview = isKeyboardOpen ? 118.0 : 176.0;
        final maxAllowedPreview = math.max(0.0, constraints.maxHeight - 96.0);
        final previewHeight = math.min(targetPreview, maxAllowedPreview);
        final vTop = isKeyboardOpen ? 6.0 : 12.0;
        final vBottom = isKeyboardOpen ? 6.0 : 10.0;

        return Column(
          children: [
            if (previewHeight >= 44.0)
              Padding(
                padding: EdgeInsets.fromLTRB(16, vTop, 16, vBottom),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  height: previewHeight,
                  child: _buildLivePreviewCard(c, settings),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _buildSegmentedControl(c),
            ),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(16, 2, 16, bottomPad),
                children: _buildActiveTabChildren(c, settings),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildLandscapeBody(
    FulookColors c,
    SettingsModel settings,
    MediaQueryData media,
  ) {
    final isKeyboardOpen = media.viewInsets.bottom > 100;
    final leftWidth = (media.size.width * 0.42).clamp(240.0, 340.0);
    final bottomPad = isKeyboardOpen
        ? 10.0
        : math.max(media.padding.bottom, 14.0) + 10.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: leftWidth,
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 10, 8, bottomPad),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final reservedCaption = isKeyboardOpen ? 0.0 : 24.0;
                final previewHeight = math.min(
                  176.0,
                  math.max(40.0, constraints.maxHeight - reservedCaption),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Center(
                        child: SizedBox(
                          height: previewHeight,
                          width: double.infinity,
                          child: _buildLivePreviewCard(c, settings),
                        ),
                      ),
                    ),
                    if (!isKeyboardOpen) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${StampStudioScreen.styleShortName(settings.watermarkStyle)} • ${settings.watermarkPosition.displayName}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
        Container(width: 1, color: c.hairline),
        Expanded(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                child: _buildSegmentedControl(c),
              ),
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(14, 2, 14, bottomPad),
                  children: _buildActiveTabChildren(c, settings),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLivePreviewCard(FulookColors c, SettingsModel settings) {
    final pos = settings.watermarkPosition;
    final bool isTop = pos == WatermarkPosition.topLeft ||
        pos == WatermarkPosition.topRight;
    final bool isRight = pos == WatermarkPosition.topRight ||
        pos == WatermarkPosition.bottomRight;

    final Alignment cornerAlignment;
    switch (pos) {
      case WatermarkPosition.topLeft:
        cornerAlignment = Alignment.topLeft;
        break;
      case WatermarkPosition.topRight:
        cornerAlignment = Alignment.topRight;
        break;
      case WatermarkPosition.bottomLeft:
        cornerAlignment = Alignment.bottomLeft;
        break;
      case WatermarkPosition.bottomRight:
        cornerAlignment = Alignment.bottomRight;
        break;
    }

    final previewAddress =
        (_currentAddress != null && _currentAddress!.trim().isNotEmpty)
            ? _currentAddress!.trim()
            : '353 Cầu Giấy, Hà Nội, Việt Nam';

    final hasPhoto = !kIsWeb && widget.previewPhotoFile != null;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
        boxShadow: [
          BoxShadow(
            color: c.isDark
                ? const Color(0x52000000)
                : const Color(0x180F172A),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxStampWidth =
                math.max(1.0, constraints.maxWidth - 24.0);
            final maxStampHeight =
                math.max(1.0, constraints.maxHeight - 20.0);

            return Stack(
              fit: StackFit.expand,
              children: [
                // Background photo or procedural architectural daylight backdrop
                if (hasPhoto)
                  Image.file(
                    widget.previewPhotoFile!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const CustomPaint(
                      painter: _ArchitecturalDaylightBackdropPainter(),
                    ),
                  )
                else
                  const CustomPaint(
                    painter: _ArchitecturalDaylightBackdropPainter(),
                  ),

                // Legibility scrim gradient matching active vertical half
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
                      end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
                      colors: const [
                        Color(0xA60B1320),
                        Color(0x4A0B1320),
                        Color(0x000B1320),
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),

                // Subtle live preview badge in opposite corner
                Positioned(
                  top: isTop ? null : 8,
                  bottom: isTop ? 8 : null,
                  left: isRight ? 10 : null,
                  right: isRight ? null : 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x660F172A),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0x33FFFFFF),
                        width: 0.75,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 5.5,
                          height: 5.5,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF38BDF8),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'Xem trực tiếp • ${StampStudioScreen.styleShortName(settings.watermarkStyle)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Live FulookWatermarkWidget anchored cleanly at chosen corner
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Align(
                    alignment: cornerAlignment,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: maxStampWidth,
                        maxHeight: maxStampHeight,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: cornerAlignment,
                        child: FulookWatermarkWidget(
                          settings: settings,
                          timestamp: _now,
                          position: _currentPosition,
                          address: previewAddress,
                          compassHeading: _liveHeading,
                          gnss: _currentGnss,
                          env: _currentEnv,
                          shortHash: 'SHA256:9F4A1C2E...8B2E',
                          previewScale: 0.78,
                          rightAligned: isRight,
                          maxWidth: math.max(240.0, maxStampWidth * 1.15),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSegmentedControl(FulookColors c) {
    const labels = ['Kiểu dáng', 'Dữ liệu', 'Giao diện'];
    final double alignX = _activeTab == 0
        ? -1.0
        : (_activeTab == 1 ? 0.0 : 1.0);

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignX, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: c.bgCard,
                  borderRadius: BorderRadius.circular(9.5),
                  boxShadow: [
                    BoxShadow(
                      color: c.isDark
                          ? const Color(0x40000000)
                          : const Color(0x160F172A),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: List.generate(labels.length, (i) {
              final selected = _activeTab == i;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_activeTab == i) return;
                    HapticFeedback.selectionClick();
                    FocusScope.of(context).unfocus();
                    setState(() => _activeTab = i);
                  },
                  child: Center(
                    child: Text(
                      labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? c.ink : c.ink2,
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActiveTabChildren(FulookColors c, SettingsModel settings) {
    switch (_activeTab) {
      case 0:
        return _buildStylesTab(c, settings);
      case 1:
        return _buildDataTab(c, settings);
      case 2:
        return _buildAppearanceTab(c, settings);
      default:
        return _buildStylesTab(c, settings);
    }
  }

  // =========================================================================
  // TAB 1: KIỂU DÁNG (5 High-Craft Layout Cards)
  // =========================================================================

  List<Widget> _buildStylesTab(FulookColors c, SettingsModel settings) {
    return [
      for (int i = 0; i < _kStampStyles.length; i++) ...[
        _buildStyleCard(c, _kStampStyles[i], settings.watermarkStyle == i),
        if (i < _kStampStyles.length - 1) const SizedBox(height: 10),
      ],
    ];
  }

  Widget _buildStyleCard(
    FulookColors c,
    _StampStyleMeta meta,
    bool isSelected,
  ) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          _controller.updateSettings(watermarkStyle: meta.index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: c.bgCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? const Color(0xFF0EA5E9) : c.hairline,
              width: isSelected ? 2.0 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: const Color(0xFF0EA5E9).withValues(alpha: 0.14),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              _StyleThumbnailIcon(
                styleIndex: meta.index,
                selected: isSelected,
                colors: c,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      meta.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 12,
                        height: 1.32,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? const Color(0xFF0EA5E9)
                      : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFF0EA5E9)
                        : c.muted.withValues(alpha: 0.45),
                    width: 1.6,
                  ),
                ),
                child: isSelected
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 2: DỮ LIỆU (Tamper-Proof GNSS + Telemetry + Editable Fieldwork)
  // =========================================================================

  List<Widget> _buildDataTab(FulookColors c, SettingsModel settings) {
    final String liveAddress =
        (_currentAddress != null && _currentAddress!.trim().isNotEmpty)
            ? _currentAddress!.trim()
            : 'Đang định vị vệ tinh...';

    final String rawAlt = LocationService.formatAltitude(_currentPosition);
    final String altSubtitle;
    if (_currentPosition != null && rawAlt != '--') {
      final accStr = _currentPosition!.accuracy > 0
          ? ' • Sai số ±${_currentPosition!.accuracy.round()}m'
          : '';
      altSubtitle = 'Cao độ MSL: $rawAlt$accStr';
    } else {
      altSubtitle = 'Chuẩn hóa mực nước biển EGM96';
    }

    final String headingSubtitle = _liveHeading != null
        ? LocationService.formatHeading(_liveHeading)
        : 'Từ kế phần cứng thiết bị';

    final String envText = _currentEnv.formatted;
    final String sensorSubtitle = envText.isNotEmpty
        ? envText
        : 'Cảm biến áp suất & nhiệt độ môi trường';

    return [
      _buildSectionLabel(c, 'DỮ LIỆU CHỐNG GIẢ MẠO (KHÓA VỆ TINH GNSS)'),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            // Row 1: Atomic Time & Date (locked)
            InkWell(
              onTap: _showGnssLockedToast,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                child: Row(
                  children: [
                    _buildLockBadgeIcon(c),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Giờ & Ngày nguyên tử',
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Khóa chống sửa • Đồng bộ trực tiếp từ GNSS',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildLockedGnssPill(c),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Sub-control: 24h / 12h format toggle
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Định dạng giờ',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _buildMini24hToggle(c, settings.use24HourFormat),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Sub-control: Show seconds (:ss)
            _buildSwitchRow(
              c,
              title: 'Hiển thị giây (:ss)',
              value: settings.showSeconds,
              compact: true,
              onChanged: (v) => _controller.updateSettings(showSeconds: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Sub-control: Show weekday
            _buildSwitchRow(
              c,
              title: 'Hiển thị Thứ trong tuần',
              value: settings.showWeekday,
              compact: true,
              onChanged: (v) => _controller.updateSettings(showWeekday: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Row 2: Locked Offline GNSS Address
            InkWell(
              onTap: _showGnssLockedToast,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                child: Row(
                  children: [
                    _buildLockBadgeIcon(c),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Địa chỉ Offline GNSS',
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            liveAddress,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildLockedGnssPill(c),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),

      const SizedBox(height: 18),
      _buildSectionLabel(c, 'THÔNG SỐ VỆ TINH & CẢM BIẾN'),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            // GPS Coordinates + inline format cycler
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tọa độ GPS',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 5),
                        GestureDetector(
                          onTap: _cycleCoordinateFormat,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              'Định dạng: ${settings.coordinateFormat.tag} ▾',
                              style: TextStyle(
                                color: c.skyText,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FulookIosSwitch(
                    value: settings.showCoordinates,
                    onChanged: (v) =>
                        _controller.updateSettings(showCoordinates: v),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Altitude
            _buildSwitchRow(
              c,
              title: 'Cao độ',
              subtitle: altSubtitle,
              value: settings.showAltitude,
              onChanged: (v) => _controller.updateSettings(showAltitude: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Compass & Tilt
            _buildSwitchRow(
              c,
              title: 'La bàn & Góc nghiêng',
              subtitle: headingSubtitle,
              value: settings.showHeading,
              onChanged: (v) => _controller.updateSettings(showHeading: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // SHA-256 Hash
            _buildSwitchRow(
              c,
              title: 'Mã xác thực chống sửa (SHA-256)',
              subtitle: 'Nhúng mã băm bảo toàn dữ liệu vào tem ảnh',
              value: settings.showHash,
              onChanged: (v) => _controller.updateSettings(showHash: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // Sensor Temperature & Pressure
            _buildSwitchRow(
              c,
              title: 'Nhiệt độ & Áp suất cảm biến',
              subtitle: sensorSubtitle,
              value: settings.showSensorData,
              onChanged: (v) => _controller.updateSettings(showSensorData: v),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),

            // FULOOK Logo
            _buildSwitchRow(
              c,
              title: 'Logo FULOOK',
              subtitle: 'Hiển thị biểu tượng & nhãn thương hiệu trên ghim',
              value: settings.showAppName,
              onChanged: (v) => _controller.updateSettings(showAppName: v),
            ),
          ],
        ),
      ),

      const SizedBox(height: 18),
      _buildSectionLabel(c, 'THÔNG TIN HIỆN TRƯỜNG (ĐƯỢC PHÉP SỬA)'),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            _buildEditableFieldBlock(
              c,
              title: 'Tên Dự án / Hạng mục',
              enabled: settings.showProject,
              onToggle: (v) => _controller.updateSettings(showProject: v),
              controller: _projectController,
              focusNode: _projectFocus,
              hintText: 'VD: NT-CG26 • Nghiệm thu Cầu Giấy',
              onChanged: (val) =>
                  _controller.updateSettings(projectName: val),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),
            _buildEditableFieldBlock(
              c,
              title: 'Người chụp / Mã NV',
              enabled: settings.showInspector,
              onToggle: (v) => _controller.updateSettings(showInspector: v),
              controller: _inspectorController,
              focusNode: _inspectorFocus,
              hintText: 'VD: KS. Nguyễn Minh • NV042',
              onChanged: (val) =>
                  _controller.updateSettings(inspectorName: val),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),
            _buildEditableFieldBlock(
              c,
              title: 'Ghi chú nhanh',
              enabled: settings.showCustomNote,
              onToggle: (v) => _controller.updateSettings(showCustomNote: v),
              controller: _noteController,
              focusNode: _noteFocus,
              hintText: 'VD: Kiểm tra cột C4 tầng 2...',
              onChanged: (val) =>
                  _controller.updateSettings(customNote: val),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildLockBadgeIcon(FulookColors c) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: c.skyTint,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(Icons.lock_rounded, color: c.skyText, size: 16),
    );
  }

  Widget _buildLockedGnssPill(FulookColors c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.skyTint,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        'Khóa GNSS',
        style: TextStyle(
          color: c.skyText,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildMini24hToggle(FulookColors c, bool use24h) {
    Widget option(String label, bool active, VoidCallback onTap) {
      return GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: c.isDark
                          ? const Color(0x33000000)
                          : const Color(0x140F172A),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? c.ink : c.ink2,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option('24h', use24h, () {
            if (!use24h) {
              HapticFeedback.selectionClick();
              _controller.updateSettings(use24HourFormat: true);
            }
          }),
          option('12h', !use24h, () {
            if (use24h) {
              HapticFeedback.selectionClick();
              _controller.updateSettings(use24HourFormat: false);
            }
          }),
        ],
      ),
    );
  }

  Widget _buildSwitchRow(
    FulookColors c, {
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool compact = false,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        compact ? 10 : 12,
        14,
        compact ? 10 : 12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: compact ? 13.5 : 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 12,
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
    );
  }

  Widget _buildEditableFieldBlock(
    FulookColors c, {
    required String title,
    required bool enabled,
    required ValueChanged<bool> onToggle,
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hintText,
    required ValueChanged<String> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FulookIosSwitch(value: enabled, onChanged: onToggle),
            ],
          ),
          const SizedBox(height: 9),
          TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            textInputAction: TextInputAction.done,
            style: TextStyle(
              color: c.ink,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              hintText: hintText,
              hintStyle: TextStyle(color: c.muted, fontSize: 13),
              filled: true,
              fillColor: c.bgElevated,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.hairline, width: 1),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.hairline, width: 1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.skyDeep, width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 3: GIAO DIỆN (4 Corners, Font Size, Glass Opacity, Accent, Shadow)
  // =========================================================================

  List<Widget> _buildAppearanceTab(FulookColors c, SettingsModel settings) {
    final int fontPct = settings.fontScalePercent.round().clamp(85, 115);
    final String fontSizeLabel = fontPct <= 92
        ? 'Nhỏ ($fontPct%)'
        : (fontPct >= 108 ? 'Lớn ($fontPct%)' : 'Vừa ($fontPct%)');

    final int glassPct = (settings.stampBgOpacity * 100).round().clamp(0, 65);
    final String glassLabel =
        glassPct == 0 ? '0% (Trong suốt)' : '$glassPct% (Kính mờ)';

    return [
      // Card 1: 4 Corners Position Grid
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Vị trí ghim (4 góc)',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 11),
              Row(
                children: [
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Trái dưới',
                      position: WatermarkPosition.bottomLeft,
                      active: settings.watermarkPosition ==
                          WatermarkPosition.bottomLeft,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Phải dưới',
                      position: WatermarkPosition.bottomRight,
                      active: settings.watermarkPosition ==
                          WatermarkPosition.bottomRight,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Trái trên',
                      position: WatermarkPosition.topLeft,
                      active: settings.watermarkPosition ==
                          WatermarkPosition.topLeft,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Phải trên',
                      position: WatermarkPosition.topRight,
                      active: settings.watermarkPosition ==
                          WatermarkPosition.topRight,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),

      // Card 2: Font Scale & Glass Opacity Sliders
      _buildCardContainer(
        c,
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Cỡ chữ ghim',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        fontSizeLabel,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: _sliderTheme(c),
                    child: Slider(
                      min: 85,
                      max: 115,
                      divisions: 6,
                      value: settings.fontScalePercent.clamp(85.0, 115.0),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(fontScalePercent: v);
                      },
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Độ mờ nền kính (Glass)',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        glassLabel,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: _sliderTheme(c),
                    child: Slider(
                      min: 0,
                      max: 65,
                      divisions: 13,
                      value: glassPct.toDouble(),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(stampBgOpacity: v / 100.0);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // Card 3: Accent Bar Color Swatches
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Màu thanh nhấn',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 14,
                runSpacing: 10,
                children: _kAccentSwatches.map((hex) {
                  final selected = settings.accentBarColorValue == hex;
                  final swatchColor = Color(hex);
                  final isWhite = hex == 0xFFFFFFFF;
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _controller.updateSettings(accentBarColorValue: hex);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? const Color(0xFF0EA5E9)
                              : Colors.transparent,
                          width: 2.2,
                        ),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: swatchColor,
                          border: isWhite
                              ? Border.all(color: c.hairline, width: 1.2)
                              : null,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.14),
                              blurRadius: 4,
                              offset: const Offset(0, 1.5),
                            ),
                          ],
                        ),
                        child: selected
                            ? Icon(
                                Icons.check_rounded,
                                size: 15,
                                color: isWhite
                                    ? const Color(0xFF0F172A)
                                    : Colors.white,
                              )
                            : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),

      // Card 4: Text Shadow Style
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kiểu đổ bóng chữ',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.bgControl,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildShadowOption(
                        c,
                        label: 'Mềm',
                        selected:
                            settings.shadowStyle == WatermarkShadowStyle.soft,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _controller.updateSettings(
                            shadowStyle: WatermarkShadowStyle.soft,
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: _buildShadowOption(
                        c,
                        label: 'Nét rõ',
                        selected:
                            settings.shadowStyle == WatermarkShadowStyle.crisp,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _controller.updateSettings(
                            shadowStyle: WatermarkShadowStyle.crisp,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _buildCornerPill(
    FulookColors c, {
    required String label,
    required WatermarkPosition position,
    required bool active,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: () {
          HapticFeedback.selectionClick();
          _controller.updateSettings(watermarkPosition: position);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF0EA5E9) : c.bgControl,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _CornerIndicatorGlyph(
                position: position,
                color: active ? Colors.white : c.ink2,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : c.ink,
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShadowOption(
    FulookColors c, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? c.bgCard : Colors.transparent,
          borderRadius: BorderRadius.circular(8.5),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: c.isDark
                        ? const Color(0x33000000)
                        : const Color(0x140F172A),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? c.ink : c.ink2,
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  SliderThemeData _sliderTheme(FulookColors c) {
    return SliderThemeData(
      activeTrackColor: c.skyDeep,
      inactiveTrackColor: c.bgControl,
      thumbColor: Colors.white,
      overlayColor: c.sky.withValues(alpha: 0.16),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 10,
        elevation: 2.5,
      ),
    );
  }

  Widget _buildSectionLabel(FulookColors c, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          color: c.muted,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
        ),
      ),
    );
  }

  Widget _buildCardContainer(FulookColors c, Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Procedural architectural daylight & sky scene so live watermark legibility
/// can be evaluated immediately even when no recent photo is passed.
class _ArchitecturalDaylightBackdropPainter extends CustomPainter {
  const _ArchitecturalDaylightBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Clear daylight sky gradient
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF3E8BC8),
          Color(0xFF72B5E2),
          Color(0xFFBBDDF2),
          Color(0xFFDEEAF2),
        ],
        stops: [0.0, 0.36, 0.70, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, skyPaint);

    // Subtle sunlit atmospheric halo top-right
    final sunPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.72, -0.58),
        radius: 0.72,
        colors: [
          const Color(0x70FFF9E6),
          const Color(0x00FFF9E6),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, sunPaint);

    // Distant soft skyline silhouette
    final distantPaint = Paint()..color = const Color(0xFF7E9BB5);
    final distantPath = Path()
      ..moveTo(0, size.height * 0.68)
      ..lineTo(size.width * 0.14, size.height * 0.68)
      ..lineTo(size.width * 0.14, size.height * 0.56)
      ..lineTo(size.width * 0.28, size.height * 0.56)
      ..lineTo(size.width * 0.28, size.height * 0.63)
      ..lineTo(size.width * 0.50, size.height * 0.63)
      ..lineTo(size.width * 0.50, size.height * 0.50)
      ..lineTo(size.width * 0.68, size.height * 0.50)
      ..lineTo(size.width * 0.68, size.height * 0.60)
      ..lineTo(size.width * 0.86, size.height * 0.60)
      ..lineTo(size.width * 0.86, size.height * 0.53)
      ..lineTo(size.width, size.height * 0.53)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(distantPath, distantPaint);

    // Mid-ground architectural glass facade tower (right)
    final towerRect = Rect.fromLTWH(
      size.width * 0.58,
      size.height * 0.24,
      size.width * 0.30,
      size.height * 0.76,
    );
    final towerPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF4E6B86),
          Color(0xFF334B63),
        ],
      ).createShader(towerRect);
    canvas.drawRect(towerRect, towerPaint);

    // Crisp architectural mullion lines on glass facade
    final mullionPaint = Paint()
      ..color = const Color(0x30E2F1FC)
      ..strokeWidth = 0.8;
    for (int col = 1; col <= 4; col++) {
      final x = towerRect.left + (towerRect.width * col / 5);
      canvas.drawLine(
        Offset(x, towerRect.top),
        Offset(x, towerRect.bottom),
        mullionPaint,
      );
    }
    for (int row = 1; row <= 6; row++) {
      final y = towerRect.top + (towerRect.height * row / 7);
      canvas.drawLine(
        Offset(towerRect.left, y),
        Offset(towerRect.right, y),
        mullionPaint,
      );
    }

    // Foreground warm concrete structural slab (bottom)
    final groundRect = Rect.fromLTWH(
      0,
      size.height * 0.72,
      size.width,
      size.height * 0.28,
    );
    final groundPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF475569),
          Color(0xFF283546),
        ],
      ).createShader(groundRect);
    canvas.drawRect(groundRect, groundPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Miniature wireframe preview icon illustrating each of the 5 watermark layouts.
class _StyleThumbnailIcon extends StatelessWidget {
  final int styleIndex;
  final bool selected;
  final FulookColors colors;

  const _StyleThumbnailIcon({
    required this.styleIndex,
    required this.selected,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final accent = selected ? const Color(0xFF0EA5E9) : colors.ink2;
    final subtle = selected
        ? const Color(0xFF0EA5E9).withValues(alpha: 0.35)
        : colors.muted.withValues(alpha: 0.45);

    return Container(
      width: 42,
      height: 34,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: selected ? colors.skyTint : colors.bgControl,
        borderRadius: BorderRadius.circular(9),
      ),
      child: _buildGlyph(accent, subtle),
    );
  }

  Widget _buildGlyph(Color accent, Color subtle) {
    switch (styleIndex) {
      case 0: // Editorial: Big clock + accent vertical bar + 2 lines
        return Row(
          children: [
            Container(
              width: 2.5,
              height: 18,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 5, width: 16, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2.5, width: 22, color: subtle),
                  const SizedBox(height: 2.5),
                  Container(height: 2.5, width: 14, color: subtle),
                ],
              ),
            ),
          ],
        );
      case 1: // Minimal: sleek single column
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: 4, width: 15, color: accent),
            const SizedBox(height: 3.5),
            Container(height: 2, width: 26, color: subtle),
            const SizedBox(height: 2.5),
            Container(height: 2, width: 20, color: subtle),
          ],
        );
      case 2: // Telemetry: monospace header + metric bars
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(height: 3.5, width: 12, color: accent),
                const SizedBox(width: 3),
                Container(height: 3.5, width: 10, color: subtle),
              ],
            ),
            const SizedBox(height: 3.5),
            Row(
              children: [
                Expanded(child: Container(height: 2.5, color: subtle)),
                const SizedBox(width: 2),
                Expanded(child: Container(height: 2.5, color: accent)),
              ],
            ),
            const SizedBox(height: 2.5),
            Container(height: 2.5, width: 22, color: subtle),
          ],
        );
      case 3: // Field Card: top project pill + card rows
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 5,
              width: 18,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
            const SizedBox(height: 3),
            Container(height: 2.5, width: 26, color: subtle),
            const SizedBox(height: 2.5),
            Container(height: 2.5, width: 20, color: subtle),
          ],
        );
      default: // Offline Vector Mini-Map: square map + text
        return Row(
          children: [
            Container(
              width: 14,
              height: 18,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: accent, width: 1),
              ),
              child: Center(
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 3.5, width: 11, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2, width: 12, color: subtle),
                  const SizedBox(height: 2.5),
                  Container(height: 2, width: 9, color: subtle),
                ],
              ),
            ),
          ],
        );
    }
  }
}

/// Tiny spatial frame icon indicating which of the 4 corners is selected.
class _CornerIndicatorGlyph extends StatelessWidget {
  final WatermarkPosition position;
  final Color color;

  const _CornerIndicatorGlyph({
    required this.position,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final Alignment dotAlign;
    switch (position) {
      case WatermarkPosition.topLeft:
        dotAlign = Alignment.topLeft;
        break;
      case WatermarkPosition.topRight:
        dotAlign = Alignment.topRight;
        break;
      case WatermarkPosition.bottomLeft:
        dotAlign = Alignment.bottomLeft;
        break;
      case WatermarkPosition.bottomRight:
        dotAlign = Alignment.bottomRight;
        break;
    }

    return Container(
      width: 15,
      height: 12,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 1.2),
      ),
      child: Align(
        alignment: dotAlign,
        child: Container(
          width: 4.5,
          height: 3.5,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }
}
