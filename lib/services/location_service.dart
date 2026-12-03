import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum GpsStatus {
  searching,
  locked,
  disabled,
  denied,
}

/// Hardware GPS positioning, native magnetometer compass, EGM96 MSL altitude
/// correction, and offline-capable reverse geocoding service.
class LocationService {
  static final LocationService instance = LocationService._();
  LocationService._() {
    _init();
  }

  /// Factory constructor returning the singleton instance.
  factory LocationService() => instance;

  static const EventChannel _compassChannel =
      EventChannel('com.fulook.fulook/compass');

  static const String _keyCachedLat = 'fulook_cached_lat';
  static const String _keyCachedLng = 'fulook_cached_lng';
  static const String _keyCachedAlt = 'fulook_cached_alt';
  static const String _keyCachedAcc = 'fulook_cached_acc';
  static const String _keyCachedTs = 'fulook_cached_ts';
  static const String _keyCachedAddrLat = 'fulook_cached_addr_lat';
  static const String _keyCachedAddrLng = 'fulook_cached_addr_lng';
  static const String _keyCachedAddress = 'fulook_cached_address';

  /// Approximate global EGM96 geoid undulation N (meters above WGS84 ellipsoid)
  /// sampled every 15° in latitude (+90° down to -90°, 13 rows) and every 15°
  /// in longitude (-180° up to +165°, 24 columns).
  /// Orthometric MSL elevation is computed as: H_msl = h_wgs84 - N(lat, lon).
  static const List<List<int>> _egm96Grid15 = [
    // +90° N
    [14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14],
    // +75° N
    [3, 1, -2, -5, -8, -10, -7, 4, 21, 36, 46, 52, 50, 40, 29, 21, 14, 7, 1, -1, 0, 2, 4, 4],
    // +60° N
    [-1, 6, 12, 6, -12, -30, -42, -39, -15, 22, 52, 63, 47, 29, 17, 11, 1, -11, -20, -25, -21, -8, 6, 4],
    // +45° N
    [-14, -14, -17, -23, -18, -16, -32, -34, -27, 12, 46, 53, 48, 43, 31, 14, -12, -32, -37, -40, -10, 21, 18, 2],
    // +30° N
    [-11, -16, -24, -36, -38, -22, -26, -38, -42, -16, 26, 42, 34, 28, 17, -4, -32, -45, -38, -41, 10, 35, 24, 3],
    // +15° N
    [7, 2, -6, -23, -34, -27, -7, -26, -35, -35, -5, 23, 28, 25, 11, -22, -55, -78, -63, -22, 38, 42, 27, 15],
    // 0° (Equator)
    [21, 13, 1, -11, -20, -14, 10, 26, -15, -24, -1, 17, 17, 9, -6, -36, -68, -104, -64, 10, 56, 73, 62, 39],
    // -15° S
    [25, 11, 2, -6, -15, -13, 5, 36, 17, -14, -14, 1, 18, 29, 25, -4, -33, -53, -39, 13, 47, 63, 61, 47],
    // -30° S
    [17, 2, -9, -15, -19, -14, 2, 29, 17, -6, -9, 1, 17, 30, 34, 14, -4, -14, -22, -11, 5, 21, 35, 34],
    // -45° S
    [5, -8, -16, -21, -22, -16, -3, 14, 16, 10, 12, 19, 27, 36, 42, 41, 27, 10, -8, -18, -14, -3, 9, 14],
    // -60° S
    [-22, -29, -31, -30, -24, -13, 2, 16, 22, 23, 21, 20, 22, 26, 30, 28, 19, 4, -13, -27, -33, -32, -27, -23],
    // -75° S
    [-45, -47, -45, -39, -31, -20, -9, 0, 6, 9, 10, 11, 12, 13, 13, 10, 4, -5, -15, -24, -31, -37, -41, -43],
    // -90° S
    [-30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30],
  ];

