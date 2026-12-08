import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Screen 5: Trung tâm Offline & Vệ tinh GNSS.
/// Displays live static GNSS skyplot (updating only when satellite snapshots
/// arrive), real GPS accuracy/coordinates, offline DB summary, and local storage stats.
class OfflineHubScreen extends StatefulWidget {
  const OfflineHubScreen({super.key});

  @override
  State<OfflineHubScreen> createState() => _OfflineHubScreenState();
}

class _OfflineHubScreenState extends State<OfflineHubScreen> {
  final LocationService _locationService = LocationService.instance;
  final SettingsController _settingsController = SettingsController.instance;

  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GpsStatus>? _statusSub;
  StreamSubscription<List<SavedPlace>>? _savedPlacesSub;
  StreamSubscription<bool>? _anchorSub;

  final ValueNotifier<GnssSnapshot> _gnssNotifier =
      ValueNotifier<GnssSnapshot>(const GnssSnapshot());
  final ValueNotifier<Position?> _positionNotifier = ValueNotifier<Position?>(
    null,
  );
  final ValueNotifier<GpsStatus> _gpsStatusNotifier = ValueNotifier<GpsStatus>(
    GpsStatus.searching,
  );

  GnssSnapshot get _gnss => _gnssNotifier.value;
  Position? get _position => _positionNotifier.value;
  GpsStatus get _gpsStatus => _gpsStatusNotifier.value;

  /// Reference-counted GNSS owner id so CameraScreen route pauses never kill
  /// the live satellite stream while this hub is open.
  static const String _gnssOwnerId = 'offline_hub';

  /// Max horizontal GPS error (m) accepted for 0m anchors & saved places.
  static const double _maxTrustedFixAccuracyM = 50.0;

  StorageStats? _storageStats;
  int _mapTileCacheBytes = 0;
  bool _clearingMapCache = false;
  List<SavedPlace> _savedPlaces = const [];
  bool _loadingStorage = true;
  bool _storageLoadFailed = false;
  bool _isRefreshingLocation = false;
  BatchIntegritySummary? _integritySummary;
  bool _isAuditingIntegrity = false;
  bool _isSealingIntegrity = false;

  @override
  void initState() {
    super.initState();
    _gnssNotifier.value = _locationService.currentGnss;
    _positionNotifier.value = _locationService.currentPosition;
    _gpsStatusNotifier.value = _locationService.gpsStatus;
    _savedPlaces = _locationService.savedPlaces;

    final cachedStats = StorageService.instance.peekCachedStats;
    if (cachedStats != null) {
      _storageStats = cachedStats;
      _loadingStorage = false;
    }

    _locationService.startGnssMonitoring(force: true, ownerId: _gnssOwnerId);
    _locationService.loadSavedPlaces();
    _settingsController.addListener(_onSettingsChanged);

    _gnssSub = _locationService.gnssStream.listen((snapshot) {
      if (mounted) _gnssNotifier.value = snapshot;
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) _positionNotifier.value = pos;
    });
    _statusSub = _locationService.statusStream.listen((status) {
      if (mounted) _gpsStatusNotifier.value = status;
    });
    _savedPlacesSub = _locationService.savedPlacesStream.listen((places) {
      if (mounted) setState(() => _savedPlaces = places);
    });
    _anchorSub = _locationService.anchorStream.listen((_) {
      if (mounted) setState(() {});
    });

