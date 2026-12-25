import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/config/app_links.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

/// Result returned by [showCustomMapPinPickerSheet].
@immutable
class CustomMapPinResult {
  final bool resetToGps;
  final double? latitude;
  final double? longitude;

  const CustomMapPinResult._({
    required this.resetToGps,
    this.latitude,
    this.longitude,
  });

  const CustomMapPinResult.resetToGps() : this._(resetToGps: true);

  const CustomMapPinResult.selected({
    required double latitude,
    required double longitude,
  }) : this._(resetToGps: false, latitude: latitude, longitude: longitude);
}

/// Pre-warms the zoom-16 OSM tiles around `(lat, lng)` so live camera preview,
/// Stamp Studio preview, and photo/video capture immediately display the real map.
Future<void> prewarmMiniMapTilesForPin(double lat, double lng) async {
  try {
    final c = MapTileCacheService.latLngToTile(lat, lng, kWatermarkMiniMapZoom);
    final n = 1 << c.z;
    final frac = MapTileCacheService.latLngToWorldFraction(lat, lng);
    final fx = (frac.dx * n) - c.x;
    final fy = (frac.dy * n) - c.y;
    final dx = fx < 0.5 ? -1 : 1;
    final dy = fy < 0.5 ? -1 : 1;
    final xs = <int>{c.x, ((c.x + dx) % n + n) % n};
    final ys = <int>{c.y, (c.y + dy).clamp(0, n - 1)};
    final cache = MapTileCacheService.instance;
    final futures = <Future<Uint8List?>>[];
    for (final y in ys) {
      for (final x in xs) {
        if (cache.peekMemoryTile(c.z, x, y) == null) {
          futures.add(
            cache
                .getTileBytes(c.z, x, y)
                .timeout(const Duration(seconds: 4), onTimeout: () => null),
          );
        }
      }
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  } catch (_) {}
}

/// Parses a coordinate string such as `21.0285, 105.8542` or `21.0285 105.8542`.
({double lat, double lng})? parseLatLngQuery(String raw) {
  final cleaned = raw.trim().replaceAll('°', '').replaceAll(';', ',');
  if (cleaned.isEmpty) return null;
  final match = RegExp(
    r'^\s*(-?\d+(?:\.\d+)?)\s*[,\s]+\s*(-?\d+(?:\.\d+)?)\s*$',
  ).firstMatch(cleaned);
  if (match == null) return null;
  final lat = double.tryParse(match.group(1)!);
  final lng = double.tryParse(match.group(2)!);
  if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) return null;
  if (lat < -85.0511 || lat > 85.0511 || lng < -180.0 || lng > 180.0) {
    return null;
  }
  return (lat: lat, lng: lng);
}

/// Opens the interactive Pro map pin picker bottom sheet.
Future<CustomMapPinResult?> showCustomMapPinPickerSheet(
  BuildContext context, {
  double? initialLat,
  double? initialLng,
  Position? livePosition,
  bool hasExistingCustomPin = false,
}) {
  return showModalBottomSheet<CustomMapPinResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CustomMapPinPickerSheet(
      initialLat: initialLat,
      initialLng: initialLng,
      livePosition: livePosition,
      hasExistingCustomPin: hasExistingCustomPin,
    ),
  );
}

class _CustomMapPinPickerSheet extends StatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final Position? livePosition;
  final bool hasExistingCustomPin;

  const _CustomMapPinPickerSheet({
    this.initialLat,
    this.initialLng,
    this.livePosition,
    required this.hasExistingCustomPin,
  });

  @override
  State<_CustomMapPinPickerSheet> createState() =>
      _CustomMapPinPickerSheetState();
}

class _CustomMapPinPickerSheetState extends State<_CustomMapPinPickerSheet> {
  static const double _defaultLat = 21.028511; // Hanoi center fallback
  static const double _defaultLng = 105.854165;
  static const double _minZoom = 3.0;
  static const double _maxZoom = 18.0;

  late double _centerLat;
  late double _centerLng;
  double _zoom = 16.0;