  Position? _currentPosition;
  String? _currentAddress;
  double? _currentAddressLat;
  double? _currentAddressLng;
  double? _compassHeading;
  GpsStatus _gpsStatus = GpsStatus.searching;
  bool _isUsingCachedLocation = false;

  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<dynamic>? _compassSubscription;
  bool _compassUnavailable = false;
  Future<bool>? _permissionCheckInFlight;

  // Throttling & lock states for reverse geocoding & cache writes
  bool _isResolvingAddress = false;
  DateTime? _lastResolvedTime;
  double? _lastResolvedLat;
  double? _lastResolvedLng;
  DateTime? _lastPositionCacheTime;
  double? _lastCachedPosLat;
  double? _lastCachedPosLng;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();
  final _addressController = StreamController<String?>.broadcast();
  late final StreamController<double?> _headingController =
      StreamController<double?>.broadcast(onListen: _ensureCompassStarted);

  Position? get currentPosition => _currentPosition;
  String? get currentAddress => _currentAddress;
  double? get compassHeading => _compassHeading;
  GpsStatus get gpsStatus => _gpsStatus;

  /// True when the current [currentPosition] came from offline cache or a stale
  /// last-known fix rather than a fresh live GPS lock.
  bool get isUsingCachedLocation => _isUsingCachedLocation;

  /// True only when a fresh live GPS fix is locked within 100m accuracy.
  bool get isGpsLocked =>
      !_isUsingCachedLocation &&
      _gpsStatus == GpsStatus.locked &&
      _currentPosition != null &&
      (_currentPosition!.accuracy > 0 && _currentPosition!.accuracy <= 100);

  Stream<GpsStatus> get statusStream => _statusController.stream;
  Stream<Position> get positionStream => _positionController.stream;
  Stream<String?> get addressStream => _addressController.stream;
  Stream<double?> get headingStream => _headingController.stream;

  void _init() {
    _loadOfflineCacheOnStartup();
    _ensureCompassStarted();
    checkAndRequestPermission();
  }