    _loadStorageStats();
  }

  @override
  void dispose() {
    _locationService.stopGnssMonitoring(ownerId: _gnssOwnerId);
    _settingsController.removeListener(_onSettingsChanged);
    _gnssSub?.cancel();
    _positionSub?.cancel();
    _statusSub?.cancel();
    _savedPlacesSub?.cancel();
    _anchorSub?.cancel();
    _gnssNotifier.dispose();
    _positionNotifier.dispose();
    _gpsStatusNotifier.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadStorageStats({bool userInitiated = false}) async {
    if (userInitiated) {
      HapticFeedback.selectionClick();
      setState(() => _loadingStorage = true);
    }
    try {
      final stats = await StorageService.instance.getLocalStorageStats();
      final tileBytes = await MapTileCacheService.instance.getDiskCacheBytes();
      if (!mounted) return;
      setState(() {
        _storageStats = stats;
        _mapTileCacheBytes = tileBytes;
        _storageLoadFailed = false;
        _loadingStorage = false;
      });
    } catch (_) {
      if (!mounted) return;
      // Never fake "0 MB" on failure: keep the last real reading (if any)
      // and surface the read error honestly.
      setState(() {
        _storageLoadFailed = true;
        _loadingStorage = false;
      });
    }
  }

  void _showHubSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          duration: Duration(seconds: action != null ? 4 : 2),
        ),
      );
  }

  static bool _isUsablePosition(Position? p) =>
      p != null &&
      p.latitude.isFinite &&
      p.longitude.isFinite &&
      (p.latitude != 0.0 || p.longitude != 0.0);

  /// Returns a Vietnamese reason when [p] is not trustworthy enough to be
  /// stored as a 0m anchor / saved place, or `null` when it is acceptable.
  String? _untrustedFixReason(Position? p) {
    if (!_isUsablePosition(p)) {
      return 'Chưa có tọa độ GPS thực — ra nơi thoáng rồi bấm "Làm mới định vị".';
    }
    if (p!.isMocked ||
        _locationService.currentDeviceSecurity.isMockLocationDetected) {
      return 'Phát hiện vị trí giả lập (Fake GPS) — không thể dùng tọa độ này.';
    }
    if (!p.accuracy.isFinite || p.accuracy <= 0) {
      return 'Thiết bị không báo sai số GPS — chưa đủ tin cậy để lưu tọa độ.';
    }
    if (p.accuracy > _maxTrustedFixAccuracyM) {
      return 'Sai số GPS hiện tại ±${p.accuracy.round()}m quá lớn (> ${_maxTrustedFixAccuracyM.round()}m) — ra nơi thoáng để khóa vệ tinh.';
    }
    return null;
  }

  Future<void> _refreshLocation() async {
    if (_isRefreshingLocation) return;
    HapticFeedback.selectionClick();
    final prevTimestamp = _position?.timestamp;
    setState(() => _isRefreshingLocation = true);
    Object? refreshError;
    try {
      _locationService.startGnssMonitoring(force: true, ownerId: _gnssOwnerId);
      await _locationService.refreshGnssNow();
    } catch (e) {
      refreshError = e;
    } finally {
      if (mounted) {
        _gnssNotifier.value = _locationService.currentGnss;
        _positionNotifier.value = _locationService.currentPosition;
        _gpsStatusNotifier.value = _locationService.gpsStatus;
        setState(() => _isRefreshingLocation = false);
      }
    }
    if (!mounted) return;

    final status = _locationService.gpsStatus;
    final pos = _locationService.currentPosition;
    final gnss = _locationService.currentGnss;
    if (status == GpsStatus.disabled) {
      _showHubSnack(
        'Dịch vụ vị trí (GPS) đang tắt — bật GPS để định vị.',
        action: SnackBarAction(
          label: 'Mở cài đặt',
          onPressed: () =>
              unawaited(_locationService.openSystemLocationSettings()),
        ),
      );
      return;
    }
    if (status == GpsStatus.denied) {
      _showHubSnack(
        'Ứng dụng chưa được cấp quyền Vị trí.',
        action: SnackBarAction(
          label: 'Cấp quyền',
          onPressed: () => unawaited(Geolocator.openAppSettings()),
        ),
      );
      return;
    }
    if (refreshError != null) {
      _showHubSnack('Không làm mới được định vị: $refreshError');
      return;
    }
    if (!_isUsablePosition(pos)) {
      _showHubSnack(
        gnss.unavailableReason ??
            'Chưa lấy được vị trí — ra nơi thoáng và thử lại.',
      );
      return;
    }
    final isFresh =
        prevTimestamp == null || pos!.timestamp.isAfter(prevTimestamp);
    final accPart = (pos!.accuracy.isFinite && pos.accuracy > 0)
        ? ' ±${pos.accuracy.round()}m'
        : '';
    final satPart = gnss.usedCount > 0
        ? ' • ${gnss.usedCount}/${gnss.totalCount} vệ tinh dùng định vị'
        : ' • chưa có vệ tinh tham gia định vị';
    _showHubSnack(
      isFresh
          ? 'Đã cập nhật vị trí$accPart$satPart'
          : 'Chưa có bản định vị mới — vẫn dùng vị trí trước đó$accPart$satPart',
    );
  }

  String _formatStorageSize(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
    }
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  static String _formatAge(Duration d) {
    final s = d.inSeconds;
    if (s < 60) return '$s giây trước';
    if (s < 3600) return '${d.inMinutes} phút trước';
    return '${d.inHours} giờ trước';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final safePadding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isCompactBar = size.height < 460;
    final bottomPad = math.max(safePadding.bottom, 16.0) + 16.0;

    return Scaffold(
      backgroundColor: c.bgChrome,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(c, compact: isCompactBar),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
                    children: [
                      RepaintBoundary(
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            _gnssNotifier,
                            _positionNotifier,
                            _gpsStatusNotifier,
                          ]),
                          builder: (context, _) => _buildGnssSection(c),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        color: c.hairline,
                        indent: 14,
                        endIndent: 14,
                      ),
                      const SizedBox(height: 16),
                      _buildSectionLabel(c, 'THƯỚC ĐO KHOẢNG CÁCH GPS (0M)'),
                      const SizedBox(height: 8),
                      ValueListenableBuilder<Position?>(
                        valueListenable: _positionNotifier,
                        builder: (context, _, _) =>
                            _buildDistanceAnchorSection(c),
                      ),
                      const SizedBox(height: 18),
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        color: c.hairline,
                        indent: 14,
                        endIndent: 14,
                      ),
                      const SizedBox(height: 16),
                      _buildSavedPlacesHeader(c),
                      const SizedBox(height: 8),
                      _buildSavedPlacesSection(c),
                      const SizedBox(height: 18),
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        color: c.hairline,
                        indent: 14,
                        endIndent: 14,
                      ),
                      const SizedBox(height: 16),
                      _buildSectionLabel(c, 'LƯU TRỮ'),
                      const SizedBox(height: 8),
                      _buildLocalStorageSection(c),
                      const SizedBox(height: 18),
                      Divider(
                        height: 1,
                        thickness: 0.8,
                        color: c.hairline,
                        indent: 14,
                        endIndent: 14,
                      ),
                      const SizedBox(height: 16),
                      _buildSectionLabel(c, 'BẢO MẬT & TOÀN VẸN SHA-256'),
                      const SizedBox(height: 8),
                      _buildIntegrityAuditSection(c),
                      const SizedBox(height: 18),
                      Center(
                        child: Text(
                          'Ảnh, địa điểm & mốc đo được lưu cục bộ trên thiết bị',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.muted, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(FulookColors c, {bool compact = false}) {
    return Container(
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 0.8),
        ),
      ),
      height: compact ? 44 : 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
              tooltip: 'Quay lại',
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
              'Trung tâm Offline & Vệ tinh GNSS',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(FulookColors c, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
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

  Widget _buildGnssSection(FulookColors c) {
    final gnss = _gnss;
    final constellationTotals = <String, int>{};
    final constellationUsed = <String, int>{};
    for (final sat in gnss.satellites) {
      final key = switch (sat.constellation.toLowerCase()) {
        'gps' || 'glonass' || 'galileo' || 'beidou' =>
          sat.constellation.toLowerCase(),
        _ => 'other',
      };
      constellationTotals[key] = (constellationTotals[key] ?? 0) + 1;
      if (sat.usedInFix) {
        constellationUsed[key] = (constellationUsed[key] ?? 0) + 1;
      }
    }
    String legendLabel(String name, String key) {
      final total = constellationTotals[key] ?? 0;
      final used = constellationUsed[key] ?? 0;
      return total > 0 ? '$name ($used/$total)' : '$name (0)';
    }

    final pos = _position;
    final hasPos = _isUsablePosition(pos);
    final hasRawSatellites = gnss.totalCount > 0 && gnss.satellites.isNotEmpty;
    final hasSatFix = gnss.usedCount > 0;
    final hasValidAcc =
        hasPos && pos!.accuracy.isFinite && pos.accuracy > 0;
    final accPart = hasValidAcc ? ' • ±${pos.accuracy.round()}m' : '';
    final fixAge = hasPos ? DateTime.now().difference(pos!.timestamp) : null;
    final isStaleFix = fixAge != null && fixAge.inSeconds > 60;

    final String statusText;
    final Color statusColor;
    if (_gpsStatus == GpsStatus.disabled) {
      statusText = 'GPS đang tắt';
      statusColor = c.danger;
    } else if (_gpsStatus == GpsStatus.denied) {
      statusText = 'Chưa cấp quyền';
      statusColor = c.danger;
    } else if (hasSatFix) {
      statusText = 'Khóa ${gnss.usedCount}/${gnss.totalCount} vệ tinh$accPart';
      statusColor = c.emerald;
    } else if (hasPos) {
      statusText = 'Chưa khóa vệ tinh$accPart';
      statusColor = c.skyText;
    } else {
      statusText = hasRawSatellites
          ? 'Đang bắt ${gnss.totalCount} vệ tinh'
          : 'Đang tìm vệ tinh';
      statusColor = c.skyText;
    }

    String? fixSourceText;
    if (hasPos) {
      final source = hasSatFix
          ? 'Nguồn: GNSS vệ tinh (${gnss.usedCount} vệ tinh dùng định vị)'
          : (hasRawSatellites
              ? 'Nguồn: Wi-Fi/mạng di động — đang bắt ${gnss.totalCount} vệ tinh nhưng chưa dùng để định vị'
              : 'Nguồn: Wi-Fi/mạng di động hoặc vị trí gần nhất — chưa nhận dữ liệu vệ tinh');
      fixSourceText = isStaleFix
          ? '$source • cập nhật ${_formatAge(fixAge)}'
          : source;
    }

    final coordPreview = hasPos
        ? LocationService.formatCoordinatesWithFormat(
            pos!,
            _settingsController.settings.coordinateFormat,
          )
        : null;
    final accText = hasValidAcc ? '±${pos.accuracy.round()}m' : '--';

    final AltitudeReading altReading =
        (!hasPos || identical(pos, _locationService.currentPosition))
            ? _locationService.currentAltitudeReading
            : LocationService.evaluateAltitude(pos);
    final altValid = altReading.isValid &&
        altReading.meters != null &&
        altReading.meters!.isFinite;
    final String altLabel;
    if (altValid && altReading.datum == AltitudeDatum.msl) {
      altLabel = 'Cao độ MSL';
    } else if (altValid && altReading.datum == AltitudeDatum.wgs84) {
      altLabel = 'Cao độ WGS-84';
    } else {
      altLabel = 'Cao độ';
    }
    final altText = altValid ? '${altReading.meters!.round()}m' : '--';
    final String altHint = altValid
        ? (altReading.datum == AltitudeDatum.wgs84
            ? 'Cao độ WGS-84 (ellipsoid, chưa quy đổi về mực nước biển)${altReading.accuracyMeters != null && altReading.accuracyMeters! > 0 ? ' • ±${altReading.accuracyMeters!.round()}m' : ''}'
            : (altReading.accuracyMeters != null &&
                    altReading.accuracyMeters! > 0)
                ? 'Sai số cao độ ±${altReading.accuracyMeters!.round()}m'
                : '')
        : (hasPos
            ? (altReading.unavailableReason ??
                'Chưa có cao độ GPS đạt chuẩn (cần khóa vệ tinh ngoài trời)')
            : '');

    final double? avgCn0 = gnss.avgCn0DbHz ?? gnss.computedAvgCn0DbHz;
    final snrText = (avgCn0 != null && avgCn0.isFinite && avgCn0 > 0)
        ? '${avgCn0.toStringAsFixed(1)} dB-Hz'
        : '--';

    final String noSatHint;
    if (_gpsStatus == GpsStatus.disabled) {
      noSatHint = 'Bật Dịch vụ vị trí (GPS) để thu tín hiệu vệ tinh.';
    } else if (_gpsStatus == GpsStatus.denied) {
      noSatHint = 'Cấp quyền Vị trí chính xác để hiển thị vệ tinh thực.';
    } else {
      noSatHint = gnss.unavailableReason ??
          'Chưa nhận dữ liệu vệ tinh thô từ chip GNSS. Ra nơi thoáng (ngoài trời) rồi bấm "Làm mới định vị".';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Hero(
                  tag: FulookHeroTags.settingsToHubCard,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Text(
                      'Bầu trời vệ tinh GNSS',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Text(
                  statusText,
                  key: const ValueKey('hub_gnss_status_text'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (coordPreview != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                coordPreview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
          if (fixSourceText != null) ...[
            const SizedBox(height: 3),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                fixSourceText,
                key: const ValueKey('hub_fix_source_text'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: hasSatFix ? c.ink2 : c.muted,
                  fontSize: 11,
                  height: 1.3,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _telemetryTile(c, label: 'Sai số', value: accText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryTile(c, label: altLabel, value: altText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryTile(c, label: 'Tín hiệu TB', value: snrText),
              ),
            ],
          ),
          if (altHint.isNotEmpty) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                altHint,
                key: const ValueKey('hub_altitude_hint'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Center(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final skySize = math.min(
                  188.0,
                  math.max(120.0, constraints.maxWidth),
                );
                return RepaintBoundary(
                  child: SizedBox(
                    width: skySize,
                    height: skySize,
                    child: CustomPaint(
                      size: Size(skySize, skySize),
                      painter: _GnssSkyplotPainter(
                        satellites: gnss.satellites,
                        colors: c,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (!hasRawSatellites) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                noSatHint,
                key: const ValueKey('hub_no_satellite_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(color: c.ink2, fontSize: 11.5, height: 1.35),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 6,
            children: [
              _legendChip(
                c,
                const Color(0xFF0EA5E9),
                legendLabel('GPS', 'gps'),
              ),
              _legendChip(
                c,
                const Color(0xFF10B981),
                legendLabel('GLONASS', 'glonass'),
              ),
              _legendChip(
                c,
                const Color(0xFFF59E0B),
                legendLabel('Galileo', 'galileo'),
              ),
              _legendChip(
                c,
                const Color(0xFF8B5CF6),
                legendLabel('BeiDou', 'beidou'),
              ),
              if ((constellationTotals['other'] ?? 0) > 0)
                _legendChip(
                  c,
                  const Color(0xFF64748B),
                  legendLabel('Khác', 'other'),
                ),
            ],
          ),
          if (hasRawSatellites) ...[
            const SizedBox(height: 6),
            Text(
              'Chấm đặc = vệ tinh dùng định vị • vòng rỗng = chỉ đang theo dõi',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 10.5),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: _isRefreshingLocation ? null : _refreshLocation,
              style: TextButton.styleFrom(
                foregroundColor: c.skyText,
                backgroundColor: c.bgControl,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: _isRefreshingLocation
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.skyDeep,
                      ),
                    )
                  : Icon(Icons.my_location_rounded, size: 17, color: c.skyText),
              label: Text(
                _isRefreshingLocation
                    ? 'Đang làm mới định vị...'
                    : 'Làm mới định vị',
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _telemetryTile(
    FulookColors c, {
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.muted,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendChip(FulookColors c, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: c.ink2,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Future<void> _setDistanceAnchorHere() async {
    HapticFeedback.selectionClick();
    final reason = _untrustedFixReason(_position);
    if (reason != null) {
      _showHubSnack(reason);
      return;
    }
    final ok = await _locationService.setDistanceAnchor(
      latitude: _position!.latitude,
      longitude: _position!.longitude,
    );
    if (!mounted) return;
    setState(() {});
    _showHubSnack(
      ok
          ? 'Đã đặt mốc 0m tại vị trí hiện tại (±${_position!.accuracy.round()}m)'
          : 'Chưa có tọa độ GPS để đặt mốc 0m',
    );
  }

  Future<void> _clearDistanceAnchor() async {
    HapticFeedback.selectionClick();
    await _locationService.clearDistanceAnchor();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã xóa mốc đo khoảng cách'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  Widget _buildDistanceAnchorSection(FulookColors c) {
    final hasAnchor = _locationService.hasDistanceAnchor;
    final distInfo = _locationService.distanceFromAnchor(_position);
    final anchorLabel = _locationService.anchorLabel?.trim() ?? '';
    final fmt = _settingsController.settings.coordinateFormat;
    final anchorCoords = hasAnchor
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            _locationService.anchorLatitude!,
            _locationService.anchorLongitude!,
            fmt,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (distInfo != null) ...[
            Text(
              distInfo.formatted,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.skyText,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (anchorLabel.isNotEmpty || anchorCoords != null) ...[
              const SizedBox(height: 3),
              Text(
                anchorLabel.isNotEmpty
                    ? 'Mốc: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}'
                    : 'Mốc: $anchorCoords',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ],
            if (_position != null &&
                _position!.accuracy.isFinite &&
                _position!.accuracy > 0) ...[
              const SizedBox(height: 3),
              Text(
                'Sai số GPS hiện tại ±${_position!.accuracy.round()}m (khoảng cách mang tính tham khảo)',
                key: const ValueKey('hub_distance_uncertainty'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ],
          ] else if (hasAnchor) ...[
            Text(
              'Đã đặt mốc 0m - đang chờ tín hiệu GPS hiện tại',
              style: TextStyle(
                color: c.ink,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (anchorLabel.isNotEmpty || anchorCoords != null) ...[
              const SizedBox(height: 3),
              Text(
                anchorLabel.isNotEmpty
                    ? 'Mốc: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}'
                    : 'Mốc: $anchorCoords',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ],
            if (_position != null &&
                _position!.accuracy.isFinite &&
                _position!.accuracy > 0) ...[
              const SizedBox(height: 3),
              Text(
                'Sai số GPS hiện tại ±${_position!.accuracy.round()}m (khoảng cách mang tính tham khảo)',
                key: const ValueKey('hub_distance_uncertainty'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ],
          ] else
            Text(
              'Đặt mốc 0m tại vị trí đứng để đo khoảng cách thực tế',
              style: TextStyle(color: c.ink2, fontSize: 12.5, height: 1.35),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _setDistanceAnchorHere,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.my_location_rounded,
                          size: 15,
                          color: c.skyText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Đặt mốc 0m',
                          maxLines: 1,
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: hasAnchor ? _clearDistanceAnchor : null,
                child: Opacity(
                  opacity: hasAnchor ? 1.0 : 0.45,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.clear_rounded,
                            size: 15,
                            color: hasAnchor ? c.danger : c.muted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Xóa mốc',
                            maxLines: 1,
                            style: TextStyle(
                              color: hasAnchor ? c.danger : c.muted,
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
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showAddSavedPlaceDialog() async {
    HapticFeedback.selectionClick();
    final reason = _untrustedFixReason(_position);
    if (reason != null) {
      _showHubSnack(reason);
      return;
    }
    final pos = _position!;
    final currentAddr = (_locationService.currentAddress ?? '').trim();
    final defaultName = currentAddr.isNotEmpty
        ? currentAddr.split(',').first.trim()
        : '';

    final result = await showDialog<({String name, String address})>(
      context: context,
      builder: (_) => _AddSavedPlaceDialog(
        initialName: defaultName,
        initialAddress: currentAddr,
      ),
    );

    if (result == null || !mounted) return;
    final nameText = result.name.trim();
    final addrText = currentAddr;
    if (nameText.isEmpty && addrText.isEmpty) {
      _showHubSnack('Vui lòng nhập tên gợi nhớ cho địa điểm');
      return;
    }

    final created = await _locationService.savePlace(
      name: nameText,
      address: addrText,
      latitude: pos.latitude,
      longitude: pos.longitude,
    );
    if (!mounted) return;

    _showHubSnack(
      created != null
          ? 'Đã lưu vị trí: ${created.name}'
          : 'Không thể lưu vị trí từ tọa độ hiện tại',
    );
  }

  Widget _buildSavedPlacesHeader(FulookColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              'ĐỊA ĐIỂM ĐÃ LƯU',
              style: TextStyle(
                color: c.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _showAddSavedPlaceDialog,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: c.skyTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '+ Lưu vị trí hiện tại',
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
    );
  }

  Widget _buildSavedPlacesSection(FulookColors c) {
    if (_savedPlaces.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(
          'Chưa có địa điểm nào được lưu trên thiết bị.',
          style: TextStyle(color: c.ink2, fontSize: 12.5),
        ),
      );
    }

    final fmt = _settingsController.settings.coordinateFormat;
    return Column(
      children: [
        for (int i = 0; i < _savedPlaces.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 0.8,
              color: c.hairline,
              indent: 14,
              endIndent: 14,
            ),
          _buildSavedPlaceRow(c, _savedPlaces[i], fmt),
        ],
      ],
    );
  }

  Widget _buildSavedPlaceRow(
    FulookColors c,
    SavedPlace place,
    CoordinateFormat fmt,
  ) {
    final coordStr = LocationService.formatCoordinatesFromLatLngWithFormat(
      place.latitude,
      place.longitude,
      fmt,
    );
    final isActive = _settingsController.settings.activeSavedPlaceId == place.id;
    return Material(
      color: isActive ? c.skyTint : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () async {
          HapticFeedback.selectionClick();
          if (isActive) {
            await _settingsController.updateSettings(
              clearActiveSavedPlaceId: true,
            );
            await _locationService.clearDistanceAnchor();
            if (!mounted) return;
            ScaffoldMessenger.of(context)
              ..clearSnackBars()
              ..showSnackBar(
                const SnackBar(
                  content: Text('Đã bỏ chọn mốc vị trí tham chiếu'),
                  duration: Duration(seconds: 2),
                ),
              );
            return;
          }
          await _locationService.setDistanceAnchor(
            label: place.name,
            latitude: place.latitude,
            longitude: place.longitude,
          );
          await _settingsController.updateSettings(
            showAnchorDistance: true,
            activeSavedPlaceId: place.id,
          );
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  'Đã đặt mốc tham chiếu GPS: ${place.name} (Địa chỉ tem vẫn lấy tự động theo GPS)',
                ),
                duration: const Duration(seconds: 2),
              ),
            );
        },
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Icon(Icons.place_outlined, color: c.skyText, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (place.address.trim().isNotEmpty) ...[
                      const SizedBox(height: 1.5),
                      Text(
                        place.address,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.ink2, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      coordStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('hub_copy_place_${place.id}'),
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  await Clipboard.setData(ClipboardData(text: coordStr));
                  if (!mounted) return;
                  _showHubSnack('Đã sao chép tọa độ: $coordStr');
                },
                tooltip: 'Sao chép tọa độ',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.copy_rounded,
                  color: c.skyText,
                  size: 17,
                ),
              ),
              IconButton(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _locationService.deleteSavedPlace(place.id);
                  if (_settingsController.settings.activeSavedPlaceId ==
                      place.id) {
                    _settingsController.updateSettings(
                      clearActiveSavedPlaceId: true,
                    );
                  }
                  _showHubSnack('Đã xóa địa điểm: ${place.name}');
                },
                tooltip: 'Xóa địa điểm',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: c.muted,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalStorageSection(FulookColors c) {
    final stats = _storageStats;
    final hasStats = stats != null;
    final totalBytes = stats?.totalBytes ?? 0;
    final photos = stats?.photoCount ?? 0;
    final videos = stats?.videoCount ?? 0;

    final String sizeText;
    final String countText;
    if (_loadingStorage && !hasStats) {
      sizeText = '--';
      countText = 'Đang quét tệp thực tế...';
    } else if (_storageLoadFailed && !hasStats) {
      sizeText = '--';
      countText = 'Không đọc được thư mục lưu trữ cục bộ';
    } else {
      sizeText = _formatStorageSize(totalBytes);
      countText = '$photos ảnh • $videos video trong thư mục FULOOK';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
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
                      'Dung lượng tệp FULOOK',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      countText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _storageLoadFailed && !hasStats ? c.danger : c.ink2,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                sizeText,
                key: const ValueKey('hub_storage_size_text'),
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('hub_refresh_storage_btn'),
                onPressed: _loadingStorage
                    ? null
                    : () => unawaited(_loadStorageStats(userInitiated: true)),
                tooltip: 'Quét lại dung lượng',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                icon: _loadingStorage
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.skyText,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        color: c.skyText,
                        size: 18,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Đo trực tiếp từ tệp ảnh, video & metadata .meta.json đang lưu trên máy',
            style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cache bản đồ Offline',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tự giới hạn tối đa 50 MB trên thiết bị',
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatStorageSize(_mapTileCacheBytes),
                key: const ValueKey('hub_map_cache_size_text'),
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                key: const ValueKey('hub_clear_map_cache_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: (_clearingMapCache || _mapTileCacheBytes <= 0)
                    ? null
                    : () async {
                        HapticFeedback.selectionClick();
                        setState(() => _clearingMapCache = true);
                        await MapTileCacheService.instance.clearCache();
                        if (!mounted) return;
                        setState(() {
                          _mapTileCacheBytes = 0;
                          _clearingMapCache = false;
                        });
                        _showHubSnack('Đã xóa cache bản đồ Offline');
                      },
                child: Opacity(
                  opacity: _mapTileCacheBytes > 0 ? 1.0 : 0.45,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _clearingMapCache ? 'Đang xóa...' : 'Xóa cache',
                      style: TextStyle(
                        color: _mapTileCacheBytes > 0 ? c.danger : c.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _runHubIntegrityAudit() async {
    if (_isAuditingIntegrity) return;
    HapticFeedback.selectionClick();
    setState(() => _isAuditingIntegrity = true);
    try {
      final summary = await StorageService.instance.verifyAllMediaIntegrity();
      if (!mounted) return;
      setState(() {
        _integritySummary = summary;
        _isAuditingIntegrity = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _isAuditingIntegrity = false);
        _showHubSnack('Không kiểm tra được toàn vẹn tệp: $e');
      }
    }
  }

  Future<void> _sealUnsealedFromHub() async {
    final summary = _integritySummary;
    if (summary == null || _isSealingIntegrity) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSealingIntegrity = true);
    try {
      for (final item in summary.items) {
        if (item.report.status == IntegrityStatus.unsealed) {
          await StorageService.instance.sealExistingMedia(item.file);
        }
      }
    } finally {
      if (mounted) setState(() => _isSealingIntegrity = false);
      await _runHubIntegrityAudit();
    }
  }

  Widget _buildIntegrityAuditSection(FulookColors c) {
    final summary = _integritySummary;
    Widget statPill(String text, Color fg, Color bg) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          text,
          style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary == null
                ? 'Kiểm tra dấu vân tay SHA-256 và niêm phong metadata của toàn bộ ảnh/video'
                : 'Đã quét ${summary.totalChecked} tệp trên thiết bị',
            style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GestureDetector(
                key: const ValueKey('hub_integrity_audit_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: _isAuditingIntegrity ? null : _runHubIntegrityAudit,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isAuditingIntegrity)
                        SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: c.skyText,
                          ),
                        )
                      else
                        Icon(
                          Icons.verified_user_outlined,
                          size: 15,
                          color: c.skyText,
                        ),
                      const SizedBox(width: 6),
                      Text(
                        _isAuditingIntegrity
                            ? 'Đang quét SHA-256...'
                            : 'Kiểm tra toàn vẹn thư viện',
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (summary != null && summary.unsealedCount > 0)
                GestureDetector(
                  key: const ValueKey('hub_seal_unsealed_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _isSealingIntegrity ? null : _sealUnsealedFromHub,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyDeep,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _isSealingIntegrity
                          ? 'Đang niêm phong...'
                          : 'Niêm phong ${summary.unsealedCount} tệp',
                      style: TextStyle(
                        color: c.onAccent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (summary != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                statPill(
                  'Toàn vẹn: ${summary.verifiedCount}',
                  c.emerald,
                  c.emeraldTint,
                ),
                statPill(
                  'Sửa đổi: ${summary.tamperedCount}',
                  summary.tamperedCount > 0 ? c.danger : c.ink2,
                  summary.tamperedCount > 0 ? c.dangerTint : c.bgControl,
                ),
                statPill(
                  'Chưa niêm phong: ${summary.unsealedCount}',
                  c.ink2,
                  c.bgControl,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Manifest SHA-256: ${summary.manifestSha256}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                GestureDetector(
                  key: const ValueKey('hub_copy_manifest_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () async {
                    await Clipboard.setData(
                      ClipboardData(text: summary.manifestSha256),
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('Đã sao chép Manifest SHA-256'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      'Sao chép',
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
        ],
      ),
    );
  }
}

/// Static crisp GNSS skyplot painter: repaints only when satellites or theme change.
class _GnssSkyplotPainter extends CustomPainter {
  final List<GnssSatellite> satellites;
  final FulookColors colors;

  const _GnssSkyplotPainter({required this.satellites, required this.colors});

  static Color _constellationColor(String constellation) {
    switch (constellation.toLowerCase()) {
      case 'gps':
        return const Color(0xFF0EA5E9);
      case 'glonass':
        return const Color(0xFF10B981);
      case 'galileo':
        return const Color(0xFFF59E0B);
      case 'beidou':
        return const Color(0xFF8B5CF6);
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = (math.min(size.width, size.height) / 2) - 16.0;

    final discPaint = Paint()
      ..color = colors.isDark
          ? const Color(0xFF0E1621)
          : const Color(0xFFF4F4F5);
    canvas.drawCircle(center, outerRadius, discPaint);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.isDark
          ? const Color(0x28FFFFFF)
          : const Color(0x240F172A)
      ..strokeWidth = 1.0;

    canvas.drawCircle(center, outerRadius, ringPaint);
    canvas.drawCircle(center, outerRadius * (2 / 3), ringPaint);
    canvas.drawCircle(center, outerRadius * (1 / 3), ringPaint);

    final crossPaint = Paint()
      ..color = colors.isDark
          ? const Color(0x1EFFFFFF)
          : const Color(0x1A0F172A)
      ..strokeWidth = 0.9;
    canvas.drawLine(
      Offset(center.dx - outerRadius, center.dy),
      Offset(center.dx + outerRadius, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - outerRadius),
      Offset(center.dx, center.dy + outerRadius),
      crossPaint,
    );

    _drawLabel(
      canvas,
      '60°',
      Offset(center.dx + 12, center.dy - outerRadius * (1 / 3)),
      colors.muted.withValues(alpha: 0.75),
      8.5,
      FontWeight.w500,
    );
    _drawLabel(
      canvas,
      '30°',
      Offset(center.dx + 12, center.dy - outerRadius * (2 / 3)),
      colors.muted.withValues(alpha: 0.75),
      8.5,
      FontWeight.w500,
    );

    final labelOffset = outerRadius + 9.5;
    _drawLabel(
      canvas,
      'N',
      Offset(center.dx, center.dy - labelOffset),
      colors.skyText,
      10.5,
      FontWeight.w700,
    );
    _drawLabel(
      canvas,
      'E',
      Offset(center.dx + labelOffset, center.dy),
      colors.muted,
      10,
      FontWeight.w600,
    );
    _drawLabel(
      canvas,
      'S',
      Offset(center.dx, center.dy + labelOffset),
      colors.muted,
      10,
      FontWeight.w600,
    );
    _drawLabel(
      canvas,
      'W',
      Offset(center.dx - labelOffset, center.dy),
      colors.muted,
      10,
      FontWeight.w600,
    );

    canvas.drawCircle(
      center,
      2.2,
      Paint()..color = colors.skyDeep.withValues(alpha: 0.75),
    );

    for (final sat in satellites) {
      if (!sat.azimuth.isFinite || !sat.elevation.isFinite) continue;
      // Native layer defaults missing az/el to 0/0: never plot an unknown
      // sky position as if the satellite sat exactly on the north horizon.
      if (sat.azimuth == 0.0 && sat.elevation <= 0.0) continue;
      final el = sat.elevation.clamp(0.0, 90.0);
      final r = outerRadius * (1.0 - (el / 90.0));
      final rad = (sat.azimuth - 90.0) * math.pi / 180.0;
      final pt = Offset(
        center.dx + r * math.cos(rad),
        center.dy + r * math.sin(rad),
      );
      final dotColor = _constellationColor(sat.constellation);

      if (sat.usedInFix) {
        canvas.drawCircle(
          pt,
          6.5,
          Paint()..color = dotColor.withValues(alpha: 0.22),
        );
        canvas.drawCircle(pt, 4.0, Paint()..color = dotColor);
        canvas.drawCircle(
          pt,
          4.0,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = colors.bgCard
            ..strokeWidth = 1.2,
        );
      } else {
        canvas.drawCircle(
          pt,
          3.2,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = dotColor.withValues(alpha: 0.7)
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset center,
    Color color,
    double fontSize,
    FontWeight weight,
  ) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: fontSize, fontWeight: weight),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _GnssSkyplotPainter oldDelegate) {
    return oldDelegate.colors != colors ||
        !listEquals(oldDelegate.satellites, satellites);
  }
}

class _AddSavedPlaceDialog extends StatefulWidget {
  final String initialName;
  final String initialAddress;

  const _AddSavedPlaceDialog({
    required this.initialName,
    required this.initialAddress,
  });

  @override
  State<_AddSavedPlaceDialog> createState() => _AddSavedPlaceDialogState();
}

class _AddSavedPlaceDialogState extends State<_AddSavedPlaceDialog> {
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
        : 'Địa chỉ lấy tự động từ GPS hiện tại';
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Text(
        'Lưu vị trí hiện tại',
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.done,
              style: TextStyle(color: c.ink, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Tên gợi nhớ (VD: Công trường A1)',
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
            'Lưu',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
