import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fulook/config/app_links.dart';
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
  static const int _maxConcurrentDownloads = 6;
  static const Duration _requestTimeout = Duration(seconds: 6);
  static const Duration _offlineCooldown = Duration(seconds: 25);
  static const Duration _onlineCheckCacheWindow = Duration(seconds: 5);
  static const MethodChannel _networkChannel =
      MethodChannel('com.fulook.fulook/network');
  static const String _userAgent = AppLinks.osmUserAgent;

  final LinkedHashMap<String, Uint8List> _memoryCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Queue<Completer<void>> _downloadWaiters = Queue<Completer<void>>();
  int _activeDownloads = 0;
  DateTime? _networkCooldownUntil;
  DateTime? _lastOnlineCheckAt;
  bool? _lastOnlineCheckResult;

  /// Whether HTTP tile downloads are temporarily paused after a network/timeout
  /// failure or offline detection.
  bool get isInOfflineCooldown {
    final until = _networkCooldownUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// Whether the service recently observed the device to be offline or is in
  /// its post-failure cooldown window.
  bool get isKnownOffline {
    if (isInOfflineCooldown) return true;
    final checkedAt = _lastOnlineCheckAt;
    if (_lastOnlineCheckResult == false && checkedAt != null) {
      return DateTime.now().difference(checkedAt) < _offlineCooldown;
    }
    return false;
  }

  /// Clears the offline circuit-breaker cooldown (e.g. on explicit user refresh).
  void resetOfflineCooldown() {
    _networkCooldownUntil = null;
    _lastOnlineCheckAt = null;
    _lastOnlineCheckResult = null;
  }

  void _triggerOfflineCooldown() {
    _networkCooldownUntil = DateTime.now().add(_offlineCooldown);
  }

  @visibleForTesting
  Directory? debugCacheDirectory;

  @visibleForTesting
  Future<Uint8List?> Function(int z, int x, int y)? debugTileFetcher;

  Directory? _resolvedDir;
  Future<Directory?>? _dirResolveInFlight;
  HttpClient? _httpClient;

  /// Releases in-memory tile bytes when the OS signals memory pressure.
  /// Persisted disk tiles remain intact and reload lazily on demand.
  void trimMemoryCache() {
    _memoryCache.clear();
  }

  /// Clears in-memory cache & overrides (intended for unit/widget tests).
  @visibleForTesting
  void debugResetForTest() {
    _memoryCache.clear();
    _inFlight.clear();
    while (_downloadWaiters.isNotEmpty) {
      final w = _downloadWaiters.removeFirst();
      if (!w.isCompleted) w.complete();
    }
    _activeDownloads = 0;
    _resolvedDir = null;
    _dirResolveInFlight = null;
    _httpClient?.close(force: true);
    _httpClient = null;
    debugCacheDirectory = null;
    debugTileFetcher = null;
    resetOfflineCooldown();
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
    final safeX = nx.isFinite ? nx.clamp(0.0, 1.0) : 0.5;
    final safeY = ny.isFinite ? ny.clamp(0.0, 1.0) : 0.5;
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
    if (!viewportSize.width.isFinite || !viewportSize.height.isFinite) {
      return Offset.zero;
    }
    final safeZoom = zoom.isFinite ? zoom.clamp(0.0, 19.0) : 13.0;
    final worldPx = tileSizePx * math.pow(2.0, safeZoom);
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
    final safeZoom = zoom.isFinite ? zoom.clamp(0.0, 19.0) : 13.0;
    final safeW = viewportSize.width.isFinite ? math.max(1.0, viewportSize.width) : 256.0;
    final safeH = viewportSize.height.isFinite ? math.max(1.0, viewportSize.height) : 256.0;
    final worldPx = tileSizePx * math.pow(2.0, safeZoom);
    final centerFrac = latLngToWorldFraction(centerLat, centerLng);
    final halfW = (safeW * 0.5) / worldPx;
    final halfH = (safeH * 0.5) / worldPx;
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
    if (!viewportSize.width.isFinite ||
        !viewportSize.height.isFinite ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return const [];
    }
    final safeZ = zoom.clamp(0, 19);
    final n = 1 << safeZ;
    final worldPx = tileSizePx * n;
    final centerFrac = latLngToWorldFraction(centerLat, centerLng);

    final originX = viewportSize.width * 0.5 - centerFrac.dx * worldPx;
    final originY = viewportSize.height * 0.5 - centerFrac.dy * worldPx;

    final startTileX = (-originX / tileSizePx).floor() - 1;
    final endTileX = ((viewportSize.width - originX) / tileSizePx).floor() + 1;
    final startTileY =
        ((-originY / tileSizePx).floor() - 1).clamp(0, n - 1);
    final endTileY =
        (((viewportSize.height - originY) / tileSizePx).floor() + 1)
            .clamp(0, n - 1);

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
    if (_resolvedDir != null) return _resolvedDir;
    final pendingDir = _dirResolveInFlight;
    if (pendingDir != null) return pendingDir;
    final future = () async {
      try {
        final support = await getApplicationSupportDirectory();
        final dir =
            Directory('${support.path}${Platform.pathSeparator}map_tiles_v4');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        _resolvedDir = dir;
        return dir;
      } catch (_) {
        return null;
      } finally {
        _dirResolveInFlight = null;
      }
    }();
    _dirResolveInFlight = future;
    return future;
  }

  Future<File?> _tileFile(int z, int x, int y) async {
    final dir = await _resolveCacheDir();
    if (dir == null) return null;
    return File(
      '${dir.path}${Platform.pathSeparator}$z${Platform.pathSeparator}$x${Platform.pathSeparator}$y.png',
    );
  }

  /// Checks native connectivity via `com.fulook.fulook/network` (`isOnline`).
  /// Safely returns `true` when the platform channel is unavailable (e.g. unit tests).
  Future<bool> isOnline() async {
    final now = DateTime.now();
    if (_lastOnlineCheckAt != null &&
        _lastOnlineCheckResult != null &&
        now.difference(_lastOnlineCheckAt!) < _onlineCheckCacheWindow) {
      return _lastOnlineCheckResult!;
    }
    try {
      final result = await _networkChannel
          .invokeMethod<bool>('isOnline')
          .timeout(const Duration(milliseconds: 350));
      final online = result ?? true;
      _lastOnlineCheckAt = DateTime.now();
      _lastOnlineCheckResult = online;
      if (!online) {
        _triggerOfflineCooldown();
      }
      return online;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return true;
    }
  }

  static bool _isValidTileImageBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    // WebP: RIFF....WEBP
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  Future<({Uint8List? bytes, File? diskFile})> _loadDiskTile(
    MapTileCoord coord,
  ) async {
    File? diskFile;
    try {
      diskFile = await _tileFile(coord.z, coord.x, coord.y);
      if (diskFile != null && await diskFile.exists()) {
        final diskBytes = await diskFile.readAsBytes();
        if (diskBytes.length > 64) {
          _putMemoryTile(coord.cacheKey, diskBytes);
          return (bytes: diskBytes, diskFile: diskFile);
        }
      }
    } catch (_) {}
    return (bytes: null, diskFile: diskFile);
  }

  /// Returns cached PNG tile bytes from memory/disk when available (100% offline),
  /// otherwise downloads from OpenStreetMap and persists to disk unless
  /// [cacheOnly] is `true`, the device is offline, or the circuit-breaker
  /// cooldown is active. Returns `null` cleanly on Web, offline uncached tiles,
  /// or errors.
  Future<Uint8List?> getTileBytes(
    int z,
    int x,
    int y, {
    bool cacheOnly = false,
  }) {
    final coord = MapTileCoord(z, x, y);
    final mem = peekMemoryTile(coord.z, coord.x, coord.y);
    if (mem != null) return SynchronousFuture<Uint8List?>(mem);

    if (cacheOnly) {
      return _loadDiskTile(coord).then((res) => res.bytes);
    }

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
    final diskResult = await _loadDiskTile(coord);
    if (diskResult.bytes != null) {
      return diskResult.bytes;
    }
    final diskFile = diskResult.diskFile;

    // 2. Circuit-breaker & connectivity check before any network fetch
    if (isInOfflineCooldown) {
      return null;
    }
    if (!await isOnline()) {
      return null;
    }

    // 3. Network fetch (or injected test fetcher) with bounded concurrency queue
    if (debugTileFetcher == null) {
      while (_activeDownloads >= _maxConcurrentDownloads) {
        if (isInOfflineCooldown) {
          if (_downloadWaiters.isNotEmpty) {
            _downloadWaiters.removeFirst().complete();
          }
          return null;
        }
        final waiter = Completer<void>();
        _downloadWaiters.addLast(waiter);
        await waiter.future;
      }
      if (isInOfflineCooldown) {
        if (_downloadWaiters.isNotEmpty) {
          _downloadWaiters.removeFirst().complete();
        }
        return null;
      }
    }

    _activeDownloads++;
    try {
      Uint8List? fetched;
      if (debugTileFetcher != null) {
        try {
          fetched = await debugTileFetcher!(coord.z, coord.x, coord.y);
        } on TimeoutException {
          _triggerOfflineCooldown();
          return null;
        } on SocketException {
          _triggerOfflineCooldown();
          return null;
        } on HttpException {
          _triggerOfflineCooldown();
          return null;
        }
      } else {
        fetched = await _fetchFromOsm(coord);
      }
      if (fetched == null ||
          fetched.length <= 64 ||
          !_isValidTileImageBytes(fetched)) {
        return null;
      }

      _networkCooldownUntil = null;
      _putMemoryTile(key, fetched);
      if (diskFile != null) {
        try {
          await diskFile.parent.create(recursive: true);
          await diskFile.writeAsBytes(fetched, flush: true);
          _writesSincePrune++;
          if (_writesSincePrune >= 100) {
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
      if (_downloadWaiters.isNotEmpty) {
        _downloadWaiters.removeFirst().complete();
      }
    }
  }

  Future<Uint8List?> _fetchFromOsm(MapTileCoord coord) async {
    final primary = await _fetchTileFromUri(
      Uri.https(
        'tile.openstreetmap.org',
        '/${coord.z}/${coord.x}/${coord.y}.png',
      ),
    );
    if (primary != null &&
        primary.length > 64 &&
        _isValidTileImageBytes(primary)) {
      return primary;
    }
    // Fallback to CartoDB Voyager CDN if OSM rate-limits or blocks User-Agent.
    final fallback = await _fetchTileFromUri(
      Uri.https(
        'basemaps.cartocdn.com',
        '/rastertiles/voyager/${coord.z}/${coord.x}/${coord.y}.png',
      ),
    );
    if (fallback != null &&
        fallback.length > 64 &&
        _isValidTileImageBytes(fallback)) {
      return fallback;
    }
    return null;
  }

  Future<Uint8List?> _fetchTileFromUri(Uri uri) async {
    final client = _httpClient ??= HttpClient()
      ..connectionTimeout = _requestTimeout
      ..idleTimeout = const Duration(seconds: 6);
    HttpClientRequest? req;
    try {
      req = await client.getUrl(uri).timeout(_requestTimeout);
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final resp = await req.close().timeout(_requestTimeout);
      req = null;
      if (resp.statusCode != HttpStatus.ok) {
        await resp
            .drain<void>()
            .timeout(const Duration(seconds: 2), onTimeout: () {});
        if (resp.statusCode >= 500) {
          _triggerOfflineCooldown();
        }
        return null;
      }
      final completer = Completer<Uint8List?>();
      final builder = BytesBuilder(copy: false);
      late final StreamSubscription<List<int>> sub;
      sub = resp.timeout(_requestTimeout).listen(
        (chunk) {
          builder.add(chunk);
          if (builder.length > 512 * 1024) {
            builder.clear();
            if (!completer.isCompleted) completer.complete(null);
            unawaited(
              sub.cancel().timeout(
                    const Duration(seconds: 2),
                    onTimeout: () {},
                  ),
            );
          }
        },
        onError: (Object err, StackTrace st) {
          if (!completer.isCompleted) completer.completeError(err, st);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete(builder.takeBytes());
        },
        cancelOnError: true,
      );
      return await completer.future;
    } on TimeoutException {
      req?.abort();
      _triggerOfflineCooldown();
      return null;
    } on SocketException {
      req?.abort();
      _triggerOfflineCooldown();
      return null;
    } on HandshakeException {
      req?.abort();
      _triggerOfflineCooldown();
      return null;
    } on HttpException {
      req?.abort();
      _triggerOfflineCooldown();
      return null;
    } catch (_) {
      req?.abort();
      return null;
    }
  }

  static const int maxDiskCacheBytes = 50 * 1024 * 1024;
  static const int _pruneTargetBytes = 40 * 1024 * 1024;
  int _writesSincePrune = 0;

  Future<int> getDiskCacheBytes() async {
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
    _resolvedDir = null;
    _writesSincePrune = 0;
    try {
      final root = await _resolveCacheDir();
      if (root != null && await root.exists()) {
        await root.delete(recursive: true);
      }
      _resolvedDir = null;
    } catch (e) {
      debugPrint('MapTileCacheService.clearCache error: $e');
    }
  }

  Future<void> pruneDiskCacheIfNeeded({
    int maxBytes = maxDiskCacheBytes,
  }) async {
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

  bool _isPrefetching = false;
  double? _lastPrefetchLat;
  double? _lastPrefetchLng;
  DateTime? _lastPrefetchAt;

  /// Proactively downloads surrounding offline map tiles (zoom 15, 16, 17, 3x3
  /// grid around [lat], [lng]) whenever the device is online, so mini-map and
  /// gallery map keep working seamlessly if the user enters a no-signal zone.
  Future<void> prefetchAreaTiles({
    required double lat,
    required double lng,
  }) async {
    if (_isPrefetching) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;

    final now = DateTime.now();
    if (_lastPrefetchAt != null &&
        _lastPrefetchLat != null &&
        _lastPrefetchLng != null) {
      final elapsed = now.difference(_lastPrefetchAt!);
      final dLat = (lat - _lastPrefetchLat!).abs();
      final dLng = (lng - _lastPrefetchLng!).abs();
      // ~250m threshold (~0.0023 deg) or 3 minutes cooldown
      if (elapsed < const Duration(minutes: 3) &&
          dLat < 0.0023 &&
          dLng < 0.0023) {
        return;
      }
    }

    _isPrefetching = true;
    try {
      final online = await isOnline();
      if (!online) return;

      _lastPrefetchAt = now;
      _lastPrefetchLat = lat;
      _lastPrefetchLng = lng;

      final coords = <MapTileCoord>[];
      for (final z in const [17, 16, 15]) {
        final center = latLngToTile(lat, lng, z);
        final n = 1 << z;
        for (int dy = -1; dy <= 1; dy++) {
          for (int dx = -1; dx <= 1; dx++) {
            final tx = ((center.x + dx) % n + n) % n;
            final ty = (center.y + dy).clamp(0, n - 1);
            coords.add(MapTileCoord(z, tx, ty));
          }
        }
      }

      // Fetch 2 tiles at a time so network & disk stay responsive
      for (int i = 0; i < coords.length; i += 2) {
        if (!await isOnline()) break;
        final batch = coords.sublist(i, math.min(i + 2, coords.length));
        await Future.wait(
          batch.map((c) => getTileBytes(c.z, c.x, c.y, cacheOnly: false)),
        );
      }
      await pruneDiskCacheIfNeeded();
    } catch (_) {
    } finally {
      _isPrefetching = false;
    }
  }
}
