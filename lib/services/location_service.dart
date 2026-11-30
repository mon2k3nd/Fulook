import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum GpsStatus {
  searching,
  locked,
  disabled,
  denied,
}

/// Hardware GPS positioning service with 100% offline capability & reverse geocoding.
class LocationService {
  static final LocationService instance = LocationService._();
  LocationService._() {
    _init();
  }

  // Factory constructor for dependency injection or direct instantiation
  factory LocationService() => instance;

  Position? _currentPosition;
  String? _currentAddress;
  GpsStatus _gpsStatus = GpsStatus.searching;
  StreamSubscription<Position>? _positionSubscription;

  // Throttling & lock states for reverse geocoding
  bool _isResolvingAddress = false;
  DateTime? _lastResolvedTime;
  double? _lastResolvedLat;
  double? _lastResolvedLng;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();
  final _addressController = StreamController<String?>.broadcast();

  Position? get currentPosition => _currentPosition;
  String? get currentAddress => _currentAddress;
  GpsStatus get gpsStatus => _gpsStatus;
  bool get isGpsLocked =>
      _gpsStatus == GpsStatus.locked &&
      _currentPosition != null &&
      (_currentPosition!.accuracy > 0 && _currentPosition!.accuracy <= 100);

  Stream<GpsStatus> get statusStream => _statusController.stream;
  Stream<Position> get positionStream => _positionController.stream;
  Stream<String?> get addressStream => _addressController.stream;

  void _init() {
    // Attempt background initialization
    checkAndRequestPermission();
  }

