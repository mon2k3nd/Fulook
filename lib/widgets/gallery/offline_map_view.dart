import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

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
  final TransformationController _mapTransformController =
      TransformationController();
  final Set<String> _attemptedTileKeys = {};

  String? _selectedMapPinPath;
  int _selectedClusterIndex = 0;
  bool _isRefreshingMap = false;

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
        cache.getTileBytes(tile.coord.z, tile.coord.x, tile.coord.y).then((
          bytes,
        ) {
          if (bytes != null && mounted) {
            setState(() {});
          }
        }),
      );
    }
  }

  Future<void> _refreshMapGps() async {
    if (_isRefreshingMap) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isRefreshingMap = true;
      _attemptedTileKeys.clear();
    });
    try {
      await widget.onRefresh();
      if (mounted) {
        _mapTransformController.value = Matrix4.identity();
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isRefreshingMap = false);
    }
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

        final visibleTiles = MapTileCacheService.visibleTilesForViewport(
          centerLat: camera.centerLat,
          centerLng: camera.centerLng,
          zoom: camera.zoom,
          viewportSize: viewportSize,
        );
        _ensureTilesScheduled(visibleTiles);

        final cache = MapTileCacheService.instance;
        final cachedTiles = <({MapTileCoord coord, Rect rect, Uint8List bytes})>[];
        for (final t in visibleTiles) {
          final bytes = cache.peekMemoryTile(t.coord.z, t.coord.x, t.coord.y);
          if (bytes != null) {
            cachedTiles.add((coord: t.coord, rect: t.rect, bytes: bytes));
          }
        }
        final hasCachedTiles = cachedTiles.isNotEmpty;

        return Stack(
          fit: StackFit.expand,
          children: [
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
                minScale: 1.0,
                maxScale: 4.5,
                boundaryMargin: const EdgeInsets.all(32),
                child: SizedBox(
                  width: mapWidth,
                  height: mapHeight,
                  child: ValueListenableBuilder<Matrix4>(
                    valueListenable: _mapTransformController,
                    builder: (context, matrix, _) {
                      final zoomScale = matrix.getMaxScaleOnAxis().clamp(
                        1.0,
                        4.5,
                      );
                      final pinInvScale = 1.0 / zoomScale;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CoordinateGridMapPainter(
                                isDark: c.isDark,
                                bounds: camera.bounds,
                                zoomScale: zoomScale,
                              ),
                            ),
                          ),
                          if (hasCachedTiles)
                            Positioned.fill(
                              child: ClipRect(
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
                                    clipBehavior: Clip.hardEdge,
                                    children: [
                                      for (final tile in cachedTiles)
                                        Positioned.fromRect(
                                          rect: tile.rect,
                                          child: Image.memory(
                                            tile.bytes,
                                            key: ValueKey(
                                              'osm_tile_${tile.coord.cacheKey}',
                                            ),
                                            fit: BoxFit.fill,
                                            gaplessPlayback: true,
                                            errorBuilder: (_, _, _) =>
                                                const SizedBox.shrink(),
                                          ),
                                        ),
                                    ],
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

            // Top-left point count pill
            Positioned(
              top: 12,
              left: padding.left + 12,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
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
                child: Text(
                  '${geotagged.length} điểm GPS',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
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
                      tooltip: 'Thu gọn toàn bộ điểm',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _mapTransformController.value = Matrix4.identity();
                      },
                    ),
                    Container(width: 1, height: 16, color: c.hairline),
                    _mapActionIconBtn(
                      c: c,
                      icon: Icons.my_location_rounded,
                      tooltip: 'Làm mới GPS',
                      isLoading: _isRefreshingMap,
                      onTap: _refreshMapGps,
                    ),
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
                    key: const ValueKey('offline_map_osm_attribution'),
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
                            'Chưa có điểm GPS trên bản đồ',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Ảnh và video có tọa độ sẽ hiển thị tại đây.',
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
    required FulookColors c,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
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
    final padLeft = math.min(32.0, canvasSize.width * 0.10);
    final padRight = math.min(32.0, canvasSize.width * 0.10);
    final padTop = math.min(54.0, canvasSize.height * 0.16);
    final padBottom = math.min(82.0, canvasSize.height * 0.24);

    final minClampX = padLeft;
    final maxClampX = math.max(minClampX, canvasSize.width - padRight);
    final minClampY = padTop;
    final maxClampY = math.max(minClampY, canvasSize.height - padBottom);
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

      final basePx = projectedPt.dx.clamp(minClampX, maxClampX);
      final basePy = projectedPt.dy.clamp(minClampY, maxClampY);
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
          px = (basePx + math.cos(angle) * radius).clamp(minClampX, maxClampX);
          py = (basePy + math.sin(angle) * radius).clamp(minClampY, maxClampY);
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
    final baseLabel = widget.locationLabelBuilder(
      item.metadata,
      item.metadata.timestamp,
    );
    final label = count > 1 ? '$baseLabel ($count)' : baseLabel;
    final pinHalo = isSelected ? 34.0 : 28.0;
    const double anchorW = 122.0;
    const double anchorH = 62.0;
    const double dotCenterY = 44.0;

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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedMapPinPath = item.file.path;
                  _selectedClusterIndex = 0;
                });
              },
              child: Container(
                constraints: const BoxConstraints(maxWidth: 120),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: isSelected ? c.skyDeep : c.bgCard,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.10),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? c.onAccent : c.ink,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 3),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedMapPinPath = item.file.path;
                  _selectedClusterIndex = 0;
                });
              },
              child: SizedBox(
                width: 36,
                height: 34,
                child: Center(
                  child: Container(
                    width: pinHalo,
                    height: pinHalo,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.sky.withValues(alpha: isSelected ? 0.32 : 0.22),
                    ),
                    child: Center(
                      child: count > 1
                          ? Container(
                              constraints: const BoxConstraints(
                                minWidth: 20,
                                minHeight: 20,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: c.skyDeep,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                              child: Center(
                                widthFactor: 1,
                                heightFactor: 1,
                                child: Text(
                                  '$count',
                                  style: TextStyle(
                                    color: c.onAccent,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                          : Container(
                              width: isSelected ? 16 : 13,
                              height: isSelected ? 16 : 13,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c.skyDeep,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.2,
                                ),
                              ),
                            ),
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
                      'Nhóm ${cluster.items.length} mục',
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
                tooltip: 'Mở bằng ứng dụng bản đồ',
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
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Không mở được ứng dụng bản đồ trên thiết bị này',
                          ),
                          duration: Duration(seconds: 2),
                        ),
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
                child: const Text(
                  'Xem',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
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

/// Neutral topographic coordinate grid fallback with real lat/lng graticule lines,
/// compass North badge, and dynamic distance scale bar.
class _CoordinateGridMapPainter extends CustomPainter {
  final bool isDark;
  final GeoBoundsBox bounds;
  final double zoomScale;

  const _CoordinateGridMapPainter({
    required this.isDark,
    required this.bounds,
    required this.zoomScale,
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
        tp.paint(canvas, Offset(x + 4, h - tp.height - 6));
      }
      tp.dispose();
    }

    // Dynamic scale bar (top-right)
    final midLatRad = ((bounds.south + bounds.north) * 0.5) * math.pi / 180.0;
    final metersAcrossWidth =
        bounds.lngSpan * 111320.0 * math.cos(midLatRad).abs().clamp(0.1, 1.0);
    final barPx = math.min(72.0, w * 0.22);
    final rawMeters =
        (metersAcrossWidth / zoomScale) * (barPx / math.max(1.0, w));
    final scaleText = rawMeters >= 1000
        ? '${(rawMeters / 1000).toStringAsFixed(1)} km'
        : '${math.max(1, rawMeters.round())} m';

    final barRight = w - 12.0;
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
        oldDelegate.zoomScale != zoomScale ||
        oldDelegate.bounds.south != bounds.south ||
        oldDelegate.bounds.north != bounds.north ||
        oldDelegate.bounds.west != bounds.west ||
        oldDelegate.bounds.east != bounds.east;
  }
}