  // Gesture state for fluid pan + pinch zoom
  Offset _lastFocalPoint = Offset.zero;
  double _gestureStartZoom = 16.0;
  bool _isDragging = false;

  final Set<String> _requestedTileKeys = {};
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isSearching = false;
  String? _searchFeedback;

  bool get _hasLiveGps =>
      widget.livePosition != null &&
      widget.livePosition!.latitude.isFinite &&
      widget.livePosition!.longitude.isFinite &&
      (widget.livePosition!.latitude != 0.0 ||
          widget.livePosition!.longitude != 0.0);

  @override
  void initState() {
    super.initState();
    if (widget.initialLat != null &&
        widget.initialLng != null &&
        widget.initialLat!.isFinite &&
        widget.initialLng!.isFinite) {
      _centerLat = MapTileCacheService.clampLatitude(widget.initialLat!);
      _centerLng = MapTileCacheService.normalizeLongitude(widget.initialLng!);
    } else if (_hasLiveGps) {
      _centerLat =
          MapTileCacheService.clampLatitude(widget.livePosition!.latitude);
      _centerLng =
          MapTileCacheService.normalizeLongitude(widget.livePosition!.longitude);
    } else {
      _centerLat = _defaultLat;
      _centerLng = _defaultLng;
    }
    MapTileCacheService.instance.resetOfflineCooldown();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _moveTo(double lat, double lng, {double? zoom, String? feedback}) {
    setState(() {
      _centerLat = MapTileCacheService.clampLatitude(lat);
      _centerLng = MapTileCacheService.normalizeLongitude(lng);
      if (zoom != null) {
        _zoom = zoom.clamp(_minZoom, _maxZoom);
      }
      _searchFeedback = feedback;
    });
  }

  void _adjustZoom(double delta) {
    HapticFeedback.selectionClick();
    setState(() {
      _zoom = (_zoom + delta).clamp(_minZoom, _maxZoom);
    });
  }

  void _snapToMyLocation() {
    HapticFeedback.selectionClick();
    final pos = widget.livePosition ?? LocationService.instance.currentPosition;
    if (pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0)) {
      _moveTo(pos.latitude, pos.longitude, zoom: 16.0, feedback: null);
    } else {
      setState(() {
        _searchFeedback = AppStrings.t(
          'Chưa có tín hiệu GPS hiện tại',
          'No live GPS signal yet',
        );
      });
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _lastFocalPoint = details.localFocalPoint;
    _gestureStartZoom = _zoom;
    if (!_isDragging) {
      setState(() => _isDragging = true);
    }
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final delta = details.localFocalPoint - _lastFocalPoint;
    _lastFocalPoint = details.localFocalPoint;

    double nextZoom = _zoom;
    if ((details.scale - 1.0).abs() > 0.005) {
      final logScale = math.log(details.scale.clamp(0.1, 10.0)) / math.ln2;
      nextZoom = (_gestureStartZoom + logScale).clamp(_minZoom, _maxZoom);
    }

    final worldPx = MapTileCacheService.tileSizePx * math.pow(2.0, nextZoom);
    final curFrac = MapTileCacheService.latLngToWorldFraction(
      _centerLat,
      _centerLng,
    );
    final nextNx = ((curFrac.dx - delta.dx / worldPx) % 1.0 + 1.0) % 1.0;
    final nextNy = (curFrac.dy - delta.dy / worldPx).clamp(0.0001, 0.9999);
    final nextLatLng = MapTileCacheService.worldFractionToLatLng(nextNx, nextNy);

    setState(() {
      _zoom = nextZoom;
      _centerLat = nextLatLng.lat;
      _centerLng = nextLatLng.lng;
      if (_searchFeedback != null) _searchFeedback = null;
    });
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_isDragging) {
      setState(() => _isDragging = false);
    }
  }