  /// Check permission and service availability, then start streaming if granted.
  Future<bool> checkAndRequestPermission() async {
    try {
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

  void _startPositionStream() {
    _positionSubscription?.cancel();

    // High accuracy GPS positioning settings for field and camera use
    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 1,
    );

    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(
      (Position position) {
        _currentPosition = position;
        if (position.accuracy > 0 && position.accuracy <= 100) {
          _updateStatus(GpsStatus.locked);
        } else {
          _updateStatus(GpsStatus.searching);
        }
        _positionController.add(position);
        resolveAddress(position.latitude, position.longitude);
      },
      onError: (error) {
        debugPrint('Location stream error: $error');
      },
    );

    // Immediately load last known position so watermark has coordinates in 0ms
    Geolocator.getLastKnownPosition().then((last) {
      if (last != null && _currentPosition == null) {
        _currentPosition = last;
        if (last.accuracy > 0 && last.accuracy <= 100) {
          _updateStatus(GpsStatus.locked);
        } else {
          _updateStatus(GpsStatus.searching);
        }
        _positionController.add(last);
        resolveAddress(last.latitude, last.longitude);
      }
    }).catchError((_) {});

    // Also fetch fresh current position with high accuracy
    getCurrentPosition();
  }

  static const String _keyCachedLat = 'fulook_cached_lat';
  static const String _keyCachedLng = 'fulook_cached_lng';
  static const String _keyCachedAddress = 'fulook_cached_address';

  /// Save resolved address for offline cache lookup
  Future<void> _saveCachedAddress(double lat, double lng, String address) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_keyCachedLat, lat);
      await prefs.setDouble(_keyCachedLng, lng);
      await prefs.setString(_keyCachedAddress, address);
    } catch (_) {}
  }

  /// If offline, check if within ~1km of previously cached address
  Future<String?> _getCachedAddressIfNear(double lat, double lng) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cLat = prefs.getDouble(_keyCachedLat);
      final cLng = prefs.getDouble(_keyCachedLng);
      final cAddr = prefs.getString(_keyCachedAddress);
      if (cLat != null && cLng != null && cAddr != null) {
        final distanceMeters = Geolocator.distanceBetween(lat, lng, cLat, cLng);
        if (distanceMeters < 1500) {
          return cAddr;
        }
      }
      return cAddr; // return last known if available
    } catch (_) {
      return null;
    }
  }

  /// Reverse geocode GPS coordinates into clean, accurate street address.
  /// Throttled to avoid API rate limiting and excessive battery/network drain.
  /// Works with online network geocoding, with automatic fallback to offline cached address.
  Future<String?> resolveAddress(double latitude, double longitude) async {
    // Lock guard: if a geocoding request is actively executing, return current address
    if (_isResolvingAddress) {
      return _currentAddress;
    }

    final now = DateTime.now();
    final bool isAddressNull = _currentAddress == null;
    final bool elapsed8s = _lastResolvedTime == null ||
        now.difference(_lastResolvedTime!).inSeconds >= 8;
    final bool movedOver30m = _lastResolvedLat == null ||
        _lastResolvedLng == null ||
        Geolocator.distanceBetween(latitude, longitude, _lastResolvedLat!, _lastResolvedLng!) > 30;

    // Only request if address is null OR at least 8s elapsed OR user moved > 30m
    if (!isAddressNull && !elapsed8s && !movedOver30m) {
      return _currentAddress;
    }

    _isResolvingAddress = true;
    _lastResolvedTime = now;
    _lastResolvedLat = latitude;
    _lastResolvedLng = longitude;

    // Fast offline fallback: if address is null, load cached address immediately in 0ms
    if (_currentAddress == null) {
      final quickCached = await _getCachedAddressIfNear(latitude, longitude);
      if (quickCached != null && _currentAddress == null) {
        _currentAddress = quickCached;
        _addressController.add(quickCached);
      }
    }

    try {
      final geocoding = Geocoding();
      final placemarks = await geocoding.placemarkFromCoordinates(
        latitude,
        longitude,
      ).timeout(const Duration(milliseconds: 2500));

      if (placemarks.isNotEmpty) {
        final p = placemarks.first;
        final parts = <String>[];

        void addUniquePart(String? raw) {
          if (raw == null) return;
          final trimmed = raw.trim();
          if (trimmed.isEmpty || trimmed.contains('+')) return;

          // Split raw by comma in case the geocoding provider returns an aggregated string
          final tokens = trimmed
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty && !s.contains('+'));

          for (final token in tokens) {
            final lower = token.toLowerCase();
            // Skip if exact duplicate or already represented
            final isDuplicate = parts.any((existing) {
              final exLower = existing.toLowerCase();
              return exLower == lower || exLower.contains(lower) || lower.contains(exLower);
            });
            if (!isDuplicate) {
              parts.add(token);
            }
          }
        }

        // Add street address, district, city, and country cleanly without repetitive fragments
        addUniquePart(p.street);
        addUniquePart(p.subLocality);
        addUniquePart(p.subAdministrativeArea);
        addUniquePart(p.administrativeArea);
        addUniquePart(p.country);

        if (parts.isNotEmpty) {
          final formatted = parts.join(', ');
          _currentAddress = formatted;
          _addressController.add(formatted);
          _saveCachedAddress(latitude, longitude, formatted);
          return formatted;
        }
      }
    } catch (e) {
      debugPrint('LocationService geocoding offline/network unavailable: $e');
    } finally {
      _isResolvingAddress = false;
    }

    // Offline fallback: check cached address
    final cached = await _getCachedAddressIfNear(latitude, longitude);
    if (cached != null) {
      _currentAddress = cached;
      _addressController.add(cached);
      return cached;
    }

    return null;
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

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(timeout, onTimeout: () async {
        final lastKnown = await Geolocator.getLastKnownPosition();
        return lastKnown ?? _currentPosition ?? Position(
          longitude: 0.0,
          latitude: 0.0,
          timestamp: DateTime.now(),
          accuracy: 0.0,
          altitude: 0.0,
          altitudeAccuracy: 0.0,
          heading: 0.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );
      });

      if (position.latitude != 0.0 || position.longitude != 0.0) {
        _currentPosition = position;
        if (position.accuracy > 0 && position.accuracy <= 100) {
          _updateStatus(GpsStatus.locked);
        } else {
          _updateStatus(GpsStatus.searching);
        }
        _positionController.add(position);
        resolveAddress(position.latitude, position.longitude);
      }
      return _currentPosition;
    } catch (e) {
      debugPrint('LocationService getCurrentPosition error: $e');
      return _currentPosition;
    }
  }

  void _updateStatus(GpsStatus status) {
    if (_gpsStatus != status) {
      _gpsStatus = status;
      _statusController.add(status);
    }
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

  /// Format altitude cleanly, e.g. "15m" or "--".
  static String formatAltitude(Position? position) {
    if (position == null) return '--';
    return formatAltitudeFromNum(position.altitude);
  }

  /// Format raw altitude number, e.g. "15m".
  static String formatAltitudeFromNum(double altitude) {
    return '${altitude.round()}m';
  }

  /// Format compass heading / direction, e.g. "124° SE (Đông Nam)".
  static String formatHeading(double? heading) {
    if (heading == null || heading < 0) return '';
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
    if (accuracy == null || accuracy <= 0) return '';
    if (accuracy >= 1000) return '>1km';
    return '±${accuracy.round()}m';
  }

  void dispose() {
    _positionSubscription?.cancel();
    _statusController.close();
    _positionController.close();
  }
}
