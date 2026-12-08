import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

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
    title: '1. Hiện đại',
    shortName: 'Hiện đại',
    subtitle: 'Đồng hồ lớn, thanh nhấn màu và địa chỉ',
  ),
  _StampStyleMeta(
    index: 1,
    title: '2. Tối giản',
    shortName: 'Tối giản',
    subtitle: 'Một cột gọn nhẹ, ít che khung hình',
  ),
  _StampStyleMeta(
    index: 2,
    title: '3. Kỹ thuật',
    shortName: 'Kỹ thuật',
    subtitle: 'Chữ đơn cách hiển thị tọa độ, cao độ & la bàn',
  ),
  _StampStyleMeta(
    index: 3,
    title: '4. Nghiệm thu',
    shortName: 'Nghiệm thu',
    subtitle: 'Thẻ dự án, người chụp & ghi chú',
  ),
  _StampStyleMeta(
    index: 4,
    title: '5. Bản đồ mini',
    shortName: 'Bản đồ mini',
    subtitle: 'Khung tọa độ mini kèm thông tin vị trí',
  ),
];

const List<int> _kAccentSwatches = [
  0xFFFFFFFF,
  0xFFFBBF24,
  0xFF38BDF8,
  0xFF10B981,
  0xFFF43F5E,
];

String? _encodeCustomLogoBase64Isolate(Uint8List rawBytes) {
  try {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;
    final oriented = img.bakeOrientation(decoded);
    final int maxSide = math.max(oriented.width, oriented.height);
    final img.Image normalized = maxSide > 256
        ? img.copyResize(
            oriented,
            width: oriented.width >= oriented.height ? 256 : null,
            height: oriented.height > oriented.width ? 256 : null,
            interpolation: img.Interpolation.linear,
          )
        : oriented;
    final Uint8List encoded = Uint8List.fromList(
      img.encodePng(normalized, level: 6),
    );
    return base64Encode(encoded);
  } catch (_) {
    return null;
  }
}

/// Screen 2: Studio Chỉnh sửa Ghim (Live interactive watermark studio).
class StampStudioScreen extends StatefulWidget {
  final File? previewPhotoFile;
  final int initialTab;
  final String? heroTag;

  const StampStudioScreen({
    super.key,
    this.previewPhotoFile,
    this.initialTab = 0,
    this.heroTag,
  });

  static String styleShortName(int index) {
    final safeIdx = index.clamp(0, _kStampStyles.length - 1);
    return _kStampStyles[safeIdx].shortName;
  }

  static bool hasCustomStampSettings(SettingsModel s) {
    return !s.showWatermark ||
        s.watermarkStyle != 0 ||
        s.watermarkPosition != WatermarkPosition.bottomLeft ||
        !s.showDateTime ||
        !s.use24HourFormat ||
        s.showSeconds ||
        !s.showWeekday ||
        !s.showAddress ||
        s.activeSavedPlaceId != null ||
        s.showCoordinates ||
        s.coordinateFormat != CoordinateFormat.dec ||
        s.showAltitude ||
        s.showAccuracy ||
        s.showHeading ||
        !s.showAppName ||
        s.appName != 'FULOOK' ||
        s.customLogoBase64.trim().isNotEmpty ||
        (s.logoSizePercent - 100.0).abs() > 0.5 ||
        s.showHash ||
        s.showSensorData ||
        s.showCounter ||
        s.photoCounter != 1 ||
        s.showAnchorDistance ||
        s.showProject ||
        s.projectName.isNotEmpty ||
        s.showInspector ||
        s.inspectorName.isNotEmpty ||
        s.showCustomNote ||
        s.customNote.isNotEmpty ||
        (s.fontScalePercent - 100.0).abs() > 0.5 ||
        s.stampBgOpacity > 0.005 ||
        s.accentBarColorValue != 0xFFFFFFFF ||
        s.shadowStyle != WatermarkShadowStyle.soft;
  }

  static Future<void> resetAllStampSettings(SettingsController controller) {
    return controller.updateSettings(
      showWatermark: true,
      watermarkStyle: 0,
      watermarkPosition: WatermarkPosition.bottomLeft,
      showDateTime: true,
      use24HourFormat: true,
      showSeconds: false,
      showWeekday: true,
      showAddress: true,
      clearActiveSavedPlaceId: true,
      showCoordinates: false,
      coordinateFormat: CoordinateFormat.dec,
      showAltitude: false,
      showAccuracy: false,
      showHeading: false,
      showAppName: true,
      appName: 'FULOOK',
      customLogoBase64: '',
      logoSizePercent: 100.0,
      showHash: false,
      showSensorData: false,
      showCounter: false,
      photoCounter: 1,
      showAnchorDistance: false,
      showProject: false,
      projectName: '',
      showInspector: false,
      inspectorName: '',
      showCustomNote: false,
      customNote: '',
      fontScalePercent: 100.0,
      stampBgOpacity: 0.0,
      accentBarColorValue: 0xFFFFFFFF,
      shadowStyle: WatermarkShadowStyle.soft,
    );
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
  final ValueNotifier<DateTime> _nowNotifier = ValueNotifier<DateTime>(
    DateTime.now(),
  );
  bool _isPickingLogo = false;

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;
  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<EnvironmentData>? _envSub;
  StreamSubscription<List<SavedPlace>>? _savedPlacesSub;
  StreamSubscription<bool>? _anchorSub;

  Position? _currentPosition;
  String? _currentAddress;
  double? _liveHeading;
  GnssSnapshot _currentGnss = const GnssSnapshot();
  EnvironmentData _currentEnv = const EnvironmentData();
  List<SavedPlace> _savedPlaces = const [];
  File? _fallbackPhotoFile;
  String _cachedLogoB64 = '';
  Uint8List? _cachedLogoBytes;

  Uint8List? _decodedCustomLogo(String rawB64) {
    final trimmed = rawB64.trim();
    if (trimmed.isEmpty) {
      _cachedLogoB64 = '';
      _cachedLogoBytes = null;
      return null;
    }
    if (trimmed != _cachedLogoB64) {
      _cachedLogoB64 = trimmed;
      try {
        final decoded = base64Decode(trimmed);
        _cachedLogoBytes = decoded.isEmpty ? null : decoded;
      } catch (_) {
        _cachedLogoBytes = null;
      }
    }
    return _cachedLogoBytes;
  }

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 2);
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
    _savedPlaces = _locationService.savedPlaces;
    _locationService.loadSavedPlaces();

