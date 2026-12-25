import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:fulook/widgets/stamp_studio/stamp_appearance_tab.dart';
import 'package:fulook/widgets/stamp_studio/stamp_data_tab.dart';
import 'package:fulook/widgets/stamp_studio/stamp_studio_shared.dart';
import 'package:fulook/widgets/stamp_studio/stamp_style_tab.dart';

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
    final safeIdx = index.clamp(0, kStampStyles.length - 1);
    return kStampStyles[safeIdx].shortName;
  }

  static bool hasCustomStampSettings(SettingsModel s) {
    return !s.showWatermark ||
        s.watermarkStyle != 0 ||
        s.watermarkPosition != WatermarkPosition.bottomLeft ||
        !s.showDateTime ||
        !s.use24HourFormat ||
        s.showSeconds ||
        !s.showWeekday ||
        s.hasCustomDateTime ||
        s.hasCustomAddress ||
        s.hasCustomMapPin ||
        !s.showAddress ||
        s.activeSavedPlaceId != null ||
        s.showCoordinates ||
        s.coordinateFormat != CoordinateFormat.dec ||
        s.showAltitude ||
        s.showAccuracy ||
        s.showHeading ||
        !s.showAppName ||
        s.customLogoBase64.trim().isNotEmpty ||
        (s.logoSizePercent - 100.0).abs() > 0.5 ||
        (s.miniMapOpacity - 0.62).abs() > 0.01 ||
        s.showMiniMap ||
        (s.miniMapSizePercent - 100.0).abs() > 0.5 ||
        s.miniMapShape != MiniMapShape.mistyCorner ||
        s.effectiveMiniMapPosition != s.watermarkPosition.oppositeHorizontal ||
        !s.showHash ||
        s.showSensorData ||
        s.showAnchorDistance ||
        s.showProject ||
        s.projectName.isNotEmpty ||
        s.includeProjectInFilename ||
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
      clearCustomDateTime: true,
      useCustomAddress: false,
      customAddress: '',
      clearCustomMapPin: true,
      showAddress: true,
      clearActiveSavedPlaceId: true,
      showCoordinates: false,
      coordinateFormat: CoordinateFormat.dec,
      showAltitude: false,
      showAccuracy: false,
      showHeading: false,
      showAppName: true,
      customLogoBase64: '',
      logoSizePercent: 100.0,
      showMiniMap: false,
      miniMapSizePercent: 100.0,
      miniMapOpacity: 0.62,
      miniMapShape: MiniMapShape.mistyCorner,
      miniMapPosition: WatermarkPosition.bottomRight,
      showHash: true,
      showSensorData: false,
      showAnchorDistance: false,
      showProject: false,
      projectName: '',
      includeProjectInFilename: false,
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
  bool _isClosing = false;
  OverlayEntry? _coachMarksEntry;
  final GlobalKey _coachPreviewKey = GlobalKey(debugLabel: 'studio_coach_preview');
  final GlobalKey _coachTabsKey = GlobalKey(debugLabel: 'studio_coach_tabs');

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
    _syncEnvironmentSubscription(initial.showSensorData);
    if (initial.showSensorData) {
      _locationService.startEnvironmentMonitoring(force: true);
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_maybeShowCoachMarks());
    });
  }

  Future<void> _maybeShowCoachMarks() async {
    if (!mounted || _coachMarksEntry != null) return;
    if (!(await FulookCoachMarksOverlay.shouldShowForScreen('stamp_studio'))) {
      return;
    }
    if (!mounted ||
        _coachMarksEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    await FulookCoachMarksOverlay.markScreenSeen('stamp_studio');
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late final OverlayEntry entry;
    void close() {
      if (_coachMarksEntry == entry) {
        entry.remove();
        _coachMarksEntry = null;
      }
    }

    entry = OverlayEntry(
      builder: (_) => SizedBox.expand(
        child: FulookCoachMarksOverlay(
          steps: [
            CoachMarkStep(
              targetKey: _coachPreviewKey,
              title: AppStrings.t('Xem trước tem GPS', 'GPS Stamp Preview'),
              description: AppStrings.t('Mọi thay đổi về vị trí, kiểu dáng và dữ liệu sẽ hiển thị trực tiếp tại đây.', 'All changes to position, style, and data appear live right here.'),
            ),
            CoachMarkStep(
              targetKey: _coachTabsKey,
              title: AppStrings.t('Tùy chỉnh chi tiết', 'Fine-tune Details'),
              description: AppStrings.t('Chuyển giữa Kiểu dáng, Dữ liệu và Giao diện để thiết kế tem theo ý bạn.', 'Switch between Style, Data, and Appearance to customize your stamp.'),
            ),
          ],
          onFinish: close,
        ),
      ),
    );
    _coachMarksEntry = entry;
    overlay.insert(entry);
  }

  Future<void> _loadLatestSavedPhoto() async {
    try {
      final files = await StorageService.instance.getSavedPhotos();
      for (final f in files) {
        if (StorageService.isVideoFile(f)) continue;
        final exists = await f.exists();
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
    _coachMarksEntry?.remove();
    _coachMarksEntry = null;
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

  void _syncEnvironmentSubscription(bool enabled) {
    if (enabled) {
      _envSub ??= _locationService.environmentStream.listen((env) {
        if (mounted) setState(() => _currentEnv = env);
      });
    } else {
      _envSub?.cancel();
      _envSub = null;
    }
  }

  void _onSettingsChanged() {
    final s = _controller.settings;
    _syncEnvironmentSubscription(s.showSensorData);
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

  void _showStudioNotice(
    String message, {
    Duration duration = const Duration(seconds: 3),
    FulookFeedbackTone tone = FulookFeedbackTone.info,
  }) {
    if (!mounted) return;
    FulookFeedback.show(
      context,
      message,
      tone: tone,
      duration: duration,
    );
  }


  void _cycleCoordinateFormat() {
    HapticFeedback.selectionClick();
    _controller.updateSettings(
      coordinateFormat: _controller.settings.coordinateFormat.next,
    );
  }

  Future<void> _applyAndClose() async {
    if (_isClosing) return;
    _isClosing = true;
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    await _controller.updateSettings(
      projectName: _projectController.text,
      inspectorName: _inspectorController.text,
      customNote: _noteController.text,
    );
    await _controller.flushSave();
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
    } else {
      _isClosing = false;
    }
  }

  Future<void> _confirmAndResetAllStampSettings() async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    if (!StampStudioScreen.hasCustomStampSettings(_controller.settings)) {
      _showStudioNotice(
        AppStrings.t('Tem đang ở cài đặt mặc định', 'Stamp is already at default settings'),
        duration: const Duration(seconds: 2),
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
          AppStrings.t('Đặt lại tem mặc định?', 'Reset stamp to default?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t('Kiểu dáng, dữ liệu hiển thị, logo, chữ và màu sắc của tem sẽ trở về mặc định ban đầu.', 'Stamp style, displayed data, logo, text, and colors will return to defaults.'),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('studio_confirm_reset_all_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.t('Đặt lại', 'Reset'),
              style: const TextStyle(fontWeight: FontWeight.w700),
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
    _showStudioNotice(
      AppStrings.t('Đã đặt lại tem về mặc định', 'Stamp reset to default'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _showSaveCustomPresetDialog() async {
    FocusScope.of(context).unfocus();
    final savedName = await showDialog<String>(
      context: context,
      builder: (_) => const _SaveCustomPresetDialog(),
    );

    if (savedName == null || !mounted) return;
    final trimmed = savedName.trim();
    if (trimmed.isEmpty) {
      _showStudioNotice(AppStrings.t('Vui lòng nhập tên mẫu', 'Please enter a preset name'));
      return;
    }

    final preset = await _controller.saveCustomPreset(trimmed);
    if (!mounted) return;
    _showStudioNotice(AppStrings.t('Đã lưu mẫu "${preset.name}"', 'Saved preset "${preset.name}"'));
  }

  Future<void> _applyCustomPreset(CustomStampPreset preset) async {
    final ok = await _controller.applyCustomPreset(preset.id);
    if (!mounted) return;
    if (ok) {
      _showStudioNotice(AppStrings.t('Đã áp dụng mẫu "${preset.name}"', 'Applied preset "${preset.name}"'));
    }
  }

  Future<void> _deleteCustomPreset(CustomStampPreset preset) async {
    final ok = await _controller.deleteCustomPreset(preset.id);
    if (!mounted) return;
    if (ok) {
      _showStudioNotice(AppStrings.t('Đã xóa mẫu "${preset.name}"', 'Deleted preset "${preset.name}"'));
    }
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

    return PopScope(
      canPop: !kIsWeb && Platform.isIOS,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          final project = _projectController.text;
          final inspector = _inspectorController.text;
          final note = _noteController.text;
          unawaited(
            _controller
                .updateSettings(
                  projectName: project,
                  inspectorName: inspector,
                  customNote: note,
                )
                .then((_) => _controller.flushSave()),
          );
          return;
        }
        unawaited(_applyAndClose());
      },
      child: Scaffold(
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
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 44,
              height: 44,
              child: IconButton(
                onPressed: _applyAndClose,
                tooltip: AppStrings.t('Đóng', 'Close'),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.close_rounded, color: c.ink, size: 21),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 52),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                AppStrings.t('Studio Chỉnh sửa Ghim', 'Stamp Studio'),
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(
                  color: c.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 44,
              height: 44,
              child: IconButton(
                key: const ValueKey('studio_reset_all_btn'),
                onPressed: _confirmAndResetAllStampSettings,
                tooltip: AppStrings.t('Đặt lại tem mặc định', 'Reset stamp to default'),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.restart_alt_rounded,
                  color: hasCustom ? c.skyText : c.muted,
                  size: 20,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMasterToggleBar(FulookColors c, SettingsModel settings) {
    void handleToggle(bool next) {
      HapticFeedback.selectionClick();
      _controller.updateSettings(showWatermark: next);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListenableBuilder(
          listenable: ProService.instance,
          builder: (context, _) {
            if (ProService.instance.isPro ||
                !ProService.hasProOnlyStampSettings(settings)) {
              return const SizedBox.shrink();
            }
            final summary = ProService.proStampFeatureSummary(settings);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                key: const ValueKey('studio_pro_preview_banner'),
                padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.40),
                    width: 0.9,
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.workspace_premium_rounded,
                      size: 16,
                      color: Color(0xFFD97706),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => ProService.showPaywall(
                          context,
                          featureTitle: summary,
                          onSwitchToFree: () => unawaited(
                            ProService.revertProCaptureSettingsToFree(),
                          ),
                        ),
                        child: Text(
                          summary != null
                              ? AppStrings.t(
                                  'Đang xem thử Pro ($summary) · Mở khóa khi chụp',
                                  'Previewing Pro ($summary) · Unlock to capture',
                                )
                              : AppStrings.t(
                                  'Đang xem thử tính năng Pro · Mở khóa khi chụp',
                                  'Previewing Pro features · Unlock to capture',
                                ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      key: const ValueKey('studio_revert_pro_preview_btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        unawaited(ProService.revertProCaptureSettingsToFree());
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: c.bgCard,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: c.hairline, width: 0.8),
                        ),
                        child: Text(
                          AppStrings.t('Tắt Pro', 'Free'),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              HapticFeedback.selectionClick();
              handleToggle(!settings.showWatermark);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Hiển thị tem trên ảnh & video', 'Show stamp on photos & videos'),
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
                      ListenableBuilder(
                        listenable: ProService.instance,
                        builder: (context, _) {
                          if (ProService.instance.isPro) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.45),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                AppStrings.t('Tắt tem: PRO', 'Hide: PRO'),
                                style: const TextStyle(
                                  color: Color(0xFFD97706),
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    FulookIosSwitch(
                      value: settings.showWatermark,
                      onChanged: (v) =>
                          handleToggle(v),
                    ),
                  ],
                ),
              ),
            ),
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
    final bottomPad =
        isKeyboardOpen ? 12.0 : math.max(media.padding.bottom + 12.0, 20.0);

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
          constraints.maxHeight - (isKeyboardOpen ? 100.0 : 250.0),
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
    final leftBottomPad = isKeyboardOpen
        ? 10.0
        : math.max(media.padding.bottom, 14.0) + 10.0;
    final listBottomPad = isKeyboardOpen ? 10.0 : 12.0;

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final availW = math.min(outerConstraints.maxWidth, 980.0);
        final leftWidth = (availW * 0.42).clamp(240.0, 360.0);

        final verticalHinge = media.displayFeatures.where((df) {
          final isHingeType = df.type == ui.DisplayFeatureType.hinge ||
              df.type == ui.DisplayFeatureType.fold;
          return isHingeType &&
              df.bounds.height > df.bounds.width &&
              df.bounds.width > 0;
        }).firstOrNull;
        final hingeGap = verticalHinge != null
            ? math.max(12.0, verticalHinge.bounds.width + 8.0)
            : 4.0;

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
                    padding: EdgeInsets.fromLTRB(14, 10, 8, leftBottomPad),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final hasProBanner = !ProService.instance.isPro &&
                            ProService.hasProOnlyStampSettings(settings);
                        final reservedBottom = isKeyboardOpen
                            ? 0.0
                            : (hasProBanner ? 116.0 : 64.0);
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
                SizedBox(width: hingeGap),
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
                          padding: EdgeInsets.fromLTRB(
                            10,
                            2,
                            14,
                            listBottomPad + math.max(media.padding.bottom, 8.0),
                          ),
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
      key: _coachPreviewKey,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxStampWidth = math.max(1.0, constraints.maxWidth - 24.0);
            final maxStampHeight = math.max(1.0, constraints.maxHeight - 20.0);
            final basePreviewScale =
                (math.min(
                          constraints.maxWidth,
                          FulookWatermarkFormatter.referenceShortEdge,
                        ) /
                        FulookWatermarkFormatter.referenceShortEdge) *
                    0.72;
            final miniMapFactor =
                settings.miniMapSizePercent.clamp(60.0, 150.0) / 100.0;
            final cardPreviewScale = settings.isAttachedMistyMiniMap
                ? math.min(
                    basePreviewScale,
                    (maxStampHeight / (220.0 * miniMapFactor))
                        .clamp(0.32, basePreviewScale),
                  )
                : basePreviewScale;
            final Alignment standaloneMapAlignment =
                switch (settings.effectiveMiniMapPosition) {
              WatermarkPosition.topLeft => Alignment.topLeft,
              WatermarkPosition.topRight => Alignment.topRight,
              WatermarkPosition.bottomLeft => Alignment.bottomLeft,
              WatermarkPosition.bottomRight => Alignment.bottomRight,
            };
            final double standalonePreviewSize =
                FulookWatermarkFormatter.computeStandaloneMiniMapSize(
              frameScale: cardPreviewScale,
              shortEdge: math.min(constraints.maxWidth, constraints.maxHeight),
              sizePercent: settings.miniMapSizePercent,
            ).clamp(38.0, math.max(38.0, maxStampHeight * 0.68));
            final bool standaloneOppositeSameRow = settings.isStandaloneMiniMap &&
                settings.effectiveMiniMapPosition !=
                    settings.watermarkPosition &&
                settings.effectiveMiniMapPosition ==
                    settings.watermarkPosition.oppositeHorizontal;
            final double effectiveStampWidth = standaloneOppositeSameRow
                ? math.max(
                    120.0,
                    maxStampWidth - standalonePreviewSize - 10.0,
                  )
                : maxStampWidth;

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
                      child: Text(
                        AppStrings.t('Đã tắt tem GPS', 'GPS stamp disabled'),
                        style: const TextStyle(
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
                          maxWidth: effectiveStampWidth,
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
                                timestamp: settings.effectiveDateTime(now),
                                position: _currentPosition,
                                address: settings.effectiveAddress(
                                  previewAddress,
                                ),
                                compassHeading: _liveHeading,
                                gnss: _currentGnss,
                                env: _currentEnv.hasData
                                    ? _currentEnv
                                    : _locationService.currentEnvironment,
                                shortHash: settings.showHash
                                    ? 'SHA:9F4A-1C2E-7B3D-8B2E'
                                    : null,
                                previewScale: cardPreviewScale,
                                rightAligned: isRight,
                                maxWidth: math.max(120.0, effectiveStampWidth),
                                showStandaloneMapOfflineFallback: true,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                if (settings.showWatermark &&
                    settings.isStandaloneMiniMap &&
                    settings.effectiveMiniMapPosition !=
                        settings.watermarkPosition)
                  Builder(
                    builder: (_) {
                      final mapCoords = settings.effectiveMiniMapCoords(
                        gpsLat: _currentPosition?.latitude,
                        gpsLng: _currentPosition?.longitude,
                      );
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Align(
                          alignment: standaloneMapAlignment,
                          child: FulookStandaloneMiniMapWidget(
                            key: const ValueKey('studio_standalone_minimap_preview'),
                            latitude: mapCoords?.latitude,
                            longitude: mapCoords?.longitude,
                            shape: settings.miniMapShape,
                            size: standalonePreviewSize,
                            scale: cardPreviewScale,
                            opacity: settings.miniMapOpacity,
                            showOfflineGridFallback: true,
                          ),
                        ),
                      );
                    },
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
    return Image.file(
      photoFile,
      fit: BoxFit.cover,
      cacheWidth: 640,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  Widget _buildSegmentedControl(FulookColors c) {
    final labels = [AppStrings.t('Kiểu dáng', 'Style'), AppStrings.t('Dữ liệu', 'Data'), AppStrings.t('Giao diện', 'Appearance')];
    final alignX = _activeTab == 0 ? -1.0 : (_activeTab == 1 ? 0.0 : 1.0);

    return Container(
      key: _coachTabsKey,
      height: 44,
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
    final Widget tabWidget;
    switch (_activeTab) {
      case 0:
        tabWidget = StampStyleTab(
          c: c,
          settings: settings,
          controller: _controller,
          onSaveCustomPreset: _showSaveCustomPresetDialog,
          onApplyCustomPreset: _applyCustomPreset,
          onDeleteCustomPreset: _deleteCustomPreset,
        );
        break;
      case 1:
        tabWidget = StampDataTab(
          c: c,
          settings: settings,
          controller: _controller,
          locationService: _locationService,
          currentPosition: _currentPosition,
          currentAddress: _currentAddress,
          liveHeading: _liveHeading,
          currentEnv: _currentEnv,
          savedPlaces: _savedPlaces,
          projectController: _projectController,
          projectFocus: _projectFocus,
          inspectorController: _inspectorController,
          inspectorFocus: _inspectorFocus,
          noteController: _noteController,
          noteFocus: _noteFocus,
          onShowNotice: (msg) => _showStudioNotice(msg),
          onCycleCoordinateFormat: _cycleCoordinateFormat,
          onSwitchToAppearanceTab: () => setState(() => _activeTab = 2),
          onToggleAnchorDistance: _onToggleAnchorDistance,
          onSetDistanceAnchorHere: _handleSetDistanceAnchorHere,
          onDeleteSavedPlace: _deleteSavedPlace,
          onShowPinPlaceDialog: _showPinPlaceDialog,
          onSyncEnvironment: () =>
              _syncEnvironmentSubscription(_controller.settings.showSensorData),
        );
        break;
      case 2:
        tabWidget = StampAppearanceTab(
          c: c,
          settings: settings,
          controller: _controller,
          isPickingLogo: _isPickingLogo,
          decodedCustomLogo: _decodedCustomLogo,
          onPickCustomLogo: _pickAndSaveCustomLogo,
        );
        break;
      default:
        tabWidget = StampStyleTab(
          c: c,
          settings: settings,
          controller: _controller,
          onSaveCustomPreset: _showSaveCustomPresetDialog,
          onApplyCustomPreset: _applyCustomPreset,
          onDeleteCustomPreset: _deleteCustomPreset,
        );
    }
    return [
      tabWidget,
      _buildStudioResetFooter(c, settings),
    ];
  }

  void _onToggleAnchorDistance(bool v) {
    _controller.updateSettings(showAnchorDistance: v);
    if (!v || _locationService.hasDistanceAnchor) return;
    final pos = _currentPosition ?? _locationService.currentPosition;
    final hasValidGps = pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            hasValidGps
                ? AppStrings.t('Chưa đặt mốc 0m — nhấn để đặt tại vị trí hiện tại', '0m anchor not set — tap to set at current location')
                : AppStrings.t('Chưa có mốc 0m — cần tín hiệu GPS để đặt mốc tại đây', 'No 0m anchor — GPS signal required to set here'),
          ),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          action: hasValidGps
              ? SnackBarAction(
                  label: AppStrings.t('Đặt mốc 0m', 'Set 0m anchor'),
                  onPressed: _handleSetDistanceAnchorHere,
                )
              : null,
        ),
      );
  }

  Future<void> _handleSetDistanceAnchorHere() async {
    HapticFeedback.selectionClick();
    final pos = _currentPosition ?? _locationService.currentPosition;
    final hasValidGps = pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0);
    if (!hasValidGps) {
      _showStudioNotice(AppStrings.t('Chưa có tọa độ GPS để đặt mốc 0m', 'No GPS coordinates to set 0m anchor'));
      return;
    }
    final addr =
        (_currentAddress ?? _locationService.currentAddress ?? '').trim();
    final label = addr.isNotEmpty ? addr.split(',').first.trim() : null;
    final ok = await _locationService.setDistanceAnchor(
      label: label,
      latitude: pos.latitude,
      longitude: pos.longitude,
    );
    if (!mounted) return;
    if (ok) {
      await _controller.updateSettings(
        showAnchorDistance: true,
        clearActiveSavedPlaceId: true,
      );
      _showStudioNotice(AppStrings.t('Đã đặt mốc 0m tại vị trí hiện tại', '0m anchor set at current location'));
    } else {
      _showStudioNotice(AppStrings.t('Chưa có tọa độ GPS hợp lệ để đặt mốc 0m', 'No valid GPS coordinates to set 0m anchor'));
    }
  }

  Future<void> _deleteSavedPlace(SavedPlace place) async {
    HapticFeedback.selectionClick();
    final wasActive = _controller.settings.activeSavedPlaceId == place.id;
    await _locationService.deleteSavedPlace(place.id);
    if (wasActive) {
      await _controller.updateSettings(clearActiveSavedPlaceId: true);
      await _locationService.clearDistanceAnchor();
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(AppStrings.t('Đã xóa mốc "${place.name}"', 'Deleted anchor "${place.name}"')),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: AppStrings.t('Hoàn tác', 'Undo'),
            onPressed: () async {
              final restored = await _locationService.savePlace(
                name: place.name,
                address: place.address,
                latitude: place.latitude,
                longitude: place.longitude,
              );
              if (restored != null && wasActive) {
                await _locationService.setDistanceAnchor(
                  label: restored.name,
                  latitude: restored.latitude,
                  longitude: restored.longitude,
                );
                await _controller.updateSettings(
                  activeSavedPlaceId: restored.id,
                );
              }
            },
          ),
        ),
      );
  }

  Future<void> _showPinPlaceDialog(
    SettingsModel settings,
    String liveAddress,
  ) async {
    HapticFeedback.selectionClick();
    final pos = _currentPosition ?? _locationService.currentPosition;
    final hasValidGps = pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0);
    if (!hasValidGps) {
      _showStudioNotice(
        AppStrings.t('Chưa có tọa độ GPS để ghim vị trí', 'No GPS coordinates to pin location'),
        duration: const Duration(seconds: 2),
      );
      return;
    }

    final currentText = (_currentAddress ?? '').trim();
    final seedAddress = currentText.isNotEmpty
        ? currentText
        : (liveAddress == 'Chưa có địa chỉ GPS' || liveAddress == 'No GPS address yet' ? '' : liveAddress);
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
    if (nameText.isEmpty) {
      _showStudioNotice(
        AppStrings.t('Vui lòng nhập tên gợi nhớ', 'Please enter a label name'),
        duration: const Duration(seconds: 2),
      );
      return;
    }

    final created = await _locationService.savePlace(
      name: nameText,
      address: addrText,
      latitude: pos.latitude,
      longitude: pos.longitude,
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

    _showStudioNotice(
      created != null
          ? AppStrings.t('Đã ghim vị trí: ${created.name}', 'Pinned location: ${created.name}')
          : AppStrings.t('Chưa có tọa độ GPS để ghim vị trí', 'No GPS coordinates to pin location'),
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _pickAndSaveCustomLogo() async {
    if (_isPickingLogo) return;
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _isPickingLogo = true);
    try {
      final picked = await pickImageBytesDetailed();
      if (!mounted) return;
      if (picked.tooLarge) {
        _showStudioNotice(
          AppStrings.t(
            'Ảnh logo vượt quá giới hạn 12 MB. Vui lòng chọn ảnh nhỏ hơn.',
            'Logo image exceeds the 12 MB limit. Please choose a smaller image.',
          ),
          duration: const Duration(seconds: 3),
        );
        return;
      }
      final rawBytes = picked.bytes;
      if (rawBytes == null || rawBytes.isEmpty) return;

      final String? b64 = await compute(_encodeCustomLogoBase64Isolate, rawBytes);
      if (!mounted) return;
      if (b64 == null || b64.isEmpty) {
        _showStudioNotice(AppStrings.t('Không đọc được định dạng ảnh logo đã chọn', 'Unsupported logo image format'));
        return;
      }

      await _controller.updateSettings(
        customLogoBase64: b64,
        showAppName: true,
      );
      _showStudioNotice(
        AppStrings.t('Đã cập nhật ảnh logo cho tem', 'Updated stamp logo image'),
        duration: const Duration(seconds: 2),
      );
    } catch (_) {
      _showStudioNotice(
        AppStrings.t('Không thể chọn ảnh logo lúc này', 'Unable to pick logo image right now'),
        duration: const Duration(seconds: 2),
      );
    } finally {
      if (mounted) {
        setState(() => _isPickingLogo = false);
      } else {
        _isPickingLogo = false;
      }
    }
  }

  Widget _buildStudioResetFooter(FulookColors c, SettingsModel settings) {
    final hasCustom = StampStudioScreen.hasCustomStampSettings(settings);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
      child: Center(
        child: StampTactilePressScale(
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
                        ? AppStrings.t('Đặt lại toàn bộ tem mặc định', 'Reset all stamp settings to default')
                        : AppStrings.t('Tem đang ở cài đặt mặc định', 'Stamp is already at default settings'),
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
        : AppStrings.t('Địa chỉ lấy tự động từ GPS', 'Address auto-resolved from GPS');
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Text(
        AppStrings.t('Ghim vị trí này', 'Pin this location'),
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
                hintText: AppStrings.t('Tên địa điểm (VD: Trạm B2)', 'Location name (e.g. Station B2)'),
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
          child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text,
            address: widget.initialAddress.trim(),
          )),
          style: TextButton.styleFrom(foregroundColor: c.skyDeep),
          child: Text(
            AppStrings.t('Ghim', 'Pin'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _SaveCustomPresetDialog extends StatefulWidget {
  const _SaveCustomPresetDialog();

  @override
  State<_SaveCustomPresetDialog> createState() =>
      _SaveCustomPresetDialogState();
}

class _SaveCustomPresetDialogState extends State<_SaveCustomPresetDialog> {
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _pop([String? result]) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Text(
        AppStrings.t('Lưu thành mẫu riêng', 'Save as custom preset'),
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: TextField(
        key: const ValueKey('studio_custom_preset_name_field'),
        controller: _nameCtrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        style: TextStyle(color: c.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: AppStrings.t('Tên mẫu (VD: Công trình A1)', 'Preset name (e.g. Site A1)'),
          hintStyle: TextStyle(color: c.muted, fontSize: 13),
          filled: true,
          fillColor: c.bgControl,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
        ),
        onSubmitted: (val) => _pop(val),
      ),
      actions: [
        TextButton(
          onPressed: () => _pop(),
          child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
        ),
        TextButton(
          key: const ValueKey('studio_custom_preset_confirm_btn'),
          onPressed: () => _pop(_nameCtrl.text),
          style: TextButton.styleFrom(foregroundColor: c.skyDeep),
          child: Text(
            AppStrings.t('Lưu', 'Save'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
