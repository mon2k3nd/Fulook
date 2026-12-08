import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Immutable slippy-map tile identifier `{z}/{x}/{y}`.
@immutable
class MapTileCoord {
  final int z;
  final int x;
  final int y;

  const MapTileCoord(this.z, this.x, this.y);

  String get cacheKey => '$z/$x/$y';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MapTileCoord && z == other.z && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(z, x, y);

  @override
  String toString() => 'MapTileCoord($z, $x, $y)';
}

/// Geographic bounding box for a map tile or viewport.
@immutable
class GeoBoundsBox {
  final double north;
  final double south;
  final double west;
  final double east;

  const GeoBoundsBox({
    required this.north,
    required this.south,
    required this.west,
    required this.east,
  });

  double get latSpan => math.max(0.0001, north - south);
  double get lngSpan => math.max(0.0001, east - west);
}

/// Pure-Dart OpenStreetMap tile fetcher + persistent offline disk & LRU memory
/// cache (`map_tiles/{z}/{x}/{y}.png`). Zero external dependencies.
class MapTileCacheService {
  MapTileCacheService._();
  static final MapTileCacheService instance = MapTileCacheService._();

  static const double tileSizePx = 256.0;
  static const double _maxMercatorLat = 85.05112878;
  static const int _maxMemoryTiles = 140;
  static const int _maxConcurrentDownloads = 4;
  static const Duration _requestTimeout = Duration(seconds: 4);
  static const String _userAgent = 'FulookFieldCamera/1.0';

  final LinkedHashMap<String, Uint8List> _memoryCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight = {};
  int _activeDownloads = 0;

  @visibleForTesting
  Directory? debugCacheDirectory;

  @visibleForTesting
  Future<Uint8List?> Function(int z, int x, int y)? debugTileFetcher;

  Directory? _resolvedDir;
  HttpClient? _httpClient;

  /// Clears in-memory cache & overrides (intended for unit/widget tests).
  @visibleForTesting
  void debugResetForTest() {
    _memoryCache.clear();
    _inFlight.clear();
    _resolvedDir = null;
    debugCacheDirectory = null;
    debugTileFetcher = null;
  }

  /// Clamps latitude to standard Web Mercator bounds `[-85.05112878, 85.05112878]`.
  static double clampLatitude(double lat) {
    if (!lat.isFinite) return 0.0;
    return lat.clamp(-_maxMercatorLat, _maxMercatorLat).toDouble();
  }

  /// Wraps longitude cleanly into `[-180.0, 180.0]`.
  static double normalizeLongitude(double lng) {
    if (!lng.isFinite) return 0.0;
    double wrapped = ((lng + 180.0) % 360.0 + 360.0) % 360.0 - 180.0;
    if (wrapped == -180.0 && lng > 0) wrapped = 180.0;
    return wrapped;
  }

  /// Normalized `[0..1] x [0..1]` Web Mercator world coordinates.
  static Offset latLngToWorldFraction(double lat, double lng) {
    final safeLat = clampLatitude(lat);
    final safeLng = normalizeLongitude(lng);
    final latRad = safeLat * math.pi / 180.0;
    final nx = ((safeLng + 180.0) / 360.0).clamp(0.0, 1.0);
    final mercY = math.log(math.tan(latRad) + (1.0 / math.cos(latRad)));
    final ny = ((1.0 - (mercY / math.pi)) * 0.5).clamp(0.0, 1.0);
    return Offset(nx, ny);
  }

  /// Inverse Web Mercator mapping from normalized `[0..1]` world fraction to `(lat, lng)`.
  static ({double lat, double lng}) worldFractionToLatLng(double nx, double ny) {
    final safeX = nx.clamp(0.0, 1.0);
    final safeY = ny.clamp(0.0, 1.0);
    final lng = safeX * 360.0 - 180.0;
    final n = math.pi - 2.0 * math.pi * safeY;
    final lat = 180.0 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
    return (lat: clampLatitude(lat), lng: lng);
  }

  /// Converts WGS-84 `(lat, lng)` at integer [zoom] to slippy-map tile `{z, x, y}`.
  static MapTileCoord latLngToTile(double lat, double lng, int zoom) {
    final safeZ = zoom.clamp(0, 19);
    final n = 1 << safeZ;
    final frac = latLngToWorldFraction(lat, lng);
    final tx = (frac.dx * n).floor().clamp(0, n - 1);
    final ty = (frac.dy * n).floor().clamp(0, n - 1);
    return MapTileCoord(safeZ, tx, ty);
  }

  /// Geographic bounds `{north, south, west, east}` covered by tile `(z, x, y)`.
  static GeoBoundsBox tileBounds(int z, int x, int y) {
    final safeZ = z.clamp(0, 19);
    final n = (1 << safeZ).toDouble();
    final west = (x / n) * 360.0 - 180.0;
    final east = ((x + 1) / n) * 360.0 - 180.0;
    final north = worldFractionToLatLng(0.0, y / n).lat;
    final south = worldFractionToLatLng(0.0, (y + 1) / n).lat;
    return GeoBoundsBox(north: north, south: south, west: west, east: east);
  }