  Future<void> _submitSearch() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty || _isSearching) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();

    // 1. Direct lat, lng paste (works 100% offline)
    final parsed = parseLatLngQuery(query);
    if (parsed != null) {
      _moveTo(
        parsed.lat,
        parsed.lng,
        zoom: math.max(_zoom, 15.0),
        feedback: null,
      );
      return;
    }

    // 2. Online OpenStreetMap Nominatim place search
    setState(() {
      _isSearching = true;
      _searchFeedback = null;
    });
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'format': 'json',
        'limit': '1',
      });
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      req.headers.set(
        HttpHeaders.userAgentHeader,
        AppLinks.osmUserAgent,
      );
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final body = await resp
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 5));
        final decoded = jsonDecode(body);
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          final first = decoded.first as Map;
          final lat = double.tryParse('${first['lat']}');
          final lng = double.tryParse('${first['lon']}');
          if (lat != null && lng != null && lat.isFinite && lng.isFinite) {
            if (!mounted) return;
            _moveTo(lat, lng, zoom: 16.0, feedback: null);
            return;
          }
        }
        if (mounted) {
          setState(() {
            _searchFeedback = AppStrings.t(
              'Không tìm thấy địa điểm. Hãy thử tên khác hoặc nhập tọa độ (vd: 21.0285, 105.8542).',
              'Place not found. Try another name or enter coordinates (e.g. 21.0285, 105.8542).',
            );
          });
        }
      } else {
        await resp.drain<void>().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        if (mounted) {
          setState(() {
            _searchFeedback = AppStrings.t(
              'Không thể tìm địa điểm lúc này — bạn có thể kéo bản đồ hoặc nhập tọa độ trực tiếp.',
              'Search unavailable right now — drag the map or enter coordinates directly.',
            );
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _searchFeedback = AppStrings.t(
            'Đang ngoại tuyến — hãy kéo bản đồ hoặc nhập tọa độ (vd: 21.0285, 105.8542).',
            'Offline — drag the map or enter coordinates (e.g. 21.0285, 105.8542).',
          );
        });
      }
    } finally {
      client?.close(force: true);
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _ensureVisibleTilesLoaded(
    List<({MapTileCoord coord, Rect rect})> tiles,
  ) {
    final cache = MapTileCacheService.instance;
    final offline = cache.isKnownOffline;
    for (final t in tiles) {
      final key = t.coord.cacheKey;
      if (_requestedTileKeys.contains(key)) continue;
      if (cache.peekMemoryTile(t.coord.z, t.coord.x, t.coord.y) != null) {
        _requestedTileKeys.add(key);
        continue;
      }
      _requestedTileKeys.add(key);
      unawaited(
        cache
            .getTileBytes(
              t.coord.z,
              t.coord.x,
              t.coord.y,
              cacheOnly: offline,
            )
            .then((bytes) {
          if (mounted && bytes != null && bytes.isNotEmpty) {
            setState(() {});
          }
        }),
      );
    }
  }

  List<({MapTileCoord coord, Rect rect})> _computeVisibleTiles(Size size) {
    final int z = _zoom.round().clamp(3, 18);
    final int n = 1 << z;
    final double scaleFactor = math.pow(2.0, _zoom - z).toDouble();
    final double tilePx = MapTileCacheService.tileSizePx * scaleFactor;
    final frac = MapTileCacheService.latLngToWorldFraction(
      _centerLat,
      _centerLng,
    );
    final double worldTileX = frac.dx * n;
    final double worldTileY = frac.dy * n;
    final double cx = size.width / 2.0;
    final double cy = size.height / 2.0;

    final int startX = (worldTileX - (cx / tilePx)).floor() - 1;
    final int endX = (worldTileX + (cx / tilePx)).ceil() + 1;
    final int startY = ((worldTileY - (cy / tilePx)).floor() - 1).clamp(0, n - 1);
    final int endY = ((worldTileY + (cy / tilePx)).ceil() + 1).clamp(0, n - 1);

    final tiles = <({MapTileCoord coord, Rect rect})>[];
    if ((endX - startX + 1) > 12 || (endY - startY + 1) > 12) return tiles;
    for (int ty = startY; ty <= endY; ty++) {
      for (int tx = startX; tx <= endX; tx++) {
        final wrappedX = ((tx % n) + n) % n;
        final left = cx + (tx - worldTileX) * tilePx;
        final top = cy + (ty - worldTileY) * tilePx;
        tiles.add((
          coord: MapTileCoord(z, wrappedX, ty),
          rect: Rect.fromLTWH(left, top, tilePx + 0.5, tilePx + 0.5),
        ));
      }
    }
    return tiles;
  }

  void _confirmPin() {
    HapticFeedback.mediumImpact();
    unawaited(prewarmMiniMapTilesForPin(_centerLat, _centerLng));
    Navigator.of(context).pop(
      CustomMapPinResult.selected(
        latitude: _centerLat,
        longitude: _centerLng,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final media = MediaQuery.of(context);
    final savedPlaces = LocationService.instance.savedPlaces;
    final viewInsetsBottom = media.viewInsets.bottom;
    final availableAboveKeyboard = math.max(
      260.0,
      media.size.height - viewInsetsBottom - media.padding.top - 24.0,
    );
    final preferredHeight = (media.size.height * 0.84).clamp(420.0, 740.0);
    final contentHeight = math.min(preferredHeight, availableAboveKeyboard);
    final maxSheetHeight = math.max(
      260.0,
      media.size.height - media.padding.top - 12.0,
    );
    final sheetHeight = math.min(
      contentHeight + viewInsetsBottom,
      maxSheetHeight,
    );

    return Container(
      key: const ValueKey('custom_map_pin_picker_sheet'),
      height: sheetHeight,
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        bottom: viewInsetsBottom == 0,
        child: Padding(
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t(
                              'Chỉnh ghim bản đồ tùy ý',
                              'Custom map pin',
                            ),
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            AppStrings.t(
                              'Kéo bản đồ để đặt ghim đỏ đúng vị trí bạn muốn',
                              'Drag map to position pin',
                            ),
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: AppStrings.current.close,
                      icon: Icon(Icons.close_rounded, color: c.ink2, size: 22),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('custom_map_pin_search_field'),
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _submitSearch(),
                        onTapOutside: (_) => FocusScope.of(context).unfocus(),
                        style: TextStyle(color: c.ink, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: AppStrings.t(
                            'Tìm địa điểm hoặc dán tọa độ (21.0285, 105.8542)',
                            'Search place or paste coordinates (lat, lng)',
                          ),
                          hintStyle: TextStyle(
                            color: c.muted,
                            fontSize: 12,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 18,
                            color: c.ink2,
                          ),
                          suffixIcon: _isSearching
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  key: const ValueKey('custom_map_pin_go_btn'),
                                  onPressed: _submitSearch,
                                  icon: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 18,
                                    color: c.skyDeep,
                                  ),
                                ),
                          filled: true,
                          fillColor: c.bgControl,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_searchFeedback != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Text(
                    _searchFeedback!,
                    style: TextStyle(
                      color: c.skyText,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              if (savedPlaces.isNotEmpty)
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    itemCount: savedPlaces.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final place = savedPlaces[idx];
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _moveTo(place.latitude, place.longitude, zoom: 16.0);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: c.bgControl,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: c.hairline, width: 0.8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bookmark_rounded,
                                size: 12.5,
                                color: c.skyText,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                place.name,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: c.hairline, width: 1.0),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final size = Size(
                            math.max(1.0, constraints.maxWidth),
                            math.max(1.0, constraints.maxHeight),
                          );
                          final tiles = _computeVisibleTiles(size);
                          _ensureVisibleTilesLoaded(tiles);
                          final cache = MapTileCacheService.instance;

                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onScaleStart: _handleScaleStart,
                            onScaleUpdate: _handleScaleUpdate,
                            onScaleEnd: _handleScaleEnd,
                            onDoubleTap: () => _adjustZoom(1.0),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CustomPaint(
                                  painter: _PickerFallbackGridPainter(
                                    isDark: c.isDark,
                                  ),
                                ),
                                for (final t in tiles)
                                  if (cache.peekMemoryTile(
                                        t.coord.z,
                                        t.coord.x,
                                        t.coord.y,
                                      ) !=
                                      null)
                                    Positioned(
                                      left: t.rect.left,
                                      top: t.rect.top,
                                      width: t.rect.width,
                                      height: t.rect.height,
                                      child: Image.memory(
                                        cache.peekMemoryTile(
                                          t.coord.z,
                                          t.coord.x,
                                          t.coord.y,
                                        )!,
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                        filterQuality: FilterQuality.medium,
                                        errorBuilder: (_, _, _) =>
                                            const SizedBox.shrink(),
                                      ),
                                    ),
                                // Fixed center pin + ground reticle dot
                                Center(
                                  child: IgnorePointer(
                                    child: SizedBox(
                                      width: 56,
                                      height: 76,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Container(
                                            width: _isDragging ? 7 : 10,
                                            height: _isDragging ? 4 : 5,
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.35),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                          ),
                                          AnimatedSlide(
                                            offset: _isDragging
                                                ? const Offset(0, -0.56)
                                                : const Offset(0, -0.44),
                                            duration: const Duration(
                                              milliseconds: 120,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            child: const Icon(
                                              Icons.location_on_rounded,
                                              size: 42,
                                              color: Color(0xFFEF4444),
                                              shadows: [
                                                Shadow(
                                                  color: Colors.white,
                                                  blurRadius: 4,
                                                ),
                                                Shadow(
                                                  color: Color(0x66000000),
                                                  blurRadius: 8,
                                                  offset: Offset(0, 3),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                // Live coordinates badge
                                Positioned(
                                  left: 10,
                                  bottom: 10,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black
                                          .withValues(alpha: 0.72),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${_centerLat.toStringAsFixed(6)}, ${_centerLng.toStringAsFixed(6)} · Z${_zoom.round()}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                                // Map zoom & GPS buttons
                                Positioned(
                                  right: 10,
                                  bottom: 10,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _mapFloatingBtn(
                                        c,
                                        icon: Icons.add_rounded,
                                        onTap: () => _adjustZoom(1.0),
                                      ),
                                      const SizedBox(height: 6),
                                      _mapFloatingBtn(
                                        c,
                                        icon: Icons.remove_rounded,
                                        onTap: () => _adjustZoom(-1.0),
                                      ),
                                      const SizedBox(height: 8),
                                      _mapFloatingBtn(
                                        c,
                                        icon: Icons.my_location_rounded,
                                        onTap: _snapToMyLocation,
                                        accent: true,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Row(
                  children: [
                    if (widget.hasExistingCustomPin) ...[
                      OutlinedButton(
                        key: const ValueKey('custom_map_pin_reset_gps_btn'),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          Navigator.of(context)
                              .pop(const CustomMapPinResult.resetToGps());
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.ink,
                          side: BorderSide(color: c.hairline),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          AppStrings.t('Mặc định GPS', 'GPS Default'),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('custom_map_pin_apply_btn'),
                        onPressed: _confirmPin,
                        icon: const Icon(Icons.location_on_rounded, size: 18),
                        label: Text(
                          AppStrings.t('Áp dụng ghim', 'Apply pin'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: c.skyDeep,
                          foregroundColor: c.onAccent,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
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
    );
  }

  Widget _mapFloatingBtn(
    FulookColors c, {
    required IconData icon,
    required VoidCallback onTap,
    bool accent = false,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: accent ? c.skyDeep : c.bgCard.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: accent ? c.skyDeep : c.hairline,
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Icon(
          icon,
          size: 19,
          color: accent ? c.onAccent : c.ink,
        ),
      ),
    );
  }
}

class _PickerFallbackGridPainter extends CustomPainter {
  final bool isDark;

  const _PickerFallbackGridPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFEFF4F8);
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF64748B))
          .withValues(alpha: isDark ? 0.08 : 0.14)
      ..strokeWidth = 0.8;
    const step = 36.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PickerFallbackGridPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
