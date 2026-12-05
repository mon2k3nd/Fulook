import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/settings_model.dart';

enum GpsStatus {
  searching,
  locked,
  disabled,
  denied,
}

/// Single visible GNSS satellite observation reported by Android GnssStatus.
@immutable
class GnssSatellite {
  final String constellation;
  final double azimuth;
  final double elevation;
  final double cn0;
  final bool usedInFix;

  const GnssSatellite({
    required this.constellation,
    required this.azimuth,
    required this.elevation,
    required this.cn0,
    required this.usedInFix,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GnssSatellite &&
          runtimeType == other.runtimeType &&
          constellation == other.constellation &&
          azimuth == other.azimuth &&
          elevation == other.elevation &&
          cn0 == other.cn0 &&
          usedInFix == other.usedInFix;

  @override
  int get hashCode =>
      Object.hash(constellation, azimuth, elevation, cn0, usedInFix);
}

/// Snapshot of tracked and used GNSS satellites for skyplot and stamps.
@immutable
class GnssSnapshot {
  final int usedCount;
  final int totalCount;
  final List<GnssSatellite> satellites;

  const GnssSnapshot({
    this.usedCount = 0,
    this.totalCount = 0,
    this.satellites = const [],
  });

  String get summary => totalCount > 0 ? '$usedCount/$totalCount' : '';
}

/// Hardware horizon spirit level reading in degrees.
@immutable
class LevelReading {
  final double rollDegrees;
  final double pitchDegrees;

  bool get isLevel => rollDegrees.abs() <= 1.5;

  const LevelReading({
    this.rollDegrees = 0,
    this.pitchDegrees = 0,
  });
}

/// Hardware ambient environment telemetry (barometric pressure & temperature).
@immutable
class EnvironmentData {
  final double? temperatureC;
  final double? pressureHpa;

  const EnvironmentData({
    this.temperatureC,
    this.pressureHpa,
  });

  bool get hasData =>
      (temperatureC != null && temperatureC!.isFinite) ||
      (pressureHpa != null && pressureHpa!.isFinite);

  String get formatted {
    final parts = <String>[];
    if (temperatureC != null && temperatureC!.isFinite) {
      parts.add('${temperatureC!.toStringAsFixed(1)}°C');
    }
    if (pressureHpa != null && pressureHpa!.isFinite) {
      parts.add('${pressureHpa!.round()} hPa');
    }
    return parts.join(' • ');
  }
}

class _VietnamProvinceEntry {
  final String name;
  final double lat;
  final double lng;

  const _VietnamProvinceEntry(this.name, this.lat, this.lng);
}

class _CachedAddressEntry {
  final double lat;
  final double lng;
  final String address;

  const _CachedAddressEntry({
    required this.lat,
    required this.lng,
    required this.address,
  });

  Map<String, dynamic> toMap() => {
        'lat': lat,
        'lng': lng,
        'addr': address,
      };

  static _CachedAddressEntry? fromDynamic(dynamic raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'];
    final lng = raw['lng'];
    final addr = raw['addr'];
    if (lat is num &&
        lng is num &&
        addr is String &&
        lat.toDouble().isFinite &&
        lng.toDouble().isFinite &&
        addr.trim().isNotEmpty) {
      return _CachedAddressEntry(
        lat: lat.toDouble(),
        lng: lng.toDouble(),
        address: addr.trim(),
      );
    }
    return null;
  }
}

/// Hardware GPS positioning, native magnetometer compass, EGM96 MSL altitude
/// correction, and 0ms offline-first reverse geocoding service.
class LocationService {
  static final LocationService instance = LocationService._();
  LocationService._() {
    _init();
  }

  factory LocationService() => instance;

  static const EventChannel _compassChannel =
      EventChannel('com.fulook.fulook/compass');
  static const EventChannel _gnssChannel =
      EventChannel('com.fulook.fulook/gnss');
  static const EventChannel _levelChannel =
      EventChannel('com.fulook.fulook/level');
  static const EventChannel _envChannel =
      EventChannel('com.fulook.fulook/env');
  static const MethodChannel _networkChannel =
      MethodChannel('com.fulook.fulook/network');

  static const int offlineVietnamProvinceCount = 63;
  static const List<_VietnamProvinceEntry> _vietnamProvinces = [
    _VietnamProvinceEntry('Hà Nội', 21.0285, 105.8542),
    _VietnamProvinceEntry('TP. Hồ Chí Minh', 10.7769, 106.7009),
    _VietnamProvinceEntry('Hải Phòng', 20.8449, 106.6881),
    _VietnamProvinceEntry('Đà Nẵng', 16.0544, 108.2022),
    _VietnamProvinceEntry('Cần Thơ', 10.0452, 105.7469),
    _VietnamProvinceEntry('Hà Giang', 22.8233, 104.9836),
    _VietnamProvinceEntry('Cao Bằng', 22.6657, 106.2579),
    _VietnamProvinceEntry('Bắc Kạn', 22.1470, 105.8348),
    _VietnamProvinceEntry('Tuyên Quang', 21.8236, 105.2142),
    _VietnamProvinceEntry('Lào Cai', 22.4809, 103.9755),
    _VietnamProvinceEntry('Điện Biên', 21.3860, 103.0230),
    _VietnamProvinceEntry('Lai Châu', 22.3964, 103.4582),
    _VietnamProvinceEntry('Sơn La', 21.3256, 103.9188),
    _VietnamProvinceEntry('Yên Bái', 21.7168, 104.8986),
    _VietnamProvinceEntry('Hòa Bình', 20.8133, 105.3383),
    _VietnamProvinceEntry('Thái Nguyên', 21.5942, 105.8482),
    _VietnamProvinceEntry('Lạng Sơn', 21.8537, 106.7615),
    _VietnamProvinceEntry('Bắc Giang', 21.2731, 106.1946),
    _VietnamProvinceEntry('Phú Thọ', 21.3227, 105.4020),
    _VietnamProvinceEntry('Vĩnh Phúc', 21.3089, 105.6049),
    _VietnamProvinceEntry('Bắc Ninh', 21.1861, 106.0763),
    _VietnamProvinceEntry('Quảng Ninh', 20.9599, 107.0425),
    _VietnamProvinceEntry('Hải Dương', 20.9373, 106.3146),
    _VietnamProvinceEntry('Hưng Yên', 20.6464, 106.0511),
    _VietnamProvinceEntry('Thái Bình', 20.4463, 106.3366),
    _VietnamProvinceEntry('Hà Nam', 20.5411, 105.9229),
    _VietnamProvinceEntry('Nam Định', 20.4388, 106.1621),
    _VietnamProvinceEntry('Ninh Bình', 20.2506, 105.9745),
    _VietnamProvinceEntry('Thanh Hóa', 19.8067, 105.7852),
    _VietnamProvinceEntry('Nghệ An', 18.6796, 105.6813),
    _VietnamProvinceEntry('Hà Tĩnh', 18.3428, 105.9057),
    _VietnamProvinceEntry('Quảng Bình', 17.4689, 106.6223),
    _VietnamProvinceEntry('Quảng Trị', 16.8163, 107.1003),
    _VietnamProvinceEntry('Thừa Thiên Huế', 16.4637, 107.5909),
    _VietnamProvinceEntry('Quảng Nam', 15.5736, 108.4740),
    _VietnamProvinceEntry('Quảng Ngãi', 15.1214, 108.8044),
    _VietnamProvinceEntry('Bình Định', 13.7830, 109.2197),
    _VietnamProvinceEntry('Phú Yên', 13.0955, 109.3209),
    _VietnamProvinceEntry('Khánh Hòa', 12.2388, 109.1967),
    _VietnamProvinceEntry('Ninh Thuận', 11.5643, 108.9886),
    _VietnamProvinceEntry('Bình Thuận', 10.9289, 108.1021),
    _VietnamProvinceEntry('Kon Tum', 14.3497, 108.0005),
    _VietnamProvinceEntry('Gia Lai', 13.9833, 108.0000),
    _VietnamProvinceEntry('Đắk Lắk', 12.6667, 108.0500),
    _VietnamProvinceEntry('Đắk Nông', 12.0033, 107.6907),
    _VietnamProvinceEntry('Lâm Đồng', 11.9404, 108.4583),
    _VietnamProvinceEntry('Bình Phước', 11.5350, 106.8832),
    _VietnamProvinceEntry('Tây Ninh', 11.3100, 106.0983),
    _VietnamProvinceEntry('Bình Dương', 10.9804, 106.6519),
    _VietnamProvinceEntry('Đồng Nai', 10.9574, 106.8427),
    _VietnamProvinceEntry('Bà Rịa - Vũng Tàu', 10.4114, 107.1362),
    _VietnamProvinceEntry('Long An', 10.5359, 106.4137),
    _VietnamProvinceEntry('Tiền Giang', 10.3600, 106.3600),
    _VietnamProvinceEntry('Bến Tre', 10.2433, 106.3756),
    _VietnamProvinceEntry('Trà Vinh', 9.9347, 106.3453),
    _VietnamProvinceEntry('Vĩnh Long', 10.2537, 105.9722),
    _VietnamProvinceEntry('Đồng Tháp', 10.4570, 105.6325),
    _VietnamProvinceEntry('An Giang', 10.3864, 105.4352),
    _VietnamProvinceEntry('Kiên Giang', 10.0125, 105.0809),
    _VietnamProvinceEntry('Hậu Giang', 9.7845, 105.4701),
    _VietnamProvinceEntry('Sóc Trăng', 9.6037, 105.9800),
    _VietnamProvinceEntry('Bạc Liêu', 9.2941, 105.7278),
    _VietnamProvinceEntry('Cà Mau', 9.1768, 105.1524),
  ];

  static const String _keyCachedLat = 'fulook_cached_lat';
  static const String _keyCachedLng = 'fulook_cached_lng';
  static const String _keyCachedAlt = 'fulook_cached_alt';
  static const String _keyCachedAcc = 'fulook_cached_acc';
  static const String _keyCachedTs = 'fulook_cached_ts';
  static const String _keyCachedAddrLat = 'fulook_cached_addr_lat';
  static const String _keyCachedAddrLng = 'fulook_cached_addr_lng';
  static const String _keyCachedAddress = 'fulook_cached_address';
  static const String _keyCachedAddrLru = 'fulook_cached_addr_lru';
  static const int _maxAddressLruEntries = 20;

  /// Approximate global EGM96 geoid undulation N (meters above WGS84 ellipsoid)
  /// sampled every 15° in latitude (+90° down to -90°) and longitude (-180° to +165°).
  static const List<List<int>> _egm96Grid15 = [
    [14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14],
    [3, 1, -2, -5, -8, -10, -7, 4, 21, 36, 46, 52, 50, 40, 29, 21, 14, 7, 1, -1, 0, 2, 4, 4],
    [-1, 6, 12, 6, -12, -30, -42, -39, -15, 22, 52, 63, 47, 29, 17, 11, 1, -11, -20, -25, -21, -8, 6, 4],
    [-14, -14, -17, -23, -18, -16, -32, -34, -27, 12, 46, 53, 48, 43, 31, 14, -12, -32, -37, -40, -10, 21, 18, 2],
    [-11, -16, -24, -36, -38, -22, -26, -38, -42, -16, 26, 42, 34, 28, 17, -4, -32, -45, -38, -41, 10, 35, 24, 3],
    [7, 2, -6, -23, -34, -27, -7, -26, -35, -35, -5, 23, 28, 25, 11, -22, -55, -78, -63, -22, 38, 42, 27, 15],
    [21, 13, 1, -11, -20, -14, 10, 26, -15, -24, -1, 17, 17, 9, -6, -36, -68, -104, -64, 10, 56, 73, 62, 39],
    [25, 11, 2, -6, -15, -13, 5, 36, 17, -14, -14, 1, 18, 29, 25, -4, -33, -53, -39, 13, 47, 63, 61, 47],
    [17, 2, -9, -15, -19, -14, 2, 29, 17, -6, -9, 1, 17, 30, 34, 14, -4, -14, -22, -11, 5, 21, 35, 34],
    [5, -8, -16, -21, -22, -16, -3, 14, 16, 10, 12, 19, 27, 36, 42, 41, 27, 10, -8, -18, -14, -3, 9, 14],
    [-22, -29, -31, -30, -24, -13, 2, 16, 22, 23, 21, 20, 22, 26, 30, 28, 19, 4, -13, -27, -33, -32, -27, -23],
    [-45, -47, -45, -39, -31, -20, -9, 0, 6, 9, 10, 11, 12, 13, 13, 10, 4, -5, -15, -24, -31, -37, -41, -43],
    [-30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30, -30],
  ];

  Position? _currentPosition;
  String? _currentAddress;
  double? _currentAddressLat;
  double? _currentAddressLng;
  double? _compassHeading;
  GpsStatus _gpsStatus = GpsStatus.searching;
  bool _isUsingCachedLocation = false;
  GnssSnapshot _currentGnss = const GnssSnapshot();
  LevelReading _currentLevel = const LevelReading();
  EnvironmentData _currentEnvironment = const EnvironmentData();
  final List<_CachedAddressEntry> _addressLru = [];

  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<dynamic>? _compassSubscription;
  StreamSubscription<dynamic>? _gnssSubscription;
  StreamSubscription<dynamic>? _levelSubscription;
  StreamSubscription<dynamic>? _envSubscription;
  bool _compassUnavailable = false;
  bool _gnssUnavailable = false;
  bool _levelUnavailable = false;
  bool _envUnavailable = false;
  Future<bool>? _permissionCheckInFlight;

  bool _isResolvingAddress = false;
  DateTime? _lastOnlineResolvedTime;
  double? _lastOnlineResolvedLat;
  double? _lastOnlineResolvedLng;
  DateTime? _lastPositionCacheTime;
  double? _lastCachedPosLat;
  double? _lastCachedPosLng;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();
  final _addressController = StreamController<String?>.broadcast();
  late final StreamController<double?> _headingController =
      StreamController<double?>.broadcast(onListen: _ensureCompassStarted);
  late final StreamController<GnssSnapshot> _gnssController =
      StreamController<GnssSnapshot>.broadcast(onListen: _ensureGnssStarted);
  late final StreamController<LevelReading> _levelController =
      StreamController<LevelReading>.broadcast(onListen: _ensureLevelStarted);
  late final StreamController<EnvironmentData> _envController =
      StreamController<EnvironmentData>.broadcast(onListen: _ensureEnvStarted);

  Position? get currentPosition => _currentPosition;
  String? get currentAddress => _currentAddress;
  double? get compassHeading => _compassHeading;
  GpsStatus get gpsStatus => _gpsStatus;
  GnssSnapshot get currentGnss => _currentGnss;
  LevelReading get currentLevel => _currentLevel;
  EnvironmentData get currentEnvironment => _currentEnvironment;
  bool get isUsingCachedLocation => _isUsingCachedLocation;

  bool get isGpsLocked =>
      !_isUsingCachedLocation &&
      _gpsStatus == GpsStatus.locked &&
      _currentPosition != null &&
      (_currentPosition!.accuracy > 0 && _currentPosition!.accuracy <= 100);

  Stream<GpsStatus> get statusStream => _statusController.stream;
  Stream<Position> get positionStream => _positionController.stream;
  Stream<String?> get addressStream => _addressController.stream;
  Stream<double?> get headingStream => _headingController.stream;
  Stream<GnssSnapshot> get gnssStream => _gnssController.stream;
  Stream<LevelReading> get levelStream => _levelController.stream;
  Stream<EnvironmentData> get environmentStream => _envController.stream;

  void _init() {
    // Run offline cache load, OS last-known position, compass, and GPS stream
    // simultaneously so coordinates and province appear with 0ms startup wait.
    _loadOfflineCacheOnStartup();
    _loadOsLastKnownImmediate();
    _ensureCompassStarted();
    checkAndRequestPermission();
  }

  void _loadOsLastKnownImmediate() {
    if (kIsWeb) return;
    Geolocator.getLastKnownPosition().then((last) {
      if (last != null &&
          (_currentPosition == null || _isUsingCachedLocation)) {
        _applyPosition(last, isLive: false);
      }
    }).catchError((_) {});
  }

  StreamSubscription<dynamic>? _listenEventChannel(
    EventChannel channel,
    void Function(dynamic event) onEvent,
    VoidCallback onUnavailable,
    String label,
  ) {
    if (kIsWeb) return null;
    try {
      return channel.receiveBroadcastStream().listen(
        onEvent,
        onError: (Object error) {
          debugPrint('LocationService $label channel unavailable: $error');
          onUnavailable();
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('LocationService $label subscribe skipped: $e');
      onUnavailable();
      return null;
    }
  }

  void _ensureCompassStarted() {
    if (_compassSubscription != null || _compassUnavailable) return;
    _compassSubscription = _listenEventChannel(
      _compassChannel,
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
      () {
        _compassSubscription = null;
        _compassUnavailable = true;
      },
      'compass',
    );
  }

  void startCompass({bool force = false}) {
    if (force) _compassUnavailable = false;
    _ensureCompassStarted();
  }

  void stopCompass() {
    final sub = _compassSubscription;
    _compassSubscription = null;
    sub?.cancel();
  }

  void _ensureGnssStarted() {
    if (_gnssSubscription != null || _gnssUnavailable) return;
    _gnssSubscription = _listenEventChannel(
      _gnssChannel,
      (dynamic event) {
        if (event is! Map) return;
        final usedRaw = event['usedCount'];
        final totalRaw = event['totalCount'];
        final satsRaw = event['satellites'];
        final satellites = <GnssSatellite>[];
        if (satsRaw is List) {
          for (final item in satsRaw) {
            if (item is! Map) continue;
            final az = (item['azimuth'] is num)
                ? (item['azimuth'] as num).toDouble()
                : 0.0;
            final el = (item['elevation'] is num)
                ? (item['elevation'] as num).toDouble()
                : 0.0;
            final cn0 =
                (item['cn0'] is num) ? (item['cn0'] as num).toDouble() : 0.0;
            final used = item['usedInFix'] == true;
            final constellation = (item['constellation'] is String &&
                    (item['constellation'] as String).isNotEmpty)
                ? (item['constellation'] as String).toLowerCase()
                : 'other';
            if (az.isFinite && el.isFinite && cn0.isFinite) {
              satellites.add(
                GnssSatellite(
                  constellation: constellation,
                  azimuth: ((az % 360.0) + 360.0) % 360.0,
                  elevation: el.clamp(0.0, 90.0).toDouble(),
                  cn0: math.max(0.0, cn0),
                  usedInFix: used,
                ),
              );
            }
          }
        }
        final usedCount = usedRaw is num
            ? usedRaw.toInt().clamp(0, 999)
            : satellites.where((s) => s.usedInFix).length;
        final totalCount = totalRaw is num
            ? totalRaw.toInt().clamp(0, 999)
            : satellites.length;
        _currentGnss = GnssSnapshot(
          usedCount: usedCount,
          totalCount: totalCount,
          satellites: List<GnssSatellite>.unmodifiable(satellites),
        );
        if (!_gnssController.isClosed) {
          _gnssController.add(_currentGnss);
        }
      },
      () {
        _gnssSubscription = null;
        _gnssUnavailable = true;
      },
      'GNSS',
    );
  }

  void startGnssMonitoring({bool force = false}) {
    if (force) _gnssUnavailable = false;
    _ensureGnssStarted();
  }

  void stopGnssMonitoring() {
    final sub = _gnssSubscription;
    _gnssSubscription = null;
    sub?.cancel();
  }

  void _ensureLevelStarted() {
    if (_levelSubscription != null || _levelUnavailable) return;
    _levelSubscription = _listenEventChannel(
      _levelChannel,
      (dynamic event) {
        if (event is! Map) return;
        final rollRaw = event['roll'] ?? event['rollDegrees'];
        final pitchRaw = event['pitch'] ?? event['pitchDegrees'];
        final roll = rollRaw is num ? rollRaw.toDouble() : 0.0;
        final pitch = pitchRaw is num ? pitchRaw.toDouble() : 0.0;
        if (roll.isFinite && pitch.isFinite) {
          _currentLevel = LevelReading(rollDegrees: roll, pitchDegrees: pitch);
          if (!_levelController.isClosed) {
            _levelController.add(_currentLevel);
          }
        }
      },
      () {
        _levelSubscription = null;
        _levelUnavailable = true;
      },
      'level',
    );
  }

  void startLevelMonitoring({bool force = false}) {
    if (force) _levelUnavailable = false;
    _ensureLevelStarted();
  }

  void stopLevelMonitoring() {
    final sub = _levelSubscription;
    _levelSubscription = null;
    sub?.cancel();
  }

  void _ensureEnvStarted() {
    if (_envSubscription != null || _envUnavailable) return;
    _envSubscription = _listenEventChannel(
      _envChannel,
      (dynamic event) {
        if (event is! Map) return;
        final tempRaw = event['temperatureC'];
        final pressureRaw = event['pressureHpa'];
        final double? temp = (tempRaw is num && tempRaw.toDouble().isFinite)
            ? tempRaw.toDouble()
            : null;
        final double? pressure =
            (pressureRaw is num && pressureRaw.toDouble().isFinite)
                ? pressureRaw.toDouble()
                : null;
        _currentEnvironment =
            EnvironmentData(temperatureC: temp, pressureHpa: pressure);
        if (!_envController.isClosed) {
          _envController.add(_currentEnvironment);
        }
      },
      () {
        _envSubscription = null;
        _envUnavailable = true;
      },
      'env',
    );
  }

  void startEnvironmentMonitoring({bool force = false}) {
    if (force) _envUnavailable = false;
    _ensureEnvStarted();
  }

  void stopEnvironmentMonitoring() {
    final sub = _envSubscription;
    _envSubscription = null;
    sub?.cancel();
  }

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

  /// Uses real magnetometer [_compassHeading] first; falls back to GPS course
  /// only while genuinely moving (`speed > 1.0` m/s and `headingAccuracy > 0`).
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

  Future<void> _loadOfflineCacheOnStartup() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Load 20-entry LRU address cache into memory for 0ms synchronous lookup
      final lruRaw = prefs.getString(_keyCachedAddrLru);
      if (lruRaw != null && lruRaw.isNotEmpty) {
        final decoded = jsonDecode(lruRaw);
        if (decoded is List) {
          _addressLru.clear();
          for (final item in decoded) {
            final entry = _CachedAddressEntry.fromDynamic(item);
            if (entry != null) _addressLru.add(entry);
            if (_addressLru.length >= _maxAddressLruEntries) break;
          }
        }
      } else {
        // Migrate legacy single cached address if present
        final legacyLat = prefs.getDouble(_keyCachedAddrLat);
        final legacyLng = prefs.getDouble(_keyCachedAddrLng);
        final legacyAddr = prefs.getString(_keyCachedAddress);
        if (legacyLat != null &&
            legacyLng != null &&
            legacyAddr != null &&
            legacyAddr.trim().isNotEmpty) {
          _addressLru.add(_CachedAddressEntry(
            lat: legacyLat,
            lng: legacyLng,
            address: legacyAddr.trim(),
          ));
        }
      }

      final lat = prefs.getDouble(_keyCachedLat);
      final lng = prefs.getDouble(_keyCachedLng);
      if (_currentPosition == null &&
          lat != null &&
          lng != null &&
          lat.isFinite &&
          lng.isFinite &&
          (lat != 0.0 || lng != 0.0)) {
        final rawAlt = prefs.getDouble(_keyCachedAlt) ?? 0.0;
        final rawAcc = prefs.getDouble(_keyCachedAcc) ?? 0.0;
        final tsMillis = prefs.getInt(_keyCachedTs);
        final cachedPos = Position(
          latitude: lat,
          longitude: lng,
          timestamp: tsMillis != null
              ? DateTime.fromMillisecondsSinceEpoch(tsMillis)
              : DateTime.fromMillisecondsSinceEpoch(0),
          accuracy: (rawAcc.isFinite && rawAcc >= 0) ? rawAcc : 0.0,
          altitude: rawAlt.isFinite ? rawAlt : 0.0,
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

      if (_currentAddress == null && _currentPosition != null) {
        _applyInstantOfflineAddress(
          _currentPosition!.latitude,
          _currentPosition!.longitude,
        );
      }
    } catch (_) {}
  }

  /// Synchronously resolve nearest cached street (within 1.5 km) or Vietnam
  /// province in 0ms from memory so UI & stamps never wait on network.
  _CachedAddressEntry? _findNearestCachedAddress(double lat, double lng) {
    _CachedAddressEntry? best;
    double bestMeters = 1500.0;
    for (final entry in _addressLru) {
      final meters = Geolocator.distanceBetween(lat, lng, entry.lat, entry.lng);
      if (meters < bestMeters) {
        bestMeters = meters;
        best = entry;
      }
    }
    return best;
  }

  void _setAddressAndNotify(String? addr, double? lat, double? lng) {
    if (_currentAddress == addr &&
        _currentAddressLat == lat &&
        _currentAddressLng == lng) {
      return;
    }
    _currentAddress = addr;
    _currentAddressLat = lat;
    _currentAddressLng = lng;
    if (!_addressController.isClosed) {
      _addressController.add(addr);
    }
  }

  /// Applies instant offline address (LRU cache or 63-province lookup) if the
  /// current address is empty or stale (>= 1.5 km away). Returns true if resolved.
  bool _applyInstantOfflineAddress(double lat, double lng) {
    final bool stale = _currentAddress == null ||
        _currentAddressLat == null ||
        _currentAddressLng == null ||
        Geolocator.distanceBetween(
              lat,
              lng,
              _currentAddressLat!,
              _currentAddressLng!,
            ) >=
            1500;
    if (!stale) return true;

    final near = _findNearestCachedAddress(lat, lng);
    if (near != null) {
      _setAddressAndNotify(near.address, near.lat, near.lng);
      return true;
    }

    final province = lookupOfflineVietnamProvince(lat, lng);
    if (province != null) {
      _setAddressAndNotify(province, lat, lng);
      return true;
    }

    _setAddressAndNotify(null, null, null);
    return false;
  }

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

  void _applyPosition(
    Position position, {
    required bool isLive,
    bool resolveOnlineAddress = true,
  }) {
    if (!position.latitude.isFinite || !position.longitude.isFinite) return;
    if (position.latitude == 0.0 && position.longitude == 0.0) return;

    _currentPosition = position;

    if (isLive) {
      _isUsingCachedLocation = false;
      _updateStatus(
        (position.accuracy > 0 && position.accuracy <= 100)
            ? GpsStatus.locked
            : GpsStatus.searching,
      );
      _saveCachedPositionThrottled(position);
    } else {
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

    // Populate 0ms offline street/province synchronously before async geocoding
    _applyInstantOfflineAddress(position.latitude, position.longitude);
    if (resolveOnlineAddress) {
      resolveAddress(position.latitude, position.longitude);
    }
  }

  void _startPositionStream() {
    _positionSubscription?.cancel();

    const locationSettings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 1,
    );

    try {
      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen(
        (Position position) => _applyPosition(position, isLive: true),
        onError: (Object error) => debugPrint('Location stream error: $error'),
      );
    } catch (e) {
      debugPrint('LocationService getPositionStream error: $e');
    }

    _loadOsLastKnownImmediate();
    getCurrentPosition();
  }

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

  Future<void> _saveAddressToLru(double lat, double lng, String address) async {
    final clean = address.trim();
    if (clean.isEmpty) return;

    _addressLru.removeWhere((e) {
      final d = Geolocator.distanceBetween(lat, lng, e.lat, e.lng);
      return d < 50.0 || (e.address == clean && d < 300.0);
    });
    _addressLru.insert(
      0,
      _CachedAddressEntry(lat: lat, lng: lng, address: clean),
    );
    if (_addressLru.length > _maxAddressLruEntries) {
      _addressLru.removeRange(_maxAddressLruEntries, _addressLru.length);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_addressLru.map((e) => e.toMap()).toList());
      await prefs.setString(_keyCachedAddrLru, encoded);
    } catch (_) {}
  }

  /// Fast <1ms connectivity check via native Android ConnectivityManager.
  Future<bool> _isNetworkOnline() async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      final online = await _networkChannel
          .invokeMethod<bool>('isOnline')
          .timeout(const Duration(milliseconds: 250));
      return online == true;
    } catch (_) {
      return false;
    }
  }

  /// 0ms offline-first address resolution (20-entry LRU cache + 63 Vietnam
  /// provinces), enriching online via Geocoding ONLY when native network is
  /// validated online and capped at a 2s timeout.
  Future<String?> resolveAddress(
    double latitude,
    double longitude, {
    bool force = false,
  }) async {
    if (!latitude.isFinite || !longitude.isFinite) return _currentAddress;

    // 0ms immediate local/province resolution
    _applyInstantOfflineAddress(latitude, longitude);

    if (_isResolvingAddress) {
      return _currentAddress;
    }

    final now = DateTime.now();
    final bool elapsed8s = _lastOnlineResolvedTime == null ||
        now.difference(_lastOnlineResolvedTime!).inSeconds >= 8;
    final bool movedOver25m = _lastOnlineResolvedLat == null ||
        _lastOnlineResolvedLng == null ||
        Geolocator.distanceBetween(
              latitude,
              longitude,
              _lastOnlineResolvedLat!,
              _lastOnlineResolvedLng!,
            ) >
            25;

    if (!force && !elapsed8s && !movedOver25m) {
      return _currentAddress;
    }

    // Skip HTTP geocoding immediately (<1ms) when offline or in Airplane mode
    if (!await _isNetworkOnline()) {
      return _currentAddress;
    }

    _isResolvingAddress = true;
    _lastOnlineResolvedTime = now;
    _lastOnlineResolvedLat = latitude;
    _lastOnlineResolvedLng = longitude;

    try {
      final geocoding = Geocoding();
      final placemarks = await geocoding
          .placemarkFromCoordinates(latitude, longitude)
          .timeout(const Duration(seconds: 2));

      if (placemarks.isNotEmpty) {
        final p = placemarks.first;
        final parts = <String>[];

        void addUniquePart(String? raw) {
          if (raw == null) return;
          final trimmed = raw.trim();
          if (trimmed.isEmpty || trimmed.contains('+')) return;

          for (final token in trimmed
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty && !s.contains('+'))) {
            final lower = token.toLowerCase();
            final isDuplicate = parts.any((existing) {
              final exLower = existing.toLowerCase();
              if (exLower == lower) return true;
              if (lower.length >= 3 && exLower.contains(lower)) return true;
              if (exLower.length >= 3 && lower.contains(exLower)) return true;
              return false;
            });
            if (!isDuplicate) parts.add(token);
          }
        }

        addUniquePart(p.street);
        addUniquePart(p.thoroughfare);
        addUniquePart(p.subLocality);
        addUniquePart(p.locality);
        addUniquePart(p.subAdministrativeArea);
        addUniquePart(p.administrativeArea);
        addUniquePart(p.country);

        if (parts.isNotEmpty) {
          final formatted = parts.join(', ');
          _setAddressAndNotify(formatted, latitude, longitude);
          _saveAddressToLru(latitude, longitude, formatted);
          return formatted;
        }
      }
    } catch (e) {
      debugPrint('LocationService geocoding skipped/timeout: $e');
    } finally {
      _isResolvingAddress = false;
    }

    return _currentAddress;
  }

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
          if (kIsWeb) return null;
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