  /// Picks the highest integer zoom level in `[minZoom, maxZoom]` fitting the
  /// geographic span comfortably inside [viewportSize].
  static int selectZoomForBounds({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    required Size viewportSize,
    int minZoom = 3,
    int maxZoom = 16,
  }) {
    final spanLat = (maxLat - minLat).abs();
    final spanLng = (maxLng - minLng).abs();
    if (spanLat < 0.0005 && spanLng < 0.0005) {
      return 15.clamp(minZoom, maxZoom);
    }

    final topLeft = latLngToWorldFraction(maxLat, minLng);
    final bottomRight = latLngToWorldFraction(minLat, maxLng);
    final fracW = math.max(1e-6, (bottomRight.dx - topLeft.dx).abs());
    final fracH = math.max(1e-6, (bottomRight.dy - topLeft.dy).abs());

    final usableW = math.max(64.0, viewportSize.width * 0.68);
    final usableH = math.max(64.0, viewportSize.height * 0.58);

    for (int z = maxZoom; z >= minZoom; z--) {
      final worldPx = tileSizePx * (1 << z);
      if (fracW * worldPx <= usableW && fracH * worldPx <= usableH) {
        return z;
      }
    }
    return minZoom;
  }

  /// Projects `(lat, lng)` into pixel space of [viewportSize] centered at
  /// `(centerLat, centerLng)` at [zoom].
  static Offset projectLatLngToViewport(
    double lat,
    double lng, {
    required double centerLat,
    required double centerLng,
    required double zoom,
    required Size viewportSize,
  }) {
    final worldPx = tileSizePx * math.pow(2.0, zoom);
    final centerFrac = latLngToWorldFraction(centerLat, centerLng);
    final ptFrac = latLngToWorldFraction(lat, lng);
    return Offset(
      viewportSize.width * 0.5 + (ptFrac.dx - centerFrac.dx) * worldPx,
      viewportSize.height * 0.5 + (ptFrac.dy - centerFrac.dy) * worldPx,
    );
  }

  /// Geographic bounds visible in [viewportSize] centered at `(centerLat, centerLng)`
  /// at [zoom].
  static GeoBoundsBox viewportBounds({
    required double centerLat,
    required double centerLng,
    required double zoom,
    required Size viewportSize,
  }) {
    final worldPx = tileSizePx * math.pow(2.0, zoom);
    final centerFrac = latLngToWorldFraction(centerLat, centerLng);
    final halfW = (viewportSize.width * 0.5) / worldPx;
    final halfH = (viewportSize.height * 0.5) / worldPx;
    final nw = worldFractionToLatLng(centerFrac.dx - halfW, centerFrac.dy - halfH);
    final se = worldFractionToLatLng(centerFrac.dx + halfW, centerFrac.dy + halfH);
    return GeoBoundsBox(
      north: nw.lat,
      south: se.lat,
      west: nw.lng,
      east: se.lng,
    );
  }

  /// Computes every slippy-map tile intersecting [viewportSize] with its exact
  /// pixel [Rect].
  static List<({MapTileCoord coord, Rect rect})> visibleTilesForViewport({
    required double centerLat,
    required double centerLng,
    required int zoom,
    required Size viewportSize,
  }) {
    final safeZ = zoom.clamp(0, 19);
    final n = 1 << safeZ;
    final worldPx = tileSizePx * n;
    final centerFrac = latLngToWorldFraction(centerLat, centerLng);

    final originX = viewportSize.width * 0.5 - centerFrac.dx * worldPx;
    final originY = viewportSize.height * 0.5 - centerFrac.dy * worldPx;

    final startTileX = (-originX / tileSizePx).floor();
    final endTileX = ((viewportSize.width - originX) / tileSizePx).floor();
    final startTileY =
        ((-originY / tileSizePx).floor()).clamp(0, n - 1);
    final endTileY =
        (((viewportSize.height - originY) / tileSizePx).floor()).clamp(0, n - 1);

    final result = <({MapTileCoord coord, Rect rect})>[];
    for (int ty = startTileY; ty <= endTileY; ty++) {
      for (int tx = startTileX; tx <= endTileX; tx++) {
        final wrappedX = ((tx % n) + n) % n;
        final left = originX + tx * tileSizePx;
        final top = originY + ty * tileSizePx;
        result.add((
          coord: MapTileCoord(safeZ, wrappedX, ty),
          rect: Rect.fromLTWH(left, top, tileSizePx, tileSizePx),
        ));
      }
    }
    return result;
  }

  /// Synchronous lookup of an already-decoded tile in memory cache.
  Uint8List? peekMemoryTile(int z, int x, int y) {
    final key = '$z/$x/$y';
    final existing = _memoryCache.remove(key);
    if (existing != null) {
      _memoryCache[key] = existing;
    }
    return existing;
  }

