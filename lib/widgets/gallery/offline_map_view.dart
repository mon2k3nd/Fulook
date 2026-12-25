import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

/// Interactive Offline GPS Map View displaying cached OpenStreetMap tiles
/// underneath clustered media pins, seamlessly falling back to a topographic
/// coordinate graticule grid when offline and uncached.
class OfflineMapView extends StatefulWidget {
  final List<File> mediaFiles;
  final Map<String, MediaMetadata?> metadataByPath;
  final CoordinateFormat coordinateFormat;
  final EdgeInsets safePadding;
  final Future<void> Function() onRefresh;
  final void Function(int filteredIndex) onOpenMedia;
  final Widget Function(
    File file, {
    double? width,
    double? height,
    int? cacheWidth,
  }) photoThumbnailBuilder;
  final String Function(MediaMetadata? metadata, DateTime? fallbackDate)
      locationLabelBuilder;
  final String Function(String path) fileNameBuilder;

  const OfflineMapView({
    super.key,
    required this.mediaFiles,
    required this.metadataByPath,
    required this.coordinateFormat,
    required this.safePadding,
    required this.onRefresh,
    required this.onOpenMedia,
    required this.photoThumbnailBuilder,
    required this.locationLabelBuilder,
    required this.fileNameBuilder,
  });

  @override
  State<OfflineMapView> createState() => _OfflineMapViewState();
}

class _OfflineMapViewState extends State<OfflineMapView> {
  static const double _minScale = 0.5;
  static const double _maxScale = 8.0;

  final TransformationController _mapTransformController =
      TransformationController();
  final Set<String> _attemptedTileKeys = {};

  String? _selectedMapPinPath;
  int _selectedClusterIndex = 0;
  bool _isRefreshingMap = false;
  bool _wasInCooldown = false;