  /// Force an immediate GPS fix (4s timeout, Web/permission guarded) and
  /// refresh the resolved address (cached / 63-province fallback / online).
  Future<void> refreshLocationNow() async {
    try {
      _ensureCompassStarted();

      final hasService = await Geolocator.isLocationServiceEnabled();
      if (!hasService) {
        _updateStatus(GpsStatus.disabled);
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        _updateStatus(GpsStatus.searching);
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
        return;
      }

      if (_positionSubscription == null) {
        _startPositionStream();
      }

      bool gotLiveFix = true;
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        ).then<Position?>((p) => p).timeout(
          const Duration(seconds: 4),
          onTimeout: () async {
            gotLiveFix = false;
            if (kIsWeb) return null;
            try {
              return await Geolocator.getLastKnownPosition();
            } catch (_) {
              return null;
            }
          },
        );
      } catch (e) {
        debugPrint('LocationService refreshLocationNow getCurrentPosition: $e');
      }

      if (position != null &&
          position.latitude.isFinite &&
          position.longitude.isFinite &&
          (position.latitude != 0.0 || position.longitude != 0.0)) {
        _applyPosition(
          position,
          isLive: gotLiveFix,
          resolveOnlineAddress: false,
        );
        await resolveAddress(position.latitude, position.longitude, force: true);
      } else if (_currentPosition != null) {
        _applyInstantOfflineAddress(
          _currentPosition!.latitude,
          _currentPosition!.longitude,
        );
        await resolveAddress(
          _currentPosition!.latitude,
          _currentPosition!.longitude,
          force: true,
        );
      }
    } catch (e) {
      debugPrint('LocationService refreshLocationNow error: $e');
    }
  }

  Future<bool> openLocationSettings() async {
    if (kIsWeb) return false;
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    if (kIsWeb) return false;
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

  /// Bilinear interpolation of EGM96 geoid undulation N (meters).
  static double estimateGeoidUndulation(double latitude, double longitude) {
    if (!latitude.isFinite || !longitude.isFinite) return 0.0;

    final lat = latitude.clamp(-90.0, 90.0);
    double lon = ((longitude + 180.0) % 360.0);
    if (lon < 0) lon += 360.0;
    lon -= 180.0;

    final rowF = (90.0 - lat) / 15.0;
    final r0 = rowF.floor().clamp(0, 12);
    final r1 = (r0 + 1).clamp(0, 12);
    final ty = rowF - r0;

    final colF = (lon + 180.0) / 15.0;
    final c0 = colF.floor() % 24;
    final c1 = (c0 + 1) % 24;
    final tx = colF - colF.floor();

    final top = _egm96Grid15[r0][c0] * (1.0 - tx) + _egm96Grid15[r0][c1] * tx;
    final bottom =
        _egm96Grid15[r1][c0] * (1.0 - tx) + _egm96Grid15[r1][c1] * tx;
    return top * (1.0 - ty) + bottom * ty;
  }

  /// Orthometric MSL altitude (rejects unavailable or noisy >50m indoor fixes).
  static double? effectiveAltitude(Position? position) {
    if (position == null || !position.altitude.isFinite) return null;
    if (position.altitude == 0.0 && position.altitudeAccuracy <= 0.0) {
      return null;
    }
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

    if (msl < 0.0 &&
        position.altitudeAccuracy.isFinite &&
        position.altitudeAccuracy > 0.0 &&
        msl + position.altitudeAccuracy >= 0.0) {
      msl = 0.0;
    }
    return msl;
  }

  static double _haversineKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const double earthRadiusKm = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final rLat1 = lat1 * math.pi / 180.0;
    final rLat2 = lat2 * math.pi / 180.0;
    final sinDLat = math.sin(dLat / 2.0);
    final sinDLng = math.sin(dLng / 2.0);
    final a = sinDLat * sinDLat +
        math.cos(rLat1) * math.cos(rLat2) * sinDLng * sinDLng;
    final c = 2.0 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1.0 - a)));
    return earthRadiusKm * c;
  }

  /// Offline 63-province Vietnam lookup (e.g. `"Hà Nội, Việt Nam"`).
  static String? lookupOfflineVietnamProvince(
    double latitude,
    double longitude,
  ) {
    if (!latitude.isFinite || !longitude.isFinite) return null;
    if (latitude < 7.0 ||
        latitude > 24.5 ||
        longitude < 101.0 ||
        longitude > 112.0) {
      return null;
    }

    _VietnamProvinceEntry? nearest;
    double bestKm = double.infinity;
    for (final entry in _vietnamProvinces) {
      final distKm = _haversineKm(latitude, longitude, entry.lat, entry.lng);
      if (distKm < bestKm) {
        bestKm = distKm;
        nearest = entry;
      }
    }

    if (nearest != null && bestKm <= 180.0) {
      return '${nearest.name}, Việt Nam';
    }
    return null;
  }

  static String formatCoordinates(Position? position) {
    if (position == null) return 'Chưa có tín hiệu GPS';
    return formatCoordinatesFromLatLng(position.latitude, position.longitude);
  }

  static String formatCoordinatesFromLatLng(double latitude, double longitude) {
    final latDir = latitude >= 0 ? 'N' : 'S';
    final lonDir = longitude >= 0 ? 'E' : 'W';
    return '${latitude.abs().toStringAsFixed(4)}° $latDir, ${longitude.abs().toStringAsFixed(4)}° $lonDir';
  }

  static String formatCoordinatesWithFormat(
    Position? pos,
    CoordinateFormat format,
  ) {
    if (pos == null) return 'Chưa có tín hiệu GPS';
    return formatCoordinatesFromLatLngWithFormat(
      pos.latitude,
      pos.longitude,
      format,
    );
  }

  static String formatCoordinatesFromLatLngWithFormat(
    double lat,
    double lng,
    CoordinateFormat format,
  ) {
    if (!lat.isFinite || !lng.isFinite) return 'Chưa có tín hiệu GPS';
    switch (format) {
      case CoordinateFormat.dec:
        return formatCoordinatesFromLatLng(lat, lng);
      case CoordinateFormat.dms:
        return '${_formatSingleDms(lat, 'N', 'S')}, ${_formatSingleDms(lng, 'E', 'W')}';
      case CoordinateFormat.utm:
        return _formatUtmWgs84(lat, lng);
    }
  }

  static String _formatSingleDms(double value, String posDir, String negDir) {
    final totalTenths = (value.abs() * 36000.0).round();
    final dir = (totalTenths == 0 || value >= 0) ? posDir : negDir;
    final deg = totalTenths ~/ 36000;
    final rem = totalTenths % 36000;
    final min = rem ~/ 600;
    final tenths = rem % 600;
    final secWhole = (tenths ~/ 10).toString().padLeft(2, '0');
    final secFrac = (tenths % 10).toString();
    return '$deg°${min.toString().padLeft(2, '0')}\'$secWhole.$secFrac"$dir';
  }

  static String _formatUtmWgs84(double lat, double lng) {
    if (lat < -80.0 || lat > 84.0) {
      return formatCoordinatesFromLatLng(lat, lng);
    }

    double lon = ((lng + 180.0) % 360.0);
    if (lon < 0) lon += 360.0;
    lon -= 180.0;

    int zoneNumber = ((lon + 180.0) / 6.0).floor() + 1;
    if (lat >= 56.0 && lat < 64.0 && lon >= 3.0 && lon < 12.0) {
      zoneNumber = 32;
    } else if (lat >= 72.0 && lat < 84.0) {
      if (lon >= 0.0 && lon < 9.0) {
        zoneNumber = 31;
      } else if (lon >= 9.0 && lon < 21.0) {
        zoneNumber = 33;
      } else if (lon >= 21.0 && lon < 33.0) {
        zoneNumber = 35;
      } else if (lon >= 33.0 && lon < 42.0) {
        zoneNumber = 37;
      }
    }
    zoneNumber = zoneNumber.clamp(1, 60);

    const String bandLetters = 'CDEFGHJKLMNPQRSTUVWX';
    final int bandIndex =
        (((lat + 80.0) / 8.0).floor()).clamp(0, bandLetters.length - 1);
    final String band = bandLetters[bandIndex];

    const double a = 6378137.0;
    const double f = 1.0 / 298.257223563;
    const double e2 = f * (2.0 - f);
    const double e4 = e2 * e2;
    const double e6 = e4 * e2;
    const double ePrime2 = e2 / (1.0 - e2);
    const double k0 = 0.9996;

    final double latRad = lat * math.pi / 180.0;
    final double lonOriginDeg = (zoneNumber - 1) * 6.0 - 180.0 + 3.0;
    final double dLonRad = (lon - lonOriginDeg) * math.pi / 180.0;

    final double sinLat = math.sin(latRad);
    final double cosLat = math.cos(latRad);
    final double tanLat = math.tan(latRad);

    final double n = a / math.sqrt(1.0 - e2 * sinLat * sinLat);
    final double t = tanLat * tanLat;
    final double c = ePrime2 * cosLat * cosLat;
    final double aTerm = cosLat * dLonRad;
    final double a2 = aTerm * aTerm;
    final double a3 = a2 * aTerm;
    final double a4 = a2 * a2;
    final double a5 = a4 * aTerm;
    final double a6 = a4 * a2;

    final double m = a *
        ((1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * latRad -
            (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) *
                math.sin(2.0 * latRad) +
            (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) *
                math.sin(4.0 * latRad) -
            (35.0 * e6 / 3072.0) * math.sin(6.0 * latRad));

    final double easting = k0 *
            n *
            (aTerm +
                (1.0 - t + c) * a3 / 6.0 +
                (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ePrime2) *
                    a5 /
                    120.0) +
        500000.0;

    double northing = k0 *
        (m +
            n *
                tanLat *
                (a2 / 2.0 +
                    (5.0 - t + 9.0 * c + 4.0 * c * c) * a4 / 24.0 +
                    (61.0 -
                            58.0 * t +
                            t * t +
                            600.0 * c -
                            330.0 * ePrime2) *
                        a6 /
                        720.0));
    if (lat < 0.0) {
      northing += 10000000.0;
    }

    return '$zoneNumber$band ${easting.round()}E ${northing.round()}N (UTM)';
  }

  static String formatAltitude(Position? position) {
    final alt = effectiveAltitude(position);
    return alt == null ? '--' : formatAltitudeFromNum(alt);
  }

  static String formatAltitudeFromNum(double altitude) => '${altitude.round()}m';

  static String formatHeading(double? heading) {
    if (heading == null || !heading.isFinite || heading < 0) return '';
    final deg = heading.round() % 360;
    const dirs = [
      'N (Bắc)',
      'NE (Đông Bắc)',
      'E (Đông)',
      'SE (Đông Nam)',
      'S (Nam)',
      'SW (Tây Nam)',
      'W (Tây)',
      'NW (Tây Bắc)',
    ];
    final idx = ((deg + 22.5) ~/ 45) % 8;
    return '$deg° ${dirs[idx]}';
  }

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
    _gnssSubscription?.cancel();
    _gnssSubscription = null;
    _levelSubscription?.cancel();
    _levelSubscription = null;
    _envSubscription?.cancel();
    _envSubscription = null;
    if (!_statusController.isClosed) _statusController.close();
    if (!_positionController.isClosed) _positionController.close();
    if (!_addressController.isClosed) _addressController.close();
    if (!_headingController.isClosed) _headingController.close();
    if (!_gnssController.isClosed) _gnssController.close();
    if (!_levelController.isClosed) _levelController.close();
    if (!_envController.isClosed) _envController.close();
  }
}