  void _putMemoryTile(String key, Uint8List bytes) {
    _memoryCache.remove(key);
    _memoryCache[key] = bytes;
    while (_memoryCache.length > _maxMemoryTiles) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  Future<Directory?> _resolveCacheDir() async {
    if (debugCacheDirectory != null) {
      if (!await debugCacheDirectory!.exists()) {
        await debugCacheDirectory!.create(recursive: true);
      }
      return debugCacheDirectory;
    }
    if (kIsWeb) return null;
    if (_resolvedDir != null) return _resolvedDir;
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}${Platform.pathSeparator}map_tiles');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _resolvedDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<File?> _tileFile(int z, int x, int y) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return null;
    return File(
      '${dir.path}${Platform.pathSeparator}$z${Platform.pathSeparator}$x${Platform.pathSeparator}$y.png',
    );
  }

  /// Returns cached PNG tile bytes from memory/disk when available (100% offline),
  /// otherwise downloads from OpenStreetMap and persists to disk. Returns `null`
  /// cleanly on Web, offline uncached tiles, or errors.
  Future<Uint8List?> getTileBytes(int z, int x, int y) {
    final coord = MapTileCoord(z, x, y);
    final mem = peekMemoryTile(coord.z, coord.x, coord.y);
    if (mem != null) return SynchronousFuture<Uint8List?>(mem);

    final key = coord.cacheKey;
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _loadOrFetchTile(coord).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _loadOrFetchTile(MapTileCoord coord) async {
    final key = coord.cacheKey;

    // 1. Persistent disk cache (works 100% offline!)
    File? diskFile;
    if (!kIsWeb) {
      try {
        diskFile = await _tileFile(coord.z, coord.x, coord.y);
        if (diskFile != null && await diskFile.exists()) {
          final diskBytes = await diskFile.readAsBytes();
          if (diskBytes.length > 64) {
            _putMemoryTile(key, diskBytes);
            return diskBytes;
          }
        }
      } catch (_) {}
    }

    // 2. Network fetch (or injected test fetcher) with bounded concurrency
    if (_activeDownloads >= _maxConcurrentDownloads && debugTileFetcher == null) {
      return null;
    }

    _activeDownloads++;
    try {
      Uint8List? fetched;
      if (debugTileFetcher != null) {
        fetched = await debugTileFetcher!(coord.z, coord.x, coord.y);
      } else if (!kIsWeb) {
        fetched = await _fetchFromOsm(coord);
      }
      if (fetched == null || fetched.length <= 64) {
        return null;
      }

      _putMemoryTile(key, fetched);
      if (diskFile != null) {
        try {
          await diskFile.parent.create(recursive: true);
          await diskFile.writeAsBytes(fetched, flush: true);
          _writesSincePrune++;
          if (_writesSincePrune >= 20) {
            _writesSincePrune = 0;
            unawaited(pruneDiskCacheIfNeeded());
          }
        } catch (_) {}
      }
      return fetched;
    } catch (_) {
      return null;
    } finally {
      _activeDownloads = math.max(0, _activeDownloads - 1);
    }
  }

  Future<Uint8List?> _fetchFromOsm(MapTileCoord coord) async {
    final client = _httpClient ??= HttpClient()
      ..connectionTimeout = _requestTimeout
      ..idleTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.https(
        'tile.openstreetmap.org',
        '/${coord.z}/${coord.x}/${coord.y}.png',
      );
      final req = await client.getUrl(uri).timeout(_requestTimeout);
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final resp = await req.close().timeout(_requestTimeout);
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(_requestTimeout)) {
        builder.add(chunk);
        if (builder.length > 512 * 1024) {
          return null;
        }
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    }
  }

  static const int maxDiskCacheBytes = 50 * 1024 * 1024;
  static const int _pruneTargetBytes = 40 * 1024 * 1024;
  int _writesSincePrune = 0;

  Future<int> getDiskCacheBytes() async {
    if (kIsWeb) return 0;
    try {
      final root = await _resolveCacheDir();
      if (root == null || !await root.exists()) return 0;
      int total = 0;
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clearCache() async {
    _memoryCache.clear();
    if (kIsWeb) return;
    try {
      final root = await _resolveCacheDir();
      if (root != null && await root.exists()) {
        await root.delete(recursive: true);
      }
    } catch (_) {}
  }

  Future<void> pruneDiskCacheIfNeeded({
    int maxBytes = maxDiskCacheBytes,
  }) async {
    if (kIsWeb) return;
    try {
      final root = await _resolveCacheDir();
      if (root == null || !await root.exists()) return;
      final entries = <(File file, int size, DateTime modified)>[];
      int total = 0;
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            final stat = await entity.stat();
            total += stat.size;
            entries.add((entity, stat.size, stat.modified));
          } catch (_) {}
        }
      }
      if (total <= maxBytes) return;
      entries.sort((a, b) => a.$3.compareTo(b.$3));
      final target = math.min(_pruneTargetBytes, (maxBytes * 0.8).round());
      for (final e in entries) {
        if (total <= target) break;
        try {
          await e.$1.delete();
          total -= e.$2;
        } catch (_) {}
      }
    } catch (_) {}
  }
}
