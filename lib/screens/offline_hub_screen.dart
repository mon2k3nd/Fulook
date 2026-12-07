import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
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

  StorageStats? _storageStats;
  List<SavedPlace> _savedPlaces = const [];
  bool _loadingStorage = true;
  bool _isRefreshingLocation = false;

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

    _locationService.startGnssMonitoring();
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

  Future<void> _loadStorageStats() async {
    try {
      final stats = await StorageService.instance.getLocalStorageStats();
      if (mounted) {
        setState(() {
          _storageStats = stats;
          _loadingStorage = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageStats = const StorageStats(
            totalBytes: 0,
            photoCount: 0,
            videoCount: 0,
          );
          _loadingStorage = false;
        });
      }
    }
  }

  Future<void> _refreshLocation() async {
    if (_isRefreshingLocation) return;
    HapticFeedback.selectionClick();
    setState(() => _isRefreshingLocation = true);
    try {
      await _locationService.refreshLocationNow();
    } catch (_) {
    } finally {
      if (mounted) {
        _gnssNotifier.value = _locationService.currentGnss;
        _positionNotifier.value = _locationService.currentPosition;
        _gpsStatusNotifier.value = _locationService.gpsStatus;
        setState(() {
          _isRefreshingLocation = false;
        });
      }
    }
  }

  String _formatStorageSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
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
                      Center(
                        child: Text(
                          'Hoạt động 100% ngoại tuyến • Dữ liệu lưu cục bộ',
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
    int gpsCount = 0;
    int glonassCount = 0;
    int galileoCount = 0;
    int beidouCount = 0;

    for (final sat in _gnss.satellites) {
      switch (sat.constellation.toLowerCase()) {
        case 'gps':
          gpsCount++;
          break;
        case 'glonass':
          glonassCount++;
          break;
        case 'galileo':
          galileoCount++;
          break;
        case 'beidou':
          beidouCount++;
          break;
      }
    }

    final hasRawSatellites = _gnss.totalCount > 0;
    final hasValidAcc =
        _position != null && _position!.accuracy.isFinite && _position!.accuracy > 0;
    final accPart = hasValidAcc ? ' • ±${_position!.accuracy.round()}m' : '';

    final String statusText;
    final bool isActiveLock;
    if (hasRawSatellites) {
      statusText = '${_gnss.usedCount}/${_gnss.totalCount} Khóa$accPart';
      isActiveLock = _gnss.usedCount > 0;
    } else if (_gpsStatus == GpsStatus.locked && _position != null) {
      statusText = 'Đã khóa GPS$accPart';
      isActiveLock = true;
    } else if (_gpsStatus == GpsStatus.disabled) {
      statusText = 'GPS đang tắt';
      isActiveLock = false;
    } else if (_gpsStatus == GpsStatus.denied) {
      statusText = 'Chưa cấp quyền';
      isActiveLock = false;
    } else {
      statusText = 'Đang tìm vệ tinh';
      isActiveLock = false;
    }

    final coordPreview = _position != null
        ? LocationService.formatCoordinatesWithFormat(
            _position!,
            _settingsController.settings.coordinateFormat,
          )
        : null;
    final accText = hasValidAcc ? '±${_position!.accuracy.round()}m' : '--';
    final altText = LocationService.formatAltitude(_position);
    final validCn0 = _gnss.satellites
        .where((s) => s.cn0.isFinite && s.cn0 > 0)
        .map((s) => s.cn0)
        .toList();
    final snrText = validCn0.isNotEmpty
        ? '${(validCn0.reduce((a, b) => a + b) / validCn0.length).round()} dB-Hz'
        : '--';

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
                Text(
                  'Bầu trời vệ tinh GNSS',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isActiveLock ? c.emerald : c.skyText,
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _telemetryTile(c, label: 'Sai số', value: accText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryTile(c, label: 'Cao độ MSL', value: altText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryTile(c, label: 'Tín hiệu TB', value: snrText),
              ),
            ],
          ),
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
                        satellites: _gnss.satellites,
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
                _gpsStatus == GpsStatus.disabled
                    ? 'Bật Dịch vụ vị trí (GPS) để thu tín hiệu vệ tinh.'
                    : _gpsStatus == GpsStatus.denied
                    ? 'Cấp quyền Vị trí để hiển thị vệ tinh thực.'
                    : 'Chưa nhận tín hiệu GNSS thô (trong nhà hoặc Web). Ra nơi thoáng trên Android để xem vị trí vệ tinh.',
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
              _legendChip(c, const Color(0xFF0EA5E9), 'GPS ($gpsCount)'),
              _legendChip(
                c,
                const Color(0xFF10B981),
                'GLONASS ($glonassCount)',
              ),
              _legendChip(
                c,
                const Color(0xFFF59E0B),
                'Galileo ($galileoCount)',
              ),
              if (beidouCount > 0)
                _legendChip(
                  c,
                  const Color(0xFF8B5CF6),
                  'BeiDou ($beidouCount)',
                ),
            ],
          ),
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
    final ok = await _locationService.setDistanceAnchor(
      latitude: _position?.latitude,
      longitude: _position?.longitude,
    );
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Đã đặt mốc 0m tại vị trí hiện tại'
                : 'Chưa có tọa độ GPS để đặt mốc 0m',
          ),
          duration: const Duration(seconds: 2),
        ),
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
    final addrText = result.address.trim();
    if (nameText.isEmpty && addrText.isEmpty) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Vui lòng nhập tên hoặc địa chỉ'),
            duration: Duration(seconds: 2),
          ),
        );
      return;
    }

    final created = await _locationService.savePlace(
      name: nameText,
      address: addrText,
      latitude: _position?.latitude,
      longitude: _position?.longitude,
    );
    if (!mounted) return;

    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            created != null
                ? 'Đã lưu vị trí: ${created.name}'
                : 'Chưa có tọa độ GPS để lưu vị trí',
          ),
          duration: const Duration(seconds: 2),
        ),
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
    final effectiveAddr = place.address.trim().isNotEmpty
        ? place.address.trim()
        : place.name.trim();
    return Material(
      color: isActive ? c.skyTint : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          if (isActive) {
            _settingsController.updateSettings(
              useCustomAddress: false,
              clearActiveSavedPlaceId: true,
            );
            ScaffoldMessenger.of(context)
              ..clearSnackBars()
              ..showSnackBar(
                const SnackBar(
                  content: Text('Đã chuyển về địa chỉ GPS tự động'),
                  duration: Duration(seconds: 2),
                ),
              );
            return;
          }
          _settingsController.updateSettings(
            showAddress: true,
            useCustomAddress: true,
            customAddress: effectiveAddr,
            activeSavedPlaceId: place.id,
          );
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: Text('Đã áp dụng địa chỉ: ${place.name}'),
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
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _locationService.deleteSavedPlace(place.id);
                  if (_settingsController.settings.activeSavedPlaceId ==
                      place.id) {
                    _settingsController.updateSettings(
                      clearActiveSavedPlaceId: true,
                    );
                  }
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      SnackBar(
                        content: Text('Đã xóa địa điểm: ${place.name}'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                },
                tooltip: 'Xóa địa điểm',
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
    final totalBytes = stats?.totalBytes ?? 0;
    final photos = stats?.photoCount ?? 0;
    final videos = stats?.videoCount ?? 0;

    final sizeText = _loadingStorage
        ? '--'
        : _formatStorageSize(totalBytes);
    final countText = _loadingStorage
        ? 'Đang đồng bộ bộ nhớ...'
        : '$photos ảnh • $videos video đã lưu trên máy';

    const double softCapBytes = 512 * 1024 * 1024;
    final double ratio = totalBytes <= 0
        ? 0.0
        : (totalBytes / softCapBytes).clamp(0.04, 1.0);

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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                sizeText,
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 7,
              width: double.infinity,
              color: c.bgControl,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: c.skyDeep,
                  ),
                ),
              ),
            ),
          ),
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
  late final TextEditingController _addrCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _addrCtrl = TextEditingController(text: widget.initialAddress);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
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
              textInputAction: TextInputAction.next,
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
            TextField(
              controller: _addrCtrl,
              maxLines: 2,
              minLines: 1,
              textInputAction: TextInputAction.done,
              style: TextStyle(color: c.ink, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Số nhà, tên đường, khu vực...',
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
            address: _addrCtrl.text,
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
