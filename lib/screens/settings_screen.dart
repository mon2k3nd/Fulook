import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';

const List<Shadow> _kWatermarkShadows = [
  Shadow(color: Colors.black, offset: Offset(1.5, 1.5), blurRadius: 4.0),
  Shadow(color: Colors.black, offset: Offset(-1.0, -1.0), blurRadius: 3.0),
  Shadow(color: Colors.black87, offset: Offset(1.0, -1.0), blurRadius: 3.0),
  Shadow(color: Colors.black87, offset: Offset(-1.0, 1.0), blurRadius: 3.0),
];

/// Redesigned SettingsScreen matching the Fulook dark slate design system.
/// Features deep slate navy palette (#0A0F18), cards (#141C28, border #1E293B),
/// Electric Dodger Blue active accents (#2563EB), 1:1 live watermark preview
/// with real-time GPS & compass heading, GPS status management, clean Material 3
/// dark switches, landscape responsiveness, and keyboard-safe scrolling.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsController _controller = SettingsController.instance;
  final LocationService _locationService = LocationService.instance;

  late TextEditingController _appNameController;
  late TextEditingController _customNoteController;
  final FocusNode _appNameFocus = FocusNode();
  final FocusNode _customNoteFocus = FocusNode();

  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  StreamSubscription<GpsStatus>? _gpsStatusSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;

  GpsStatus _gpsStatus = GpsStatus.searching;
  Position? _currentPosition;
  String? _currentAddress;
  double? _liveHeading;
  bool _isRefreshingGps = false;

  int _savedMediaCount = 0;
  String _storageSizeStr = 'Đang tải...';

  @override
  void initState() {
    super.initState();
    _appNameController = TextEditingController(text: _controller.settings.appName);
    _customNoteController = TextEditingController(text: _controller.settings.customNote);
    _controller.addListener(_onSettingsChanged);

    // Initialize live GPS & compass snapshot
    _gpsStatus = _locationService.gpsStatus;
    _currentPosition = _locationService.currentPosition;
    _currentAddress = _locationService.currentAddress;
    _liveHeading = _locationService.effectiveHeading(_currentPosition);

    _gpsStatusSub = _locationService.statusStream.listen((status) {
      if (mounted) {
        setState(() => _gpsStatus = status);
      }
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

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });

    _loadStorageStats();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _controller.removeListener(_onSettingsChanged);
    _appNameController.dispose();
    _customNoteController.dispose();
    _appNameFocus.dispose();
    _customNoteFocus.dispose();
    super.dispose();
  }

  Future<void> _loadStorageStats() async {
    try {
      final files = await StorageService.instance.getSavedPhotos();
      int totalBytes = 0;
      for (final f in files) {
        try {
          totalBytes += await f.length();
        } catch (_) {}
      }

      final mb = totalBytes / (1024 * 1024);
      final sizeFormatted = mb >= 1024
          ? '${(mb / 1024).toStringAsFixed(1)} GB'
          : '${mb.toStringAsFixed(1)} MB';

      if (mounted) {
        setState(() {
          _savedMediaCount = files.length;
          _storageSizeStr = sizeFormatted;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageSizeStr = 'Khả dụng';
        });
      }
    }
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
    _syncControllerIfUnfocused(
      _appNameController,
      _appNameFocus,
      _controller.settings.appName,
    );
    _syncControllerIfUnfocused(
      _customNoteController,
      _customNoteFocus,
      _controller.settings.customNote,
    );
    if (mounted) setState(() {});
  }

  void _updateSettings({
    bool? showAppName,
    String? appName,
    bool? showDateTime,
    bool? showCoordinates,
    bool? showAltitude,
    bool? showAddress,
    bool? showHeading,
    bool? showAccuracy,
    bool? showGrid,
    int? timerSeconds,
    bool? showCustomNote,
    String? customNote,
    WatermarkPosition? watermarkPosition,
    CameraAspectRatio? aspectRatio,
    bool haptic = true,
  }) {
    if (haptic) {
      HapticFeedback.selectionClick();
    }
    _controller.updateSettings(
      showAppName: showAppName,
      appName: appName,
      showDateTime: showDateTime,
      showCoordinates: showCoordinates,
      showAltitude: showAltitude,
      showAddress: showAddress,
      showHeading: showHeading,
      showAccuracy: showAccuracy,
      showGrid: showGrid,
      timerSeconds: timerSeconds,
      showCustomNote: showCustomNote,
      customNote: customNote,
      watermarkPosition: watermarkPosition,
      aspectRatio: aspectRatio,
    );
  }

  Future<void> _refreshGps() async {
    if (_isRefreshingGps) return;
    HapticFeedback.lightImpact();
    setState(() => _isRefreshingGps = true);
    try {
      final granted = await _locationService.checkAndRequestPermission();
      if (granted) {
        await _locationService.getCurrentPosition(
          timeout: const Duration(seconds: 4),
        );
      }
    } catch (e) {
      debugPrint('SettingsScreen _refreshGps error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _gpsStatus = _locationService.gpsStatus;
          _currentPosition = _locationService.currentPosition;
          _currentAddress = _locationService.currentAddress;
          _liveHeading = _locationService.effectiveHeading(_currentPosition);
          _isRefreshingGps = false;
        });
      }
    }
  }

  Future<void> _openLocationSettings() async {
    HapticFeedback.lightImpact();
    if (kIsWeb) return;
    await _locationService.openLocationSettings();
  }

  Future<void> _openAppSettings() async {
    HapticFeedback.lightImpact();
    if (kIsWeb) return;
    await _locationService.openAppSettings();
  }

  void _resetToDefaults() {
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    const defaults = SettingsModel();
    _appNameController.value = TextEditingValue(
      text: defaults.appName,
      selection: TextSelection.collapsed(offset: defaults.appName.length),
    );
    _customNoteController.value = TextEditingValue(
      text: defaults.customNote,
      selection: TextSelection.collapsed(offset: defaults.customNote.length),
    );
    _controller.update(defaults);
  }

  @override
  Widget build(BuildContext context) {
    final settings = _controller.settings;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;

    final bottomPadding =
        (safePadding.bottom > 0 ? safePadding.bottom : 16.0) +
            (viewInsets.bottom > 0 ? 24.0 : 28.0);

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F18),
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0F18),
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).pop();
          },
        ),
        title: const Text(
          'Cài đặt',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: const Color(0xFF1E293B),
            height: 1,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isLandscape ? 680 : double.infinity,
              ),
              child: ListView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(16, 18, 16, bottomPadding),
                children: [
                  // 1. Live Watermark Preview Card (1:1 visual parity with Camera & WatermarkService)
                  _buildSectionHeader('XEM TRƯỚC ĐÓNG DẤU'),
                  const SizedBox(height: 8),
                  _buildPreviewCard(settings),
                  const SizedBox(height: 22),

                  // 2. GPS & Compass Status Card
                  _buildSectionHeader('TRẠNG THÁI GPS & LA BÀN'),
                  const SizedBox(height: 8),
                  _buildGpsStatusCard(),
                  const SizedBox(height: 22),

                  // 3. VỊ TRÍ ĐÓNG DẤU (4 góc selector with blue highlight)
                  _buildSectionHeader('VỊ TRÍ ĐÓNG DẤU'),
                  const SizedBox(height: 8),
                  _buildPositionSelector(settings),
                  const SizedBox(height: 22),

                  // 4. THÔNG TIN HIỂN THỊ
                  _buildSectionHeader('THÔNG TIN HIỂN THỊ'),
                  const SizedBox(height: 8),
                  _buildDisplayInfoCard(settings),
                  const SizedBox(height: 22),

                  // 5. CÔNG CỤ KHUNG NGẮM
                  _buildSectionHeader('CÔNG CỤ KHUNG NGẮM'),
                  const SizedBox(height: 8),
                  _buildCameraToolsCard(settings),
                  const SizedBox(height: 22),

                  // 6. DUNG LƯỢNG & BỘ NHỚ
                  _buildSectionHeader('DUNG LƯỢNG & BỘ NHỚ'),
                  const SizedBox(height: 8),
                  _buildStorageCard(),
                  const SizedBox(height: 22),

                  // 7. BẢO MẬT & ZERO-SERVER
                  _buildSectionHeader('BẢO MẬT & ZERO-SERVER'),
                  const SizedBox(height: 8),
                  _buildPrivacyCard(),
                  const SizedBox(height: 22),

                  // 8. THÔNG TIN ỨNG DỤNG
                  _buildSectionHeader('THÔNG TIN ỨNG DỤNG'),
                  const SizedBox(height: 8),
                  _buildAppBrandCard(),
                  const SizedBox(height: 20),

                  // 9. Khôi phục mặc định
                  _buildResetButton(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFF64748B),
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  /// Live Watermark Preview Card matching CameraScreen & WatermarkService 1:1.
  Widget _buildPreviewCard(SettingsModel settings) {
    final timeStr = DateFormat('HH:mm:ss').format(_now);
    final dateStr = DateFormat('dd/MM/yyyy').format(_now);

    final bool hasLivePos = _currentPosition != null;
    final String coordStr = hasLivePos
        ? LocationService.formatCoordinatesFromLatLng(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
          )
        : '21.0275° N, 105.8142° E';

    final String rawAlt = hasLivePos
        ? LocationService.formatAltitude(_currentPosition)
        : '';
    final String altDisplay =
        (rawAlt.isNotEmpty && rawAlt != '--') ? rawAlt : '15m';

    final String rawAcc =
        (hasLivePos && _currentPosition!.accuracy > 0)
            ? LocationService.formatAccuracy(_currentPosition!.accuracy)
            : '';
    final String accDisplay = rawAcc.isNotEmpty ? rawAcc : '±3m';

    final double? effectiveHeading =
        _liveHeading ?? _locationService.effectiveHeading(_currentPosition);
    final String headingDisplay = effectiveHeading != null
        ? LocationService.formatHeading(effectiveHeading)
        : '135° SE (Đông Nam)';

    final String addrDisplay =
        (_currentAddress != null && _currentAddress!.trim().isNotEmpty)
            ? _currentAddress!.trim()
            : '123 Đ. Nguyễn Huệ, Quận 1, TP. HCM';

    final String brandText = settings.appName.trim();
    final String noteText = settings.customNote.trim();

    Alignment alignment;
    CrossAxisAlignment crossAlign;
    TextAlign textAlign;
    bool isTop;
    bool isRight;
    switch (settings.watermarkPosition) {
      case WatermarkPosition.topLeft:
        alignment = Alignment.topLeft;
        crossAlign = CrossAxisAlignment.start;
        textAlign = TextAlign.left;
        isTop = true;
        isRight = false;
        break;
      case WatermarkPosition.topRight:
        alignment = Alignment.topRight;
        crossAlign = CrossAxisAlignment.end;
        textAlign = TextAlign.right;
        isTop = true;
        isRight = true;
        break;
      case WatermarkPosition.bottomLeft:
        alignment = Alignment.bottomLeft;
        crossAlign = CrossAxisAlignment.start;
        textAlign = TextAlign.left;
        isTop = false;
        isRight = false;
        break;
      case WatermarkPosition.bottomRight:
        alignment = Alignment.bottomRight;
        crossAlign = CrossAxisAlignment.end;
        textAlign = TextAlign.right;
        isTop = false;
        isRight = true;
        break;
    }

    final hasBrand = settings.showAppName && brandText.isNotEmpty;
    final hasNote = settings.showCustomNote && noteText.isNotEmpty;
    final hasAny = hasBrand ||
        settings.showDateTime ||
        settings.showCoordinates ||
        settings.showAltitude ||
        settings.showAccuracy ||
        settings.showHeading ||
        settings.showAddress ||
        hasNote;

    final isFreshLiveGps = hasLivePos && !_locationService.isUsingCachedLocation;
    final isLiveData = isFreshLiveGps || effectiveHeading != null;
    final String badgeLabel = isLiveData
        ? 'TRỰC TIẾP'
        : (hasLivePos ? 'VỊ TRÍ LƯU TẠM' : 'DỮ LIỆU MẪU');

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0D131D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Viewfinder background corner ticks
          Positioned.fill(
            child: CustomPaint(
              painter: _ViewfinderMarksPainter(),
            ),
          ),

          // Live / Sample status pill placed cleanly in the opposite corner band
          Positioned(
            top: isTop ? null : 10,
            bottom: isTop ? 10 : null,
            left: isRight ? 14 : null,
            right: isRight ? null : 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isLiveData
                    ? const Color(0xFF064E3B).withValues(alpha: 0.72)
                    : const Color(0xFF1E293B).withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isLiveData
                      ? const Color(0xFF10B981).withValues(alpha: 0.5)
                      : const Color(0xFF334155),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isLiveData
                          ? const Color(0xFF10B981)
                          : const Color(0xFF94A3B8),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    badgeLabel,
                    style: TextStyle(
                      color: isLiveData
                          ? const Color(0xFF34D399)
                          : const Color(0xFF94A3B8),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Floating watermark preview (auto-expands beyond 236px when all toggles enabled -> zero overflow)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 236),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16.0,
                isTop ? 16.0 : 38.0,
                16.0,
                isTop ? 38.0 : 16.0,
              ),
              child: Align(
                alignment: alignment,
                child: hasAny
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: crossAlign,
                        children: [
                          // 1. Brand header with crisp 18x18 transparent Fulook icon
                          if (hasBrand) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Image.asset(
                                  'assets/images/fulook_icon.png',
                                  width: 18,
                                  height: 18,
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.high,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    brandText.toUpperCase(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF60A5FA),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.0,
                                      shadows: _kWatermarkShadows,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                          ],

                          // 2. Bold monospace Clock + Date (1:1 with CameraScreen & WatermarkService)
                          if (settings.showDateTime) ...[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  timeStr,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'monospace',
                                    letterSpacing: 0.5,
                                    shadows: _kWatermarkShadows,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  dateStr,
                                  style: const TextStyle(
                                    color: Color(0xFFE2E8F0),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    shadows: _kWatermarkShadows,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                          ],

                          // 3. Monospace GPS Coordinates
                          if (settings.showCoordinates) ...[
                            Text(
                              coordStr,
                              textAlign: textAlign,
                              style: const TextStyle(
                                color: Color(0xFFF8FAFC),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'monospace',
                                height: 1.25,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],

                          // 4. Altitude & Accuracy
                          if (settings.showAltitude || settings.showAccuracy) ...[
                            Text(
                              [
                                if (settings.showAltitude) 'Cao độ: $altDisplay',
                                if (settings.showAccuracy) 'Sai số: $accDisplay',
                              ].join(' • '),
                              textAlign: textAlign,
                              style: const TextStyle(
                                color: Color(0xFFE2E8F0),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                height: 1.25,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],

                          // 5. Compass Heading (live via LocationService.effectiveHeading)
                          if (settings.showHeading) ...[
                            Text(
                              'Hướng: $headingDisplay',
                              textAlign: textAlign,
                              style: const TextStyle(
                                color: Color(0xFFE2E8F0),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                height: 1.25,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                            const SizedBox(height: 2),
                          ],

                          // 6. Street Address
                          if (settings.showAddress) ...[
                            Text(
                              addrDisplay,
                              textAlign: textAlign,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFF1F5F9),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w400,
                                height: 1.3,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                            if (hasNote) const SizedBox(height: 2),
                          ],

                          // 7. Custom Survey Note (matching WatermarkService position & sky-blue tone)
                          if (hasNote) ...[
                            Text(
                              'Ghi chú: $noteText',
                              textAlign: textAlign,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF7DD3FC),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                height: 1.3,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                          ],
                        ],
                      )
                    : const Center(
                        child: Text(
                          'Đã tắt toàn bộ thông tin đóng dấu',
                          style: TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 13,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// GPS & Compass Status Card with refresh & quick settings recovery actions.
  Widget _buildGpsStatusCard() {
    Color statusColor;
    Color statusBg;
    IconData statusIcon;
    String statusTitle;
    String statusDesc;

    switch (_gpsStatus) {
      case GpsStatus.locked:
        statusColor = const Color(0xFF10B981);
        statusBg = const Color(0xFF064E3B);
        statusIcon = Icons.gps_fixed_rounded;
        statusTitle = 'Đã khóa vệ tinh GPS';
        statusDesc = _currentPosition != null
            ? LocationService.formatCoordinatesFromLatLng(
                _currentPosition!.latitude,
                _currentPosition!.longitude,
              )
            : 'Tín hiệu ổn định';
        break;
      case GpsStatus.searching:
        statusColor = const Color(0xFFF59E0B);
        statusBg = const Color(0xFF78350F);
        statusIcon = Icons.gps_not_fixed_rounded;
        statusTitle = 'Đang tìm tín hiệu vệ tinh...';
        statusDesc = (_currentPosition != null && _locationService.isUsingCachedLocation)
            ? 'Tạm dùng vị trí gần nhất: ${LocationService.formatCoordinatesFromLatLng(_currentPosition!.latitude, _currentPosition!.longitude)}'
            : 'Di chuyển ra nơi thoáng đãng để khóa GPS nhanh hơn';
        break;
      case GpsStatus.disabled:
        statusColor = const Color(0xFFF97316);
        statusBg = const Color(0xFF7C2D12);
        statusIcon = Icons.location_disabled_rounded;
        statusTitle = 'Dịch vụ định vị (GPS) đang tắt';
        statusDesc = 'Bật định vị trên thiết bị để ghi tọa độ chính xác';
        break;
      case GpsStatus.denied:
        statusColor = const Color(0xFFEF4444);
        statusBg = const Color(0xFF7F1D1D);
        statusIcon = Icons.location_off_rounded;
        statusTitle = 'Chưa cấp quyền vị trí';
        statusDesc = 'Cấp quyền vị trí để đóng dấu tọa độ GPS và địa chỉ';
        break;
    }

    final heading = _liveHeading ?? _locationService.effectiveHeading(_currentPosition);
    final headingText =
        heading != null ? LocationService.formatHeading(heading) : 'Chờ cảm biến';
    final accText = (_currentPosition != null && _currentPosition!.accuracy > 0)
        ? LocationService.formatAccuracy(_currentPosition!.accuracy)
        : '--';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(statusIcon, color: statusColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusDesc,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _isRefreshingGps ? null : _refreshGps,
                tooltip: 'Làm mới GPS',
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFF1E293B)),
                ),
                icon: _isRefreshingGps
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF38BDF8),
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        color: Color(0xFF38BDF8),
                        size: 18,
                      ),
              ),
            ],
          ),

          // Live telemetry bar (accuracy + compass heading)
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF1E293B)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Sai số GPS',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        accText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                Container(width: 1, height: 26, color: const Color(0xFF1E293B)),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'La bàn thực tế',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        headingText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: heading != null
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF94A3B8),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Action buttons if GPS is disabled or permission denied
          if (_gpsStatus == GpsStatus.disabled || _gpsStatus == GpsStatus.denied) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_gpsStatus == GpsStatus.disabled)
                  ElevatedButton.icon(
                    onPressed: _openLocationSettings,
                    icon: const Icon(Icons.location_on_rounded, size: 16),
                    label: const Text('Bật GPS'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                if (_gpsStatus == GpsStatus.denied) ...[
                  ElevatedButton.icon(
                    onPressed: _refreshGps,
                    icon: const Icon(Icons.verified_user_outlined, size: 16),
                    label: const Text('Cấp quyền'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openAppSettings,
                    icon: const Icon(Icons.settings_outlined, size: 16),
                    label: const Text('Mở cài đặt'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFE2E8F0),
                      side: const BorderSide(color: Color(0xFF334155)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// VỊ TRÍ ĐÓNG DẤU: 4 góc selector with blue highlight (#2563EB)
  Widget _buildPositionSelector(SettingsModel settings) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái trên',
                  icon: Icons.north_west_rounded,
                  position: WatermarkPosition.topLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải trên',
                  icon: Icons.north_east_rounded,
                  position: WatermarkPosition.topRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.topRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildPositionOption(
                  title: 'Trái dưới (Mặc định)',
                  icon: Icons.south_west_rounded,
                  position: WatermarkPosition.bottomLeft,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildPositionOption(
                  title: 'Phải dưới',
                  icon: Icons.south_east_rounded,
                  position: WatermarkPosition.bottomRight,
                  isSelected: settings.watermarkPosition == WatermarkPosition.bottomRight,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPositionOption({
    required String title,
    required IconData icon,
    required WatermarkPosition position,
    required bool isSelected,
  }) {
    return GestureDetector(
      onTap: () {
        _updateSettings(watermarkPosition: position);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFF3B82F6) : const Color(0xFF1E293B),
            width: 1.2,
          ),
          boxShadow: isSelected
              ? const [
                  BoxShadow(
                    color: Color(0x592563EB),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// THÔNG TIN HIỂN THỊ (Switches with themed icons & clean dark text inputs)
  Widget _buildDisplayInfoCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          // 1. Tên thương hiệu
          _buildSwitchRow(
            icon: Icons.branding_watermark_rounded,
            iconBg: const Color(0xFF1E3A8A),
            iconColor: const Color(0xFF38BDF8),
            title: 'Tên ứng dụng / Thương hiệu',
            subtitle: 'In chữ nhãn (mặc định FULOOK)',
            value: settings.showAppName,
            onChanged: (val) => _updateSettings(showAppName: val),
          ),
          if (settings.showAppName) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TextField(
                controller: _appNameController,
                focusNode: _appNameFocus,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                scrollPadding: const EdgeInsets.only(bottom: 140),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                ),
                decoration: InputDecoration(
                  hintText: 'Nhập tên nhãn (VD: FULOOK)',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  suffixIcon: _appNameController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Color(0xFF64748B),
                            size: 16,
                          ),
                          onPressed: () {
                            _appNameController.clear();
                            _updateSettings(appName: '', haptic: false);
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                  ),
                ),
                onChanged: (val) => _updateSettings(appName: val, haptic: false),
              ),
            ),
          ],
          _buildDivider(),

          // 2. Ngày & Giờ
          _buildSwitchRow(
            icon: Icons.access_time_rounded,
            iconBg: const Color(0xFF065F46),
            iconColor: const Color(0xFF34D399),
            title: 'Ngày & Giờ chụp',
            subtitle: 'In thời gian chính xác từng giây',
            value: settings.showDateTime,
            onChanged: (val) => _updateSettings(showDateTime: val),
          ),
          _buildDivider(),

          // 3. Tọa độ GPS
          _buildSwitchRow(
            icon: Icons.location_on_rounded,
            iconBg: const Color(0xFF064E3B),
            iconColor: const Color(0xFF10B981),
            title: 'Tọa độ GPS',
            subtitle: 'Vĩ độ & Kinh độ định vị vệ tinh',
            value: settings.showCoordinates,
            onChanged: (val) => _updateSettings(showCoordinates: val),
          ),
          _buildDivider(),

          // 4. Địa chỉ chi tiết
          _buildSwitchRow(
            icon: Icons.home_work_rounded,
            iconBg: const Color(0xFF581C87),
            iconColor: const Color(0xFFA855F7),
            title: 'Địa chỉ thực tế',
            subtitle: 'Số nhà, Tên đường, Phường, Quận, Tỉnh/TP',
            value: settings.showAddress,
            onChanged: (val) => _updateSettings(showAddress: val),
          ),
          _buildDivider(),

          // 5. Độ cao địa hình
          _buildSwitchRow(
            icon: Icons.terrain_rounded,
            iconBg: const Color(0xFF78350F),
            iconColor: const Color(0xFFF59E0B),
            title: 'Độ cao địa hình',
            subtitle: 'Độ cao so với mực nước biển (mét)',
            value: settings.showAltitude,
            onChanged: (val) => _updateSettings(showAltitude: val),
          ),
          _buildDivider(),

          // 6. Hướng la bàn
          _buildSwitchRow(
            icon: Icons.explore_rounded,
            iconBg: const Color(0xFF831843),
            iconColor: const Color(0xFFEC4899),
            title: 'Hướng la bàn (Heading)',
            subtitle: 'Góc phương vị & Hướng nhìn (Bắc, Nam, Đông, Tây)',
            value: settings.showHeading,
            onChanged: (val) => _updateSettings(showHeading: val),
          ),
          _buildDivider(),

          // 7. Sai số GPS
          _buildSwitchRow(
            icon: Icons.gps_fixed_rounded,
            iconBg: const Color(0xFF134E4A),
            iconColor: const Color(0xFF2DD4BF),
            title: 'Độ chính xác vệ tinh (Accuracy)',
            subtitle: 'Sai số định vị thực tế (±mét)',
            value: settings.showAccuracy,
            onChanged: (val) => _updateSettings(showAccuracy: val),
          ),
          _buildDivider(),

          // 8. Ghi chú công việc
          _buildSwitchRow(
            icon: Icons.edit_note_rounded,
            iconBg: const Color(0xFF312E81),
            iconColor: const Color(0xFF818CF8),
            title: 'Ghi chú công việc / Tên dự án',
            subtitle: 'In thông tin công trình, mã số lên ảnh',
            value: settings.showCustomNote,
            onChanged: (val) => _updateSettings(showCustomNote: val),
          ),
          if (settings.showCustomNote) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: TextField(
                controller: _customNoteController,
                focusNode: _customNoteFocus,
                textInputAction: TextInputAction.done,
                scrollPadding: const EdgeInsets.only(bottom: 140),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'VD: Công trình A, Khảo sát cọc...',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  suffixIcon: _customNoteController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Color(0xFF64748B),
                            size: 16,
                          ),
                          onPressed: () {
                            _customNoteController.clear();
                            _updateSettings(customNote: '', haptic: false);
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF1E293B)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
                  ),
                ),
                onChanged: (val) => _updateSettings(customNote: val, haptic: false),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// CÔNG CỤ KHUNG NGẮM (Tỉ lệ khung hình, Lưới 3x3 & Hẹn giờ chụp)
  Widget _buildCameraToolsCard(SettingsModel settings) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          // Tỉ lệ khung hình máy ảnh
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.aspect_ratio_rounded,
                        color: Color(0xFF38BDF8),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tỉ lệ khung hình chụp',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Cắt khung kính ngắm và kích thước ảnh chụp',
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: CameraAspectRatio.values.map((ratio) {
                    final isSelected = settings.aspectRatio == ratio;
                    return Expanded(
                      child: GestureDetector(
                        onTap: () {
                          _updateSettings(aspectRatio: ratio);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFF2563EB)
                                : const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? const Color(0xFF3B82F6)
                                  : const Color(0xFF1E293B),
                              width: 1.2,
                            ),
                            boxShadow: isSelected
                                ? const [
                                    BoxShadow(
                                      color: Color(0x592563EB),
                                      blurRadius: 6,
                                      offset: Offset(0, 2),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              ratio.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFF94A3B8),
                                fontSize: 12,
                                fontWeight:
                                    isSelected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          _buildDivider(),

          // Lưới 3x3
          _buildSwitchRow(
            icon: Icons.grid_3x3_rounded,
            iconBg: const Color(0xFF1E3A8A),
            iconColor: const Color(0xFF38BDF8),
            title: 'Lưới bố cục 3x3 (Rule of Thirds)',
            subtitle: 'Đường gióng quy tắc 1/3 cân bằng góc chụp',
            value: settings.showGrid,
            onChanged: (val) => _updateSettings(showGrid: val),
          ),
          _buildDivider(),

          // Hẹn giờ chụp
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF78350F),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.timer_rounded,
                        color: Color(0xFFF59E0B),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hẹn giờ chụp ảnh',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Thời gian đếm ngược trước khi chụp',
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontSize: 12,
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
                    _buildTimerOption('Tắt', 0, settings.timerSeconds == 0),
                    const SizedBox(width: 8),
                    _buildTimerOption('3 giây', 3, settings.timerSeconds == 3),
                    const SizedBox(width: 8),
                    _buildTimerOption('5 giây', 5, settings.timerSeconds == 5),
                    const SizedBox(width: 8),
                    _buildTimerOption('10 giây', 10, settings.timerSeconds == 10),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimerOption(String title, int seconds, bool isSelected) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          _updateSettings(timerSeconds: seconds);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? const Color(0xFF3B82F6) : const Color(0xFF1E293B),
              width: 1.2,
            ),
            boxShadow: isSelected
                ? const [
                    BoxShadow(
                      color: Color(0x592563EB),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// DUNG LƯỢNG & BỘ NHỚ
  Widget _buildStorageCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E3A8A),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.folder_special_rounded,
                  color: Color(0xFF38BDF8),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Thư mục Fulook cục bộ',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Đồng bộ tức thì vào Thư viện Album thiết bị',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF1E293B)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Đã lưu',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_savedMediaCount mục',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 1,
                  height: 28,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: const Color(0xFF1E293B),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Dung lượng',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _storageSizeStr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 1,
                  height: 28,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: const Color(0xFF1E293B),
                ),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Trạng thái',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Ngoại tuyến',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Color(0xFF10B981),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Switch row with colored leading icon & sleek borderless dark Material 3 Switch
  Widget _buildSwitchRow({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: iconColor, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: value,
              onChanged: onChanged,
              thumbColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.white;
                }
                return const Color(0xFF94A3B8);
              }),
              trackColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return const Color(0xFF2563EB);
                }
                return const Color(0xFF1E293B);
              }),
              trackOutlineColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.transparent;
                }
                return const Color(0xFF334155);
              }),
              trackOutlineWidth: WidgetStateProperty.all(1.0),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDivider() {
    return const Divider(
      height: 1,
      thickness: 1,
      color: Color(0xFF1E293B),
      indent: 52,
      endIndent: 16,
    );
  }

  /// BẢO MẬT & ZERO-SERVER
  Widget _buildPrivacyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141C28),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF064E3B),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.verified_user_rounded,
              color: Color(0xFF10B981),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hoạt động ngoại tuyến 100% & Zero-Server',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Toàn bộ hình ảnh, video và tọa độ GPS chỉ được lưu trực tiếp trên thiết bị của bạn. Ứng dụng không yêu cầu tài khoản, không máy chủ thu thập dữ liệu, bảo mật quyền riêng tư tuyệt đối.',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppBrandCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF1E3A8A).withValues(alpha: 0.6),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2563EB).withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Image.asset(
            'assets/images/fulook_full_logo.png',
            height: 64,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (context, error, stackTrace) {
              return Image.asset(
                'assets/images/fulook_icon.png',
                height: 48,
                fit: BoxFit.contain,
              );
            },
          ),
          const SizedBox(height: 14),
          const Text(
            'Máy ảnh khảo sát & Đóng dấu tọa độ GPS Chuyên nghiệp',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Phiên bản 2.5.0 • 100% Offline-First • Chuẩn nhận diện Fulook',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF64748B),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResetButton() {
    return Center(
      child: TextButton.icon(
        onPressed: _resetToDefaults,
        icon: const Icon(Icons.refresh_rounded, color: Color(0xFF64748B), size: 16),
        label: const Text(
          'Khôi phục cài đặt gốc',
          style: TextStyle(
            color: Color(0xFF64748B),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ViewfinderMarksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF243248)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    const length = 14.0;

    // Top-left
    canvas.drawLine(const Offset(10, 10), const Offset(10 + length, 10), paint);
    canvas.drawLine(const Offset(10, 10), const Offset(10, 10 + length), paint);

    // Top-right
    canvas.drawLine(
      Offset(size.width - 10, 10),
      Offset(size.width - 10 - length, 10),
      paint,
    );
    canvas.drawLine(
      Offset(size.width - 10, 10),
      Offset(size.width - 10, 10 + length),
      paint,
    );

    // Bottom-left
    canvas.drawLine(
      Offset(10, size.height - 10),
      Offset(10 + length, size.height - 10),
      paint,
    );
    canvas.drawLine(
      Offset(10, size.height - 10),
      Offset(10, size.height - 10 - length),
      paint,
    );

    // Bottom-right
    canvas.drawLine(
      Offset(size.width - 10, size.height - 10),
      Offset(size.width - 10 - length, size.height - 10),
      paint,
    );
    canvas.drawLine(
      Offset(size.width - 10, size.height - 10),
      Offset(size.width - 10, size.height - 10 - length),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