    _savedPlacesSub = _locationService.savedPlacesStream.listen((places) {
      if (mounted) setState(() => _savedPlaces = places);
    });

    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        setState(() {
          _currentPosition = pos;
          _liveHeading = _locationService.effectiveHeading(pos);
        });
      }
    });
    _addressSub = _locationService.addressStream.listen((addr) {
      if (mounted) setState(() => _currentAddress = addr);
    });
    _headingSub = _locationService.headingStream.listen((_) {
      if (mounted) {
        setState(() {
          _liveHeading = _locationService.effectiveHeading(_currentPosition);
        });
      }
    });
    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) setState(() => _currentGnss = gnss);
    });
    _envSub = _locationService.environmentStream.listen((env) {
      if (mounted) setState(() => _currentEnv = env);
    });
    if (initial.showSensorData) {
      _locationService.startEnvironmentMonitoring(force: true);
      unawaited(_locationService.refreshEnvironmentNow());
    }
    _anchorSub = _locationService.anchorStream.listen((_) {
      if (mounted) setState(() {});
    });

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _nowNotifier.value = DateTime.now();
    });

    if (widget.previewPhotoFile == null) {
      final cached = StorageService.instance.peekCachedPhotos;
      if (cached != null) {
        for (final f in cached) {
          if (!StorageService.isVideoFile(f)) {
            _fallbackPhotoFile = f;
            break;
          }
        }
      }
      _loadLatestSavedPhoto();
    }
  }

  Future<void> _loadLatestSavedPhoto() async {
    try {
      final files = await StorageService.instance.getSavedPhotos();
      for (final f in files) {
        if (StorageService.isVideoFile(f)) continue;
        final exists = (kIsWeb || f.path.startsWith('web://'))
            ? StorageService.instance.peekWebPhotoBytes(f.path) != null
            : await f.exists();
        if (exists) {
          if (mounted) setState(() => _fallbackPhotoFile = f);
          return;
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _nowNotifier.dispose();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _gnssSub?.cancel();
    _envSub?.cancel();
    _savedPlacesSub?.cancel();
    _anchorSub?.cancel();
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
    _syncControllerIfUnfocused(
      _projectController,
      _projectFocus,
      s.projectName,
    );
    _syncControllerIfUnfocused(
      _inspectorController,
      _inspectorFocus,
      s.inspectorName,
    );
    _syncControllerIfUnfocused(_noteController, _noteFocus, s.customNote);
    if (mounted) setState(() {});
  }

  void _showStudioNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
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

  Future<void> _confirmAndResetAllStampSettings() async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    if (!StampStudioScreen.hasCustomStampSettings(_controller.settings)) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Tem đang ở cài đặt mặc định'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Đặt lại tem mặc định?',
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'Kiểu dáng, dữ liệu hiển thị, logo, chữ và màu sắc của tem sẽ trở về mặc định ban đầu.',
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Hủy', style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('studio_confirm_reset_all_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: const Text(
              'Đặt lại',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    _projectController.clear();
    _inspectorController.clear();
    _noteController.clear();
    await StampStudioScreen.resetAllStampSettings(_controller);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã đặt lại tem về mặc định'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _controller.settings;
    final media = MediaQuery.of(context);
    final size = media.size;
    final isLandscapeSplit = size.width > size.height && size.width >= 560;
    final isKeyboardOpen = media.viewInsets.bottom > 100;

    final isCompactBar = size.height < 460;

    return Scaffold(
      backgroundColor: c.bgChrome,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Column(
            children: [
              _buildHeader(c, settings, compact: isCompactBar),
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

  Widget _buildHeader(
    FulookColors c,
    SettingsModel settings, {
    bool compact = false,
  }) {
    final hasCustom = StampStudioScreen.hasCustomStampSettings(settings);
    return Container(
      height: compact ? 44 : 48,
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
            width: 36,
            height: 40,
            child: IconButton(
              onPressed: _closeStudio,
              tooltip: 'Đóng',
              padding: EdgeInsets.zero,
              icon: Icon(Icons.close_rounded, color: c.ink, size: 21),
            ),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Studio Chỉnh sửa Ghim',
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(
                  color: c.ink,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 34,
            height: 40,
            child: IconButton(
              key: const ValueKey('studio_reset_all_btn'),
              onPressed: _confirmAndResetAllStampSettings,
              tooltip: 'Đặt lại tem mặc định',
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.restart_alt_rounded,
                color: hasCustom ? c.skyText : c.muted,
                size: 20,
              ),
            ),
          ),
          TextButton(
            onPressed: _applyAndClose,
            style: TextButton.styleFrom(
              foregroundColor: c.skyText,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              minimumSize: const Size(52, 36),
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

  Widget _buildMasterToggleBar(FulookColors c, SettingsModel settings) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Hiển thị tem trên ảnh & video',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FulookIosSwitch(
                value: settings.showWatermark,
                onChanged: (v) => _controller.updateSettings(showWatermark: v),
              ),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: c.hairline),
      ],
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
        final double targetPreview;
        if (isKeyboardOpen) {
          targetPreview = 104.0;
        } else if (constraints.maxHeight < 540) {
          targetPreview = 138.0;
        } else if (constraints.maxHeight >= 760) {
          targetPreview = (constraints.maxHeight * 0.22).clamp(164.0, 210.0);
        } else {
          targetPreview = 164.0;
        }
        final maxAllowedPreview = math.max(
          0.0,
          constraints.maxHeight - (isKeyboardOpen ? 100.0 : 176.0),
        );
        final previewHeight = math.min(targetPreview, maxAllowedPreview);

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                if (previewHeight >= 48.0)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      isKeyboardOpen ? 6 : 8,
                      16,
                      isKeyboardOpen ? 6 : 8,
                    ),
                    child: SizedBox(
                      height: previewHeight,
                      child: _buildLivePreviewCard(c, settings),
                    ),
                  ),
                if (!isKeyboardOpen)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: _buildMasterToggleBar(c, settings),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _buildSegmentedControl(c),
                ),
                Expanded(
                  child: _buildAnimatedTabBody(
                    c,
                    settings,
                    tabKey: ValueKey('studio_portrait_tab_$_activeTab'),
                    padding: EdgeInsets.fromLTRB(16, 2, 16, bottomPad),
                  ),
                ),
              ],
            ),
          ),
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
    final bottomPad = isKeyboardOpen
        ? 10.0
        : math.max(media.padding.bottom, 14.0) + 10.0;

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final availW = math.min(outerConstraints.maxWidth, 980.0);
        final leftWidth = (availW * 0.42).clamp(240.0, 360.0);

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: leftWidth,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(14, 10, 8, bottomPad),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final reservedBottom = isKeyboardOpen ? 0.0 : 58.0;
                        final previewHeight = math.min(
                          200.0,
                          math.max(0.0, constraints.maxHeight - reservedBottom),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (previewHeight >= 48.0)
                              Expanded(
                                child: Center(
                                  child: SizedBox(
                                    height: previewHeight,
                                    width: double.infinity,
                                    child: _buildLivePreviewCard(c, settings),
                                  ),
                                ),
                              )
                            else
                              const Spacer(),
                            if (!isKeyboardOpen) ...[
                              const SizedBox(height: 8),
                              _buildMasterToggleBar(c, settings),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 10, 14, 8),
                        child: _buildSegmentedControl(c),
                      ),
                      Expanded(
                        child: _buildAnimatedTabBody(
                          c,
                          settings,
                          tabKey: ValueKey('studio_landscape_tab_$_activeTab'),
                          padding: EdgeInsets.fromLTRB(10, 2, 14, bottomPad),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAnimatedTabBody(
    FulookColors c,
    SettingsModel settings, {
    required Key tabKey,
    required EdgeInsets padding,
  }) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final slide = Tween<Offset>(
          begin: const Offset(0.03, 0),
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(position: slide, child: child),
        );
      },
      child: ListView(
        key: tabKey,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        children: _buildActiveTabChildren(c, settings),
      ),
    );
  }

  Widget _buildLivePreviewCard(FulookColors c, SettingsModel settings) {
    final pos = settings.watermarkPosition;
    final isTop =
        pos == WatermarkPosition.topLeft || pos == WatermarkPosition.topRight;
    final isRight =
        pos == WatermarkPosition.topRight ||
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

    final resolvedAddress = (_currentAddress ?? '').trim();
    final previewAddress = resolvedAddress;

    final photoFile = widget.previewPhotoFile ?? _fallbackPhotoFile;

    const matteBackdrop = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
        ),
      ),
    );

    final Widget previewCard = RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxStampWidth = math.max(1.0, constraints.maxWidth - 24.0);
            final maxStampHeight = math.max(1.0, constraints.maxHeight - 20.0);
            final cardPreviewScale =
                (math.min(
                          constraints.maxWidth,
                          FulookWatermarkFormatter.referenceShortEdge,
                        ) /
                        FulookWatermarkFormatter.referenceShortEdge) *
                    0.72;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (photoFile != null)
                  _buildPreviewPhotoImage(photoFile, matteBackdrop)
                else
                  matteBackdrop,

                // Legibility scrim gradient matching active vertical half
                if (settings.showWatermark)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: isTop
                            ? Alignment.topCenter
                            : Alignment.bottomCenter,
                        end: isTop
                            ? Alignment.bottomCenter
                            : Alignment.topCenter,
                        colors: const [
                          Color(0x990B1320),
                          Color(0x380B1320),
                          Color(0x000B1320),
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),

                if (!settings.showWatermark)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x880F172A),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Đã tắt tem GPS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                else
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
                          child: ValueListenableBuilder<DateTime>(
                            valueListenable: _nowNotifier,
                            builder: (context, now, _) {
                              return FulookWatermarkWidget(
                                settings: settings,
                                timestamp: now,
                                position: _currentPosition,
                                address: previewAddress,
                                compassHeading: _liveHeading,
                                gnss: _currentGnss,
                                env: _currentEnv.hasData
                                    ? _currentEnv
                                    : _locationService.currentEnvironment,
                                shortHash: settings.showHash
                                    ? 'SHA256:9F4A1C2E...8B2E'
                                    : null,
                                photoNumber: settings.photoCounter,
                                previewScale: cardPreviewScale,
                                rightAligned: isRight,
                                maxWidth: math.max(200.0, maxStampWidth),
                              );
                            },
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
    if (widget.heroTag != null) {
      return Hero(
        tag: widget.heroTag!,
        child: Material(
          type: MaterialType.transparency,
          child: previewCard,
        ),
      );
    }
    return previewCard;
  }

  Widget _buildPreviewPhotoImage(File photoFile, Widget fallback) {
    final webBytes = StorageService.instance.peekWebPhotoBytes(photoFile.path);
    if (webBytes != null) {
      return Image.memory(
        webBytes,
        fit: BoxFit.cover,
        cacheWidth: 640,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (kIsWeb || photoFile.path.startsWith('web://')) {
      return fallback;
    }
    return Image.file(
      photoFile,
      fit: BoxFit.cover,
      cacheWidth: 640,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  Widget _buildSegmentedControl(FulookColors c) {
    const labels = ['Kiểu dáng', 'Dữ liệu', 'Giao diện'];
    final alignX = _activeTab == 0 ? -1.0 : (_activeTab == 1 ? 0.0 : 1.0);

    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignX, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: c.bgCard,
                  borderRadius: BorderRadius.circular(8.5),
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
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected ? c.ink : c.ink2,
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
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
    final List<Widget> children;
    switch (_activeTab) {
      case 0:
        children = _buildStylesTab(c, settings);
        break;
      case 1:
        children = _buildDataTab(c, settings);
        break;
      case 2:
        children = _buildAppearanceTab(c, settings);
        break;
      default:
        children = _buildStylesTab(c, settings);
    }
    return [
      ...children,
      _buildStudioResetFooter(c, settings),
    ];
  }

  // =========================================================================
  // TAB 1: KIỂU DÁNG (5 Clean Templates)
  // =========================================================================

  List<Widget> _buildStylesTab(FulookColors c, SettingsModel settings) {
    return [
      if (settings.watermarkStyle != 0) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'KIỂU HIỂN THỊ TEM',
                  style: TextStyle(
                    color: c.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
              _buildResetPill(
                c,
                key: const ValueKey('studio_reset_style_btn'),
                label: 'Đặt lại mặc định',
                onTap: () => _controller.updateSettings(watermarkStyle: 0),
              ),
            ],
          ),
        ),
      ],
      for (int i = 0; i < _kStampStyles.length; i++) ...[
        _buildStyleCard(c, _kStampStyles[i], settings.watermarkStyle == i),
        if (i < _kStampStyles.length - 1)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Divider(
              height: 1,
              thickness: 1,
              indent: 58,
              endIndent: 4,
              color: c.hairline,
            ),
          ),
      ],
    ];
  }

  Widget _buildStyleCard(
    FulookColors c,
    _StampStyleMeta meta,
    bool isSelected,
  ) {
    return _TactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        _controller.updateSettings(watermarkStyle: meta.index);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(
          color: isSelected ? c.skyTint : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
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
                  const SizedBox(height: 2),
                  Text(
                    meta.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.ink2, fontSize: 12, height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 22,
              height: 22,
              child: isSelected
                  ? Icon(
                      Icons.check_rounded,
                      size: 20,
                      color: c.skyDeep,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 2: DỮ LIỆU (100% Freely Toggleable, Zero Fake Locks)
  // =========================================================================

  List<Widget> _buildDataTab(FulookColors c, SettingsModel settings) {
    final liveAddress =
        (_currentAddress != null && _currentAddress!.trim().isNotEmpty)
        ? _currentAddress!.trim()
        : 'Chưa có địa chỉ GPS';

    final altReading = (_currentPosition == null ||
            identical(_currentPosition, _locationService.currentPosition))
        ? _locationService.currentAltitudeReading
        : LocationService.evaluateAltitude(_currentPosition);
    final altSubtitle = FulookWatermarkFormatter.formatAltitudeSummary(
      altReading,
    );

    final accSubtitle =
        (_currentPosition != null &&
            _currentPosition!.accuracy.isFinite &&
            _currentPosition!.accuracy > 0)
        ? 'Hiện tại ±${_currentPosition!.accuracy.round()}m'
        : 'Độ lệch bán kính GPS';

    final compassNotice = _locationService.compassUnavailableReason;
    final headingSubtitle = (!_locationService.hasCompassHardware ||
            _locationService.isCompassUncalibrated)
        ? (compassNotice ?? 'Thiết bị không có cảm biến la bàn')
        : (_liveHeading != null
            ? LocationService.formatHeading(_liveHeading)
            : (compassNotice ?? 'Hướng từ la bàn'));

    final effectiveEnv = _currentEnv.hasData
        ? _currentEnv
        : _locationService.currentEnvironment;
    final envText = FulookWatermarkFormatter.formatEnvironmentSummary(
      effectiveEnv,
    );
    final sensorSubtitle = envText.isNotEmpty
        ? envText
        : (settings.showSensorData
            ? (effectiveEnv.unavailableSummary ??
                'Đang kiểm tra cảm biến / thời tiết...')
            : 'Nhiệt độ & áp suất (cảm biến thực hoặc thời tiết)');

    final anchorDist = _locationService.distanceFromAnchor(_currentPosition);
    final anchorSubtitle = anchorDist != null
        ? anchorDist.formatted
        : (_locationService.hasDistanceAnchor
            ? 'Đang chờ tọa độ GPS'
            : 'Chưa đặt mốc 0m');

    final hasCustomDateTimeOrLocation = !settings.showDateTime ||
        !settings.use24HourFormat ||
        settings.showSeconds ||
        !settings.showWeekday ||
        !settings.showAddress ||
        settings.activeSavedPlaceId != null ||
        settings.showCoordinates ||
        settings.coordinateFormat != CoordinateFormat.dec;

    final hasCustomTimeFormat = !settings.use24HourFormat ||
        settings.showSeconds ||
        !settings.showWeekday;

    final hasCustomLogoBrand = settings.customLogoBase64.trim().isNotEmpty ||
        settings.appName != 'FULOOK' ||
        (settings.logoSizePercent - 100.0).abs() > 0.5;

    final hasCustomMetrics = settings.showAltitude ||
        settings.showAccuracy ||
        settings.showHeading ||
        !settings.showAppName ||
        hasCustomLogoBrand ||
        settings.showHash ||
        settings.showSensorData ||
        settings.showCounter ||
        settings.photoCounter != 1 ||
        settings.showAnchorDistance;

    final hasCustomNotes = settings.showProject ||
        settings.projectName.isNotEmpty ||
        settings.showInspector ||
        settings.inspectorName.isNotEmpty ||
        settings.showCustomNote ||
        settings.customNote.isNotEmpty;

    return [
      _buildDataPresetRow(c, settings),
      const SizedBox(height: 14),
      _buildSectionLabel(
        c,
        'THỜI GIAN & VỊ TRÍ',
        trailing: hasCustomDateTimeOrLocation
            ? _buildResetPill(
                c,
                key: const ValueKey('studio_reset_datetime_location_btn'),
                label: 'Đặt lại',
                onTap: () {
                  _controller.updateSettings(
                    showDateTime: true,
                    use24HourFormat: true,
                    showSeconds: false,
                    showWeekday: true,
                    showAddress: true,
                    clearActiveSavedPlaceId: true,
                    showCoordinates: false,
                    coordinateFormat: CoordinateFormat.dec,
                  );
                },
              )
            : null,
      ),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            _buildSwitchRow(
              c,
              title: 'Ngày & Giờ',
              value: settings.showDateTime,
              onChanged: (v) => _controller.updateSettings(showDateTime: v),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 190),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !settings.showDateTime
                  ? const SizedBox.shrink()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 4,
                          endIndent: 4,
                          color: c.hairline,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 9, 4, 9),
                          child: Row(
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'Định dạng giờ',
                                      style: TextStyle(
                                        color: c.ink2,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (hasCustomTimeFormat)
                                      _buildResetPill(
                                        c,
                                        key: const ValueKey(
                                          'studio_reset_time_format_btn',
                                        ),
                                        label: 'Mặc định',
                                        onTap: () => _controller.updateSettings(
                                          use24HourFormat: true,
                                          showSeconds: false,
                                          showWeekday: true,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              _buildMini24hToggle(c, settings.use24HourFormat),
                            ],
                          ),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 4,
                          endIndent: 4,
                          color: c.hairline,
                        ),
                        _buildSwitchRow(
                          c,
                          title: 'Hiển thị giây (:ss)',
                          value: settings.showSeconds,
                          compact: true,
                          onChanged: (v) =>
                              _controller.updateSettings(showSeconds: v),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: 4,
                          endIndent: 4,
                          color: c.hairline,
                        ),
                        _buildSwitchRow(
                          c,
                          title: 'Hiển thị Thứ',
                          value: settings.showWeekday,
                          compact: true,
                          onChanged: (v) =>
                              _controller.updateSettings(showWeekday: v),
                        ),
                      ],
                    ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildAddressBlock(c, settings, liveAddress),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 11, 4, 11),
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
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            GestureDetector(
                              onTap: _cycleCoordinateFormat,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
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
                            if (settings.coordinateFormat !=
                                CoordinateFormat.dec)
                              _buildResetPill(
                                c,
                                key: const ValueKey(
                                  'studio_reset_coord_format_btn',
                                ),
                                label: 'Đặt lại DEC',
                                onTap: () => _controller.updateSettings(
                                  coordinateFormat: CoordinateFormat.dec,
                                ),
                              ),
                          ],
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
          ],
        ),
      ),
      const SizedBox(height: 16),
      _buildSectionLabel(
        c,
        'THÔNG SỐ & NHÃN',
        trailing: hasCustomMetrics
            ? _buildResetPill(
                c,
                key: const ValueKey('studio_reset_metrics_btn'),
                label: 'Đặt lại',
                onTap: () => _controller.updateSettings(
                  showAltitude: false,
                  showAccuracy: false,
                  showHeading: false,
                  showAppName: true,
                  appName: 'FULOOK',
                  customLogoBase64: '',
                  logoSizePercent: 100.0,
                  showHash: false,
                  showSensorData: false,
                  showCounter: false,
                  photoCounter: 1,
                  showAnchorDistance: false,
                ),
              )
            : null,
      ),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            _buildSwitchRow(
              c,
              title: 'Cao độ',
              subtitle: altSubtitle,
              value: settings.showAltitude,
              onChanged: (v) {
                _controller.updateSettings(showAltitude: v);
                if (v && !altReading.isValid) {
                  _showStudioNotice(
                    altReading.unavailableReason ??
                        'Chưa có cao độ GPS chuẩn (ra nơi thoáng để khóa vệ tinh)',
                  );
                }
              },
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Sai số GPS',
              subtitle: accSubtitle,
              value: settings.showAccuracy,
              onChanged: (v) => _controller.updateSettings(showAccuracy: v),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Hướng la bàn',
              subtitle: headingSubtitle,
              value: settings.showHeading,
              onChanged: (v) {
                _controller.updateSettings(showHeading: v);
                if (v &&
                    (!_locationService.hasCompassHardware ||
                        _locationService.isCompassUncalibrated)) {
                  _showStudioNotice(
                    _locationService.compassUnavailableReason ??
                        'Thiết bị không có cảm biến la bàn',
                  );
                }
              },
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Logo & Tên app',
              subtitle: settings.showAppName
                  ? '${settings.customLogoBase64.isNotEmpty ? 'Logo tùy chỉnh' : 'Logo mặc định'} · Cỡ ${settings.logoSizePercent.round()}%'
                  : null,
              value: settings.showAppName,
              onChanged: (v) => _controller.updateSettings(showAppName: v),
            ),
            if (settings.showAppName)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _activeTab = 2);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: c.skyTint,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Đổi ảnh logo & kích thước →',
                            style: TextStyle(
                              color: c.skyText,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      if (hasCustomLogoBrand)
                        _buildResetPill(
                          c,
                          key: const ValueKey('studio_tab2_reset_logo_btn'),
                          label: 'Đặt lại logo',
                          onTap: () => _controller.updateSettings(
                            customLogoBase64: '',
                            appName: 'FULOOK',
                            logoSizePercent: 100.0,
                            showAppName: true,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Mã SHA-256',
              subtitle: 'Dấu vân tay SHA-256 + niêm phong chống sửa ảnh & metadata',
              value: settings.showHash,
              onChanged: (v) => _controller.updateSettings(showHash: v),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Áp suất / Nhiệt độ',
              subtitle: sensorSubtitle,
              value: settings.showSensorData,
              onChanged: (v) {
                _controller.updateSettings(showSensorData: v);
                if (v) {
                  _locationService.startEnvironmentMonitoring(force: true);
                  unawaited(
                    _locationService
                        .refreshEnvironmentNow(forceWeather: true)
                        .then((res) {
                      if (!mounted || !_controller.settings.showSensorData) {
                        return;
                      }
                      if (!res.hasData) {
                        _showStudioNotice(
                          res.unavailableSummary ??
                              'Máy không có cảm biến áp kế/nhiệt độ — cần mạng để lấy thời tiết',
                        );
                      }
                    }),
                  );
                }
              },
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 11, 4, 11),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Số thứ tự ảnh (#001)',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Hiện tại: #${settings.photoCounter.toString().padLeft(3, '0')}',
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 11.5,
                              ),
                            ),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                _controller.updateSettings(photoCounter: 1);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: c.skyTint,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  'Đặt lại #001',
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
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FulookIosSwitch(
                    value: settings.showCounter,
                    onChanged: (v) =>
                        _controller.updateSettings(showCounter: v),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildSwitchRow(
              c,
              title: 'Khoảng cách từ mốc 0m',
              subtitle: anchorSubtitle,
              value: settings.showAnchorDistance,
              onChanged: (v) =>
                  _controller.updateSettings(showAnchorDistance: v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _buildSectionLabel(
        c,
        'GHI CHÚ HIỆN TRƯỜNG',
        trailing: hasCustomNotes
            ? _buildResetPill(
                c,
                key: const ValueKey('studio_reset_notes_btn'),
                label: 'Đặt lại',
                onTap: () {
                  _projectFocus.unfocus();
                  _inspectorFocus.unfocus();
                  _noteFocus.unfocus();
                  _projectController.clear();
                  _inspectorController.clear();
                  _noteController.clear();
                  _controller.updateSettings(
                    showProject: false,
                    projectName: '',
                    showInspector: false,
                    inspectorName: '',
                    showCustomNote: false,
                    customNote: '',
                  );
                },
              )
            : null,
      ),
      const SizedBox(height: 8),
      _buildCardContainer(
        c,
        Column(
          children: [
            _buildEditableFieldBlock(
              c,
              title: 'Dự án',
              enabled: settings.showProject,
              onToggle: (v) => _controller.updateSettings(showProject: v),
              controller: _projectController,
              focusNode: _projectFocus,
              hintText: 'VD: Công trình A1',
              clearKey: const ValueKey('studio_clear_project_btn'),
              onChanged: (val) => _controller.updateSettings(projectName: val),
              onClear: () => _controller.updateSettings(projectName: ''),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildEditableFieldBlock(
              c,
              title: 'Người chụp',
              enabled: settings.showInspector,
              onToggle: (v) => _controller.updateSettings(showInspector: v),
              controller: _inspectorController,
              focusNode: _inspectorFocus,
              hintText: 'VD: Nguyễn Văn A',
              clearKey: const ValueKey('studio_clear_inspector_btn'),
              onChanged: (val) =>
                  _controller.updateSettings(inspectorName: val),
              onClear: () => _controller.updateSettings(inspectorName: ''),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            _buildEditableFieldBlock(
              c,
              title: 'Ghi chú',
              enabled: settings.showCustomNote,
              onToggle: (v) => _controller.updateSettings(showCustomNote: v),
              controller: _noteController,
              focusNode: _noteFocus,
              hintText: 'Nhập ghi chú...',
              clearKey: const ValueKey('studio_clear_note_btn'),
              onChanged: (val) => _controller.updateSettings(customNote: val),
              onClear: () => _controller.updateSettings(customNote: ''),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildAddressBlock(
    FulookColors c,
    SettingsModel settings,
    String liveAddress,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 11, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Địa chỉ',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      liveAddress,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FulookIosSwitch(
                value: settings.showAddress,
                onChanged: (v) => _controller.updateSettings(showAddress: v),
              ),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !settings.showAddress
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        key: const ValueKey('studio_auto_gps_address_notice'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.bgControl,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.verified_user_outlined,
                              size: 15,
                              color: c.skyText,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Địa chỉ lấy tự động 100% từ GPS — không cho phép nhập tay để đảm bảo tính xác thực',
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 11.5,
                                  height: 1.35,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildSavedPlacesRow(c, settings, liveAddress),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDataPresetRow(FulookColors c, SettingsModel settings) {
    final isMinimal =
        settings.showDateTime &&
        settings.showAddress &&
        !settings.showCoordinates &&
        !settings.showAltitude &&
        !settings.showAccuracy &&
        !settings.showHeading;
    final isFull =
        settings.showDateTime &&
        settings.showAddress &&
        settings.showCoordinates &&
        settings.showAltitude &&
        settings.showAccuracy &&
        settings.showHeading;

    Widget option({
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7.5),
            decoration: BoxDecoration(
              color: active ? c.bgCard : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: active ? c.ink : c.ink2,
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        children: [
          Text(
            'Chế độ dữ liệu',
            style: TextStyle(
              color: c.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  option(
                    label: 'Tối giản',
                    active: isMinimal,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _controller.updateSettings(
                        showDateTime: true,
                        showAddress: true,
                        showCoordinates: false,
                        showAltitude: false,
                        showAccuracy: false,
                        showHeading: false,
                      );
                    },
                  ),
                  option(
                    label: 'Đầy đủ',
                    active: isFull,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _controller.updateSettings(
                        showDateTime: true,
                        showAddress: true,
                        showCoordinates: true,
                        showAltitude: true,
                        showAccuracy: true,
                        showHeading: true,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedPlacesRow(
    FulookColors c,
    SettingsModel settings,
    String liveAddress,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(
                'Địa điểm đã lưu',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.muted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _showPinPlaceDialog(settings, liveAddress),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '+ Ghim vị trí này',
                      maxLines: 1,
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_savedPlaces.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (int i = 0; i < _savedPlaces.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  _buildSavedPlacePill(c, settings, _savedPlaces[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSavedPlacePill(
    FulookColors c,
    SettingsModel settings,
    SavedPlace place,
  ) {
    final active = settings.activeSavedPlaceId == place.id;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        HapticFeedback.selectionClick();
        if (active) {
          await _controller.updateSettings(clearActiveSavedPlaceId: true);
          await _locationService.clearDistanceAnchor();
          _showStudioNotice('Đã bỏ chọn mốc tham chiếu ${place.name}');
          return;
        }
        await _locationService.setDistanceAnchor(
          label: place.name,
          latitude: place.latitude,
          longitude: place.longitude,
        );
        await _controller.updateSettings(
          showAnchorDistance: true,
          activeSavedPlaceId: place.id,
        );
        _showStudioNotice(
          'Đã đặt mốc đo khoảng cách: ${place.name} (địa chỉ vẫn lấy từ GPS)',
        );
      },
      onLongPress: () => _deleteSavedPlace(place),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.fromLTRB(10, 5.5, 6, 5.5),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.place_rounded,
              size: 13,
              color: active ? c.onAccent : c.skyText,
            ),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                place.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? c.onAccent : c.ink,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _deleteSavedPlace(place),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: active ? c.onAccent.withValues(alpha: 0.72) : c.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteSavedPlace(SavedPlace place) async {
    HapticFeedback.selectionClick();
    await _locationService.deleteSavedPlace(place.id);
    if (_controller.settings.activeSavedPlaceId == place.id) {
      await _controller.updateSettings(clearActiveSavedPlaceId: true);
    }
  }

  Future<void> _showPinPlaceDialog(
    SettingsModel settings,
    String liveAddress,
  ) async {
    HapticFeedback.selectionClick();
    final currentText = (_currentAddress ?? '').trim();
    final seedAddress = currentText.isNotEmpty
        ? currentText
        : (liveAddress == 'Chưa có địa chỉ GPS' ? '' : liveAddress);
    final seedName = seedAddress.isNotEmpty
        ? seedAddress.split(',').first.trim()
        : '';

    final result = await showDialog<({String name, String address})>(
      context: context,
      builder: (_) => _PinPlaceDialog(
        initialName: seedName,
        initialAddress: seedAddress,
      ),
    );

    if (result == null || !mounted) return;
    final nameText = result.name.trim();
    final addrText = seedAddress;
    if (nameText.isEmpty && addrText.isEmpty) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.clearSnackBars();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Vui lòng nhập tên gợi nhớ'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final created = await _locationService.savePlace(
      name: nameText,
      address: addrText,
      latitude: _currentPosition?.latitude,
      longitude: _currentPosition?.longitude,
    );
    if (!mounted) return;

    if (created != null) {
      await _locationService.setDistanceAnchor(
        label: created.name,
        latitude: created.latitude,
        longitude: created.longitude,
      );
      await _controller.updateSettings(
        showAnchorDistance: true,
        activeSavedPlaceId: created.id,
      );
    }

    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          created != null
              ? 'Đã ghim vị trí: ${created.name}'
              : 'Chưa có tọa độ GPS để ghim vị trí',
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildMini24hToggle(FulookColors c, bool use24h) {
    Widget option(String label, bool active, VoidCallback onTap) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active ? c.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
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
      padding: EdgeInsets.fromLTRB(4, compact ? 9 : 11, 4, compact ? 9 : 11),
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
                    fontSize: compact ? 13 : 14,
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
    Key? clearKey,
    VoidCallback? onClear,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 11, 4, 12),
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
          const SizedBox(height: 8),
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
              suffixIcon: controller.text.isNotEmpty
                  ? IconButton(
                      key: clearKey,
                      tooltip: 'Xóa $title',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: c.muted,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        controller.clear();
                        onClear?.call();
                      },
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 3: GIAO DIỆN (4 Corners, Font Size, Glass, Accent, Shadow)
  // =========================================================================

  List<Widget> _buildAppearanceTab(FulookColors c, SettingsModel settings) {
    final fontPct = settings.fontScalePercent.round().clamp(60, 180);
    final fontSizeLabel = fontPct < 90
        ? 'Nhỏ ($fontPct%)'
        : (fontPct <= 115
            ? 'Chuẩn ($fontPct%)'
            : (fontPct < 150 ? 'Lớn ($fontPct%)' : 'Rất lớn ($fontPct%)'));

    final glassPct = (settings.stampBgOpacity * 100).round().clamp(0, 65);
    final glassLabel = glassPct == 0 ? '0% (Không nền)' : '$glassPct%';
    final logoPct = settings.logoSizePercent.round().clamp(40, 300);

    return [
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Vị trí tem (4 góc)',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (settings.watermarkPosition !=
                      WatermarkPosition.bottomLeft)
                    _buildResetPill(
                      c,
                      key: const ValueKey('studio_reset_position_btn'),
                      label: 'Đặt lại',
                      onTap: () => _controller.updateSettings(
                        watermarkPosition: WatermarkPosition.bottomLeft,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Trái dưới',
                      position: WatermarkPosition.bottomLeft,
                      active:
                          settings.watermarkPosition ==
                          WatermarkPosition.bottomLeft,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Phải dưới',
                      position: WatermarkPosition.bottomRight,
                      active:
                          settings.watermarkPosition ==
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
                      active:
                          settings.watermarkPosition ==
                          WatermarkPosition.topLeft,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildCornerPill(
                      c,
                      label: 'Phải trên',
                      position: WatermarkPosition.topRight,
                      active:
                          settings.watermarkPosition ==
                          WatermarkPosition.topRight,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      Divider(
        height: 1,
        thickness: 1,
        indent: 4,
        endIndent: 4,
        color: c.hairline,
      ),
      _buildCardContainer(
        c,
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Tỉ lệ cả cụm tem',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if ((settings.fontScalePercent - 100.0).abs() > 0.5) ...[
                        _buildResetPill(
                          c,
                          key: const ValueKey('studio_reset_font_scale_btn'),
                          label: 'Đặt lại',
                          onTap: () => _controller.updateSettings(
                            fontScalePercent: 100.0,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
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
                      min: 60,
                      max: 180,
                      divisions: 24,
                      value: settings.fontScalePercent.clamp(60.0, 180.0),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(fontScalePercent: v);
                      },
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in const [75, 100, 130, 160])
                        _buildScalePresetPill(
                          c,
                          percent: preset,
                          active: (fontPct - preset).abs() <= 2,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              indent: 4,
              endIndent: 4,
              color: c.hairline,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Nền kính',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (settings.stampBgOpacity > 0.005) ...[
                        _buildResetPill(
                          c,
                          key: const ValueKey('studio_reset_bg_opacity_btn'),
                          label: 'Đặt lại',
                          onTap: () => _controller.updateSettings(
                            stampBgOpacity: 0.0,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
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
      Divider(
        height: 1,
        thickness: 1,
        indent: 4,
        endIndent: 4,
        color: c.hairline,
      ),
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
          child: _buildLogoAndBrandSection(c, settings, logoPct),
        ),
      ),
      Divider(
        height: 1,
        thickness: 1,
        indent: 4,
        endIndent: 4,
        color: c.hairline,
      ),
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Màu thanh nhấn',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (settings.accentBarColorValue != 0xFFFFFFFF)
                    _buildResetPill(
                      c,
                      key: const ValueKey('studio_reset_accent_btn'),
                      label: 'Đặt lại',
                      onTap: () => _controller.updateSettings(
                        accentBarColorValue: 0xFFFFFFFF,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 10,
                children: _kAccentSwatches.map((hex) {
                  final selected = settings.accentBarColorValue == hex;
                  final swatchColor = Color(hex);
                  final isWhite = hex == 0xFFFFFFFF;
                  return _TactilePressScale(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _controller.updateSettings(accentBarColorValue: hex);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      width: 34,
                      height: 34,
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? c.skyDeep : Colors.transparent,
                          width: 2.0,
                        ),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: swatchColor,
                          border: isWhite
                              ? Border.all(color: c.hairline, width: 1.2)
                              : null,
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
      Divider(
        height: 1,
        thickness: 1,
        indent: 4,
        endIndent: 4,
        color: c.hairline,
      ),
      _buildCardContainer(
        c,
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Đổ bóng chữ',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (settings.shadowStyle != WatermarkShadowStyle.soft)
                    _buildResetPill(
                      c,
                      key: const ValueKey('studio_reset_shadow_btn'),
                      label: 'Đặt lại',
                      onTap: () => _controller.updateSettings(
                        shadowStyle: WatermarkShadowStyle.soft,
                      ),
                    ),
                ],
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

  Future<void> _pickAndSaveCustomLogo() async {
    if (_isPickingLogo) return;
    HapticFeedback.selectionClick();
    setState(() => _isPickingLogo = true);
    try {
      final rawBytes = await pickCustomLogoImageBytes();
      if (rawBytes == null || rawBytes.isEmpty || !mounted) return;

      final String? b64 = await compute(_encodeCustomLogoBase64Isolate, rawBytes);
      if (!mounted) return;
      if (b64 == null || b64.isEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('Không đọc được định dạng ảnh logo đã chọn'),
            ),
          );
        return;
      }

      await _controller.updateSettings(
        customLogoBase64: b64,
        showAppName: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Đã cập nhật ảnh logo cho tem'),
            duration: Duration(seconds: 2),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Không thể chọn ảnh logo lúc này'),
            duration: Duration(seconds: 2),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isPickingLogo = false);
      } else {
        _isPickingLogo = false;
      }
    }
  }

  Future<void> _editBrandNameDialog(SettingsModel settings) async {
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _BrandNameDialog(initialName: settings.appName),
    );
    if (updated != null && mounted) {
      await _controller.updateSettings(appName: updated, showAppName: true);
    }
  }

  Widget _buildLogoAndBrandSection(
    FulookColors c,
    SettingsModel settings,
    int logoPct,
  ) {
    final Uint8List? customBytes = _decodedCustomLogo(settings.customLogoBase64);
    final double clampedLogo = settings.logoSizePercent.clamp(40.0, 300.0);

    Widget stepBtn(IconData icon, bool enabled, VoidCallback onTap) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: c.bgControl,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: enabled ? c.ink : c.muted),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Logo & Tên thương hiệu',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if ((settings.logoSizePercent - 100.0).abs() > 0.5) ...[
              _buildResetPill(
                c,
                key: const ValueKey('studio_reset_logo_size_btn'),
                label: 'Đặt lại cỡ',
                onTap: () =>
                    _controller.updateSettings(logoSizePercent: 100.0),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              'Cỡ $logoPct%',
              style: TextStyle(
                color: c.skyText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: c.hairline, width: 1.0),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: customBytes != null
                    ? Image.memory(
                        customBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Image.asset(
                          'assets/images/fulook_icon.png',
                          fit: BoxFit.contain,
                        ),
                      )
                    : Image.asset(
                        'assets/images/fulook_icon.png',
                        fit: BoxFit.contain,
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _TactilePressScale(
                    key: const ValueKey('studio_pick_logo_btn'),
                    onTap: _pickAndSaveCustomLogo,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6.5,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyDeep,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        _isPickingLogo ? 'Đang xử lý...' : 'Đổi ảnh logo',
                        style: TextStyle(
                          color: c.onAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  _TactilePressScale(
                    key: const ValueKey('studio_edit_brand_btn'),
                    onTap: () => _editBrandNameDialog(settings),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6.5,
                      ),
                      decoration: BoxDecoration(
                        color: c.bgControl,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        settings.appName.trim().isEmpty
                            ? 'Thêm tên'
                            : 'Sửa tên (${settings.appName.trim()})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (settings.customLogoBase64.trim().isNotEmpty)
                    _buildResetPill(
                      c,
                      key: const ValueKey('studio_reset_logo_btn'),
                      label: 'Đặt lại logo',
                      onTap: () =>
                          _controller.updateSettings(customLogoBase64: ''),
                    ),
                  if (settings.appName.trim() != 'FULOOK')
                    _buildResetPill(
                      c,
                      key: const ValueKey('studio_reset_brand_name_btn'),
                      label: 'Đặt lại tên',
                      onTap: () => _controller.updateSettings(
                        appName: 'FULOOK',
                        showAppName: true,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            stepBtn(
              Icons.remove_rounded,
              clampedLogo > 40.0,
              () {
                HapticFeedback.selectionClick();
                _controller.updateSettings(
                  logoSizePercent: (clampedLogo - 10.0).clamp(40.0, 300.0),
                );
              },
            ),
            Expanded(
              child: SliderTheme(
                data: _sliderTheme(c),
                child: Slider(
                  key: const ValueKey('studio_logo_size_slider'),
                  min: 40,
                  max: 300,
                  divisions: 26,
                  value: clampedLogo,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    _controller.updateSettings(logoSizePercent: v.roundToDouble());
                  },
                ),
              ),
            ),
            stepBtn(
              Icons.add_rounded,
              clampedLogo < 300.0,
              () {
                HapticFeedback.selectionClick();
                _controller.updateSettings(
                  logoSizePercent: (clampedLogo + 10.0).clamp(40.0, 300.0),
                );
              },
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final pct in const [60, 100, 160, 240])
              _TactilePressScale(
                onTap: () {
                  HapticFeedback.selectionClick();
                  _controller.updateSettings(logoSizePercent: pct.toDouble());
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: (logoPct - pct).abs() <= 3 ? c.skyDeep : c.bgControl,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$pct%',
                    style: TextStyle(
                      color: (logoPct - pct).abs() <= 3 ? c.onAccent : c.ink,
                      fontSize: 12,
                      fontWeight: (logoPct - pct).abs() <= 3
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCornerPill(
    FulookColors c, {
    required String label,
    required WatermarkPosition position,
    required bool active,
  }) {
    return _TactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        _controller.updateSettings(watermarkPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CornerIndicatorGlyph(
              position: position,
              color: active ? c.onAccent : c.ink2,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? c.onAccent : c.ink,
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScalePresetPill(
    FulookColors c, {
    required int percent,
    required bool active,
  }) {
    return _TactilePressScale(
      onTap: () {
        HapticFeedback.selectionClick();
        _controller.updateSettings(fontScalePercent: percent.toDouble());
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
        decoration: BoxDecoration(
          color: active ? c.skyDeep : c.bgControl,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          '$percent%',
          style: TextStyle(
            color: active ? c.onAccent : c.ink,
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? c.bgCard : Colors.transparent,
          borderRadius: BorderRadius.circular(8.5),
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
      overlayColor: c.skyDeep.withValues(alpha: 0.14),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 9.5,
        elevation: 2.0,
      ),
    );
  }

  Widget _buildResetPill(
    FulookColors c, {
    Key? key,
    required String label,
    required VoidCallback onTap,
  }) {
    return _TactilePressScale(
      key: key,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: c.bgControl,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.restart_alt_rounded, size: 13, color: c.skyText),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: c.skyText,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStudioResetFooter(FulookColors c, SettingsModel settings) {
    final hasCustom = StampStudioScreen.hasCustomStampSettings(settings);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
      child: Center(
        child: _TactilePressScale(
          key: const ValueKey('studio_footer_reset_btn'),
          onTap: _confirmAndResetAllStampSettings,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: hasCustom ? c.dangerTint : c.bgControl,
              borderRadius: BorderRadius.circular(11),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.restart_alt_rounded,
                    size: 16,
                    color: hasCustom ? c.danger : c.muted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    hasCustom
                        ? 'Đặt lại toàn bộ tem mặc định'
                        : 'Tem đang ở cài đặt mặc định',
                    style: TextStyle(
                      color: hasCustom ? c.danger : c.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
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

  Widget _buildSectionLabel(
    FulookColors c,
    String title, {
    Widget? trailing,
  }) {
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
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _buildCardContainer(FulookColors c, Widget child) {
    return ColoredBox(color: Colors.transparent, child: child);
  }
}

class _TactilePressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const _TactilePressScale({super.key, required this.child, required this.onTap});

  @override
  State<_TactilePressScale> createState() => _TactilePressScaleState();
}

class _TactilePressScaleState extends State<_TactilePressScale> {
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
    final accent = selected ? colors.skyDeep : colors.ink2;
    final subtle = selected
        ? colors.skyDeep.withValues(alpha: 0.35)
        : colors.muted.withValues(alpha: 0.45);

    return Container(
      width: 40,
      height: 32,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: selected ? colors.skyTint : colors.bgControl,
        borderRadius: BorderRadius.circular(8),
      ),
      child: _buildGlyph(accent, subtle),
    );
  }

  Widget _buildGlyph(Color accent, Color subtle) {
    switch (styleIndex) {
      case 0:
        return Row(
          children: [
            Container(
              width: 2.5,
              height: 16,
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
                  Container(height: 4.5, width: 15, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2, width: 20, color: subtle),
                  const SizedBox(height: 2),
                  Container(height: 2, width: 13, color: subtle),
                ],
              ),
            ),
          ],
        );
      case 1:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: 4, width: 14, color: accent),
            const SizedBox(height: 3),
            Container(height: 2, width: 24, color: subtle),
            const SizedBox(height: 2),
            Container(height: 2, width: 18, color: subtle),
          ],
        );
      case 2:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(height: 3, width: 11, color: accent),
                const SizedBox(width: 3),
                Container(height: 3, width: 9, color: subtle),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(child: Container(height: 2, color: subtle)),
                const SizedBox(width: 2),
                Expanded(child: Container(height: 2, color: accent)),
              ],
            ),
            const SizedBox(height: 2),
            Container(height: 2, width: 20, color: subtle),
          ],
        );
      case 3:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 4.5,
              width: 17,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 3),
            Container(height: 2, width: 24, color: subtle),
            const SizedBox(height: 2),
            Container(height: 2, width: 18, color: subtle),
          ],
        );
      default:
        return Row(
          children: [
            Container(
              width: 13,
              height: 16,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(3),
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
                  Container(height: 3, width: 10, color: accent),
                  const SizedBox(height: 3),
                  Container(height: 2, width: 11, color: subtle),
                ],
              ),
            ),
          ],
        );
    }
  }
}

class _CornerIndicatorGlyph extends StatelessWidget {
  final WatermarkPosition position;
  final Color color;

  const _CornerIndicatorGlyph({required this.position, required this.color});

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

class _PinPlaceDialog extends StatefulWidget {
  final String initialName;
  final String initialAddress;

  const _PinPlaceDialog({
    required this.initialName,
    required this.initialAddress,
  });

  @override
  State<_PinPlaceDialog> createState() => _PinPlaceDialogState();
}

class _PinPlaceDialogState extends State<_PinPlaceDialog> {
  late final TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final gpsAddr = widget.initialAddress.trim().isNotEmpty
        ? widget.initialAddress.trim()
        : 'Địa chỉ lấy tự động từ GPS';
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Text(
        'Ghim vị trí này',
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.done,
              style: TextStyle(color: c.ink, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Tên địa điểm (VD: Trạm B2)',
                hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                filled: true,
                fillColor: c.bgControl,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.gps_fixed_rounded, size: 15, color: c.skyText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      gpsAddr,
                      style: TextStyle(color: c.ink2, fontSize: 12.5, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Hủy', style: TextStyle(color: c.ink2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text,
            address: widget.initialAddress.trim(),
          )),
          style: TextButton.styleFrom(foregroundColor: c.skyDeep),
          child: const Text(
            'Ghim',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _BrandNameDialog extends StatefulWidget {
  final String initialName;

  const _BrandNameDialog({required this.initialName});

  @override
  State<_BrandNameDialog> createState() => _BrandNameDialogState();
}

class _BrandNameDialogState extends State<_BrandNameDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return AlertDialog(
      backgroundColor: c.bgChrome,
      title: Text(
        'Tên thương hiệu trên tem',
        style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        style: TextStyle(color: c.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'VD: FULOOK hoặc để trống nếu chỉ hiện logo',
          hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
          suffixIcon: _ctrl.text.isNotEmpty
              ? IconButton(
                  tooltip: 'Xóa tên',
                  icon: Icon(Icons.close_rounded, size: 16, color: c.muted),
                  onPressed: () {
                    setState(() => _ctrl.clear());
                  },
                )
              : null,
        ),
      ),
      actions: [
        if (_ctrl.text.trim() != 'FULOOK')
          TextButton(
            key: const ValueKey('studio_brand_dialog_reset_btn'),
            onPressed: () => Navigator.of(context).pop('FULOOK'),
            child: Text(
              'Mặc định',
              style: TextStyle(color: c.skyText, fontWeight: FontWeight.w600),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Hủy', style: TextStyle(color: c.ink2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(
            'Lưu',
            style: TextStyle(color: c.skyDeep, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