  /// Lazily and safely subscribe to native Android compass EventChannel.
  /// Silently no-ops on Web, desktop, and `flutter test` environments.
  void _ensureCompassStarted() {
    if (kIsWeb || _compassSubscription != null || _compassUnavailable) return;
    try {
      _compassSubscription = _compassChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is num) {
            final raw = event.toDouble();
            if (raw.isFinite) {
              final normalized = ((raw % 360.0) + 360.0) % 360.0;
              _compassHeading = normalized;
              if (!_headingController.isClosed) {
                _headingController.add(normalized);
              }
            }
          }
        },
        onError: (Object error) {
          // Expected on non-Android platforms or unit tests without native plugin
          debugPrint('LocationService compass channel unavailable: $error');
          _compassSubscription = null;
          _compassUnavailable = true;
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('LocationService compass subscribe skipped: $e');
      _compassSubscription = null;
      _compassUnavailable = true;
    }
  }

  /// Explicitly start or restart the native compass stream (e.g. on app resume).
  void startCompass({bool force = false}) {
    if (force) {
      _compassUnavailable = false;
    }
    _ensureCompassStarted();
  }

  /// Stop the native compass stream to conserve sensor power if needed.
  void stopCompass() {
    _compassSubscription?.cancel();
    _compassSubscription = null;
  }

  /// Allows unit tests to inject a deterministic compass heading without
  /// requiring a native Android magnetometer.
  @visibleForTesting
  void debugSetCompassHeading(double? heading) {
    if (heading == null || !heading.isFinite || heading < 0) {
      _compassHeading = null;
    } else {
      _compassHeading = ((heading % 360.0) + 360.0) % 360.0;
    }
    if (!_headingController.isClosed) {
      _headingController.add(_compassHeading);
    }
  }

  /// Returns the best valid compass heading in degrees (`0.0 .. < 360.0`),
  /// or `null` if no trustworthy direction is available.
  ///
  /// Uses real hardware magnetometer [_compassHeading] first; otherwise falls
  /// back to GPS course-over-ground (`pos.heading`) ONLY while genuinely moving
  /// (`pos.speed > 1.0` m/s and `pos.headingAccuracy > 0`) so stationary indoor
  /// GPS `heading == 0.0` is never misrepresented as fake `0° N (Bắc)`.
  double? effectiveHeading([Position? pos]) {
    if (_compassHeading != null &&
        _compassHeading!.isFinite &&
        _compassHeading! >= 0) {
      return ((_compassHeading! % 360.0) + 360.0) % 360.0;
    }

    final effectivePos = pos ?? _currentPosition;
    if (effectivePos != null &&
        effectivePos.heading.isFinite &&
        effectivePos.heading >= 0 &&
        effectivePos.speed.isFinite &&
        effectivePos.speed > 1.0 &&
        effectivePos.headingAccuracy.isFinite &&
        effectivePos.headingAccuracy > 0) {
      return ((effectivePos.heading % 360.0) + 360.0) % 360.0;
    }
    return null;
  }

  /// Load last cached position/address from SharedPreferences at startup so the
  /// user has immediate offline context without falsely reporting a live GPS lock.
  Future<void> _loadOfflineCacheOnStartup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble(_keyCachedLat);
      final lng = prefs.getDouble(_keyCachedLng);
      final addrLat = prefs.getDouble(_keyCachedAddrLat);
      final addrLng = prefs.getDouble(_keyCachedAddrLng);
      final addr = prefs.getString(_keyCachedAddress);

      if (_currentPosition == null && lat != null && lng != null) {
        final alt = prefs.getDouble(_keyCachedAlt) ?? 0.0;
        final acc = prefs.getDouble(_keyCachedAcc) ?? 0.0;
        final tsMillis = prefs.getInt(_keyCachedTs);
        final ts = tsMillis != null
            ? DateTime.fromMillisecondsSinceEpoch(tsMillis)
            : DateTime.fromMillisecondsSinceEpoch(0);

        final cachedPos = Position(
          latitude: lat,
          longitude: lng,
          timestamp: ts,
          accuracy: acc,
          altitude: alt,
          altitudeAccuracy: 0.0,
          heading: -1.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );

        if (_currentPosition == null) {
          _currentPosition = cachedPos;
          _isUsingCachedLocation = true;
          if (!_positionController.isClosed) {
            _positionController.add(cachedPos);
          }
        }
      }

      if (_currentAddress == null &&
          addr != null &&
          addr.trim().isNotEmpty &&
          addrLat != null &&
          addrLng != null) {
        final refPos = _currentPosition;
        final isNearRef = refPos == null ||
            Geolocator.distanceBetween(
                  refPos.latitude,
                  refPos.longitude,
                  addrLat,
                  addrLng,
                ) <
                1500;
        if (isNearRef) {
          _currentAddress = addr;
          _currentAddressLat = addrLat;
          _currentAddressLng = addrLng;
          if (!_addressController.isClosed) {
            _addressController.add(addr);
          }
        }
      }
    } catch (_) {}
  }

  /// Check permission and service availability, then start streaming if granted.
  /// Concurrent calls share the same in-flight future to prevent duplicate prompts.
  Future<bool> checkAndRequestPermission() {
    if (_permissionCheckInFlight != null) {
      return _permissionCheckInFlight!;
    }
    final future = _checkAndRequestPermissionImpl();
    _permissionCheckInFlight = future;
    future.whenComplete(() {
      if (identical(_permissionCheckInFlight, future)) {
        _permissionCheckInFlight = null;
      }
    });
    return future;
  }

  Future<bool> _checkAndRequestPermissionImpl() async {
    try {
      _ensureCompassStarted();

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _updateStatus(GpsStatus.disabled);
        return false;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        _updateStatus(GpsStatus.searching);
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          _updateStatus(GpsStatus.denied);
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
        return false;
      }

      _startPositionStream();
      return true;
    } catch (e) {
      debugPrint('LocationService checkAndRequestPermission error: $e');
      _updateStatus(GpsStatus.denied);
      return false;
    }
  }

  void _applyPosition(Position position, {required bool isLive}) {
    if (!position.latitude.isFinite || !position.longitude.isFinite) return;
    if (position.latitude == 0.0 && position.longitude == 0.0) return;

    _currentPosition = position;

    if (isLive) {
      _isUsingCachedLocation = false;
      if (position.accuracy > 0 && position.accuracy <= 100) {
        _updateStatus(GpsStatus.locked);
      } else {
        _updateStatus(GpsStatus.searching);
      }
      _saveCachedPositionThrottled(position);
    } else {
      // Only treat last-known OS fix as locked if very recent (<= 60s old)
      final ageSeconds =
          DateTime.now().difference(position.timestamp).inSeconds.abs();
      final isFreshLastKnown =
          ageSeconds <= 60 && position.accuracy > 0 && position.accuracy <= 100;
      _isUsingCachedLocation = !isFreshLastKnown;
      _updateStatus(isFreshLastKnown ? GpsStatus.locked : GpsStatus.searching);
    }

    if (!_positionController.isClosed) {
      _positionController.add(position);
    }
    resolveAddress(position.latitude, position.longitude);
  }

  void _startPositionStream() {
    _positionSubscription?.cancel();

    // High accuracy GPS positioning settings for field and camera use
    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 1,
    );

    try {
      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen(
        (Position position) {
          _applyPosition(position, isLive: true);
        },
        onError: (Object error) {
          debugPrint('Location stream error: $error');
        },
      );
    } catch (e) {
      debugPrint('LocationService getPositionStream error: $e');
    }

    // Load OS last-known position on startup for fast initial coordinates
    // while waiting for a fresh live GPS lock.
    Geolocator.getLastKnownPosition().then((last) {
      if (last != null && (_currentPosition == null || _isUsingCachedLocation)) {
        _applyPosition(last, isLive: false);
      }
    }).catchError((_) {});

    // Also fetch fresh current position with high accuracy
    getCurrentPosition();
  }

  /// Persist last known position for offline startup without spamming disk I/O.
  Future<void> _saveCachedPositionThrottled(Position pos) async {
    final now = DateTime.now();
    final elapsed10s = _lastPositionCacheTime == null ||
        now.difference(_lastPositionCacheTime!).inSeconds >= 10;
    final moved25m = _lastCachedPosLat == null ||
        _lastCachedPosLng == null ||
        Geolocator.distanceBetween(
              pos.latitude,
              pos.longitude,
              _lastCachedPosLat!,
              _lastCachedPosLng!,
            ) >
            25;

    if (!elapsed10s && !moved25m) return;

    _lastPositionCacheTime = now;
    _lastCachedPosLat = pos.latitude;
    _lastCachedPosLng = pos.longitude;

    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.setDouble(_keyCachedLat, pos.latitude),
        prefs.setDouble(_keyCachedLng, pos.longitude),
        prefs.setDouble(_keyCachedAlt, pos.altitude),
        prefs.setDouble(_keyCachedAcc, pos.accuracy),
        prefs.setInt(_keyCachedTs, pos.timestamp.millisecondsSinceEpoch),
      ]);
    } catch (_) {}
  }

  /// Save resolved address alongside its own coordinate keys for offline cache lookup.
  Future<void> _saveCachedAddress(double lat, double lng, String address) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.setDouble(_keyCachedAddrLat, lat),
        prefs.setDouble(_keyCachedAddrLng, lng),
        prefs.setString(_keyCachedAddress, address),
      ]);
    } catch (_) {}
  }

  /// If offline, return the previously cached address ONLY if within 1.5 km
  /// of the coordinates where that address was actually resolved (never stamp
  /// a stale address from another city).
  Future<({String address, double lat, double lng})?> _getCachedAddressIfNear(
      double lat, double lng) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cLat = prefs.getDouble(_keyCachedAddrLat);
      final cLng = prefs.getDouble(_keyCachedAddrLng);
      final cAddr = prefs.getString(_keyCachedAddress);
      if (cLat != null &&
          cLng != null &&
          cAddr != null &&
          cAddr.trim().isNotEmpty) {
        final distanceMeters = Geolocator.distanceBetween(lat, lng, cLat, cLng);
        if (distanceMeters < 1500) {
          return (address: cAddr, lat: cLat, lng: cLng);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Reverse geocode GPS coordinates into a clean, deduplicated Vietnamese street address.
  /// Automatically re-queries when moving > 25m or after 8s, with safe offline fallback.
  Future<String?> resolveAddress(double latitude, double longitude) async {
    if (_isResolvingAddress) {
      return _currentAddress;
    }

    final now = DateTime.now();
    final bool isAddressNull = _currentAddress == null;
    final bool elapsed8s = _lastResolvedTime == null ||
        now.difference(_lastResolvedTime!).inSeconds >= 8;
    final bool movedOver25m = _lastResolvedLat == null ||
        _lastResolvedLng == null ||
        Geolocator.distanceBetween(
              latitude,
              longitude,
              _lastResolvedLat!,
              _lastResolvedLng!,
            ) >
            25;

    if (!isAddressNull && !elapsed8s && !movedOver25m) {
      return _currentAddress;
    }

    _isResolvingAddress = true;
    _lastResolvedTime = now;
    _lastResolvedLat = latitude;
    _lastResolvedLng = longitude;

    // Fast offline fallback when address is still empty (strictly within 1.5 km)
    if (_currentAddress == null) {
      final quickCached = await _getCachedAddressIfNear(latitude, longitude);
      if (quickCached != null && _currentAddress == null) {
        _currentAddress = quickCached.address;
        _currentAddressLat = quickCached.lat;
        _currentAddressLng = quickCached.lng;
        if (!_addressController.isClosed) {
          _addressController.add(quickCached.address);
        }
      }
    }

    try {
      final geocoding = Geocoding();
      final placemarks = await geocoding
          .placemarkFromCoordinates(latitude, longitude)
          .timeout(const Duration(milliseconds: 2500));

      if (placemarks.isNotEmpty) {
        final p = placemarks.first;
        final parts = <String>[];

        void addUniquePart(String? raw) {
          if (raw == null) return;
          final trimmed = raw.trim();
          if (trimmed.isEmpty || trimmed.contains('+')) return;

          final tokens = trimmed
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty && !s.contains('+'));

          for (final token in tokens) {
            final lower = token.toLowerCase();
            final isDuplicate = parts.any((existing) {
              final exLower = existing.toLowerCase();
              if (exLower == lower) return true;
              // Guard against tiny numeric house numbers (< 3 chars) suppressing ward names
              if (lower.length >= 3 && exLower.contains(lower)) return true;
              if (exLower.length >= 3 && lower.contains(exLower)) return true;
              return false;
            });
            if (!isDuplicate) {
              parts.add(token);
            }
          }
        }

        // Build clean hierarchical Vietnamese address without repetitive tokens
        addUniquePart(p.street);
        addUniquePart(p.thoroughfare);
        addUniquePart(p.subLocality);
        addUniquePart(p.locality);
        addUniquePart(p.subAdministrativeArea);
        addUniquePart(p.administrativeArea);
        addUniquePart(p.country);

        if (parts.isNotEmpty) {
          final formatted = parts.join(', ');
          _currentAddress = formatted;
          _currentAddressLat = latitude;
          _currentAddressLng = longitude;
          if (!_addressController.isClosed) {
            _addressController.add(formatted);
          }
          _saveCachedAddress(latitude, longitude, formatted);
          return formatted;
        }
      }
    } catch (e) {
      debugPrint('LocationService geocoding offline/network unavailable: $e');
    } finally {
      _isResolvingAddress = false;
    }

    // Offline fallback: return cached address only if still near its resolved location
    final cached = await _getCachedAddressIfNear(latitude, longitude);
    if (cached != null) {
      _currentAddress = cached.address;
      _currentAddressLat = cached.lat;
      _currentAddressLng = cached.lng;
      if (!_addressController.isClosed) {
        _addressController.add(cached.address);
      }
      return cached.address;
    }

    // Clear stale in-memory address if user moved >= 1.5 km away while offline
    if (_currentAddress != null &&
        _currentAddressLat != null &&
        _currentAddressLng != null &&
        Geolocator.distanceBetween(
              latitude,
              longitude,
              _currentAddressLat!,
              _currentAddressLng!,
            ) >=
            1500) {
      _currentAddress = null;
      _currentAddressLat = null;
      _currentAddressLng = null;
      if (!_addressController.isClosed) {
        _addressController.add(null);
      }
    }

    return _currentAddress;
  }

  /// Get current position with quick timeout fallback to last known position.
  Future<Position?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final hasService = await Geolocator.isLocationServiceEnabled();
      if (!hasService) {
        _updateStatus(GpsStatus.disabled);
        return _currentPosition;
      }

      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
        return null;
      }

      bool gotLiveFix = true;
      final Position? position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).then<Position?>((p) => p).timeout(
        timeout,
        onTimeout: () async {
          gotLiveFix = false;
          try {
            return await Geolocator.getLastKnownPosition();
          } catch (_) {
            return null;
          }
        },
      );

      if (position != null &&
          (position.latitude != 0.0 || position.longitude != 0.0)) {
        _applyPosition(position, isLive: gotLiveFix);
      }
      return _currentPosition;
    } catch (e) {
      debugPrint('LocationService getCurrentPosition error: $e');
      return _currentPosition;
    }
  }

  /// Open system location settings safely (no-op on unsupported platforms).
  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  /// Open app permission settings safely (no-op on unsupported platforms).
  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  void _updateStatus(GpsStatus status) {
    if (_gpsStatus != status) {
      _gpsStatus = status;
      if (!_statusController.isClosed) {
        _statusController.add(status);
      }
    }
  }

  /// Bilinear interpolation of the EGM96 geoid undulation N (in meters) at
  /// ([latitude], [longitude]). Subtract N from WGS84 ellipsoidal height to
  /// obtain approximate orthometric height above Mean Sea Level (MSL).
  ///
  /// Example: In Hanoi (21.03°N, 105.80°E), N ≈ -27m, so raw Android WGS84
  /// height of -15m corresponds to ~+12m above Mean Sea Level.
  static double estimateGeoidUndulation(double latitude, double longitude) {
    if (!latitude.isFinite || !longitude.isFinite) return 0.0;

    final lat = latitude.clamp(-90.0, 90.0);
    double lon = ((longitude + 180.0) % 360.0);
    if (lon < 0) lon += 360.0;
    lon -= 180.0; // now in [-180, 180)

    // Row 0 = +90°N, Row 12 = -90°S (step 15°)
    final rowF = (90.0 - lat) / 15.0;
    final r0 = rowF.floor().clamp(0, 12);
    final r1 = (r0 + 1).clamp(0, 12);
    final ty = rowF - r0;

    // Col 0 = -180°, Col 23 = +165° (step 15°, wraps cyclically)
    final colF = (lon + 180.0) / 15.0;
    final c0 = colF.floor() % 24;
    final c1 = (c0 + 1) % 24;
    final tx = colF - colF.floor();

    final v00 = _egm96Grid15[r0][c0].toDouble();
    final v01 = _egm96Grid15[r0][c1].toDouble();
    final v10 = _egm96Grid15[r1][c0].toDouble();
    final v11 = _egm96Grid15[r1][c1].toDouble();

    final top = v00 * (1.0 - tx) + v01 * tx;
    final bottom = v10 * (1.0 - tx) + v11 * tx;
    return top * (1.0 - ty) + bottom * ty;
  }

  /// Compute reliable Mean Sea Level (MSL) altitude from a GPS [Position],
  /// returning `null` if altitude is missing (`0.0` with no accuracy) or
  /// vertical accuracy is too poor (`> 50m`, typical indoor GPS noise).
  ///
  /// On Android and Web, `Position.altitude` is raw WGS84 ellipsoid height
  /// (roughly 27–30m lower than sea level in northern Vietnam, causing ground
  /// level indoors in Hanoi to read `-15m`). This applies the EGM96 geoid
  /// undulation offset to produce accurate MSL elevation.
  static double? effectiveAltitude(Position? position) {
    if (position == null) return null;
    if (!position.altitude.isFinite) return null;

    // Network/2D fix with no altitude data
    if (position.altitude == 0.0 && position.altitudeAccuracy <= 0.0) {
      return null;
    }

    // Reject implausible / noisy indoor vertical readings (> 50m error)
    if (position.altitudeAccuracy.isFinite && position.altitudeAccuracy > 50.0) {
      return null;
    }

    double msl = position.altitude;
    final needsGeoidCorrection = kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.macOS);

    if (needsGeoidCorrection &&
        position.latitude.isFinite &&
        position.longitude.isFinite &&
        (position.latitude != 0.0 || position.longitude != 0.0)) {
      msl = position.altitude -
          estimateGeoidUndulation(position.latitude, position.longitude);
    }

    // Clamp mild negative indoor vertical noise near sea level only when 0m
    // lies within the reported vertical uncertainty bar (preserves genuine
    // below-sea-level locations like the Dead Sea).
    if (msl < 0.0 &&
        position.altitudeAccuracy.isFinite &&
        position.altitudeAccuracy > 0.0 &&
        msl + position.altitudeAccuracy >= 0.0) {
      msl = 0.0;
    }

    return msl;
  }

  /// Format latitude & longitude cleanly, e.g. "10.7769° N, 106.7009° E".
  static String formatCoordinates(Position? position) {
    if (position == null) return 'Chưa có tín hiệu GPS';
    return formatCoordinatesFromLatLng(position.latitude, position.longitude);
  }

  /// Format raw latitude and longitude numbers.
  static String formatCoordinatesFromLatLng(double latitude, double longitude) {
    final latDir = latitude >= 0 ? 'N' : 'S';
    final lonDir = longitude >= 0 ? 'E' : 'W';
    final latStr = latitude.abs().toStringAsFixed(4);
    final lonStr = longitude.abs().toStringAsFixed(4);
    return '$latStr° $latDir, $lonStr° $lonDir';
  }

  /// Format altitude cleanly in MSL meters, e.g. "15m", or "--" if unavailable/unreliable.
  static String formatAltitude(Position? position) {
    final alt = effectiveAltitude(position);
    if (alt == null) return '--';
    return formatAltitudeFromNum(alt);
  }

  /// Format raw altitude number, e.g. "15m".
  static String formatAltitudeFromNum(double altitude) {
    return '${altitude.round()}m';
  }

  /// Format compass heading / direction, e.g. "124° SE (Đông Nam)".
  static String formatHeading(double? heading) {
    if (heading == null || !heading.isFinite || heading < 0) return '';
    final deg = heading.round() % 360;
    String dir;
    if (deg >= 337.5 || deg < 22.5) {
      dir = 'N (Bắc)';
    } else if (deg < 67.5) {
      dir = 'NE (Đông Bắc)';
    } else if (deg < 112.5) {
      dir = 'E (Đông)';
    } else if (deg < 157.5) {
      dir = 'SE (Đông Nam)';
    } else if (deg < 202.5) {
      dir = 'S (Nam)';
    } else if (deg < 247.5) {
      dir = 'SW (Tây Nam)';
    } else if (deg < 292.5) {
      dir = 'W (Tây)';
    } else {
      dir = 'NW (Tây Bắc)';
    }
    return '$deg° $dir';
  }

  /// Format GPS fix accuracy, e.g. "±3m" or ">1km".
  static String formatAccuracy(double? accuracy) {
    if (accuracy == null || !accuracy.isFinite || accuracy <= 0) return '';
    if (accuracy >= 1000) return '>1km';
    return '±${accuracy.round()}m';
  }

  void dispose() {
    _positionSubscription?.cancel();
    _positionSubscription = null;
    _compassSubscription?.cancel();
    _compassSubscription = null;
    if (!_statusController.isClosed) _statusController.close();
    if (!_positionController.isClosed) _positionController.close();
    if (!_addressController.isClosed) _addressController.close();
    if (!_headingController.isClosed) _headingController.close();
  }
}
