import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

enum GpsStatus {
  searching,
  locked,
  disabled,
  denied,
}

/// Hardware GPS positioning service with 100% offline capability.
class LocationService {
  static final LocationService instance = LocationService._();
  LocationService._() {
    _init();
  }

  // Factory constructor for dependency injection or direct instantiation
  factory LocationService() => instance;

  Position? _currentPosition;
  GpsStatus _gpsStatus = GpsStatus.searching;
  StreamSubscription<Position>? _positionSubscription;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();

  Position? get currentPosition => _currentPosition;
  GpsStatus get gpsStatus => _gpsStatus;
  bool get isGpsLocked => _gpsStatus == GpsStatus.locked && _currentPosition != null;

  Stream<GpsStatus> get statusStream => _statusController.stream;
  Stream<Position> get positionStream => _positionController.stream;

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
        _updateStatus(GpsStatus.locked);
        _positionController.add(position);
      },
      onError: (error) {
        debugPrint('Location stream error: $error');
      },
    );

    // Also fetch current or last known position immediately
    getCurrentPosition();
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
        _updateStatus(GpsStatus.locked);
        _positionController.add(position);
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
    if (position == null) return 'No GPS fix';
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

  /// Format altitude cleanly, e.g. "Alt: 15m".
  static String formatAltitude(Position? position) {
    if (position == null) return 'Alt: --';
    return formatAltitudeFromNum(position.altitude);
  }

  /// Format raw altitude number.
  static String formatAltitudeFromNum(double altitude) {
    return 'Alt: ${altitude.round()}m';
  }

  void dispose() {
    _positionSubscription?.cancel();
    _statusController.close();
    _positionController.close();
  }
}