  @override
  void didUpdateWidget(covariant OfflineMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedMapPinPath != null &&
        !widget.mediaFiles.any((f) => f.path == _selectedMapPinPath)) {
      _selectedMapPinPath = null;
      _selectedClusterIndex = 0;
    }
  }

  @override
  void dispose() {
    _mapTransformController.dispose();
    super.dispose();
  }

  void _ensureTilesScheduled(
    List<({MapTileCoord coord, Rect rect})> visibleTiles,
  ) {
    final cache = MapTileCacheService.instance;
    final inCooldown = cache.isKnownOffline;
    if (_wasInCooldown && !inCooldown) {
      _attemptedTileKeys.clear();
    }
    _wasInCooldown = inCooldown;

    for (final tile in visibleTiles) {
      final key = tile.coord.cacheKey;
      if (_attemptedTileKeys.contains(key)) continue;
      if (cache.peekMemoryTile(tile.coord.z, tile.coord.x, tile.coord.y) !=
          null) {
        _attemptedTileKeys.add(key);
        continue;
      }
      _attemptedTileKeys.add(key);
      unawaited(
        cache
            .getTileBytes(
          tile.coord.z,
          tile.coord.x,
          tile.coord.y,
          cacheOnly: inCooldown,
        )
            .then((bytes) {
          if (!mounted) return;
          if (bytes != null) {
            setState(() {});
          }
          // Keep failed tile keys in _attemptedTileKeys across rebuilds until
          // explicit refresh or offline circuit-breaker cooldown reset.
        }),
      );
    }
  }

  Future<void> _refreshMapGps() async {
    if (_isRefreshingMap) return;
    HapticFeedback.selectionClick();
    MapTileCacheService.instance.resetOfflineCooldown();
    setState(() {
      _isRefreshingMap = true;
      _attemptedTileKeys.clear();
      _wasInCooldown = false;
    });
    try {
      await widget.onRefresh();
      if (mounted) {
        _mapTransformController.value = Matrix4.identity();
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isRefreshingMap = false);
      }
    }
  }

  void _zoomBy(double factor, Size viewportSize) {
    HapticFeedback.selectionClick();
    final current = _mapTransformController.value;
    final currentScale = current.getMaxScaleOnAxis().clamp(_minScale, _maxScale);
    final nextScale = (currentScale * factor).clamp(_minScale, _maxScale);
    final delta = nextScale / currentScale;
    if ((delta - 1.0).abs() < 0.001) return;
    final cx = viewportSize.width * 0.5;
    final cy = viewportSize.height * 0.5;
    final next = Matrix4.identity()
      ..translateByDouble(cx, cy, 0.0, 1.0)
      ..scaleByDouble(delta, delta, 1.0, 1.0)
      ..translateByDouble(-cx, -cy, 0.0, 1.0)
      ..multiply(current);
    _mapTransformController.value = next;
  }

  ({
    int effectiveZoom,
    double zoomScale,
    GeoBoundsBox visibleBounds,
    List<({MapTileCoord coord, Rect rect})> visibleTiles,
  }) _computeViewportProjection({
    required Matrix4 matrix,
    required _MapViewportCamera camera,
    required Size viewportSize,
  }) {
    final zoomScale = matrix.getMaxScaleOnAxis().clamp(_minScale, _maxScale);
    final translation = matrix.getTranslation();
    final tx = translation.x;
    final ty = translation.y;

    final zoomDelta = (math.log(zoomScale) / math.ln2 + 0.35).floor();
    final effectiveZoom = (camera.zoom + zoomDelta).clamp(2, 18);

    final baseN = 1 << camera.zoom;
    final baseWorldPx = MapTileCacheService.tileSizePx * baseN;
    final centerFrac = MapTileCacheService.latLngToWorldFraction(
      camera.centerLat,
      camera.centerLng,
    );
    final baseOriginX = viewportSize.width * 0.5 - centerFrac.dx * baseWorldPx;
    final baseOriginY = viewportSize.height * 0.5 - centerFrac.dy * baseWorldPx;

    final visLeft = -tx / zoomScale;
    final visTop = -ty / zoomScale;
    final visRight = (viewportSize.width - tx) / zoomScale;
    final visBottom = (viewportSize.height - ty) / zoomScale;

    final nw = MapTileCacheService.worldFractionToLatLng(
      (visLeft - baseOriginX) / baseWorldPx,
      (visTop - baseOriginY) / baseWorldPx,
    );
    final se = MapTileCacheService.worldFractionToLatLng(
      (visRight - baseOriginX) / baseWorldPx,
      (visBottom - baseOriginY) / baseWorldPx,
    );
    final visibleBounds = GeoBoundsBox(
      north: nw.lat,
      south: se.lat,
      west: nw.lng,
      east: se.lng,
    );

    final tileN = 1 << effectiveZoom;
    final childTileSize = baseWorldPx / tileN;
    final rawStartX = ((visLeft - baseOriginX) / childTileSize).floor() - 1;
    final rawEndX = ((visRight - baseOriginX) / childTileSize).floor() + 1;
    final rawStartY =
        (((visTop - baseOriginY) / childTileSize).floor() - 1).clamp(0, tileN - 1);
    final rawEndY =
        (((visBottom - baseOriginY) / childTileSize).floor() + 1).clamp(0, tileN - 1);

    final visibleTiles = <({MapTileCoord coord, Rect rect})>[];
    if ((rawEndX - rawStartX + 1) <= 14 && (rawEndY - rawStartY + 1) <= 14) {
      for (int tyIdx = rawStartY; tyIdx <= rawEndY; tyIdx++) {
        for (int txIdx = rawStartX; txIdx <= rawEndX; txIdx++) {
          final wrappedX = ((txIdx % tileN) + tileN) % tileN;
          final left = baseOriginX + txIdx * childTileSize;
          final top = baseOriginY + tyIdx * childTileSize;
          visibleTiles.add((
            coord: MapTileCoord(effectiveZoom, wrappedX, tyIdx),
            rect: Rect.fromLTWH(left, top, childTileSize, childTileSize),
          ));
        }
      }
    }

    return (
      effectiveZoom: effectiveZoom,
      zoomScale: zoomScale,
      visibleBounds: visibleBounds,
      visibleTiles: visibleTiles,
    );
  }

  List<({MapTileCoord coord, Rect rect, Uint8List bytes})> _collectCachedTiles(
    List<({MapTileCoord coord, Rect rect})> tiles,
  ) {
    final cache = MapTileCacheService.instance;
    final result = <({MapTileCoord coord, Rect rect, Uint8List bytes})>[];
    for (final t in tiles) {
      final bytes = cache.peekMemoryTile(t.coord.z, t.coord.x, t.coord.y);
      if (bytes != null) {
        result.add((coord: t.coord, rect: t.rect, bytes: bytes));
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final padding = widget.safePadding;
    final geotagged = <_GeotaggedMediaItem>[];
    for (int i = 0; i < widget.mediaFiles.length; i++) {
      final f = widget.mediaFiles[i];
      final meta = widget.metadataByPath[f.path];
      if (meta?.latitude != null &&
          meta?.longitude != null &&
          meta!.latitude!.isFinite &&
          meta.longitude!.isFinite &&
          (meta.latitude != 0.0 || meta.longitude != 0.0)) {
        geotagged.add(
          _GeotaggedMediaItem(
            file: f,
            metadata: meta,
            filteredIndex: i,
            isVideo: StorageService.isVideoFile(f),
          ),
        );
      }
    }

    final clusters = _clusterGeotaggedItems(geotagged);
    _MapCluster? selectedCluster;
    if (_selectedMapPinPath != null) {
      for (final cluster in clusters) {
        if (cluster.items.any((it) => it.file.path == _selectedMapPinPath)) {
          selectedCluster = cluster;
          break;
        }
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final mapWidth = math.max(1.0, constraints.maxWidth);
        final mapHeight = math.max(1.0, constraints.maxHeight);
        final viewportSize = Size(mapWidth, mapHeight);
        final camera = _MapViewportCamera.fromItems(geotagged, viewportSize);
        final projected = _projectClusters(
          clusters,
          camera,
          viewportSize,
        );

        final sortedPins = List<_ProjectedClusterPin>.from(projected);
        if (selectedCluster != null) {
          final selId = selectedCluster.id;
          sortedPins.sort((a, b) {
            final aSel = a.cluster.id == selId ? 1 : 0;
            final bSel = b.cluster.id == selId ? 1 : 0;
            return aSel.compareTo(bSel);
          });
        }

        final baseVisibleTiles = MapTileCacheService.visibleTilesForViewport(
          centerLat: camera.centerLat,
          centerLng: camera.centerLng,
          zoom: camera.zoom,
          viewportSize: viewportSize,
        );

        final trackPoints = <Offset>[];
        if (projected.length > 1 && geotagged.length > 1) {
          final sortedChrono = List<_GeotaggedMediaItem>.from(geotagged)
            ..sort((a, b) {
              final cmp = a.metadata.timestamp.compareTo(b.metadata.timestamp);
              return cmp != 0
                  ? cmp
                  : a.filteredIndex.compareTo(b.filteredIndex);
            });
          for (final item in sortedChrono) {
            final pt = MapTileCacheService.projectLatLngToViewport(
              item.metadata.latitude!,
              item.metadata.longitude!,
              centerLat: camera.centerLat,
              centerLng: camera.centerLng,
              zoom: camera.zoom.toDouble(),
              viewportSize: viewportSize,
            );
            if (trackPoints.isEmpty ||
                (pt - trackPoints.last).distance >= 2.0) {
              trackPoints.add(pt);
            }
          }
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: ValueListenableBuilder<Matrix4>(
                valueListenable: _mapTransformController,
                builder: (context, matrix, _) {
                  final proj = _computeViewportProjection(
                    matrix: matrix,
                    camera: camera,
                    viewportSize: viewportSize,
                  );
                  return CustomPaint(
                    painter: _CoordinateGridMapPainter(
                      isDark: c.isDark,
                      bounds: proj.visibleBounds,
                      bottomSafePad: padding.bottom,
                      rightSafePad: padding.right,
                    ),
                  );
                },
              ),
            ),

            GestureDetector(
              onTap: () {
                if (_selectedMapPinPath != null) {
                  setState(() {
                    _selectedMapPinPath = null;
                    _selectedClusterIndex = 0;
                  });
                }
              },
              child: InteractiveViewer(
                transformationController: _mapTransformController,
                minScale: _minScale,
                maxScale: _maxScale,
                boundaryMargin: const EdgeInsets.all(640),
                child: SizedBox(
                  width: mapWidth,
                  height: mapHeight,
                  child: ValueListenableBuilder<Matrix4>(
                    valueListenable: _mapTransformController,
                    builder: (context, matrix, _) {
                      final proj = _computeViewportProjection(
                        matrix: matrix,
                        camera: camera,
                        viewportSize: viewportSize,
                      );
                      _ensureTilesScheduled(proj.visibleTiles);

                      final cachedTiles =
                          _collectCachedTiles(proj.visibleTiles);
                      final fallbackBaseTiles =
                          proj.effectiveZoom != camera.zoom
                              ? _collectCachedTiles(baseVisibleTiles)
                              : const <({
                                  MapTileCoord coord,
                                  Rect rect,
                                  Uint8List bytes,
                                })>[];
                      final hasLayerTiles = cachedTiles.isNotEmpty ||
                          fallbackBaseTiles.isNotEmpty;
                      final pinInvScale = 1.0 / proj.zoomScale;

                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (hasLayerTiles)
                            Positioned.fill(
                              child: ColorFiltered(
                                colorFilter: c.isDark
                                    ? const ColorFilter.matrix(<double>[
                                        0.68, 0, 0, 0, 0,
                                        0, 0.72, 0, 0, 0,
                                        0, 0, 0.78, 0, 0,
                                        0, 0, 0, 1, 0,
                                      ])
                                    : const ColorFilter.mode(
                                        Colors.transparent,
                                        BlendMode.dst,
                                      ),
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    for (final tile in fallbackBaseTiles)
                                      Positioned.fromRect(
                                        rect: tile.rect,
                                        child: Image.memory(
                                          tile.bytes,
                                          key: ValueKey(
                                            'osm_base_${tile.coord.cacheKey}',
                                          ),
                                          fit: BoxFit.fill,
                                          cacheWidth: 384,
                                          cacheHeight: 384,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.shrink(),
                                        ),
                                      ),
                                    for (final tile in cachedTiles)
                                      Positioned.fromRect(
                                        rect: tile.rect,
                                        child: Image.memory(
                                          tile.bytes,
                                          key: ValueKey(
                                            'osm_tile_${tile.coord.cacheKey}',
                                          ),
                                          fit: BoxFit.fill,
                                          cacheWidth: 384,
                                          cacheHeight: 384,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, _, _) =>
                                              const SizedBox.shrink(),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (trackPoints.length > 1)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  key: const ValueKey(
                                    'offline_map_track_polyline',
                                  ),
                                  painter: _ChronologicalTrackPainter(
                                    points: trackPoints,
                                    color: c.skyDeep,
                                    isDark: c.isDark,
                                    invScale: pinInvScale,
                                  ),
                                ),
                              ),
                            ),
                          for (final p in sortedPins)
                            _buildMapPin(
                              c: c,
                              projected: p,
                              invScale: pinInvScale,
                              isSelected: selectedCluster?.id == p.cluster.id,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),

            // Top-left point count pill + non-intrusive offline/grid-only badge
            Positioned.fill(
              child: ValueListenableBuilder<Matrix4>(
                valueListenable: _mapTransformController,
                builder: (context, matrix, _) {
                  final proj = _computeViewportProjection(
                    matrix: matrix,
                    camera: camera,
                    viewportSize: viewportSize,
                  );
                  final hasCachedTiles =
                      _collectCachedTiles(proj.visibleTiles).isNotEmpty ||
                          (proj.effectiveZoom != camera.zoom &&
                              _collectCachedTiles(baseVisibleTiles).isNotEmpty);

                  return Stack(
                    children: [
                      Positioned(
                        top: 12,
                        left: padding.left + 12,
                        right: padding.right + 96,
                        child: IgnorePointer(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: c.bgCard.withValues(alpha: 0.94),
                                  borderRadius: BorderRadius.circular(18),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.08),
                                      blurRadius: 10,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  AppStrings.t('${geotagged.length} điểm GPS', '${geotagged.length} GPS points'),
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (!hasCachedTiles) ...[
                                const SizedBox(height: 6),
                                Container(
                                  key: const ValueKey(
                                    'offline_map_grid_badge',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.bgCard.withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: c.hairline,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.grid_on_rounded,
                                        size: 12,
                                        color: c.skyDeep,
                                      ),
                                      const SizedBox(width: 5),
                                       Flexible(
                                        child: Text(
                                          AppStrings.t('Lưới tọa độ offline · Ghim & GPS sẵn sàng', 'Offline coordinate grid · Stamp & GPS ready'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.ink2,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (hasCachedTiles && selectedCluster == null)
                        Positioned(
                          right: padding.right + 10,
                          bottom: padding.bottom + 8,
                          child: IgnorePointer(
                            child: Container(
                              key: const ValueKey(
                                'offline_map_osm_attribution',
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.bgCard.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '© OpenStreetMap',
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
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

            // Top-right Fit-all & GPS refresh controls
            Positioned(
              top: 12,
              right: padding.right + 12,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.bgCard.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _mapActionIconBtn(
                      c: c,
                      icon: Icons.fit_screen_rounded,
                      tooltip: AppStrings.t('Thu gọn toàn bộ điểm', 'Fit all points'),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _mapTransformController.value = Matrix4.identity();
                      },
                    ),
                    Container(width: 1, height: 16, color: c.hairline),
                    _mapActionIconBtn(
                      c: c,
                      icon: Icons.my_location_rounded,
                      tooltip: AppStrings.t('Làm mới GPS', 'Refresh GPS'),
                      isLoading: _isRefreshingMap,
                      onTap: _refreshMapGps,
                    ),
                  ],
                ),
              ),
            ),

            // Compact +/- zoom buttons below top-right scale bar
            Positioned(
              top: 84,
              right: padding.right + 12,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: c.bgCard.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _mapActionIconBtn(
                      key: const ValueKey('offline_map_zoom_in_btn'),
                      c: c,
                      icon: Icons.add_rounded,
                      tooltip: AppStrings.t('Phóng to', 'Zoom in'),
                      onTap: () => _zoomBy(2.0, viewportSize),
                    ),
                    Container(width: 18, height: 1, color: c.hairline),
                    _mapActionIconBtn(
                      key: const ValueKey('offline_map_zoom_out_btn'),
                      c: c,
                      icon: Icons.remove_rounded,
                      tooltip: AppStrings.t('Thu nhỏ', 'Zoom out'),
                      onTap: () => _zoomBy(0.5, viewportSize),
                    ),
                  ],
                ),
              ),
            ),

            if (geotagged.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: c.bgCard.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            color: c.skyDeep,
                            size: 28,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            AppStrings.t('Chưa có điểm GPS trên bản đồ', 'No GPS points on map yet'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            AppStrings.t('Ảnh và video có tọa độ sẽ hiển thị tại đây.', 'Photos and videos with coordinates will appear here.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.ink2, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            if (selectedCluster != null)
              Positioned(
                left: padding.left + 12,
                right: padding.right + 12,
                bottom: padding.bottom + 12,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: _buildMapCalloutCard(
                      c: c,
                      cluster: selectedCluster,
                      coordFormat: widget.coordinateFormat,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _mapActionIconBtn({
    Key? key,
    required FulookColors c,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: isLoading ? null : onTap,
        child: SizedBox(
          width: 30,
          height: 28,
          child: Center(
            child: isLoading
                ? SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: c.skyDeep,
                    ),
                  )
                : Icon(icon, size: 16, color: c.ink),
          ),
        ),
      ),
    );
  }

  List<_MapCluster> _clusterGeotaggedItems(List<_GeotaggedMediaItem> items) {
    if (items.isEmpty) return const [];
    final clusters = <List<_GeotaggedMediaItem>>[];
    const double clusterThresholdMeters = 25.0;

    for (final item in items) {
      final lat = item.metadata.latitude!;
      final lng = item.metadata.longitude!;
      bool merged = false;
      for (final group in clusters) {
        final anchor = group.first.metadata;
        final dist = Geolocator.distanceBetween(
          anchor.latitude!,
          anchor.longitude!,
          lat,
          lng,
        );
        if (dist <= clusterThresholdMeters) {
          group.add(item);
          merged = true;
          break;
        }
      }
      if (!merged) {
        clusters.add([item]);
      }
    }

    return [
      for (final group in clusters)
        _MapCluster(
          id: group.first.file.path,
          latitude: group.first.metadata.latitude!,
          longitude: group.first.metadata.longitude!,
          items: List<_GeotaggedMediaItem>.unmodifiable(group),
        ),
    ];
  }

  List<_ProjectedClusterPin> _projectClusters(
    List<_MapCluster> clusters,
    _MapViewportCamera camera,
    Size canvasSize,
  ) {
    if (clusters.isEmpty) return const [];
    const double minPinDistSq = 28.0 * 28.0;

    final result = <_ProjectedClusterPin>[];
    for (final cluster in clusters) {
      final projectedPt = MapTileCacheService.projectLatLngToViewport(
        cluster.latitude,
        cluster.longitude,
        centerLat: camera.centerLat,
        centerLng: camera.centerLng,
        zoom: camera.zoom.toDouble(),
        viewportSize: canvasSize,
      );

      final basePx = projectedPt.dx;
      final basePy = projectedPt.dy;
      double px = basePx;
      double py = basePy;

      bool collides(double cx, double cy) {
        for (final existing in result) {
          final dx = existing.position.dx - cx;
          final dy = existing.position.dy - cy;
          if (dx * dx + dy * dy < minPinDistSq) return true;
        }
        return false;
      }

      if (collides(px, py)) {
        for (int step = 1; step <= 24; step++) {
          final angle = step * 2.399963229728653;
          final radius = 28.0 + 10.0 * math.sqrt(step.toDouble());
          px = basePx + math.cos(angle) * radius;
          py = basePy + math.sin(angle) * radius;
          if (!collides(px, py)) break;
        }
      }

      result.add(
        _ProjectedClusterPin(cluster: cluster, position: Offset(px, py)),
      );
    }
    return result;
  }

  Widget _buildMapPin({
    required FulookColors c,
    required _ProjectedClusterPin projected,
    required double invScale,
    required bool isSelected,
  }) {
    final cluster = projected.cluster;
    final item = cluster.items.first;
    final count = cluster.items.length;
    final label = widget.locationLabelBuilder(
      item.metadata,
      item.metadata.timestamp,
    );
    final isVideo = StorageService.isVideoFile(item.file);
    final double thumbSize = isSelected ? 54.0 : 46.0;
    const double anchorW = 120.0;
    const double anchorH = 104.0;
    const double dotCenterY = 96.0;

    return Positioned(
      left: projected.position.dx - (anchorW / 2),
      top: projected.position.dy - dotCenterY,
      width: anchorW,
      height: anchorH,
      child: Transform.scale(
        scale: invScale,
        alignment: const Alignment(
          0.0,
          (dotCenterY - anchorH / 2) / (anchorH / 2),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              _selectedMapPinPath = item.file.path;
              _selectedClusterIndex = 0;
            });
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: thumbSize,
                    height: thumbSize,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected ? c.skyDeep : Colors.white,
                        width: isSelected ? 2.8 : 2.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(9.5),
                      child: isVideo
                          ? Container(
                              color: const Color(0xFF0F172A),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.play_circle_fill_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            )
                          : widget.photoThumbnailBuilder(
                              item.file,
                              width: thumbSize,
                              height: thumbSize,
                              cacheWidth: 128,
                            ),
                    ),
                  ),
                  if (count > 1)
                    Positioned(
                      top: -5,
                      right: -6,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 20,
                          minHeight: 20,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: c.skyDeep,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white, width: 1.8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$count',
                          style: TextStyle(
                            color: c.onAccent,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (label.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Container(
                  constraints: const BoxConstraints(maxWidth: 112),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? c.skyDeep
                        : c.bgCard.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.16),
                        blurRadius: 4,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isSelected ? c.onAccent : c.ink,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 3),
              Container(
                width: isSelected ? 11 : 9,
                height: isSelected ? 11 : 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.skyDeep,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 3,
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

  Widget _buildMapCalloutCard({
    required FulookColors c,
    required _MapCluster cluster,
    required CoordinateFormat coordFormat,
  }) {
    final safeIdx = _selectedClusterIndex.clamp(0, cluster.items.length - 1);
    final item = cluster.items[safeIdx];
    final meta = item.metadata;
    final addr = (meta.address != null && meta.address!.trim().isNotEmpty)
        ? meta.address!.trim()
        : widget.fileNameBuilder(item.file.path);
    final tsStr = DateFormat('HH:mm · dd/MM/yyyy').format(meta.timestamp);
    final coordStr = LocationService.formatCoordinatesFromLatLngWithFormat(
      meta.latitude!,
      meta.longitude!,
      coordFormat,
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cluster.items.length > 1) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      AppStrings.t('Nhóm ${cluster.items.length} mục', 'Cluster of ${cluster.items.length} items'),
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedClusterIndex =
                            (safeIdx - 1 + cluster.items.length) %
                            cluster.items.length;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_left_rounded,
                        size: 18,
                        color: c.ink,
                      ),
                    ),
                  ),
                  Text(
                    '${safeIdx + 1}/${cluster.items.length}',
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedClusterIndex =
                            (safeIdx + 1) % cluster.items.length;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: c.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: item.isVideo
                      ? Container(
                          color: const Color(0xFF0F172A),
                          child: const Icon(
                            Icons.play_circle_filled_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        )
                      : widget.photoThumbnailBuilder(
                          item.file,
                          width: 52,
                          height: 52,
                          cacheWidth: 160,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      addr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tsStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      coordStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('map_callout_open_maps_btn'),
                tooltip: AppStrings.t('Mở bằng ứng dụng bản đồ', 'Open in Maps app'),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  final ok = await LocationService.instance
                      .openCoordinatesInMapApp(
                    meta.latitude!,
                    meta.longitude!,
                    label: addr,
                  );
                  if (!ok && mounted) {
                    FulookFeedback.showWarning(
                      context,
                      AppStrings.t('Không mở được ứng dụng bản đồ trên thiết bị này', 'Cannot open Maps app on this device'),
                      duration: const Duration(seconds: 2),
                    );
                  }
                },
                icon: Icon(Icons.map_outlined, color: c.skyText, size: 20),
              ),
              const SizedBox(width: 4),
              ElevatedButton(
                onPressed: () => widget.onOpenMedia(item.filteredIndex),
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.skyDeep,
                  foregroundColor: c.onAccent,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  minimumSize: const Size(50, 36),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  AppStrings.t('Xem', 'View'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GeotaggedMediaItem {
  final File file;
  final MediaMetadata metadata;
  final int filteredIndex;
  final bool isVideo;

  const _GeotaggedMediaItem({
    required this.file,
    required this.metadata,
    required this.filteredIndex,
    required this.isVideo,
  });
}

class _MapCluster {
  final String id;
  final double latitude;
  final double longitude;
  final List<_GeotaggedMediaItem> items;

  const _MapCluster({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.items,
  });
}

class _ProjectedClusterPin {
  final _MapCluster cluster;
  final Offset position;

  const _ProjectedClusterPin({required this.cluster, required this.position});
}

class _MapViewportCamera {
  final double centerLat;
  final double centerLng;
  final int zoom;
  final GeoBoundsBox bounds;

  const _MapViewportCamera({
    required this.centerLat,
    required this.centerLng,
    required this.zoom,
    required this.bounds,
  });

  factory _MapViewportCamera.fromItems(
    List<_GeotaggedMediaItem> items,
    Size viewportSize,
  ) {
    if (items.isEmpty) {
      const centerLat = 16.0;
      const centerLng = 106.0;
      const zoom = 5;
      return _MapViewportCamera(
        centerLat: centerLat,
        centerLng: centerLng,
        zoom: zoom,
        bounds: MapTileCacheService.viewportBounds(
          centerLat: centerLat,
          centerLng: centerLng,
          zoom: zoom.toDouble(),
          viewportSize: viewportSize,
        ),
      );
    }

    double minLat = items.first.metadata.latitude!;
    double maxLat = minLat;
    double minLng = items.first.metadata.longitude!;
    double maxLng = minLng;

    for (final item in items.skip(1)) {
      final lat = item.metadata.latitude!;
      final lng = item.metadata.longitude!;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lng < minLng) minLng = lng;
      if (lng > maxLng) maxLng = lng;
    }

    final zoom = MapTileCacheService.selectZoomForBounds(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
      viewportSize: viewportSize,
    );

    final nwFrac = MapTileCacheService.latLngToWorldFraction(maxLat, minLng);
    final seFrac = MapTileCacheService.latLngToWorldFraction(minLat, maxLng);
    final midGeo = MapTileCacheService.worldFractionToLatLng(
      (nwFrac.dx + seFrac.dx) * 0.5,
      (nwFrac.dy + seFrac.dy) * 0.5,
    );

    return _MapViewportCamera(
      centerLat: midGeo.lat,
      centerLng: midGeo.lng,
      zoom: zoom,
      bounds: MapTileCacheService.viewportBounds(
        centerLat: midGeo.lat,
        centerLng: midGeo.lng,
        zoom: zoom.toDouble(),
        viewportSize: viewportSize,
      ),
    );
  }
}

/// Subtle chronological track polyline connecting geotagged media pins.
class _ChronologicalTrackPainter extends CustomPainter {
  final List<Offset> points;
  final Color color;
  final bool isDark;
  final double invScale;

  const _ChronologicalTrackPainter({
    required this.points,
    required this.color,
    required this.isDark,
    required this.invScale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final pt in points.skip(1)) {
      path.lineTo(pt.dx, pt.dy);
    }

    final haloPaint = Paint()
      ..color = (isDark ? const Color(0xFF0F172A) : Colors.white)
          .withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0 * invScale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, haloPaint);

    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * invScale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    final dotPaint = Paint()..color = color.withValues(alpha: 0.85);
    for (final pt in points) {
      canvas.drawCircle(pt, 2.6 * invScale, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ChronologicalTrackPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.color != color ||
        oldDelegate.isDark != isDark ||
        oldDelegate.invScale != invScale;
  }
}

/// Neutral topographic coordinate grid fallback with real lat/lng graticule lines,
/// compass North badge, and dynamic distance scale bar.
class _CoordinateGridMapPainter extends CustomPainter {
  final bool isDark;
  final GeoBoundsBox bounds;
  final double bottomSafePad;
  final double rightSafePad;

  const _CoordinateGridMapPainter({
    required this.isDark,
    required this.bounds,
    required this.bottomSafePad,
    this.rightSafePad = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bgPaint = Paint()
      ..color = isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // Subtle sub-grid
    final subGridPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(
        alpha: 0.04,
      )
      ..strokeWidth = 0.6;
    const subDivs = 12;
    for (int i = 1; i < subDivs; i++) {
      final x = w * i / subDivs;
      final y = h * i / subDivs;
      canvas.drawLine(Offset(x, 0), Offset(x, h), subGridPaint);
      canvas.drawLine(Offset(0, y), Offset(w, y), subGridPaint);
    }

    // Primary Lat/Lng graticule + coordinate labels
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF0F172A))
          .withValues(alpha: 0.14)
      ..strokeWidth = 0.85;

    final labelStyle = TextStyle(
      color: (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569))
          .withValues(alpha: 0.85),
      fontSize: 9.0,
      fontFamily: 'monospace',
      fontWeight: FontWeight.w500,
    );

    const latLines = 4;
    for (int i = 1; i <= latLines; i++) {
      final frac = i / (latLines + 1);
      final y = h * frac;
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
      final latVal = bounds.north - frac * bounds.latSpan;
      final tp = TextPainter(
        text: TextSpan(
          text: '${latVal.abs().toStringAsFixed(4)}°${latVal >= 0 ? 'N' : 'S'}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(8, y - tp.height - 2));
      tp.dispose();
    }

    const lngLines = 3;
    for (int i = 1; i <= lngLines; i++) {
      final frac = i / (lngLines + 1);
      final x = w * frac;
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);
      final lngVal = bounds.west + frac * bounds.lngSpan;
      final tp = TextPainter(
        text: TextSpan(
          text: '${lngVal.abs().toStringAsFixed(4)}°${lngVal >= 0 ? 'E' : 'W'}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (x + tp.width + 6 < w) {
        tp.paint(canvas, Offset(x + 4, h - bottomSafePad - tp.height - 6));
      }
      tp.dispose();
    }

    // Dynamic scale bar (top-right, below toolbar)
    final midLatRad = ((bounds.south + bounds.north) * 0.5) * math.pi / 180.0;
    final metersAcrossWidth =
        bounds.lngSpan * 111320.0 * math.cos(midLatRad).abs().clamp(0.1, 1.0);
    final barPx = math.min(72.0, w * 0.22);
    final rawMeters = metersAcrossWidth * (barPx / math.max(1.0, w));
    final scaleText = rawMeters >= 1000
        ? '${(rawMeters / 1000).toStringAsFixed(1)} km'
        : '${math.max(1, rawMeters.round())} m';

    final barRight = w - rightSafePad - 12.0;
    final barLeft = barRight - barPx;
    const barY = 58.0;
    final scalePaint = Paint()
      ..color = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(barLeft, barY), Offset(barRight, barY), scalePaint);
    canvas.drawLine(
      Offset(barLeft, barY - 4),
      Offset(barLeft, barY),
      scalePaint,
    );
    canvas.drawLine(
      Offset(barRight, barY - 4),
      Offset(barRight, barY),
      scalePaint,
    );

    final scaleTp = TextPainter(
      text: TextSpan(text: 'N ↑  •  $scaleText', style: labelStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    scaleTp.paint(canvas, Offset(barRight - scaleTp.width, barY + 3));
    scaleTp.dispose();
  }

  @override
  bool shouldRepaint(covariant _CoordinateGridMapPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.bottomSafePad != bottomSafePad ||
        oldDelegate.rightSafePad != rightSafePad ||
        oldDelegate.bounds.south != bounds.south ||
        oldDelegate.bounds.north != bounds.north ||
        oldDelegate.bounds.west != bounds.west ||
        oldDelegate.bounds.east != bounds.east;
  }
}
