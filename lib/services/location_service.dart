import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fulook/config/app_links.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_strings.dart';
import '../models/settings_model.dart';
import 'daily_reminder_service.dart';
import 'map_tile_cache_service.dart';
import 'weather_forecast_service.dart';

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
  final bool isProviderActive;
  final bool permissionGranted;
  final bool gpsProviderEnabled;
  final double? avgCn0DbHz;
  final String? unavailableReason;
  final DateTime? updatedAt;

  const GnssSnapshot({
    this.usedCount = 0,
    this.totalCount = 0,
    this.satellites = const [],
    this.isProviderActive = false,
    this.permissionGranted = true,
    this.gpsProviderEnabled = true,
    this.avgCn0DbHz,
    this.unavailableReason,
    this.updatedAt,
  });

  String get summary => totalCount > 0 ? '$usedCount/$totalCount' : '';
  bool get hasFix => usedCount > 0;

  Map<String, int> get constellationCounts {
    final counts = <String, int>{};
    for (final sat in satellites) {
      final key = sat.constellation.toLowerCase();
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return Map<String, int>.unmodifiable(counts);
  }

  int countByConstellation(String constellation) {
    final target = constellation.toLowerCase();
    int count = 0;
    for (final sat in satellites) {
      if (sat.constellation.toLowerCase() == target) count++;
    }
    return count;
  }

  int get gpsCount => countByConstellation('gps');
  int get glonassCount => countByConstellation('glonass');
  int get galileoCount => countByConstellation('galileo');
  int get beidouCount => countByConstellation('beidou');

  double? get computedAvgCn0DbHz {
    if (avgCn0DbHz != null && avgCn0DbHz!.isFinite && avgCn0DbHz! > 0) {
      return avgCn0DbHz;
    }
    double sum = 0.0;
    int count = 0;
    for (final sat in satellites) {
      if (sat.cn0.isFinite && sat.cn0 > 0) {
        sum += sat.cn0;
        count++;
      }
    }
    return count > 0 ? sum / count : null;
  }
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

/// User-bookmarked offline location with exact address & coordinates.
@immutable
class SavedPlace {
  final String id;
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final DateTime createdAt;

  const SavedPlace({
    required this.id,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'address': address,
        'latitude': latitude,
        'longitude': longitude,
        'createdAt': createdAt.toIso8601String(),
      };

  factory SavedPlace.fromMap(Map<String, dynamic> map) {
    final idRaw = map['id'];
    final nameRaw = map['name'];
    final addrRaw = map['address'];
    final latRaw = map['latitude'];
    final lngRaw = map['longitude'];
    final rawTs = map['createdAt'];

    DateTime parsedCreatedAt;
    if (rawTs is String) {
      parsedCreatedAt =
          DateTime.tryParse(rawTs) ?? DateTime.fromMillisecondsSinceEpoch(0);
    } else if (rawTs is num) {
      parsedCreatedAt = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt());
    } else {
      parsedCreatedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }

    final lat = (latRaw is num && latRaw.toDouble().isFinite)
        ? latRaw.toDouble()
        : 0.0;
    final lng = (lngRaw is num && lngRaw.toDouble().isFinite)
        ? lngRaw.toDouble()
        : 0.0;

    return SavedPlace(
      id: idRaw is String ? idRaw : '',
      name: nameRaw is String ? nameRaw : '',
      address: addrRaw is String ? addrRaw : '',
      latitude: lat,
      longitude: lng,
      createdAt: parsedCreatedAt,
    );
  }

  static SavedPlace? _tryFromDynamic(dynamic raw) {
    if (raw is! Map) return null;
    final typed = Map<String, dynamic>.from(raw);
    final latRaw = typed['latitude'];
    final lngRaw = typed['longitude'];
    final idRaw = typed['id'];
    if (idRaw is! String ||
        idRaw.isEmpty ||
        latRaw is! num ||
        lngRaw is! num ||
        !latRaw.toDouble().isFinite ||
        !lngRaw.toDouble().isFinite) {
      return null;
    }
    return SavedPlace.fromMap(typed);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedPlace &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          address == other.address &&
          latitude == other.latitude &&
          longitude == other.longitude &&
          createdAt == other.createdAt;

  @override
  int get hashCode =>
      Object.hash(id, name, address, latitude, longitude, createdAt);
}

/// Origin of an environmental pressure or temperature reading.
enum EnvironmentSource {
  none,
  hardwareSensor,
  weatherApi,
}

/// Hardware & live weather ambient environment telemetry (no fake fallbacks).
@immutable
class EnvironmentData {
  final double? temperatureC;
  final double? pressureHpa;
  final EnvironmentSource temperatureSource;
  final EnvironmentSource pressureSource;
  final String? temperatureUnavailableReason;
  final String? pressureUnavailableReason;
  final bool hasHardwareBarometer;
  final bool hasHardwareAmbientTemp;
  final DateTime? updatedAt;

  const EnvironmentData({
    this.temperatureC,
    this.pressureHpa,
    this.temperatureSource = EnvironmentSource.none,
    this.pressureSource = EnvironmentSource.none,
    this.temperatureUnavailableReason,
    this.pressureUnavailableReason,
    this.hasHardwareBarometer = false,
    this.hasHardwareAmbientTemp = false,
    this.updatedAt,
  });

  bool get hasTemperature =>
      temperatureC != null && temperatureC!.isFinite;

  bool get hasPressure =>
      pressureHpa != null && pressureHpa!.isFinite;

  bool get hasData => hasTemperature || hasPressure;

  String? get unavailableSummary {
    if (hasTemperature && hasPressure) return null;
    final parts = <String>[];
    if (!hasTemperature &&
        temperatureUnavailableReason != null &&
        temperatureUnavailableReason!.trim().isNotEmpty) {
      parts.add(temperatureUnavailableReason!.trim());
    }
    if (!hasPressure &&
        pressureUnavailableReason != null &&
        pressureUnavailableReason!.trim().isNotEmpty &&
        !parts.contains(pressureUnavailableReason!.trim())) {
      parts.add(pressureUnavailableReason!.trim());
    }
    if (parts.isEmpty) return null;
    return parts.join(' • ');
  }

  String get formattedTemperature =>
      hasTemperature ? '${temperatureC!.toStringAsFixed(1)}°C' : '';

  String get formattedPressure =>
      hasPressure ? '${pressureHpa!.round()} hPa' : '';

  String get formatted {
    final parts = <String>[];
    if (hasTemperature) {
      parts.add(formattedTemperature);
    }
    if (hasPressure) {
      parts.add(formattedPressure);
    }
    return parts.join(' • ');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EnvironmentData &&
          runtimeType == other.runtimeType &&
          temperatureC == other.temperatureC &&
          pressureHpa == other.pressureHpa &&
          temperatureSource == other.temperatureSource &&
          pressureSource == other.pressureSource &&
          temperatureUnavailableReason == other.temperatureUnavailableReason &&
          pressureUnavailableReason == other.pressureUnavailableReason &&
          hasHardwareBarometer == other.hasHardwareBarometer &&
          hasHardwareAmbientTemp == other.hasHardwareAmbientTemp &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
        temperatureC,
        pressureHpa,
        temperatureSource,
        pressureSource,
        temperatureUnavailableReason,
        pressureUnavailableReason,
        hasHardwareBarometer,
        hasHardwareAmbientTemp,
        updatedAt,
      );
}

/// Vertical reference datum for altitude readings.
enum AltitudeDatum {
  msl,
  wgs84,
  unavailable,
}

/// Strictly validated altitude reading with vertical datum & unavailability reason.
@immutable
class AltitudeReading {
  final double? meters;
  final double? accuracyMeters;
  final AltitudeDatum datum;
  final bool isValid;
  final String? unavailableReason;

  const AltitudeReading({
    this.meters,
    this.accuracyMeters,
    this.datum = AltitudeDatum.unavailable,
    this.isValid = false,
    this.unavailableReason,
  });

  String get formatted =>
      (isValid && meters != null && meters!.isFinite) ? '${meters!.round()}m' : '--';
}

/// Magnetometer calibration / availability status.
enum CompassAccuracyLevel {
  unavailable,
  uncalibrated,
  low,
  medium,
  high,
}

/// Result of device time, timezone, GPS service, and fake-GPS integrity checks.
@immutable
class DeviceSecurityCheckResult {
  final bool isSupportedPlatform;
  final bool isAutoTimeEnabled;
  final bool isAutoTimeZoneEnabled;
  final bool isLocationEnabled;
  final bool isMockLocationDetected;
  final bool isTimeDriftDetected;
  final int? gpsTimeDriftSeconds;
  final DateTime checkedAt;

  const DeviceSecurityCheckResult({
    this.isSupportedPlatform = false,
    this.isAutoTimeEnabled = true,
    this.isAutoTimeZoneEnabled = true,
    this.isLocationEnabled = true,
    this.isMockLocationDetected = false,
    this.isTimeDriftDetected = false,
    this.gpsTimeDriftSeconds,
    required this.checkedAt,
  });

  bool get _hasConfirmedTimeDrift =>
      isTimeDriftDetected && (!isAutoTimeEnabled || !isAutoTimeZoneEnabled);

  bool get isCompliant => !isMockLocationDetected && !_hasConfirmedTimeDrift;

  bool get needsDateSettings =>
      !isAutoTimeEnabled || !isAutoTimeZoneEnabled || _hasConfirmedTimeDrift;

  bool get needsLocationSettings => !isLocationEnabled;

  bool get needsDeveloperSettings => isMockLocationDetected;

  List<String> get violationReasons {
    final reasons = <String>[];
    if (!isAutoTimeEnabled) {
      reasons.add('Giờ thiết bị đang chỉnh tay — bật Thời gian tự động.');
    }
    if (!isAutoTimeZoneEnabled) {
      reasons.add('Múi giờ đang chỉnh tay — bật Múi giờ tự động.');
    }
    if (!isLocationEnabled) {
      reasons.add('Định vị GPS đang tắt — bật Vị trí.');
    }
    if (isMockLocationDetected) {
      reasons.add('Phát hiện giả lập GPS — tắt ứng dụng Fake GPS.');
    }
    if (_hasConfirmedTimeDrift) {
      reasons.add('Giờ thiết bị lệch giờ chuẩn — bật lại Giờ tự động.');
    }
    return reasons;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceSecurityCheckResult &&
          runtimeType == other.runtimeType &&
          isSupportedPlatform == other.isSupportedPlatform &&
          isAutoTimeEnabled == other.isAutoTimeEnabled &&
          isAutoTimeZoneEnabled == other.isAutoTimeZoneEnabled &&
          isLocationEnabled == other.isLocationEnabled &&
          isMockLocationDetected == other.isMockLocationDetected &&
          isTimeDriftDetected == other.isTimeDriftDetected &&
          gpsTimeDriftSeconds == other.gpsTimeDriftSeconds;

  @override
  int get hashCode => Object.hash(
        isSupportedPlatform,
        isAutoTimeEnabled,
        isAutoTimeZoneEnabled,
        isLocationEnabled,
        isMockLocationDetected,
        isTimeDriftDetected,
        gpsTimeDriftSeconds,
      );
}

class _VietnamProvinceEntry {
  final String name;
  final double lat;
  final double lng;

  const _VietnamProvinceEntry(this.name, this.lat, this.lng);
}

class _VietnamDistrictEntry {
  final String name;
  final String province;
  final double lat;
  final double lng;

  const _VietnamDistrictEntry(this.name, this.province, this.lat, this.lng);
}

class _OfflineGlobalPlaceEntry {
  final String address;
  final double lat;
  final double lng;
  final double radiusKm;

  const _OfflineGlobalPlaceEntry(
    this.address,
    this.lat,
    this.lng, {
    this.radiusKm = 55.0,
  });
}

class _ResolvedAddressCandidate {
  final String? houseNumber;
  final String? road;
  final String? ward;
  final String? district;
  final String? province;
  final String? formatted;

  const _ResolvedAddressCandidate({
    this.houseNumber,
    this.road,
    this.ward,
    this.district,
    this.province,
    this.formatted,
  });

  bool get hasHouseAndRoad =>
      houseNumber != null &&
      houseNumber!.isNotEmpty &&
      road != null &&
      road!.isNotEmpty;

  bool get hasRoad => road != null && road!.isNotEmpty;

  bool get hasAnyData =>
      hasHouseAndRoad ||
      hasRoad ||
      (ward != null && ward!.isNotEmpty) ||
      (district != null && district!.isNotEmpty) ||
      (province != null && province!.isNotEmpty) ||
      (formatted != null && formatted!.isNotEmpty);
}

class _CachedAddressEntry {
  final double lat;
  final double lng;
  final String? houseNumber;
  final String? road;
  final String? ward;
  final String? district;
  final String? province;
  final String address;

  const _CachedAddressEntry({
    required this.lat,
    required this.lng,
    this.houseNumber,
    this.road,
    this.ward,
    this.district,
    this.province,
    required this.address,
  });

  bool get hasStructuredAdmin =>
      (ward != null && ward!.isNotEmpty) ||
      (district != null && district!.isNotEmpty) ||
      (province != null && province!.isNotEmpty);

  bool get hasStructuredLocation =>
      (road != null && road!.isNotEmpty) || hasStructuredAdmin;

  Map<String, dynamic> toMap() => {
        'lat': lat,
        'lng': lng,
        if (houseNumber != null && houseNumber!.isNotEmpty)
          'houseNumber': houseNumber,
        if (road != null && road!.isNotEmpty) 'road': road,
        if (ward != null && ward!.isNotEmpty) 'ward': ward,
        if (district != null && district!.isNotEmpty) 'district': district,
        if (province != null && province!.isNotEmpty) 'province': province,
        'address': address,
      };

  static String? _cleanOpt(dynamic value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static _CachedAddressEntry? fromDynamic(dynamic raw) {
    if (raw is! Map) return null;
    final lat = raw['lat'];
    final lng = raw['lng'];
    final addrRaw = raw['address'] ?? raw['addr'];
    if (lat is num &&
        lng is num &&
        addrRaw is String &&
        lat.toDouble().isFinite &&
        lng.toDouble().isFinite &&
        addrRaw.trim().isNotEmpty) {
      final cleanAddr = addrRaw.trim();
      var houseNumber = _cleanOpt(raw['houseNumber']);
      var road = _cleanOpt(raw['road']);
      var ward = _cleanOpt(raw['ward']);
      var district = _cleanOpt(raw['district']);
      var province = _cleanOpt(raw['province']);
      if (road == null &&
          ward == null &&
          district == null &&
          province == null) {
        final parsed = LocationService._parseAddressComponents(cleanAddr);
        houseNumber ??= parsed.houseNumber;
        road ??= parsed.road;
        ward ??= parsed.ward;
        district ??= parsed.district;
        province ??= parsed.province;
      }
      return _CachedAddressEntry(
        lat: lat.toDouble(),
        lng: lng.toDouble(),
        houseNumber: houseNumber,
        road: road,
        ward: ward,
        district: district,
        province: province,
        address: cleanAddr,
      );
    }
    return null;
  }
}

/// Hardware GPS positioning, native magnetometer compass, EGM96 MSL altitude
/// correction, and offline-first reverse geocoding service.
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
  static const MethodChannel _envCtrlChannel =
      MethodChannel('com.fulook.fulook/env_ctrl');
  static const MethodChannel _geocoderChannel =
      MethodChannel('com.fulook.fulook/geocoder');
  static const MethodChannel _integrityChannel =
      MethodChannel('com.fulook.fulook/integrity');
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

  // Major urban Quận / Huyện / Thành phố centers across Vietnam for offline
  // district-level fallback (radius <= 8 km) when no LRU street entry is within 3 km.
  static const List<_VietnamDistrictEntry> _vietnamDistricts = [
    // Hà Nội (districts, towns, urban hubs & industrial zones)
    _VietnamDistrictEntry('Q. Ba Đình', 'Hà Nội', 21.0338, 105.8142),
    _VietnamDistrictEntry('Q. Hoàn Kiếm', 'Hà Nội', 21.0285, 105.8542),
    _VietnamDistrictEntry('Q. Hai Bà Trưng', 'Hà Nội', 21.0059, 105.8576),
    _VietnamDistrictEntry('Q. Đống Đa', 'Hà Nội', 21.0169, 105.8278),
    _VietnamDistrictEntry('Q. Tây Hồ', 'Hà Nội', 21.0715, 105.8195),
    _VietnamDistrictEntry('Q. Cầu Giấy', 'Hà Nội', 21.0362, 105.7906),
    _VietnamDistrictEntry('P. Mỹ Đình (Nam Từ Liêm)', 'Hà Nội', 21.0246, 105.7642),
    _VietnamDistrictEntry('P. Trung Hòa (Cầu Giấy)', 'Hà Nội', 21.0096, 105.7986),
    _VietnamDistrictEntry('KĐT Linh Đàm (Hoàng Mai)', 'Hà Nội', 20.9639, 105.8278),
    _VietnamDistrictEntry('KĐT Ciputra (Tây Hồ)', 'Hà Nội', 21.0808, 105.7929),
    _VietnamDistrictEntry('KĐT Vinhomes Ocean Park (Gia Lâm)', 'Hà Nội', 20.9922, 105.9467),
    _VietnamDistrictEntry('KĐT Vinhomes Smart City (Nam Từ Liêm)', 'Hà Nội', 21.0038, 105.7418),
    _VietnamDistrictEntry('Khu CNC Hòa Lạc (Thạch Thất)', 'Hà Nội', 21.0102, 105.5346),
    _VietnamDistrictEntry('KCN Bắc Thăng Long (Đông Anh)', 'Hà Nội', 21.1194, 105.7796),
    _VietnamDistrictEntry('Sân bay Nội Bài (Sóc Sơn)', 'Hà Nội', 21.2187, 105.8042),
    _VietnamDistrictEntry('Q. Thanh Xuân', 'Hà Nội', 20.9949, 105.8058),
    _VietnamDistrictEntry('Q. Hoàng Mai', 'Hà Nội', 20.9756, 105.8547),
    _VietnamDistrictEntry('Q. Long Biên', 'Hà Nội', 21.0398, 105.8935),
    _VietnamDistrictEntry('Q. Nam Từ Liêm', 'Hà Nội', 21.0169, 105.7544),
    _VietnamDistrictEntry('Q. Bắc Từ Liêm', 'Hà Nội', 21.0716, 105.7540),
    _VietnamDistrictEntry('Q. Hà Đông', 'Hà Nội', 20.9718, 105.7764),
    _VietnamDistrictEntry('H. Gia Lâm', 'Hà Nội', 21.0189, 105.9442),
    _VietnamDistrictEntry('H. Đông Anh', 'Hà Nội', 21.1376, 105.8477),
    _VietnamDistrictEntry('H. Thanh Trì', 'Hà Nội', 20.9411, 105.8453),
    _VietnamDistrictEntry('H. Sóc Sơn', 'Hà Nội', 21.2572, 105.8492),
    _VietnamDistrictEntry('H. Hoài Đức', 'Hà Nội', 21.0507, 105.7069),
    _VietnamDistrictEntry('H. Đan Phượng', 'Hà Nội', 21.0872, 105.6708),
    _VietnamDistrictEntry('H. Thường Tín', 'Hà Nội', 20.8706, 105.8586),
    _VietnamDistrictEntry('TX. Sơn Tây', 'Hà Nội', 21.1394, 105.5056),

    // TP. Hồ Chí Minh (districts, urban wards, airport & industrial hubs)
    _VietnamDistrictEntry('Quận 1', 'TP. Hồ Chí Minh', 10.7757, 106.7004),
    _VietnamDistrictEntry('P. Tân Định (Quận 1)', 'TP. Hồ Chí Minh', 10.7905, 106.6895),
    _VietnamDistrictEntry('KĐT Thủ Thiêm (TP. Thủ Đức)', 'TP. Hồ Chí Minh', 10.7720, 106.7215),
    _VietnamDistrictEntry('KĐT Phú Mỹ Hưng (Quận 7)', 'TP. Hồ Chí Minh', 10.7292, 106.7217),
    _VietnamDistrictEntry('Khu CNC TP.HCM (TP. Thủ Đức)', 'TP. Hồ Chí Minh', 10.8543, 106.7918),
    _VietnamDistrictEntry('KCX Tân Thuận (Quận 7)', 'TP. Hồ Chí Minh', 10.7495, 106.7347),
    _VietnamDistrictEntry('KCN Tân Tạo (Q. Bình Tân)', 'TP. Hồ Chí Minh', 10.7432, 106.5924),
    _VietnamDistrictEntry('KCN Hiệp Phước (H. Nhà Bè)', 'TP. Hồ Chí Minh', 10.6352, 106.7536),
    _VietnamDistrictEntry('Sân bay Tân Sơn Nhất (Q. Tân Bình)', 'TP. Hồ Chí Minh', 10.8185, 106.6588),
    _VietnamDistrictEntry('Quận 3', 'TP. Hồ Chí Minh', 10.7843, 106.6844),
    _VietnamDistrictEntry('Quận 4', 'TP. Hồ Chí Minh', 10.7578, 106.7013),
    _VietnamDistrictEntry('Quận 5', 'TP. Hồ Chí Minh', 10.7540, 106.6634),
    _VietnamDistrictEntry('Quận 6', 'TP. Hồ Chí Minh', 10.7481, 106.6352),
    _VietnamDistrictEntry('Quận 7', 'TP. Hồ Chí Minh', 10.7340, 106.7218),
    _VietnamDistrictEntry('Quận 8', 'TP. Hồ Chí Minh', 10.7241, 106.6286),
    _VietnamDistrictEntry('Quận 10', 'TP. Hồ Chí Minh', 10.7746, 106.6674),
    _VietnamDistrictEntry('Quận 11', 'TP. Hồ Chí Minh', 10.7629, 106.6501),
    _VietnamDistrictEntry('Quận 12', 'TP. Hồ Chí Minh', 10.8672, 106.6413),
    _VietnamDistrictEntry('Q. Bình Thạnh', 'TP. Hồ Chí Minh', 10.8106, 106.7091),
    _VietnamDistrictEntry('Q. Gò Vấp', 'TP. Hồ Chí Minh', 10.8387, 106.6653),
    _VietnamDistrictEntry('Q. Phú Nhuận', 'TP. Hồ Chí Minh', 10.7992, 106.6803),
    _VietnamDistrictEntry('Q. Tân Bình', 'TP. Hồ Chí Minh', 10.8015, 106.6526),
    _VietnamDistrictEntry('Q. Tân Phú', 'TP. Hồ Chí Minh', 10.7901, 106.6282),
    _VietnamDistrictEntry('Q. Bình Tân', 'TP. Hồ Chí Minh', 10.7652, 106.6038),
    _VietnamDistrictEntry('TP. Thủ Đức', 'TP. Hồ Chí Minh', 10.8494, 106.7537),
    _VietnamDistrictEntry('TP. Thủ Đức (Thảo Điền)', 'TP. Hồ Chí Minh', 10.8020, 106.7364),
    _VietnamDistrictEntry('TP. Thủ Đức (Tăng Nhơn Phú)', 'TP. Hồ Chí Minh', 10.8427, 106.7945),
    _VietnamDistrictEntry('H. Bình Chánh', 'TP. Hồ Chí Minh', 10.6874, 106.5939),
    _VietnamDistrictEntry('H. Hóc Môn', 'TP. Hồ Chí Minh', 10.8861, 106.5924),
    _VietnamDistrictEntry('H. Củ Chi', 'TP. Hồ Chí Minh', 10.9736, 106.4932),
    _VietnamDistrictEntry('H. Nhà Bè', 'TP. Hồ Chí Minh', 10.6952, 106.7385),

    // Đà Nẵng (districts, wards & industrial hubs)
    _VietnamDistrictEntry('Q. Hải Châu', 'Đà Nẵng', 16.0604, 108.2165),
    _VietnamDistrictEntry('Sân bay Đà Nẵng (Q. Hải Châu)', 'Đà Nẵng', 16.0439, 108.1994),
    _VietnamDistrictEntry('Khu CNC Đà Nẵng (H. Hòa Vang)', 'Đà Nẵng', 16.0912, 108.0815),
    _VietnamDistrictEntry('KCN Hòa Khánh (Q. Liên Chiểu)', 'Đà Nẵng', 16.0778, 108.1261),
    _VietnamDistrictEntry('P. Mỹ An (Q. Ngũ Hành Sơn)', 'Đà Nẵng', 16.0488, 108.2485),
    _VietnamDistrictEntry('Q. Thanh Khê', 'Đà Nẵng', 16.0637, 108.1873),
    _VietnamDistrictEntry('Q. Sơn Trà', 'Đà Nẵng', 16.0910, 108.2489),
    _VietnamDistrictEntry('Q. Ngũ Hành Sơn', 'Đà Nẵng', 16.0067, 108.2535),
    _VietnamDistrictEntry('Q. Liên Chiểu', 'Đà Nẵng', 16.0772, 108.1419),
    _VietnamDistrictEntry('Q. Cẩm Lệ', 'Đà Nẵng', 16.0138, 108.1945),
    _VietnamDistrictEntry('H. Hòa Vang', 'Đà Nẵng', 16.0044, 108.1173),

    // Hải Phòng (districts, port & industrial zones)
    _VietnamDistrictEntry('Q. Hồng Bàng', 'Hải Phòng', 20.8617, 106.6708),
    _VietnamDistrictEntry('Q. Ngô Quyền', 'Hải Phòng', 20.8554, 106.6967),
    _VietnamDistrictEntry('Q. Lê Chân', 'Hải Phòng', 20.8414, 106.6752),
    _VietnamDistrictEntry('Q. Hải An', 'Hải Phòng', 20.8342, 106.7336),
    _VietnamDistrictEntry('KKT Đình Vũ - Cát Hải', 'Hải Phòng', 20.8185, 106.7918),
    _VietnamDistrictEntry('KCN Tràng Duệ (H. An Dương)', 'Hải Phòng', 20.8371, 106.5642),
    _VietnamDistrictEntry('KCN VSIP Hải Phòng (H. Thủy Nguyên)', 'Hải Phòng', 20.9038, 106.6762),
    _VietnamDistrictEntry('Q. Kiến An', 'Hải Phòng', 20.8069, 106.6286),
    _VietnamDistrictEntry('Q. Đồ Sơn', 'Hải Phòng', 20.7278, 106.7745),
    _VietnamDistrictEntry('Q. Dương Kinh', 'Hải Phòng', 20.7852, 106.7042),
    _VietnamDistrictEntry('H. Thủy Nguyên', 'Hải Phòng', 20.9293, 106.6739),
    _VietnamDistrictEntry('H. An Dương', 'Hải Phòng', 20.8639, 106.6056),

    // Cần Thơ (districts & industrial zones)
    _VietnamDistrictEntry('Q. Ninh Kiều', 'Cần Thơ', 10.0342, 105.7720),
    _VietnamDistrictEntry('KCN Trà Nóc (Q. Bình Thủy)', 'Cần Thơ', 10.1045, 105.7068),
    _VietnamDistrictEntry('Sân bay Cần Thơ (Q. Bình Thủy)', 'Cần Thơ', 10.0851, 105.7119),
    _VietnamDistrictEntry('Q. Bình Thủy', 'Cần Thơ', 10.0725, 105.7419),
    _VietnamDistrictEntry('Q. Cái Răng', 'Cần Thơ', 10.0047, 105.7748),
    _VietnamDistrictEntry('Q. Ô Môn', 'Cần Thơ', 10.1142, 105.6223),
    _VietnamDistrictEntry('Q. Thốt Nốt', 'Cần Thơ', 10.2683, 105.5356),
    _VietnamDistrictEntry('H. Phong Điền', 'Cần Thơ', 10.0024, 105.6673),

    // Bình Dương (cities/districts & industrial zones)
    _VietnamDistrictEntry('TP. Thủ Dầu Một', 'Bình Dương', 10.9804, 106.6519),
    _VietnamDistrictEntry('KCN VSIP I (TP. Thuận An)', 'Bình Dương', 10.9412, 106.7275),
    _VietnamDistrictEntry('KCN VSIP II (TP. Thủ Dầu Một)', 'Bình Dương', 11.0697, 106.6911),
    _VietnamDistrictEntry('KCN Mỹ Phước (TP. Bến Cát)', 'Bình Dương', 11.1356, 106.6053),
    _VietnamDistrictEntry('KCN Sóng Thần (TP. Dĩ An)', 'Bình Dương', 10.8924, 106.7481),
    _VietnamDistrictEntry('TP. Dĩ An', 'Bình Dương', 10.9068, 106.7695),
    _VietnamDistrictEntry('TP. Thuận An', 'Bình Dương', 10.9333, 106.7069),
    _VietnamDistrictEntry('TP. Tân Uyên', 'Bình Dương', 11.0692, 106.7793),
    _VietnamDistrictEntry('TP. Bến Cát', 'Bình Dương', 11.1583, 106.5978),
    _VietnamDistrictEntry('H. Bàu Bàng', 'Bình Dương', 11.2464, 106.6189),

    // Đồng Nai (cities/districts & industrial zones)
    _VietnamDistrictEntry('TP. Biên Hòa', 'Đồng Nai', 10.9574, 106.8427),
    _VietnamDistrictEntry('KCN Amata (TP. Biên Hòa)', 'Đồng Nai', 10.9347, 106.8837),
    _VietnamDistrictEntry('KCN Nhơn Trạch (H. Nhơn Trạch)', 'Đồng Nai', 10.7186, 106.9214),
    _VietnamDistrictEntry('Sân bay Long Thành (H. Long Thành)', 'Đồng Nai', 10.7712, 107.0642),
    _VietnamDistrictEntry('TP. Long Khánh', 'Đồng Nai', 10.9358, 107.2422),
    _VietnamDistrictEntry('H. Long Thành', 'Đồng Nai', 10.7858, 106.9531),
    _VietnamDistrictEntry('H. Nhơn Trạch', 'Đồng Nai', 10.6975, 106.8858),
    _VietnamDistrictEntry('H. Trảng Bom', 'Đồng Nai', 10.9536, 107.0056),
    _VietnamDistrictEntry('H. Vĩnh Cửu', 'Đồng Nai', 11.0564, 106.9936),

    // Bà Rịa - Vũng Tàu
    _VietnamDistrictEntry('TP. Vũng Tàu', 'Bà Rịa - Vũng Tàu', 10.3460, 107.0843),
    _VietnamDistrictEntry('TP. Bà Rịa', 'Bà Rịa - Vũng Tàu', 10.4964, 107.1683),
    _VietnamDistrictEntry('TX. Phú Mỹ', 'Bà Rịa - Vũng Tàu', 10.5892, 107.0539),
    _VietnamDistrictEntry('H. Long Điền', 'Bà Rịa - Vũng Tàu', 10.4317, 107.2119),

    // Bắc Ninh & Bắc Giang
    _VietnamDistrictEntry('TP. Bắc Ninh', 'Bắc Ninh', 21.1861, 106.0763),
    _VietnamDistrictEntry('TP. Từ Sơn', 'Bắc Ninh', 21.1167, 105.9614),
    _VietnamDistrictEntry('H. Yên Phong', 'Bắc Ninh', 21.2019, 105.9736),
    _VietnamDistrictEntry('TX. Quế Võ', 'Bắc Ninh', 21.1492, 106.1614),
    _VietnamDistrictEntry('TP. Bắc Giang', 'Bắc Giang', 21.2731, 106.1946),
    _VietnamDistrictEntry('TX. Việt Yên', 'Bắc Giang', 21.2739, 106.1014),

    // Quảng Ninh
    _VietnamDistrictEntry('TP. Hạ Long', 'Quảng Ninh', 20.9599, 107.0425),
    _VietnamDistrictEntry('TP. Cẩm Phả', 'Quảng Ninh', 21.0106, 107.2856),
    _VietnamDistrictEntry('TP. Uông Bí', 'Quảng Ninh', 21.0358, 106.7731),
    _VietnamDistrictEntry('TP. Móng Cái', 'Quảng Ninh', 21.5247, 107.9661),

    // Red River Delta & Northern Midlands
    _VietnamDistrictEntry('TP. Hải Dương', 'Hải Dương', 20.9373, 106.3146),
    _VietnamDistrictEntry('TP. Chí Linh', 'Hải Dương', 21.1328, 106.3942),
    _VietnamDistrictEntry('TP. Hưng Yên', 'Hưng Yên', 20.6464, 106.0511),
    _VietnamDistrictEntry('TX. Mỹ Hào', 'Hưng Yên', 20.9278, 106.1022),
    _VietnamDistrictEntry('H. Văn Giang', 'Hưng Yên', 20.9350, 105.9417),
    _VietnamDistrictEntry('TP. Vĩnh Yên', 'Vĩnh Phúc', 21.3089, 105.6049),
    _VietnamDistrictEntry('TP. Phúc Yên', 'Vĩnh Phúc', 21.2367, 105.7044),
    _VietnamDistrictEntry('TP. Thái Nguyên', 'Thái Nguyên', 21.5942, 105.8482),
    _VietnamDistrictEntry('TP. Phổ Yên', 'Thái Nguyên', 21.4175, 105.8628),
    _VietnamDistrictEntry('TP. Sông Công', 'Thái Nguyên', 21.4847, 105.8475),
    _VietnamDistrictEntry('TP. Việt Trì', 'Phú Thọ', 21.3227, 105.4020),
    _VietnamDistrictEntry('TP. Nam Định', 'Nam Định', 20.4388, 106.1621),
    _VietnamDistrictEntry('TP. Ninh Bình', 'Ninh Bình', 20.2506, 105.9745),
    _VietnamDistrictEntry('TP. Tam Điệp', 'Ninh Bình', 20.1603, 105.9258),
    _VietnamDistrictEntry('TP. Thái Bình', 'Thái Bình', 20.4463, 106.3366),
    _VietnamDistrictEntry('TP. Phủ Lý', 'Hà Nam', 20.5411, 105.9229),
    _VietnamDistrictEntry('TP. Hòa Bình', 'Hòa Bình', 20.8133, 105.3383),
    _VietnamDistrictEntry('TP. Lào Cai', 'Lào Cai', 22.4809, 103.9755),
    _VietnamDistrictEntry('TX. Sa Pa', 'Lào Cai', 22.3364, 103.8438),
    _VietnamDistrictEntry('TP. Lạng Sơn', 'Lạng Sơn', 21.8537, 106.7615),

    // North & South Central Coast
    _VietnamDistrictEntry('TP. Thanh Hóa', 'Thanh Hóa', 19.8067, 105.7852),
    _VietnamDistrictEntry('TP. Sầm Sơn', 'Thanh Hóa', 19.7444, 105.9017),
    _VietnamDistrictEntry('TP. Vinh', 'Nghệ An', 18.6796, 105.6813),
    _VietnamDistrictEntry('TP. Hà Tĩnh', 'Hà Tĩnh', 18.3428, 105.9057),
    _VietnamDistrictEntry('TP. Đồng Hới', 'Quảng Bình', 17.4689, 106.6223),
    _VietnamDistrictEntry('TP. Đông Hà', 'Quảng Trị', 16.8163, 107.1003),
    _VietnamDistrictEntry('TP. Huế', 'Thừa Thiên Huế', 16.4637, 107.5909),
    _VietnamDistrictEntry('TX. Hương Thủy', 'Thừa Thiên Huế', 16.4044, 107.6844),
    _VietnamDistrictEntry('TP. Tam Kỳ', 'Quảng Nam', 15.5736, 108.4740),
    _VietnamDistrictEntry('TP. Hội An', 'Quảng Nam', 15.8801, 108.3380),
    _VietnamDistrictEntry('TX. Điện Bàn', 'Quảng Nam', 15.8919, 108.2489),
    _VietnamDistrictEntry('TP. Quảng Ngãi', 'Quảng Ngãi', 15.1214, 108.8044),
    _VietnamDistrictEntry('TP. Quy Nhơn', 'Bình Định', 13.7830, 109.2197),
    _VietnamDistrictEntry('TP. Tuy Hòa', 'Phú Yên', 13.0955, 109.3209),
    _VietnamDistrictEntry('TP. Nha Trang', 'Khánh Hòa', 12.2388, 109.1967),
    _VietnamDistrictEntry('TP. Cam Ranh', 'Khánh Hòa', 11.9214, 109.1591),
    _VietnamDistrictEntry('TX. Ninh Hòa', 'Khánh Hòa', 12.4936, 109.1244),
    _VietnamDistrictEntry('TP. Phan Rang - Tháp Chàm', 'Ninh Thuận', 11.5643, 108.9886),
    _VietnamDistrictEntry('TP. Phan Thiết', 'Bình Thuận', 10.9289, 108.1021),

    // Central Highlands
    _VietnamDistrictEntry('TP. Pleiku', 'Gia Lai', 13.9833, 108.0000),
    _VietnamDistrictEntry('TP. Buôn Ma Thuột', 'Đắk Lắk', 12.6667, 108.0500),
    _VietnamDistrictEntry('TP. Đà Lạt', 'Lâm Đồng', 11.9404, 108.4583),
    _VietnamDistrictEntry('TP. Bảo Lộc', 'Lâm Đồng', 11.5480, 107.8077),

    // Mekong Delta & Southeast
    _VietnamDistrictEntry('TP. Tây Ninh', 'Tây Ninh', 11.3100, 106.0983),
    _VietnamDistrictEntry('TP. Tân An', 'Long An', 10.5359, 106.4137),
    _VietnamDistrictEntry('H. Đức Hòa', 'Long An', 10.8739, 106.4339),
    _VietnamDistrictEntry('H. Bến Lức', 'Long An', 10.6358, 106.4892),
    _VietnamDistrictEntry('TP. Mỹ Tho', 'Tiền Giang', 10.3600, 106.3600),
    _VietnamDistrictEntry('TP. Bến Tre', 'Bến Tre', 10.2433, 106.3756),
    _VietnamDistrictEntry('TP. Vĩnh Long', 'Vĩnh Long', 10.2537, 105.9722),
    _VietnamDistrictEntry('TP. Cao Lãnh', 'Đồng Tháp', 10.4570, 105.6325),
    _VietnamDistrictEntry('TP. Long Xuyên', 'An Giang', 10.3864, 105.4352),
    _VietnamDistrictEntry('TP. Châu Đốc', 'An Giang', 10.7019, 105.1181),
    _VietnamDistrictEntry('TP. Rạch Giá', 'Kiên Giang', 10.0125, 105.0809),
    _VietnamDistrictEntry('TP. Phú Quốc', 'Kiên Giang', 10.2175, 103.9597),
    _VietnamDistrictEntry('TP. Sóc Trăng', 'Sóc Trăng', 9.6037, 105.9800),
    _VietnamDistrictEntry('TP. Bạc Liêu', 'Bạc Liêu', 9.2941, 105.7278),
    _VietnamDistrictEntry('TP. Cà Mau', 'Cà Mau', 9.1768, 105.1524),
  ];

  // Offline international hub/landmark fallback so non-VN positions & emulators
  // still display a human-readable location name without network access.
  static const List<_OfflineGlobalPlaceEntry> _globalPlaces = [
    _OfflineGlobalPlaceEntry('Amphitheatre Pkwy, Mountain View, California', 37.4220, -122.0840, radiusKm: 2.0),
    _OfflineGlobalPlaceEntry('Mountain View, California, Hoa Kỳ', 37.3861, -122.0839, radiusKm: 40.0),
    _OfflineGlobalPlaceEntry('San Jose, California, Hoa Kỳ', 37.3382, -121.8863, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('San Francisco, California, Hoa Kỳ', 37.7749, -122.4194, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Los Angeles, California, Hoa Kỳ', 34.0522, -118.2437, radiusKm: 75.0),
    _OfflineGlobalPlaceEntry('Seattle, Washington, Hoa Kỳ', 47.6062, -122.3321, radiusKm: 60.0),
    _OfflineGlobalPlaceEntry('New York, Hoa Kỳ', 40.7128, -74.0060, radiusKm: 75.0),
    _OfflineGlobalPlaceEntry('Toronto, Canada', 43.6532, -79.3832, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Tokyo, Nhật Bản', 35.6762, 139.6503, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Osaka, Nhật Bản', 34.6937, 135.5023, radiusKm: 60.0),
    _OfflineGlobalPlaceEntry('Seoul, Hàn Quốc', 37.5665, 126.9780, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Busan, Hàn Quốc', 35.1796, 129.0756, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Đài Bắc, Đài Loan', 25.0330, 121.5654, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Hồng Kông', 22.3193, 114.1694, radiusKm: 45.0),
    _OfflineGlobalPlaceEntry('Thâm Quyến, Quảng Đông, Trung Quốc', 22.5431, 114.0579, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Quảng Châu, Quảng Đông, Trung Quốc', 23.1291, 113.2644, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Thượng Hải, Trung Quốc', 31.2304, 121.4737, radiusKm: 75.0),
    _OfflineGlobalPlaceEntry('Bắc Kinh, Trung Quốc', 39.9042, 116.4074, radiusKm: 75.0),
    _OfflineGlobalPlaceEntry('Singapore', 1.3521, 103.8198, radiusKm: 45.0),
    _OfflineGlobalPlaceEntry('Kuala Lumpur, Malaysia', 3.1390, 101.6869, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Bangkok, Thái Lan', 13.7563, 100.5018, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Chiang Mai, Thái Lan', 18.7883, 98.9853, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Phnom Penh, Campuchia', 11.5564, 104.9282, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Siem Reap, Campuchia', 13.3633, 103.8564, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Viêng Chăn, Lào', 17.9757, 102.6331, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('Jakarta, Indonesia', -6.2088, 106.8456, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Manila, Philippines', 14.5995, 120.9842, radiusKm: 55.0),
    _OfflineGlobalPlaceEntry('London, Vương quốc Anh', 51.5072, -0.1276, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Paris, Pháp', 48.8566, 2.3522, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Berlin, Đức', 52.5200, 13.4050, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Dubai, UAE', 25.2048, 55.2708, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Sydney, Úc', -33.8688, 151.2093, radiusKm: 65.0),
    _OfflineGlobalPlaceEntry('Melbourne, Úc', -37.8136, 144.9631, radiusKm: 65.0),
  ];

  static const String _keyCachedLat = 'fulook_cached_lat';
  static const String _keyCachedLng = 'fulook_cached_lng';
  static const String _keyCachedAlt = 'fulook_cached_alt';
  static const String _keyCachedAltAcc = 'fulook_cached_alt_acc';
  static const String _keyCachedAcc = 'fulook_cached_acc';
  static const String _keyCachedTs = 'fulook_cached_ts';
  static const String _keyCachedAddrLat = 'fulook_cached_addr_lat';
  static const String _keyCachedAddrLng = 'fulook_cached_addr_lng';
  static const String _keyCachedAddress = 'fulook_cached_address';
  static const String _keyCachedAddrLru = 'fulook_cached_addr_lru';
  static const String _keySavedPlaces = 'fulook_saved_places';
  static const String _keyAnchorLat = 'fulook_anchor_lat';
  static const String _keyAnchorLng = 'fulook_anchor_lng';
  static const String _keyAnchorLabel = 'fulook_anchor_label';
  static const String _keyCachedWeatherLat = 'fulook_cached_weather_lat';
  static const String _keyCachedWeatherLng = 'fulook_cached_weather_lng';
  static const String _keyCachedWeatherTemp = 'fulook_cached_weather_temp';
  static const String _keyCachedWeatherPressure =
      'fulook_cached_weather_pressure';
  static const String _keyCachedWeatherTs = 'fulook_cached_weather_ts';
  static const int _maxAddressLruEntries = 500;
  static const double maxTrustedAltitudeAccuracyM = 30.0;
  static const Duration weatherCacheTtl = Duration(minutes: 20);
  static const double weatherCacheRadiusKm = 1.5;
  static const Duration _weatherFailureCooldown = Duration(seconds: 30);
  static const Duration _weatherRequestTimeout = Duration(seconds: 4);
  static const Duration _onlineStatusCacheTtl = Duration(seconds: 3);
  static const Duration _nominatimFailureCooldown = Duration(seconds: 45);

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
  final List<SavedPlace> _savedPlaces = [];
  int _savedPlaceIdSeq = 0;
  int _savedPlacesEpoch = 0;
  int _anchorEpoch = 0;
  int _addressLruEpoch = 0;
  double? _anchorLatitude;
  double? _anchorLongitude;
  String? _anchorLabel;

  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<dynamic>? _compassSubscription;
  StreamSubscription<dynamic>? _gnssSubscription;
  StreamSubscription<dynamic>? _levelSubscription;
  StreamSubscription<dynamic>? _envSubscription;
  int _compassUncalibratedStreak = 0;
  bool _compassUnavailable = false;
  CompassAccuracyLevel _compassAccuracy = CompassAccuracyLevel.medium;
  bool _compassIsTrueNorth = false;
  bool _gnssUnavailable = false;
  final Set<String> _gnssHolders = <String>{};
  bool _levelUnavailable = false;
  bool _envUnavailable = false;
  bool _envMonitoringActive = false;
  Timer? _nativeEnvFetchTimer;
  Completer<Map<String, dynamic>?>? _nativeEnvFetchCompleter;
  Future<void>? _nativeEnvFetchInFlight;
  static const Duration _dailyReminderRefreshThrottle = Duration(minutes: 5);
  DateTime? _lastDailyReminderRefreshAt;
  String? _lastSavedForecastPlace;
  Timer? _securityCheckTimer;
  Completer<Map<String, dynamic>?>? _securityCheckCompleter;
  Future<DeviceSecurityCheckResult>? _securityCheckInFlight;
  Future<bool>? _permissionCheckInFlight;
  Future<LocationPermission>? _permissionRequestInFlight;

  double? _nativeHardwarePressureHpa;
  double? _nativeHardwareAmbientTempC;
  bool _nativeHasBarometer = false;
  bool _nativeHasAmbientTemp = false;
  bool _lastWeatherFailed = false;

  double? _nativeMslLat;
  double? _nativeMslLng;
  double? _nativeMslRawAlt;
  double? _nativeMslAltitudeMeters;
  double? _nativeMslAccuracyMeters;

  double? _weatherCacheLat;
  double? _weatherCacheLng;
  double? _weatherCacheTempC;
  double? _weatherCachePressureHpa;
  DateTime? _weatherCacheTime;
  DateTime? _lastWeatherFailureTime;
  Future<void>? _weatherFetchInFlight;
  Future<({double? temperatureC, double? pressureHpa})?> Function(
      double lat, double lng)? _weatherFetcherOverride;

  bool _hasLiveStreamPosition = false;
  DateTime? _lastLiveAcceptedAt;
  Position? _pendingJumpCandidate;
  DateTime? _pendingJumpCandidateAt;
  bool _isApproximateLocation = false;
  final ValueNotifier<bool> approximateLocationNotifier =
      ValueNotifier<bool>(false);
  bool get isApproximateLocation => _isApproximateLocation;
  DateTime? _lastPositionCacheTime;
  double? _lastCachedPosLat;
  double? _lastCachedPosLng;
  int _lastHeadingEmitMs = 0;
  int _lastLevelEmitMs = 0;
  bool _hasLevelReading = false;
  bool _mockLocationObservedInStream = false;
  DateTime? _lastMockStreamSeenAt;
  bool _streamTimeDriftDetected = false;
  int? _lastStreamDriftSeconds;
  int _driftBadStreak = 0;
  int _lastDriftFixMs = 0;
  DeviceSecurityCheckResult _currentDeviceSecurity = DeviceSecurityCheckResult(
    checkedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );
  @visibleForTesting
  DeviceSecurityCheckResult? debugSecurityCheckOverride;
  double? _cachedAnchorDistALat;
  double? _cachedAnchorDistALng;
  double? _cachedAnchorDistTLat;
  double? _cachedAnchorDistTLng;
  ({double meters, double bearingDeg, String formatted})?
      _cachedAnchorDistResult;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();
  final _addressController = StreamController<String?>.broadcast();
  final _savedPlacesController = StreamController<List<SavedPlace>>.broadcast();
  final _anchorController = StreamController<bool>.broadcast();
  final _deviceSecurityController =
      StreamController<DeviceSecurityCheckResult>.broadcast();
  late final StreamController<double?> _headingController =
      StreamController<double?>.broadcast(
    onListen: _ensureCompassStarted,
    onCancel: stopCompass,
  );
  late final StreamController<GnssSnapshot> _gnssController =
      StreamController<GnssSnapshot>.broadcast(onListen: _ensureGnssStarted);
  late final StreamController<LevelReading> _levelController =
      StreamController<LevelReading>.broadcast(
    onListen: _ensureLevelStarted,
    onCancel: stopLevelMonitoring,
  );
  late final StreamController<EnvironmentData> _envController =
      StreamController<EnvironmentData>.broadcast(
    onListen: _ensureEnvStarted,
    onCancel: _onEnvStreamCancel,
  );

  Position? get currentPosition => _currentPosition;
  String? get currentAddress => _currentAddress;
  double? get compassHeading => _compassHeading;
  GpsStatus get gpsStatus => _gpsStatus;
  GnssSnapshot get currentGnss => _currentGnss;
  LevelReading get currentLevel => _currentLevel;
  EnvironmentData get currentEnvironment => _currentEnvironment;
  bool get isUsingCachedLocation => _isUsingCachedLocation;
  List<SavedPlace> get savedPlaces => List<SavedPlace>.unmodifiable(_savedPlaces);
  double? get anchorLatitude => _anchorLatitude;
  double? get anchorLongitude => _anchorLongitude;
  String? get anchorLabel => _anchorLabel;
  bool get hasDistanceAnchor =>
      _anchorLatitude != null &&
      _anchorLongitude != null &&
      _anchorLatitude!.isFinite &&
      _anchorLongitude!.isFinite;

  bool get isGpsLocked =>
      !_isUsingCachedLocation &&
      _gpsStatus == GpsStatus.locked &&
      _currentPosition != null &&
      (_currentPosition!.accuracy > 0 && _currentPosition!.accuracy <= 100);

  bool get hasCompassHardware => !_compassUnavailable;
  bool get hasLevelHardware => !_levelUnavailable;
  CompassAccuracyLevel get compassAccuracy => _compassAccuracy;
  bool get isCompassUncalibrated =>
      _compassAccuracy == CompassAccuracyLevel.uncalibrated ||
      _compassAccuracy == CompassAccuracyLevel.low;
  bool get isCompassTrueNorth => _compassIsTrueNorth;

  String? get compassUnavailableReason {
    if (_compassUnavailable ||
        _compassAccuracy == CompassAccuracyLevel.unavailable) {
      return AppStrings.t(
        'Thiết bị không có cảm biến la bàn (từ kế)',
        'Device has no compass sensor (magnetometer)',
      );
    }
    if (_compassAccuracy == CompassAccuracyLevel.uncalibrated) {
      return AppStrings.t(
        'La bàn chưa hiệu chuẩn — xoay máy hình số 8 để lấy hướng chuẩn',
        'Compass uncalibrated — move device in a figure-8 to calibrate',
      );
    }
    if (_compassAccuracy == CompassAccuracyLevel.low) {
      return AppStrings.t(
        'Độ chính xác la bàn thấp — tránh gần kim loại hoặc nguồn từ',
        'Low compass accuracy — avoid nearby metal or magnetic sources',
      );
    }
    if (_compassHeading == null) {
      return AppStrings.t(
        'Đang đọc cảm biến la bàn...',
        'Reading compass sensor...',
      );
    }
    return null;
  }

  AltitudeReading get currentAltitudeReading {
    final pos = _currentPosition;
    final hasNativeMsl = pos != null &&
        _nativeMslAltitudeMeters != null &&
        _nativeMslLat != null &&
        _nativeMslLng != null &&
        _nativeMslRawAlt != null &&
        (pos.latitude - _nativeMslLat!).abs() < 1e-6 &&
        (pos.longitude - _nativeMslLng!).abs() < 1e-6 &&
        (pos.altitude - _nativeMslRawAlt!).abs() < 0.05;
    return evaluateAltitude(
      pos,
      nativeMslMeters: hasNativeMsl ? _nativeMslAltitudeMeters : null,
      nativeMslAccuracyMeters: hasNativeMsl ? _nativeMslAccuracyMeters : null,
      nativeDatum: hasNativeMsl ? AltitudeDatum.msl : null,
    );
  }

  String? get altitudeUnavailableReason => currentAltitudeReading.unavailableReason;

  Stream<GpsStatus> get statusStream => _statusController.stream;
  Stream<Position> get positionStream => _positionController.stream;
  Stream<String?> get addressStream => _addressController.stream;
  Stream<List<SavedPlace>> get savedPlacesStream =>
      _savedPlacesController.stream;
  Stream<bool> get anchorStream => _anchorController.stream;
  Stream<double?> get headingStream => _headingController.stream;
  Stream<GnssSnapshot> get gnssStream => _gnssController.stream;
  Stream<LevelReading> get levelStream => _levelController.stream;
  Stream<EnvironmentData> get environmentStream => _envController.stream;
  Stream<DeviceSecurityCheckResult> get deviceSecurityStream =>
      _deviceSecurityController.stream;
  DeviceSecurityCheckResult get currentDeviceSecurity =>
      debugSecurityCheckOverride ?? _currentDeviceSecurity;

  /// Cancel any in-flight native device security / integrity probe timer.
  void cancelDeviceSecurityCheck() {
    _securityCheckTimer?.cancel();
    _securityCheckTimer = null;
    final completer = _securityCheckCompleter;
    _securityCheckCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    _securityCheckInFlight = null;
  }

  /// Verify device Auto Time, Auto Timezone, Location enabled, Fake GPS / Mock
  /// Location, and GPS satellite UTC clock drift.
  Future<DeviceSecurityCheckResult> checkDeviceSecurityNow() async {
    final override = debugSecurityCheckOverride;
    if (override != null) {
      _emitDeviceSecurityIfUpdated(override);
      return override;
    }

    final existing = _securityCheckInFlight;
    if (existing != null) {
      return existing;
    }

    final future = _performDeviceSecurityCheck();
    _securityCheckInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_securityCheckInFlight, future)) {
        _securityCheckInFlight = null;
      }
    }
  }

  Future<DeviceSecurityCheckResult> _performDeviceSecurityCheck() async {
    final now = DateTime.now();
    final completer = Completer<Map<String, dynamic>?>();
      _securityCheckCompleter = completer;
      _securityCheckTimer?.cancel();
      late final Timer timer;
      timer = Timer(const Duration(milliseconds: 800), () {
        if (identical(_securityCheckTimer, timer)) {
          _securityCheckTimer = null;
        }
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      });
      _securityCheckTimer = timer;

      _integrityChannel
          .invokeMapMethod<String, dynamic>('checkDeviceTimeAndGpsIntegrity')
          .then((raw) {
        if (identical(_securityCheckTimer, timer)) {
          timer.cancel();
          _securityCheckTimer = null;
        }
        if (!completer.isCompleted) {
          completer.complete(raw);
        }
      }).catchError((Object _) {
        if (identical(_securityCheckTimer, timer)) {
          timer.cancel();
          _securityCheckTimer = null;
        }
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      });

      var wasCancelled = false;
      try {
        final raw = await completer.future;
        wasCancelled = !identical(_securityCheckCompleter, completer);
        if (raw != null && !wasCancelled) {
          final nativeDrift = raw['gpsTimeDriftSeconds'] is num
              ? (raw['gpsTimeDriftSeconds'] as num).toInt()
              : null;
          final nativeFixMs = raw['gpsFixTimeMs'] is num
              ? (raw['gpsFixTimeMs'] as num).toInt()
              : 0;
          if (nativeDrift != null && nativeFixMs > 0) {
            _recordDriftSample(nativeDrift, nativeFixMs);
          }
          final nativeMock = raw['isMockLocationDetected'] == true;
          if (nativeMock) {
            _mockLocationObservedInStream = true;
            _lastMockStreamSeenAt = now;
          } else if (_mockLocationObservedInStream) {
            final lastMockAt = _lastMockStreamSeenAt;
            final hasRecentStreamMock = lastMockAt != null &&
                now.difference(lastMockAt) < const Duration(seconds: 30);
            if (!hasRecentStreamMock) {
              _mockLocationObservedInStream = false;
              _lastMockStreamSeenAt = null;
            }
          }
          final nativeTimeDrift = raw['isTimeDriftDetected'] == true;
          final result = DeviceSecurityCheckResult(
            isSupportedPlatform: true,
            isAutoTimeEnabled: raw['isAutoTimeEnabled'] != false,
            isAutoTimeZoneEnabled: raw['isAutoTimeZoneEnabled'] != false,
            isLocationEnabled: raw['isLocationEnabled'] != false,
            isMockLocationDetected: nativeMock || _mockLocationObservedInStream,
            isTimeDriftDetected: nativeTimeDrift || _streamTimeDriftDetected,
            gpsTimeDriftSeconds: nativeDrift ?? _lastStreamDriftSeconds,
            checkedAt: now,
          );
          _emitDeviceSecurityIfUpdated(result);
          return result;
        }
      } catch (_) {
      } finally {
        if (identical(_securityCheckTimer, timer)) {
          timer.cancel();
          _securityCheckTimer = null;
        }
        if (identical(_securityCheckCompleter, completer)) {
          _securityCheckCompleter = null;
        }
      }

      final fallback = DeviceSecurityCheckResult(
        isSupportedPlatform: false,
        isAutoTimeEnabled: true,
        isAutoTimeZoneEnabled: true,
        isLocationEnabled: true,
        isMockLocationDetected: _mockLocationObservedInStream,
        isTimeDriftDetected: _streamTimeDriftDetected,
        gpsTimeDriftSeconds: _lastStreamDriftSeconds,
        checkedAt: now,
      );
      if (!wasCancelled) {
        _emitDeviceSecurityIfUpdated(fallback);
      }
      return fallback;
  }

  void _emitDeviceSecurityIfUpdated(DeviceSecurityCheckResult next) {
    final prev = _currentDeviceSecurity;
    _currentDeviceSecurity = next;
    if (prev != next && !_deviceSecurityController.isClosed) {
      _deviceSecurityController.add(next);
    }
  }

  Future<bool> openSystemDateSettings() async {
    try {
      final ok = await _integrityChannel
          .invokeMethod<bool>('openDateSettings')
          .timeout(const Duration(seconds: 2));
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openSystemLocationSettings() async {
    try {
      final ok = await _integrityChannel
          .invokeMethod<bool>('openLocationSettings')
          .timeout(const Duration(seconds: 2));
      if (ok == true) return true;
    } catch (_) {}
    return openLocationSettings();
  }

  /// Opens [lat],[lng] in the device's installed map app (Google Maps etc.).
  /// Returns false on web/unsupported platforms or invalid coordinates.
  Future<bool> openCoordinatesInMapApp(
    double lat,
    double lng, {
    String label = '',
  }) async {
    if (!lat.isFinite || !lng.isFinite) return false;
    try {
      final ok = await _integrityChannel.invokeMethod<bool>(
        'openMapCoordinates',
        {'lat': lat, 'lng': lng, 'label': label},
      ).timeout(const Duration(seconds: 2));
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static const String privacyPolicyUrl = AppLinks.privacyPolicy;
  static const String termsOfUseUrl = AppLinks.termsOfUse;

  /// Opens an https [url] in the device's default external browser.
  Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty) {
      return false;
    }
    try {
      final ok = await _integrityChannel
          .invokeMethod<bool>('openExternalUrl', {'url': uri.toString()})
          .timeout(const Duration(seconds: 2));
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openSystemDeveloperSettings() async {
    try {
      final ok = await _integrityChannel
          .invokeMethod<bool>('openDeveloperSettings')
          .timeout(const Duration(seconds: 2));
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  void _init() {
    // Run offline cache load, OS last-known position, compass, and passive
    // GPS stream check simultaneously. Never call Geolocator.requestPermission()
    // here so we don't race with CameraScreen's atomic permission_handler prompt
    // on fresh install; CameraScreen triggers checkAndRequestPermission() right
    // after its permission request completes.
    _loadOfflineCacheOnStartup();
    _loadOsLastKnownImmediate();
    _ensureCompassStarted();
    unawaited(startPositionStreamIfPermitted());
  }

  /// Starts the live GPS stream only if location permission is already granted,
  /// without showing a competing OS permission dialog.
  Future<bool> startPositionStreamIfPermitted() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _updateStatus(GpsStatus.disabled);
        return false;
      }
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always) {
        unawaited(_refreshLocationAccuracyStatus());
        if (_positionSubscription == null ||
            _gpsStatus == GpsStatus.disabled ||
            _gpsStatus == GpsStatus.denied) {
          _updateStatus(GpsStatus.searching);
          _startPositionStream();
        }
        return true;
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
      }
    } catch (_) {}
    return false;
  }

  void _loadOsLastKnownImmediate() {
    Geolocator.getLastKnownPosition().then((last) {
      if (last != null) {
        _applyLastKnownIfBetter(last);
      }
    }).catchError((_) {});

    if (Platform.isAndroid || Platform.isIOS) {
      _geocoderChannel
          .invokeMapMethod<String, dynamic>('fastLastKnownLocation')
          .timeout(const Duration(milliseconds: 500))
          .then((map) {
        if (map == null || map['isMocked'] == true) return;
        final latRaw = map['latitude'];
        final lngRaw = map['longitude'];
        if (latRaw is! num || lngRaw is! num) return;
        final lat = latRaw.toDouble();
        final lng = lngRaw.toDouble();
        if (!lat.isFinite || !lng.isFinite || (lat == 0.0 && lng == 0.0)) {
          return;
        }
        final accRaw = map['accuracy'];
        final altRaw = map['altitude'];
        final altAccRaw = map['altitudeAccuracy'];
        final mslAltRaw = map['mslAltitude'];
        final mslAltAccRaw = map['mslAltitudeAccuracy'];
        final timeRaw = map['timeMs'] ?? map['timestampMs'];
        final acc = (accRaw is num && accRaw.toDouble().isFinite && accRaw >= 0)
            ? accRaw.toDouble()
            : 0.0;
        final alt = (altRaw is num && altRaw.toDouble().isFinite)
            ? altRaw.toDouble()
            : 0.0;
        final altAcc =
            (altAccRaw is num && altAccRaw.toDouble().isFinite && altAccRaw > 0)
                ? altAccRaw.toDouble()
                : 0.0;
        if (mslAltRaw is num && mslAltRaw.toDouble().isFinite) {
          _nativeMslLat = lat;
          _nativeMslLng = lng;
          _nativeMslRawAlt = alt;
          _nativeMslAltitudeMeters = mslAltRaw.toDouble();
          _nativeMslAccuracyMeters = (mslAltAccRaw is num &&
                  mslAltAccRaw.toDouble().isFinite &&
                  mslAltAccRaw > 0)
              ? mslAltAccRaw.toDouble()
              : (altAcc > 0 ? altAcc : null);
        }
        final timeMs = timeRaw is num ? timeRaw.toInt() : 0;
        final pos = Position(
          latitude: lat,
          longitude: lng,
          timestamp: timeMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(timeMs)
              : DateTime.fromMillisecondsSinceEpoch(0),
          accuracy: acc,
          altitude: alt,
          altitudeAccuracy: altAcc,
          heading: -1.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );
        _applyLastKnownIfBetter(pos);
      }).catchError((_) {});
    }
  }

  void _applyLastKnownIfBetter(Position pos) {
    if (_hasLiveStreamPosition) return;
    if (pos.isMocked) return;
    final tsMs = pos.timestamp.millisecondsSinceEpoch;
    if (tsMs <= 0) return;
    final ageMs =
        DateTime.now().difference(pos.timestamp).inMilliseconds.abs();
    if (ageMs > 86400000) return;
    final current = _currentPosition;
    if (current == null ||
        (_isUsingCachedLocation &&
            (current.timestamp.millisecondsSinceEpoch <= 0 ||
                !pos.timestamp.isBefore(current.timestamp))) ||
        pos.timestamp.isAfter(current.timestamp)) {
      _applyPosition(pos, isLive: false);
    }
  }

  StreamSubscription<dynamic>? _listenEventChannel(
    EventChannel channel,
    void Function(dynamic event) onEvent,
    VoidCallback onUnavailable,
    String label,
  ) {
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

  static double _angularDeltaDeg(double a, double b) {
    final diff = ((a - b + 540.0) % 360.0) - 180.0;
    return diff.abs();
  }

  void _ensureCompassStarted() {
    if (_compassSubscription != null || _compassUnavailable) return;
    _compassSubscription = _listenEventChannel(
      _compassChannel,
      (dynamic event) {
        if (event is Map) {
          final hasHw = event['hasHardware'];
          final accRaw = event['accuracy'];
          final trueNorth = event['isTrueNorth'];
          if (trueNorth is bool) {
            _compassIsTrueNorth = trueNorth;
          }
          if (hasHw == false || (accRaw is num && accRaw.toInt() < 0)) {
            _compassUnavailable = true;
            _compassAccuracy = CompassAccuracyLevel.unavailable;
            _compassHeading = null;
            if (!_headingController.isClosed) {
              _headingController.add(null);
            }
            return;
          }
          if (accRaw is num) {
            final accVal = accRaw.toInt();
            if (accVal != 0) {
              _compassUncalibratedStreak = 0;
            }
            switch (accVal) {
              case 0:
                _compassAccuracy = CompassAccuracyLevel.uncalibrated;
                _compassUncalibratedStreak++;
                if (_compassUncalibratedStreak >= 5) {
                  _compassHeading = null;
                  if (!_headingController.isClosed) {
                    _headingController.add(null);
                  }
                }
                return;
              case 1:
                _compassAccuracy = CompassAccuracyLevel.low;
                break;
              case 2:
                _compassAccuracy = CompassAccuracyLevel.medium;
                break;
              case 3:
                _compassAccuracy = CompassAccuracyLevel.high;
                break;
              default:
                _compassAccuracy = CompassAccuracyLevel.medium;
            }
          }
          final headingRaw = event['heading'];
          if (headingRaw is num) {
            _emitValidatedCompassHeading(headingRaw.toDouble());
          }
          return;
        }
        if (event is num) {
          _emitValidatedCompassHeading(event.toDouble());
        }
      },
      () {
        _compassSubscription = null;
        _compassUnavailable = true;
        _compassAccuracy = CompassAccuracyLevel.unavailable;
      },
      'compass',
    );
  }

  void _emitValidatedCompassHeading(double raw) {
    if (!raw.isFinite) return;
    final normalized = ((raw % 360.0) + 360.0) % 360.0;
    final prev = _compassHeading;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (prev != null) {
      final delta = _angularDeltaDeg(normalized, prev);
      if (delta < 0.35) return;
      if (nowMs - _lastHeadingEmitMs < 33 && delta < 2.0) return;
    }
    _lastHeadingEmitMs = nowMs;
    _compassHeading = normalized;
    if (!_headingController.isClosed) {
      _headingController.add(normalized);
    }
  }

  void startCompass({bool force = false}) {
    if (force) {
      _compassUnavailable = false;
      if (_compassAccuracy == CompassAccuracyLevel.unavailable) {
        _compassAccuracy = CompassAccuracyLevel.medium;
      }
    }
    _ensureCompassStarted();
  }

  void stopCompass() {
    final sub = _compassSubscription;
    _compassSubscription = null;
    _lastHeadingEmitMs = 0;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
  }

  void _ensureGnssStarted() {
    if (_gnssSubscription != null || _gnssUnavailable) return;
    _gnssSubscription = _listenEventChannel(
      _gnssChannel,
      (dynamic event) {
        if (event is Map) {
          _ingestGnssMap(event);
        }
      },
      () {
        _gnssSubscription = null;
        _gnssUnavailable = true;
      },
      'GNSS',
    );
  }

  void _ingestGnssMap(Map<dynamic, dynamic> event) {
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

    final isProviderActive = event['isProviderActive'] == true;
    final permissionGranted = event['permissionGranted'] != false;
    final gpsProviderEnabled = event['gpsProviderEnabled'] != false;
    final rawAvgCn0 = event['avgCn0DbHz'];
    double? avgCn0 =
        (rawAvgCn0 is num && rawAvgCn0.toDouble().isFinite && rawAvgCn0 > 0)
            ? rawAvgCn0.toDouble()
            : null;
    if (avgCn0 == null && satellites.isNotEmpty) {
      double sum = 0.0;
      int cnt = 0;
      for (final s in satellites) {
        if (s.cn0 > 0) {
          sum += s.cn0;
          cnt++;
        }
      }
      if (cnt > 0) avgCn0 = sum / cnt;
    }

    final statusTag = event['status'] is String ? event['status'] as String : null;
    String? unavailableReason;
    if (!permissionGranted || statusTag == 'permission_denied') {
      unavailableReason = AppStrings.t(
        'Chưa cấp quyền Vị trí chính xác (Fine Location) để đọc vệ tinh GNSS',
        'Fine Location permission is required to read GNSS satellites',
      );
    } else if (!gpsProviderEnabled || statusTag == 'provider_disabled') {
      unavailableReason = AppStrings.t(
        'GPS phần cứng đang tắt — vui lòng bật Vị trí (GPS)',
        'Hardware GPS is off — please turn on Location (GPS)',
      );
    } else if (totalCount == 0) {
      unavailableReason = isProviderActive
          ? AppStrings.t(
              'Đang dò tín hiệu vệ tinh GNSS (hiệu quả nhất khi ở ngoài trời thoáng)...',
              'Searching for GNSS satellites (works best outdoors)...',
            )
          : AppStrings.t(
              'Đang khởi động bộ thu vệ tinh GNSS...',
              'Starting GNSS satellite receiver...',
            );
    }

    _currentGnss = GnssSnapshot(
      usedCount: usedCount,
      totalCount: totalCount,
      satellites: List<GnssSatellite>.unmodifiable(satellites),
      isProviderActive: isProviderActive,
      permissionGranted: permissionGranted,
      gpsProviderEnabled: gpsProviderEnabled,
      avgCn0DbHz: avgCn0,
      unavailableReason: unavailableReason,
      updatedAt: DateTime.now(),
    );
    if (!_gnssController.isClosed) {
      _gnssController.add(_currentGnss);
    }
  }

  void startGnssMonitoring({bool force = false, String ownerId = 'default'}) {
    _gnssHolders.add(ownerId);
    if (force) {
      _gnssUnavailable = false;
      final prev = _gnssSubscription;
      if (prev != null) {
        _gnssSubscription = null;
        unawaited(prev.cancel());
      }
    }
    _ensureGnssStarted();
  }

  void stopGnssMonitoring({String ownerId = 'default'}) {
    _gnssHolders.remove(ownerId);
    if (_gnssHolders.isNotEmpty) {
      return;
    }
    final sub = _gnssSubscription;
    _gnssSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
  }

  /// Force-restart native GNSS + GPS_PROVIDER updates and fetch a fresh GPS fix.
  Future<void> refreshGnssNow({String ownerId = 'offline_hub'}) async {
    startGnssMonitoring(force: true, ownerId: ownerId);
    await refreshLocationNow();
  }

  @visibleForTesting
  void debugSetGnssSnapshotForTest(GnssSnapshot snapshot) {
    _currentGnss = snapshot;
    if (!_gnssController.isClosed) {
      _gnssController.add(snapshot);
    }
  }

  @visibleForTesting
  void debugIngestGnssMapForTest(Map<String, dynamic> event) {
    _ingestGnssMap(event);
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
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (_hasLevelReading) {
            final dRoll = (roll - _currentLevel.rollDegrees).abs();
            final dPitch = (pitch - _currentLevel.pitchDegrees).abs();
            if (dRoll < 0.35 && dPitch < 0.35) return;
            if (nowMs - _lastLevelEmitMs < 50 && dRoll < 1.5 && dPitch < 1.5) {
              return;
            }
          }
          _hasLevelReading = true;
          _lastLevelEmitMs = nowMs;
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
    _hasLevelReading = false;
    _lastLevelEmitMs = 0;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
  }

  static double? _validFiniteInRange(dynamic raw, double minVal, double maxVal) {
    if (raw is! num) return null;
    final val = raw.toDouble();
    if (!val.isFinite || val < minVal || val > maxVal) return null;
    return val;
  }

  /// Parses Open-Meteo `current=temperature_2m,surface_pressure` JSON response.
  static ({double? temperatureC, double? pressureHpa})?
      parseOpenMeteoResponse(String jsonBody) {
    if (jsonBody.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(jsonBody);
      if (decoded is! Map) return null;
      final current = decoded['current'];
      if (current is! Map) return null;
      final temp = _validFiniteInRange(current['temperature_2m'], -80.0, 70.0);
      final pressure =
          _validFiniteInRange(current['surface_pressure'], 300.0, 1200.0);
      if (temp == null && pressure == null) return null;
      return (temperatureC: temp, pressureHpa: pressure);
    } catch (_) {
      return null;
    }
  }

  /// Resolves final pressure & temperature strictly from genuine sources only:
  /// - Pressure: hardware barometer (`Sensor.TYPE_PRESSURE`) > Open-Meteo `surface_pressure`.
  /// - Temperature: hardware ambient (`Sensor.TYPE_AMBIENT_TEMPERATURE`) > Open-Meteo `temperature_2m`.
  /// Never fabricates battery/CPU heat or ISA altitude pressure estimates.
  static EnvironmentData resolveEnvironmentData({
    double? hardwarePressureHpa,
    double? hardwareAmbientTempC,
    double? weatherPressureHpa,
    double? weatherTempC,
    bool hasHardwareBarometer = false,
    bool hasHardwareAmbientTemp = false,
    bool hasGpsFix = true,
    bool weatherFetchFailed = false,
    DateTime? updatedAt,
  }) {
    final hwPressure = _validFiniteInRange(hardwarePressureHpa, 300.0, 1200.0);
    final wxPressure = _validFiniteInRange(weatherPressureHpa, 300.0, 1200.0);

    final double? resolvedPressure;
    final EnvironmentSource pressureSource;
    String? pressureReason;
    if (hwPressure != null) {
      resolvedPressure = hwPressure;
      pressureSource = EnvironmentSource.hardwareSensor;
    } else if (wxPressure != null) {
      resolvedPressure = wxPressure;
      pressureSource = EnvironmentSource.weatherApi;
    } else {
      resolvedPressure = null;
      pressureSource = EnvironmentSource.none;
      if (hasHardwareBarometer) {
        pressureReason = AppStrings.t(
          'Đang chờ tín hiệu từ cảm biến áp kế...',
          'Waiting for barometer sensor reading...',
        );
      } else if (!hasGpsFix) {
        pressureReason = AppStrings.t(
          'Máy không có cảm biến áp kế — cần GPS để lấy áp suất thời tiết',
          'No barometer sensor — GPS is needed for weather pressure',
        );
      } else if (weatherFetchFailed) {
        pressureReason = AppStrings.t(
          'Máy không có cảm biến áp kế và không có mạng để lấy dữ liệu thời tiết',
          'No barometer sensor and offline — cannot fetch weather pressure',
        );
      } else {
        pressureReason = AppStrings.t(
          'Máy không có cảm biến áp kế — đang tra dữ liệu thời tiết...',
          'No barometer sensor — fetching weather pressure...',
        );
      }
    }

    final hwTemp = _validFiniteInRange(hardwareAmbientTempC, -60.0, 100.0);
    final wxTemp = _validFiniteInRange(weatherTempC, -80.0, 70.0);

    final double? resolvedTemp;
    final EnvironmentSource tempSource;
    String? tempReason;
    if (hwTemp != null) {
      resolvedTemp = hwTemp;
      tempSource = EnvironmentSource.hardwareSensor;
    } else if (wxTemp != null) {
      resolvedTemp = wxTemp;
      tempSource = EnvironmentSource.weatherApi;
    } else {
      resolvedTemp = null;
      tempSource = EnvironmentSource.none;
      if (hasHardwareAmbientTemp) {
        tempReason = AppStrings.t(
          'Đang chờ tín hiệu từ cảm biến nhiệt độ môi trường...',
          'Waiting for ambient temperature sensor reading...',
        );
      } else if (!hasGpsFix) {
        tempReason = AppStrings.t(
          'Máy không có cảm biến nhiệt độ môi trường — cần GPS để lấy nhiệt độ thời tiết',
          'No ambient temp sensor — GPS is needed for weather temperature',
        );
      } else if (weatherFetchFailed) {
        tempReason = AppStrings.t(
          'Máy không có cảm biến nhiệt độ môi trường và không có mạng để lấy dữ liệu thời tiết',
          'No ambient temp sensor and offline — cannot fetch weather temperature',
        );
      } else {
        tempReason = AppStrings.t(
          'Máy không có cảm biến nhiệt độ môi trường — đang tra dữ liệu thời tiết...',
          'No ambient temp sensor — fetching weather temperature...',
        );
      }
    }

    return EnvironmentData(
      temperatureC: resolvedTemp,
      pressureHpa: resolvedPressure,
      temperatureSource: tempSource,
      pressureSource: pressureSource,
      temperatureUnavailableReason: tempReason,
      pressureUnavailableReason: pressureReason,
      hasHardwareBarometer: hasHardwareBarometer,
      hasHardwareAmbientTemp: hasHardwareAmbientTemp,
      updatedAt: updatedAt,
    );
  }

  bool _hasValidWeatherCache(double lat, double lng, {DateTime? now}) {
    final cacheTime = _weatherCacheTime;
    final cLat = _weatherCacheLat;
    final cLng = _weatherCacheLng;
    if (cacheTime == null || cLat == null || cLng == null) return false;
    if (_weatherCacheTempC == null && _weatherCachePressureHpa == null) {
      return false;
    }
    final checkNow = now ?? DateTime.now();
    if (checkNow.difference(cacheTime).abs() > weatherCacheTtl) return false;
    return _haversineKm(lat, lng, cLat, cLng) <= weatherCacheRadiusKm;
  }

  void _ingestNativeEnvMap(Map<dynamic, dynamic> event) {
    final hasBaroRaw = event['hasBarometer'];
    if (hasBaroRaw is bool) _nativeHasBarometer = hasBaroRaw;
    final hasAmbientRaw = event['hasAmbientTemp'];
    if (hasAmbientRaw is bool) _nativeHasAmbientTemp = hasAmbientRaw;

    final hwPressure = _validFiniteInRange(event['pressureHpa'], 300.0, 1200.0);
    if (hwPressure != null) {
      _nativeHardwarePressureHpa = hwPressure;
      _nativeHasBarometer = true;
    } else if (hasBaroRaw == false) {
      _nativeHardwarePressureHpa = null;
    }

    final hasSourceMeta = event.containsKey('ambientTemperatureC') ||
        event.containsKey('temperatureSource');
    if (hasSourceMeta) {
      final tempSource = event['temperatureSource'];
      final ambient =
          _validFiniteInRange(event['ambientTemperatureC'], -60.0, 100.0);
      if (ambient != null) {
        _nativeHardwareAmbientTempC = ambient;
        _nativeHasAmbientTemp = true;
      } else if (tempSource == 'hardware_ambient') {
        final direct = _validFiniteInRange(event['temperatureC'], -60.0, 100.0);
        if (direct != null) {
          _nativeHardwareAmbientTempC = direct;
          _nativeHasAmbientTemp = true;
        }
      } else if (hasAmbientRaw == false) {
        _nativeHardwareAmbientTempC = null;
      }
    } else {
      // Backwards-compatible payload without source metadata (treated as genuine hardware).
      final temp = _validFiniteInRange(event['temperatureC'], -60.0, 100.0);
      if (temp != null) {
        _nativeHardwareAmbientTempC = temp;
        _nativeHasAmbientTemp = true;
      }
    }

    _recomputeAndEmitEnvironment();
  }

  void _recomputeAndEmitEnvironment({DateTime? now}) {
    final pos = _currentPosition;
    final hasGpsFix = pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0);
    final checkNow = now ?? DateTime.now();
    final double? wxTemp;
    final double? wxPressure;
    if (hasGpsFix &&
        _hasValidWeatherCache(pos.latitude, pos.longitude, now: checkNow)) {
      wxTemp = _weatherCacheTempC;
      wxPressure = _weatherCachePressureHpa;
    } else {
      wxTemp = null;
      wxPressure = null;
    }

    final resolved = resolveEnvironmentData(
      hardwarePressureHpa: _nativeHardwarePressureHpa,
      hardwareAmbientTempC: _nativeHardwareAmbientTempC,
      weatherPressureHpa: wxPressure,
      weatherTempC: wxTemp,
      hasHardwareBarometer: _nativeHasBarometer,
      hasHardwareAmbientTemp: _nativeHasAmbientTemp,
      hasGpsFix: hasGpsFix,
      weatherFetchFailed: _lastWeatherFailed,
      updatedAt: checkNow,
    );

    final prev = _currentEnvironment;
    final changed = prev.temperatureC != resolved.temperatureC ||
        prev.pressureHpa != resolved.pressureHpa ||
        prev.temperatureSource != resolved.temperatureSource ||
        prev.pressureSource != resolved.pressureSource ||
        prev.temperatureUnavailableReason !=
            resolved.temperatureUnavailableReason ||
        prev.pressureUnavailableReason != resolved.pressureUnavailableReason ||
        prev.hasHardwareBarometer != resolved.hasHardwareBarometer ||
        prev.hasHardwareAmbientTemp != resolved.hasHardwareAmbientTemp;
    _currentEnvironment = resolved;
    if (changed && !_envController.isClosed) {
      _envController.add(resolved);
    }
  }

  void _cancelNativeEnvFetch() {
    _nativeEnvFetchTimer?.cancel();
    _nativeEnvFetchTimer = null;
    final completer = _nativeEnvFetchCompleter;
    _nativeEnvFetchCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    _nativeEnvFetchInFlight = null;
  }

  Future<void> _fetchNativeEnvironmentNow() async {
    final existing = _nativeEnvFetchInFlight;
    if (existing != null) {
      return existing;
    }
    final future = _performNativeEnvironmentFetch();
    _nativeEnvFetchInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_nativeEnvFetchInFlight, future)) {
        _nativeEnvFetchInFlight = null;
      }
    }
  }

  Future<void> _performNativeEnvironmentFetch() async {
    final completer = Completer<Map<String, dynamic>?>();
    _nativeEnvFetchCompleter = completer;
    _nativeEnvFetchTimer?.cancel();
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 500), () {
      if (identical(_nativeEnvFetchTimer, timer)) {
        _nativeEnvFetchTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });
    _nativeEnvFetchTimer = timer;

    _envCtrlChannel
        .invokeMapMethod<String, dynamic>('getEnvironmentNow')
        .then((map) {
      if (identical(_nativeEnvFetchTimer, timer)) {
        timer.cancel();
        _nativeEnvFetchTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(map);
      }
    }).catchError((Object _) {
      // Platform channel unavailable (e.g. unit tests or non-Android).
      if (identical(_nativeEnvFetchTimer, timer)) {
        timer.cancel();
        _nativeEnvFetchTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });

    try {
      final map = await completer.future;
      if (map != null && identical(_nativeEnvFetchCompleter, completer)) {
        _ingestNativeEnvMap(map);
      }
    } catch (_) {
      // Platform channel unavailable (e.g. unit tests or non-Android).
    } finally {
      if (identical(_nativeEnvFetchTimer, timer)) {
        timer.cancel();
        _nativeEnvFetchTimer = null;
      }
      if (identical(_nativeEnvFetchCompleter, completer)) {
        _nativeEnvFetchCompleter = null;
      }
    }
  }

  Future<({double? temperatureC, double? pressureHpa})?> _fetchOpenMeteo(
    double lat,
    double lng,
  ) async {
    final override = _weatherFetcherOverride;
    if (override != null) {
      return await override(lat, lng);
    }
    final client = HttpClient()..connectionTimeout = _weatherRequestTimeout;
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lng.toStringAsFixed(4),
        'current': 'temperature_2m,surface_pressure',
      });
      final request =
          await client.getUrl(uri).timeout(_weatherRequestTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(_weatherRequestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        return null;
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_weatherRequestTimeout);
      return parseOpenMeteoResponse(body);
    } catch (e) {
      debugPrint('LocationService Open-Meteo fetch failed: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  bool? _cachedOnlineStatus;
  DateTime? _cachedOnlineCheckedAt;
  Future<bool>? _onlineCheckInFlight;

  Future<bool> _isDeviceOnline({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedOnlineStatus != null &&
        _cachedOnlineCheckedAt != null &&
        now.difference(_cachedOnlineCheckedAt!).abs() <
            _onlineStatusCacheTtl) {
      return _cachedOnlineStatus!;
    }
    final inFlight = _onlineCheckInFlight;
    if (inFlight != null) {
      return await inFlight;
    }
    final future = _queryNativeOnlineStatus();
    _onlineCheckInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_onlineCheckInFlight, future)) {
        _onlineCheckInFlight = null;
      }
    }
  }

  Future<bool> _queryNativeOnlineStatus() async {
    try {
      final online = await _networkChannel
          .invokeMethod<bool>('isOnline')
          .timeout(const Duration(milliseconds: 300));
      final result = online == true;
      _cachedOnlineStatus = result;
      _cachedOnlineCheckedAt = DateTime.now();
      return result;
    } on MissingPluginException {
      return true;
    } catch (_) {
      _cachedOnlineStatus = false;
      _cachedOnlineCheckedAt = DateTime.now();
      return false;
    }
  }

  Future<void> _maybeFetchWeatherForPosition(
    Position pos, {
    bool force = false,
  }) async {
    if (!pos.latitude.isFinite ||
        !pos.longitude.isFinite ||
        (pos.latitude == 0.0 && pos.longitude == 0.0)) {
      return;
    }

    final hasHwPressure =
        _nativeHasBarometer && _nativeHardwarePressureHpa != null;
    final hasHwAmbient =
        _nativeHasAmbientTemp && _nativeHardwareAmbientTempC != null;
    if (hasHwPressure && hasHwAmbient) return;

    final now = DateTime.now();
    if (!force && _hasValidWeatherCache(pos.latitude, pos.longitude, now: now)) {
      return;
    }

    if (!await _isDeviceOnline()) {
      _lastWeatherFailed = true;
      _recomputeAndEmitEnvironment();
      return;
    }

    if (!force &&
        _lastWeatherFailureTime != null &&
        now.difference(_lastWeatherFailureTime!) < _weatherFailureCooldown) {
      return;
    }

    final existing = _weatherFetchInFlight;
    if (existing != null) {
      await existing;
      return;
    }

    final future = _performWeatherFetch(pos.latitude, pos.longitude);
    _weatherFetchInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_weatherFetchInFlight, future)) {
        _weatherFetchInFlight = null;
      }
    }
  }

  Future<void> _performWeatherFetch(double lat, double lng) async {
    final result = await _fetchOpenMeteo(lat, lng);
    if (result != null &&
        (result.temperatureC != null || result.pressureHpa != null)) {
      final fetchedAt = DateTime.now();
      _weatherCacheLat = lat;
      _weatherCacheLng = lng;
      _weatherCacheTempC = result.temperatureC;
      _weatherCachePressureHpa = result.pressureHpa;
      _weatherCacheTime = fetchedAt;
      _lastWeatherFailureTime = null;
      _lastWeatherFailed = false;
      unawaited(_saveWeatherCacheToPrefs());
      _recomputeAndEmitEnvironment(now: fetchedAt);
      unawaited(_syncDailyReminderPlaceAndRefresh(forceRefresh: true));
    } else {
      _lastWeatherFailureTime = DateTime.now();
      _lastWeatherFailed = true;
      _recomputeAndEmitEnvironment();
    }
  }

  Future<void> _saveWeatherCacheToPrefs() async {
    try {
      final lat = _weatherCacheLat;
      final lng = _weatherCacheLng;
      final ts = _weatherCacheTime;
      if (lat == null || lng == null || ts == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_keyCachedWeatherLat, lat);
      await prefs.setDouble(_keyCachedWeatherLng, lng);
      await prefs.setInt(_keyCachedWeatherTs, ts.millisecondsSinceEpoch);
      if (_weatherCacheTempC != null) {
        await prefs.setDouble(_keyCachedWeatherTemp, _weatherCacheTempC!);
      } else {
        await prefs.remove(_keyCachedWeatherTemp);
      }
      if (_weatherCachePressureHpa != null) {
        await prefs.setDouble(
            _keyCachedWeatherPressure, _weatherCachePressureHpa!);
      } else {
        await prefs.remove(_keyCachedWeatherPressure);
      }
    } catch (_) {}
  }

  void _onEnvStreamCancel() {
    _envMonitoringActive = false;
    _cancelNativeEnvFetch();
    final sub = _envSubscription;
    _envSubscription = null;
    sub?.cancel();
  }

  void _ensureEnvStarted({bool force = false, bool triggerRefresh = true}) {
    final shouldMonitor =
        force || SettingsController.instance.settings.showSensorData;
    if (!shouldMonitor) {
      _recomputeAndEmitEnvironment();
      return;
    }
    _envMonitoringActive = true;
    if (_envSubscription == null && !_envUnavailable) {
      _envSubscription = _listenEventChannel(
        _envChannel,
        (dynamic event) {
          if (event is Map) {
            _ingestNativeEnvMap(event);
          }
        },
        () {
          _envSubscription = null;
          _envUnavailable = true;
        },
        'env',
      );
    }
    _recomputeAndEmitEnvironment();
    if (!triggerRefresh) return;
    unawaited(_fetchNativeEnvironmentNow());
    final pos = _currentPosition;
    if (pos != null) {
      unawaited(_maybeFetchWeatherForPosition(pos));
    }
  }

  void startEnvironmentMonitoring({bool force = false}) {
    if (force) _envUnavailable = false;
    if (!force && !SettingsController.instance.settings.showSensorData) {
      return;
    }
    _envMonitoringActive = true;
    _ensureEnvStarted(force: force, triggerRefresh: false);
    unawaited(refreshEnvironmentNow(forceWeather: force));
  }

  /// Refreshes environment telemetry immediately from native sensors/battery,
  /// GPS altitude barometric estimate, and Open-Meteo weather fallback.
  Future<EnvironmentData> refreshEnvironmentNow({
    bool forceWeather = false,
  }) async {
    _envMonitoringActive = true;
    if (_envSubscription == null && !_envUnavailable) {
      _ensureEnvStarted(force: true, triggerRefresh: false);
    }
    await _fetchNativeEnvironmentNow();
    if (!_envMonitoringActive) return _currentEnvironment;
    _recomputeAndEmitEnvironment();
    final pos = _currentPosition;
    if (pos != null) {
      await _maybeFetchWeatherForPosition(pos, force: forceWeather);
    }
    return _currentEnvironment;
  }

  void stopEnvironmentMonitoring() {
    _envMonitoringActive = false;
    _cancelNativeEnvFetch();
    final sub = _envSubscription;
    _envSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
    }
  }

  @visibleForTesting
  void debugSetWeatherFetcherForTest(
    Future<({double? temperatureC, double? pressureHpa})?> Function(
            double lat, double lng)?
        fetcher,
  ) {
    _weatherFetcherOverride = fetcher;
  }

  @visibleForTesting
  void debugApplyPositionForTest(
    Position position, {
    bool isLive = true,
    bool checkClockDrift = false,
  }) {
    _applyPosition(
      position,
      isLive: isLive,
      resolveOnlineAddress: false,
      checkClockDrift: checkClockDrift,
    );
  }

  @visibleForTesting
  void debugIngestNativeEnvironmentForTest(Map<String, dynamic> payload) {
    _ingestNativeEnvMap(payload);
  }

  @visibleForTesting
  void debugResetEnvironmentForTest() {
    _envMonitoringActive = false;
    _envUnavailable = false;
    _cancelNativeEnvFetch();
    cancelDeviceSecurityCheck();
    _envSubscription?.cancel();
    _envSubscription = null;
    _nativeHardwarePressureHpa = null;
    _nativeHardwareAmbientTempC = null;
    _nativeHasBarometer = false;
    _nativeHasAmbientTemp = false;
    _lastWeatherFailed = false;
    _weatherCacheLat = null;
    _weatherCacheLng = null;
    _weatherCacheTempC = null;
    _weatherCachePressureHpa = null;
    _weatherCacheTime = null;
    _lastWeatherFailureTime = null;
    _weatherFetchInFlight = null;
    _weatherFetcherOverride = null;
    _nativeMslLat = null;
    _nativeMslLng = null;
    _nativeMslRawAlt = null;
    _nativeMslAltitudeMeters = null;
    _nativeMslAccuracyMeters = null;
    _compassUnavailable = false;
    _compassAccuracy = CompassAccuracyLevel.medium;
    _compassIsTrueNorth = false;
    _compassHeading = null;
    _gnssHolders.clear();
    _gnssUnavailable = false;
    _gnssSubscription?.cancel();
    _gnssSubscription = null;
    _currentGnss = const GnssSnapshot();
    _mockLocationObservedInStream = false;
    _lastMockStreamSeenAt = null;
    _streamTimeDriftDetected = false;
    _lastStreamDriftSeconds = null;
    _driftBadStreak = 0;
    _lastDriftFixMs = 0;
    debugSecurityCheckOverride = null;
    _currentDeviceSecurity = DeviceSecurityCheckResult(
      checkedAt: DateTime.fromMillisecondsSinceEpoch(0),
    );
    _currentEnvironment = const EnvironmentData();
    _currentPosition = null;
    _hasLiveStreamPosition = false;
    _lastLiveAcceptedAt = null;
    _pendingJumpCandidate = null;
    _pendingJumpCandidateAt = null;
    _isApproximateLocation = false;
    approximateLocationNotifier.value = false;
    _lastOnlineGeocodeLat = null;
    _lastOnlineGeocodeLng = null;
    _lastOnlineGeocodeAccuracy = null;
    _lastOnlineGeocodeHadHouseNumber = false;
    _lastOnlineGeocodeAt = null;
    _lastAddressSource = null;
    _nativeGeocodeConsecutiveFailures = 0;
    _cachedOnlineStatus = null;
    _cachedOnlineCheckedAt = null;
    _onlineCheckInFlight = null;
    _lastNominatimFailureTime = null;
    _isOnlineGeocoding = false;
    _queuedGeocodeLat = null;
    _queuedGeocodeLng = null;
    _queuedGeocodeAccuracy = null;
    _queuedGeocodeForce = false;
  }

  @visibleForTesting
  void debugSetCompassAccuracyForTest(CompassAccuracyLevel level) {
    _compassAccuracy = level;
    if (level == CompassAccuracyLevel.unavailable) {
      _compassUnavailable = true;
      _compassHeading = null;
    } else {
      _compassUnavailable = false;
      if (level == CompassAccuracyLevel.uncalibrated) {
        _compassHeading = null;
      }
    }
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

  /// Uses calibrated magnetometer [_compassHeading] first; falls back to GPS
  /// course only while genuinely moving (`speed > 1.0` m/s, `accuracy <= 35m`,
  /// `headingAccuracy` in `(0, 30]`). Never returns uncalibrated/fake headings.
  double? effectiveHeading([Position? pos]) {
    if (_compassAccuracy != CompassAccuracyLevel.uncalibrated &&
        _compassAccuracy != CompassAccuracyLevel.unavailable &&
        _compassHeading != null &&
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
        (!effectivePos.speedAccuracy.isFinite ||
            effectivePos.speedAccuracy <= 0 ||
            effectivePos.speedAccuracy <= 3.0) &&
        effectivePos.headingAccuracy.isFinite &&
        effectivePos.headingAccuracy > 0 &&
        effectivePos.headingAccuracy <= 30.0 &&
        (!effectivePos.accuracy.isFinite ||
            effectivePos.accuracy <= 0 ||
            effectivePos.accuracy <= 35.0)) {
      return ((effectivePos.heading % 360.0) + 360.0) % 360.0;
    }
    return null;
  }

  /// Strictly validated GPS speed in km/h; returns `null` when unavailable or
  /// horizontal/speed accuracy is too noisy, and clamps `< 0.5 m/s` drift to `0`.
  static double? effectiveSpeedKmh(Position? position) {
    if (position == null ||
        !position.speed.isFinite ||
        position.speed < 0) {
      return null;
    }
    if (!position.accuracy.isFinite ||
        position.accuracy <= 0 ||
        position.accuracy > 35.0) {
      return null;
    }
    if (position.speedAccuracy.isFinite && position.speedAccuracy > 5.0) {
      return null;
    }
    if (position.speed < 0.5) return 0.0;
    return position.speed * 3.6;
  }

  Future<void> _loadOfflineCacheOnStartup() async {
    try {
      final placesStartEpoch = _savedPlacesEpoch;
      final anchorStartEpoch = _anchorEpoch;
      final lruStartEpoch = _addressLruEpoch;
      final prefs = await SharedPreferences.getInstance();

      // Load offline saved places (highest priority)
      if (_savedPlacesEpoch == placesStartEpoch) {
        _loadSavedPlacesFromPrefs(prefs);
      }

      // Load offline Distance Anchor (0m)
      if (_anchorEpoch == anchorStartEpoch) {
        _loadDistanceAnchorFromPrefs(prefs);
      }

      // Load 500-entry structured LRU address cache into memory for fast lookup
      if (_addressLruEpoch == lruStartEpoch) {
        final lruRaw = prefs.getString(_keyCachedAddrLru);
        if (lruRaw != null && lruRaw.isNotEmpty) {
          try {
            final decoded = jsonDecode(lruRaw);
            if (decoded is List) {
              _addressLru.clear();
              for (final item in decoded) {
                final entry = _CachedAddressEntry.fromDynamic(item);
                if (entry != null) _addressLru.add(entry);
                if (_addressLru.length >= _maxAddressLruEntries) break;
              }
            }
          } catch (_) {
            unawaited(prefs.remove(_keyCachedAddrLru));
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
            final clean = legacyAddr.trim();
            final parsed = _parseAddressComponents(clean);
            _addressLru.add(_CachedAddressEntry(
              lat: legacyLat,
              lng: legacyLng,
              houseNumber: parsed.houseNumber,
              road: parsed.road,
              ward: parsed.ward,
              district: parsed.district,
              province: parsed.province,
              address: clean,
            ));
          }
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
        final rawAltAcc = prefs.getDouble(_keyCachedAltAcc) ?? 0.0;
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
          altitudeAccuracy:
              (rawAltAcc.isFinite && rawAltAcc > 0) ? rawAltAcc : 0.0,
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

      // Load cached Open-Meteo weather if still fresh.
      final wxLat = prefs.getDouble(_keyCachedWeatherLat);
      final wxLng = prefs.getDouble(_keyCachedWeatherLng);
      final wxTs = prefs.getInt(_keyCachedWeatherTs);
      if (wxLat != null &&
          wxLng != null &&
          wxTs != null &&
          wxLat.isFinite &&
          wxLng.isFinite &&
          _weatherCacheTime == null) {
        final cachedAt = DateTime.fromMillisecondsSinceEpoch(wxTs);
        if (DateTime.now().difference(cachedAt).abs() <= weatherCacheTtl) {
          _weatherCacheLat = wxLat;
          _weatherCacheLng = wxLng;
          _weatherCacheTempC = _validFiniteInRange(
              prefs.getDouble(_keyCachedWeatherTemp), -80.0, 70.0);
          _weatherCachePressureHpa = _validFiniteInRange(
              prefs.getDouble(_keyCachedWeatherPressure), 300.0, 1200.0);
          _weatherCacheTime = cachedAt;
        }
      }
      _recomputeAndEmitEnvironment();
    } catch (_) {}
  }

  /// Synchronously resolves a tiered distance-aware address from the in-memory
  /// 500-entry LRU cache so UI & stamps do not wait on network:
  /// - `<= 35m`: exact cached address (includes house number)
  /// - `35m < d <= 120m`: `"Gần ${house?}$road, $ward..."`
  /// - `120m < d <= 400m`: street without house number (`"$road, $ward, $district, $province"`)
  /// - `400m < d <= 3000m`: `"$ward, $district, $province"`
  String? _findTieredCachedAddress(double lat, double lng) {
    _CachedAddressEntry? nearest;
    double bestMeters = 3000.0;
    for (final entry in _addressLru) {
      final meters = Geolocator.distanceBetween(lat, lng, entry.lat, entry.lng);
      if (meters <= bestMeters) {
        bestMeters = meters;
        nearest = entry;
      }
    }
    if (nearest == null) return null;

    if (bestMeters <= 35.0) {
      return nearest.address;
    }

    if (bestMeters <= 120.0) {
      if (nearest.road != null && nearest.road!.isNotEmpty) {
        final nearPrefix = (nearest.houseNumber != null &&
                nearest.houseNumber!.isNotEmpty)
            ? AppStrings.t(
                'Gần ${nearest.houseNumber} ${nearest.road}',
                'Near ${nearest.houseNumber} ${nearest.road}',
              )
            : AppStrings.t('Gần ${nearest.road}', 'Near ${nearest.road}');
        final formatted = _joinUniqueAddressParts([
          nearPrefix,
          nearest.ward,
          nearest.district,
          nearest.province,
        ]);
        if (formatted != null) return formatted;
      }
      if (nearest.hasStructuredAdmin) {
        final adminOnly = _joinUniqueAddressParts([
          nearest.ward,
          nearest.district,
          nearest.province,
        ]);
        if (adminOnly != null) return adminOnly;
      }
      return AppStrings.t('Gần ${nearest.address}', 'Near ${nearest.address}');
    }

    if (bestMeters <= 400.0) {
      if (nearest.hasStructuredLocation) {
        final streetOrAdmin = _joinUniqueAddressParts([
          nearest.road,
          nearest.ward,
          nearest.district,
          nearest.province,
        ]);
        if (streetOrAdmin != null) return streetOrAdmin;
      }
      return null;
    }

    // 400m < d <= 3000m: ward / district / province only
    if (nearest.hasStructuredAdmin) {
      return _joinUniqueAddressParts([
        nearest.ward,
        nearest.district,
        nearest.province,
      ]);
    }
    return null;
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
    if (addr != null && addr.trim().isNotEmpty) {
      unawaited(_syncDailyReminderPlaceAndRefresh(address: addr));
    }
  }

  static String? _shortPlaceName(String? rawAddress) {
    final trimmed = rawAddress?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final parts = trimmed
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    if (parts.length <= 2) return parts.join(', ');
    return '${parts[parts.length - 2]}, ${parts.last}';
  }

  Future<void> _syncDailyReminderPlaceAndRefresh({
    String? address,
    bool forceRefresh = false,
  }) async {
    try {
      final place = _shortPlaceName(address ?? _currentAddress);
      bool placeChanged = false;
      if (place != null &&
          place.isNotEmpty &&
          place != _lastSavedForecastPlace) {
        _lastSavedForecastPlace = place;
        placeChanged = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(WeatherForecastService.keyForecastPlace, place);
      }

      final now = DateTime.now();
      final last = _lastDailyReminderRefreshAt;
      if (forceRefresh ||
          placeChanged ||
          last == null ||
          now.difference(last) >= _dailyReminderRefreshThrottle) {
        _lastDailyReminderRefreshAt = now;
        await DailyReminderService.instance.refreshAndReschedule();
      }
    } catch (_) {}
  }

  void _loadSavedPlacesFromPrefs(SharedPreferences prefs) {
    final savedRaw = prefs.getString(_keySavedPlaces);
    _savedPlaces.clear();
    if (savedRaw != null && savedRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedRaw);
        if (decoded is List) {
          for (final item in decoded) {
            final place = SavedPlace._tryFromDynamic(item);
            if (place != null) _savedPlaces.add(place);
          }
        }
      } catch (_) {}
    }
    if (!_savedPlacesController.isClosed) {
      _savedPlacesController.add(savedPlaces);
    }
  }

  /// Reload saved offline places from [SharedPreferences].
  Future<void> loadSavedPlaces() async {
    try {
      final startEpoch = _savedPlacesEpoch;
      final prefs = await SharedPreferences.getInstance();
      if (_savedPlacesEpoch == startEpoch) {
        _loadSavedPlacesFromPrefs(prefs);
      }
    } catch (_) {}
  }

  /// Persist a bookmarked offline place (`fulook_saved_places`) for offline
  /// address matching within 65m.
  Future<SavedPlace?> savePlace({
    required String name,
    required String address,
    double? latitude,
    double? longitude,
  }) async {
    final cleanName = name.trim();
    final cleanAddress = address.trim();
    if (cleanName.isEmpty && cleanAddress.isEmpty) return null;

    double? lat;
    double? lng;
    if (latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90.0 &&
        latitude <= 90.0 &&
        longitude >= -180.0 &&
        longitude <= 180.0 &&
        (latitude != 0.0 || longitude != 0.0)) {
      lat = latitude;
      lng = longitude;
    } else if (_currentPosition != null &&
        _currentPosition!.latitude.isFinite &&
        _currentPosition!.longitude.isFinite &&
        (_currentPosition!.latitude != 0.0 ||
            _currentPosition!.longitude != 0.0)) {
      lat = _currentPosition!.latitude;
      lng = _currentPosition!.longitude;
    } else if (_currentAddressLat != null &&
        _currentAddressLng != null &&
        _currentAddressLat!.isFinite &&
        _currentAddressLng!.isFinite &&
        (_currentAddressLat != 0.0 || _currentAddressLng != 0.0)) {
      lat = _currentAddressLat;
      lng = _currentAddressLng;
    }

    if (lat == null || lng == null) return null;

    final effectiveName =
        cleanName.isNotEmpty ? cleanName : cleanAddress.split(',').first.trim();
    final effectiveAddress =
        cleanAddress.isNotEmpty ? cleanAddress : cleanName;

    final now = DateTime.now();
    _savedPlaceIdSeq++;
    final place = SavedPlace(
      id: 'place_${now.microsecondsSinceEpoch}_$_savedPlaceIdSeq',
      name: effectiveName,
      address: effectiveAddress,
      latitude: lat,
      longitude: lng,
      createdAt: now,
    );

    _savedPlacesEpoch++;
    _savedPlaces.insert(0, place);
    if (!_savedPlacesController.isClosed) {
      _savedPlacesController.add(savedPlaces);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _keySavedPlaces,
        jsonEncode(_savedPlaces.map((e) => e.toMap()).toList()),
      );
    } catch (_) {}

    final cur = _currentPosition;
    final hasValidCur = cur != null &&
        cur.latitude.isFinite &&
        cur.longitude.isFinite &&
        (cur.latitude != 0.0 || cur.longitude != 0.0);
    if (!hasValidCur ||
        Geolocator.distanceBetween(cur.latitude, cur.longitude, lat, lng) <=
            65.0) {
      _setAddressAndNotify(effectiveAddress, lat, lng);
    }

    return place;
  }

  /// Delete a saved offline place by [id] and persist changes.
  Future<void> deleteSavedPlace(String id) async {
    final idx = _savedPlaces.indexWhere((p) => p.id == id);
    if (idx < 0) return;
    final removed = _savedPlaces.removeAt(idx);
    _savedPlacesEpoch++;
    if (!_savedPlacesController.isClosed) {
      _savedPlacesController.add(savedPlaces);
    }

    final cur = _currentPosition;
    if (cur != null &&
        cur.latitude.isFinite &&
        cur.longitude.isFinite &&
        (cur.latitude != 0.0 || cur.longitude != 0.0) &&
        (_currentAddress == removed.address ||
            _currentAddress == removed.name ||
            Geolocator.distanceBetween(
                  cur.latitude,
                  cur.longitude,
                  removed.latitude,
                  removed.longitude,
                ) <=
                65.0)) {
      _applyInstantOfflineAddress(cur.latitude, cur.longitude, force: true);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _keySavedPlaces,
        jsonEncode(_savedPlaces.map((e) => e.toMap()).toList()),
      );
    } catch (_) {}
  }

  /// Find the closest [SavedPlace] within [maxMeters] (default 65m).
  SavedPlace? findNearestSavedPlace(
    double lat,
    double lng, {
    double maxMeters = 65.0,
  }) {
    if (!lat.isFinite || !lng.isFinite || _savedPlaces.isEmpty) return null;
    SavedPlace? best;
    double bestDist = maxMeters;
    for (final place in _savedPlaces) {
      final dist = Geolocator.distanceBetween(
        lat,
        lng,
        place.latitude,
        place.longitude,
      );
      if (dist <= bestDist) {
        bestDist = dist;
        best = place;
      }
    }
    return best;
  }

  @visibleForTesting
  void debugResetSavedPlacesForTest() {
    _savedPlacesEpoch++;
    _savedPlaces.clear();
    if (!_savedPlacesController.isClosed) {
      _savedPlacesController.add(const []);
    }
  }

  void _loadDistanceAnchorFromPrefs(SharedPreferences prefs) {
    final lat = prefs.getDouble(_keyAnchorLat);
    final lng = prefs.getDouble(_keyAnchorLng);
    final label = prefs.getString(_keyAnchorLabel);
    if (lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        (lat != 0.0 || lng != 0.0)) {
      _anchorLatitude = lat;
      _anchorLongitude = lng;
      _anchorLabel =
          (label != null && label.trim().isNotEmpty) ? label.trim() : null;
      if (!_anchorController.isClosed) {
        _anchorController.add(true);
      }
    }
  }

  /// Set and persist the offline Distance Anchor (`Mốc đo khoảng cách 0m`).
  /// Uses explicit [latitude]/[longitude] if valid, otherwise [_currentPosition].
  Future<bool> setDistanceAnchor({
    String? label,
    double? latitude,
    double? longitude,
  }) async {
    double? lat;
    double? lng;
    if (latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90.0 &&
        latitude <= 90.0 &&
        longitude >= -180.0 &&
        longitude <= 180.0 &&
        (latitude != 0.0 || longitude != 0.0)) {
      lat = latitude;
      lng = longitude;
    } else if (_currentPosition != null &&
        _currentPosition!.latitude.isFinite &&
        _currentPosition!.longitude.isFinite &&
        (_currentPosition!.latitude != 0.0 ||
            _currentPosition!.longitude != 0.0)) {
      lat = _currentPosition!.latitude;
      lng = _currentPosition!.longitude;
    }

    if (lat == null || lng == null) return false;

    final cleanLabel = label?.trim();
    final resolvedLabel = (cleanLabel != null && cleanLabel.isNotEmpty)
        ? cleanLabel
        : (_currentAddress != null && _currentAddress!.trim().isNotEmpty
            ? _currentAddress!.trim()
            : null);

    final writeEpoch = ++_anchorEpoch;
    _anchorLatitude = lat;
    _anchorLongitude = lng;
    _anchorLabel = resolvedLabel;
    if (!_anchorController.isClosed) {
      _anchorController.add(true);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_anchorEpoch != writeEpoch) return true;
      await prefs.setDouble(_keyAnchorLat, lat);
      await prefs.setDouble(_keyAnchorLng, lng);
      if (resolvedLabel != null && resolvedLabel.isNotEmpty) {
        await prefs.setString(_keyAnchorLabel, resolvedLabel);
      } else {
        await prefs.remove(_keyAnchorLabel);
      }
    } catch (_) {}

    return true;
  }

  /// Clear the persisted offline Distance Anchor.
  Future<void> clearDistanceAnchor() async {
    final clearEpoch = ++_anchorEpoch;
    _anchorLatitude = null;
    _anchorLongitude = null;
    _anchorLabel = null;
    if (!_anchorController.isClosed) {
      _anchorController.add(false);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_anchorEpoch != clearEpoch) return;
      await Future.wait([
        prefs.remove(_keyAnchorLat),
        prefs.remove(_keyAnchorLng),
        prefs.remove(_keyAnchorLabel),
      ]);
    } catch (_) {}
  }

  /// Compute offline distance & compass bearing from the active Distance Anchor
  /// offline (`Cách mốc: Xm · Y° DIR`, or `km` when `>= 1000m`).
  ({double meters, double bearingDeg, String formatted})? distanceFromAnchor([
    Position? pos,
  ]) {
    if (!hasDistanceAnchor) return null;
    final target = pos ?? _currentPosition;
    if (target == null ||
        !target.latitude.isFinite ||
        !target.longitude.isFinite ||
        (target.latitude == 0.0 && target.longitude == 0.0)) {
      return null;
    }

    final aLat = _anchorLatitude!;
    final aLng = _anchorLongitude!;
    if (_cachedAnchorDistResult != null &&
        _cachedAnchorDistALat == aLat &&
        _cachedAnchorDistALng == aLng &&
        _cachedAnchorDistTLat == target.latitude &&
        _cachedAnchorDistTLng == target.longitude) {
      return _cachedAnchorDistResult;
    }

    final meters = Geolocator.distanceBetween(
      aLat,
      aLng,
      target.latitude,
      target.longitude,
    );
    if (!meters.isFinite) return null;

    final lat1 = aLat * math.pi / 180.0;
    final lat2 = target.latitude * math.pi / 180.0;
    final dLng = (target.longitude - aLng) * math.pi / 180.0;
    final y = math.sin(dLng) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    final rawBearing = math.atan2(y, x) * 180.0 / math.pi;
    final bearingDeg = ((rawBearing % 360.0) + 360.0) % 360.0;

    final degInt = bearingDeg.round() % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final dir = dirs[((degInt + 22.5) ~/ 45) % 8];

    final roundedMeters = meters.round();
    final distStr = roundedMeters >= 1000
        ? '${(meters / 1000.0).toStringAsFixed(2)}km'
        : '${roundedMeters}m';

    final result = (
      meters: meters,
      bearingDeg: bearingDeg,
      formatted: AppStrings.t(
        'Cách mốc: $distStr · $degInt° $dir',
        'From anchor: $distStr · $degInt° $dir',
      ),
    );
    _cachedAnchorDistALat = aLat;
    _cachedAnchorDistALng = aLng;
    _cachedAnchorDistTLat = target.latitude;
    _cachedAnchorDistTLng = target.longitude;
    _cachedAnchorDistResult = result;
    return result;
  }

  /// Applies local offline address (saved places -> tiered LRU cache
  /// -> urban Vietnam districts -> 63-province lookup).
  bool _applyInstantOfflineAddress(
    double lat,
    double lng, {
    bool force = false,
  }) {
    final savedMatch = findNearestSavedPlace(lat, lng);
    if (savedMatch != null) {
      final addr = savedMatch.address.trim().isNotEmpty
          ? savedMatch.address.trim()
          : savedMatch.name.trim();
      if (addr.isNotEmpty) {
        _setAddressAndNotify(addr, lat, lng);
        return true;
      }
    }

    final bool stale = force ||
        _currentAddress == null ||
        _currentAddressLat == null ||
        _currentAddressLng == null ||
        Geolocator.distanceBetween(
              lat,
              lng,
              _currentAddressLat!,
              _currentAddressLng!,
            ) >=
            35.0;
    if (!stale) return true;

    // Never clobber an already-resolved online street address within 150m
    // with a coarser offline "Gần ..." / district fallback while GPS jitters.
    if (!force &&
        _currentAddress != null &&
        _currentAddress!.trim().isNotEmpty &&
        _lastOnlineGeocodeLat != null &&
        _lastOnlineGeocodeLng != null &&
        Geolocator.distanceBetween(
              lat,
              lng,
              _lastOnlineGeocodeLat!,
              _lastOnlineGeocodeLng!,
            ) <
            150.0) {
      return true;
    }

    final tiered = _findTieredCachedAddress(lat, lng);
    if (tiered != null) {
      _setAddressAndNotify(tiered, lat, lng);
      return true;
    }

    final offlineLabel = lookupOfflineAddressLabel(lat, lng);
    if (offlineLabel != null && offlineLabel.trim().isNotEmpty) {
      _setAddressAndNotify(offlineLabel.trim(), lat, lng);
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

  Future<LocationPermission> _requestPermissionSingleFlight() {
    final inFlight = _permissionRequestInFlight;
    if (inFlight != null) return inFlight;
    final future = () async {
      final current = await Geolocator.checkPermission();
      if (current != LocationPermission.denied) return current;
      return Geolocator.requestPermission();
    }();
    _permissionRequestInFlight = future;
    future.whenComplete(() {
      if (identical(_permissionRequestInFlight, future)) {
        _permissionRequestInFlight = null;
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
        permission = await _requestPermissionSingleFlight();
        if (permission == LocationPermission.denied) {
          _updateStatus(GpsStatus.denied);
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
        return false;
      }

      unawaited(_refreshLocationAccuracyStatus());

      if (_positionSubscription == null) {
        _startPositionStream();
      } else if (_gpsStatus == GpsStatus.disabled ||
          _gpsStatus == GpsStatus.denied) {
        _updateStatus(GpsStatus.searching);
        _startPositionStream();
      }
      if (_gnssHolders.isNotEmpty) {
        startGnssMonitoring(force: true, ownerId: _gnssHolders.first);
      }
      return true;
    } catch (e) {
      debugPrint('LocationService checkAndRequestPermission error: $e');
      _updateStatus(GpsStatus.denied);
      return false;
    }
  }

  int? _lastClockCheckGpsMs;
  int? _lastClockCheckWallMs;

  /// Records one clock-drift sample. Returns true when the detected flag
  /// changed. Ignores repeated samples of the same fix and stale fixes.
  bool _recordDriftSample(int driftSec, int fixTimeMs) {
    if (fixTimeMs == _lastDriftFixMs) return false;
    _lastDriftFixMs = fixTimeMs;
    _lastStreamDriftSeconds = driftSec;
    final before = _streamTimeDriftDetected;
    if (driftSec.abs() > 900) {
      _driftBadStreak++;
      if (_driftBadStreak >= 3) _streamTimeDriftDetected = true;
    } else {
      _driftBadStreak = 0;
      _streamTimeDriftDetected = false;
    }
    return before != _streamTimeDriftDetected;
  }

  void _publishSecurityFlags() {
    final base = _currentDeviceSecurity;
    _emitDeviceSecurityIfUpdated(
      DeviceSecurityCheckResult(
        isSupportedPlatform: base.isSupportedPlatform,
        isAutoTimeEnabled: base.isAutoTimeEnabled,
        isAutoTimeZoneEnabled: base.isAutoTimeZoneEnabled,
        isLocationEnabled: base.isLocationEnabled,
        isMockLocationDetected: _mockLocationObservedInStream,
        isTimeDriftDetected: _streamTimeDriftDetected,
        gpsTimeDriftSeconds: _lastStreamDriftSeconds,
        checkedAt: DateTime.now(),
      ),
    );
  }

  void _applyPosition(    Position position, {
    required bool isLive,
    bool resolveOnlineAddress = true,
    bool checkClockDrift = false,
  }) {
    if (position.isMocked) {
      if (!isLive) return;
      _mockLocationObservedInStream = true;
      _lastMockStreamSeenAt = DateTime.now();
      _publishSecurityFlags();
      unawaited(checkDeviceSecurityNow());
      return;
    }
    if (isLive && _mockLocationObservedInStream) {
      // Clear mock latch immediately upon 1 clean live non-mocked fix.
      _mockLocationObservedInStream = false;
      _lastMockStreamSeenAt = null;
      _publishSecurityFlags();
      unawaited(checkDeviceSecurityNow());
    }

    // Conservative clock drift detection covering BOTH backward and forward
    // manual clock shifts (>15 min). Forward shifts are validated against live
    // advancing GPS fix timestamps (deltaGps <= 20s) so stale cached fixes
    // never cause false positives while live forward-tampered clocks are caught.
    if (checkClockDrift &&
        isLive &&
        position.accuracy.isFinite &&
        position.accuracy > 0 &&
        position.accuracy <= 25 &&
        position.timestamp.millisecondsSinceEpoch > 0) {
      final fixMs = position.timestamp.millisecondsSinceEpoch;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final fixAgeMs = nowMs - fixMs;
      final prevGpsMs = _lastClockCheckGpsMs;
      final prevWallMs = _lastClockCheckWallMs;
      final bool isAdvancingLiveFix = prevGpsMs != null &&
          prevWallMs != null &&
          (fixMs - prevGpsMs) > 0 &&
          (fixMs - prevGpsMs) <= 20000 &&
          ((nowMs - prevWallMs) - (fixMs - prevGpsMs)).abs() <= 15000;
      _lastClockCheckGpsMs = fixMs;
      _lastClockCheckWallMs = nowMs;
      final bool acceptSample = (fixAgeMs >= 0 && fixAgeMs <= 15000) ||
          fixAgeMs < -900000 ||
          (fixAgeMs > 900000 && isAdvancingLiveFix);
      if (acceptSample) {
        final driftSec = (fixAgeMs / 1000).round();
        final changed = _recordDriftSample(driftSec, fixMs);
        if (changed) {
          _publishSecurityFlags();
          unawaited(checkDeviceSecurityNow());
        }
      }
    }

    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        position.latitude < -90.0 ||
        position.latitude > 90.0 ||
        position.longitude < -180.0 ||
        position.longitude > 180.0) {
      return;
    }
    if (position.latitude == 0.0 && position.longitude == 0.0) return;

    // 1. Never allow a non-live / stale last-known fix to overwrite a live GPS stream fix.
    if (!isLive && _hasLiveStreamPosition) {
      return;
    }

    final current = _currentPosition;
    final now = DateTime.now();
    if (current != null && _hasLiveStreamPosition && isLive) {
      final prevTsMs = current.timestamp.millisecondsSinceEpoch;
      final nextTsMs = position.timestamp.millisecondsSinceEpoch;

      // 2. Reject out-of-order stale timestamps older than current fix by > 2s.
      if (prevTsMs > 0 && nextTsMs > 0 && nextTsMs < prevTsMs - 2000) {
        return;
      }

      final prevAcc = (current.accuracy.isFinite && current.accuracy > 0)
          ? current.accuracy
          : 999.0;
      final incomingAcc = (position.accuracy.isFinite && position.accuracy > 0)
          ? position.accuracy
          : 999.0;
      final distM = Geolocator.distanceBetween(
        current.latitude,
        current.longitude,
        position.latitude,
        position.longitude,
      );
      final prevLiveAgeSec = _lastLiveAcceptedAt != null
          ? now.difference(_lastLiveAcceptedAt!).inSeconds
          : 0;

      // 3. Reject severe accuracy degradation (e.g. cell-tower / Wi-Fi bounce
      // replacing a recent locked GPS fix).
      if (prevLiveAgeSec <= 60 && prevAcc <= 50.0) {
        if (incomingAcc > 100.0) {
          return;
        }
        if (prevLiveAgeSec <= 30 &&
            incomingAcc > math.max(prevAcc * 2.5, 45.0) &&
            distM > math.max(prevAcc, 20.0)) {
          return;
        }
      } else if (prevLiveAgeSec <= 300 && prevAcc <= 100.0 && incomingAcc > 500.0) {
        return;
      }

      // 4. Impossible-speed / teleport glitch filter with 2-hit confirmation.
      if (prevTsMs > 0 && nextTsMs > prevTsMs) {
        final dtSec = (nextTsMs - prevTsMs) / 1000.0;
        if (dtSec >= 0.3 &&
            dtSec <= 25.0 &&
            distM > math.max(80.0, incomingAcc + prevAcc)) {
          final impliedSpeedMps = distM / dtSec;
          if (impliedSpeedMps > 65.0 && incomingAcc > prevAcc * 0.7) {
            final pending = _pendingJumpCandidate;
            final pendingAt = _pendingJumpCandidateAt;
            final confirmed = pending != null &&
                pendingAt != null &&
                now.difference(pendingAt).inSeconds <= 15 &&
                Geolocator.distanceBetween(
                      pending.latitude,
                      pending.longitude,
                      position.latitude,
                      position.longitude,
                    ) <=
                    math.max(60.0, incomingAcc);
            if (!confirmed) {
              _pendingJumpCandidate = position;
              _pendingJumpCandidateAt = now;
              return;
            }
            _pendingJumpCandidate = null;
            _pendingJumpCandidateAt = null;
          }
        }
      }

      // 5. Stationary GPS micro-drift deadband: hold coordinates steady when
      // jittering within a few meters at near-zero speed unless accuracy sharpened
      // (still allow exact-same-coordinate accuracy/altitude updates when distM == 0).
      final bool isStationarySpeed =
          !position.speed.isFinite || position.speed < 1.0;
      if (prevLiveAgeSec <= 60 &&
          prevAcc <= 30.0 &&
          isStationarySpeed &&
          distM > 0.05 &&
          distM < math.max(4.0, incomingAcc * 0.35) &&
          incomingAcc >= prevAcc * 0.85) {
        _lastLiveAcceptedAt = now;
        return;
      }

      if (distM >= 15.0) {
        _pendingJumpCandidate = null;
        _pendingJumpCandidateAt = null;
      }
    }

    _currentPosition = position;

    if (isLive) {
      _hasLiveStreamPosition = true;
      _lastLiveAcceptedAt = now;
      _isUsingCachedLocation = false;
      _updateStatus(
        (position.accuracy > 0 && position.accuracy <= 100)
            ? GpsStatus.locked
            : GpsStatus.searching,
      );
      _saveCachedPositionThrottled(position);
      unawaited(
        MapTileCacheService.instance.prefetchAreaTiles(
          lat: position.latitude,
          lng: position.longitude,
        ),
      );
    } else {
      final ageMs =
          DateTime.now().difference(position.timestamp).inMilliseconds.abs();
      final isFreshLastKnown =
          ageMs <= 60000 && position.accuracy > 0 && position.accuracy <= 100;
      _isUsingCachedLocation = !isFreshLastKnown;
      _updateStatus(isFreshLastKnown ? GpsStatus.locked : GpsStatus.searching);
    }

    if (!_positionController.isClosed) {
      _positionController.add(position);
    }

    // Populate local offline street/province synchronously before async geocoding
    _applyInstantOfflineAddress(position.latitude, position.longitude);
    if (resolveOnlineAddress && (isLive || position.accuracy <= 45.0)) {
      resolveAddress(
        position.latitude,
        position.longitude,
        accuracy: position.accuracy,
      );
    }

    _recomputeAndEmitEnvironment();
    if (_envMonitoringActive) {
      unawaited(_maybeFetchWeatherForPosition(position));
    }
    if (Platform.isAndroid &&
        position.altitudeAccuracy.isFinite &&
        position.altitudeAccuracy > 0 &&
        position.altitudeAccuracy <= maxTrustedAltitudeAccuracyM) {
      unawaited(_resolveNativeMslAltitude(position));
    }
  }

  Future<void> _resolveNativeMslAltitude(Position position) async {
    if (!Platform.isAndroid) return;
    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        !position.altitude.isFinite) {
      return;
    }
    try {
      final res = await _geocoderChannel
          .invokeMapMethod<String, dynamic>('convertToMslAltitude', {
        'latitude': position.latitude,
        'longitude': position.longitude,
        'altitude': position.altitude,
        'altitudeAccuracy': position.altitudeAccuracy,
      }).timeout(const Duration(milliseconds: 500));
      if (res == null) return;
      final mslRaw = res['mslAltitudeMeters'];
      if (mslRaw is! num || !mslRaw.toDouble().isFinite) return;
      final mslAccRaw = res['mslAltitudeAccuracyMeters'];
      _nativeMslLat = position.latitude;
      _nativeMslLng = position.longitude;
      _nativeMslRawAlt = position.altitude;
      _nativeMslAltitudeMeters = mslRaw.toDouble();
      _nativeMslAccuracyMeters = (mslAccRaw is num &&
              mslAccRaw.toDouble().isFinite &&
              mslAccRaw > 0)
          ? mslAccRaw.toDouble()
          : position.altitudeAccuracy;
      final current = _currentPosition;
      if (current != null &&
          (current.latitude - position.latitude).abs() < 1e-6 &&
          (current.longitude - position.longitude).abs() < 1e-6 &&
          !_positionController.isClosed) {
        _positionController.add(current);
      }
    } catch (_) {}
  }

  Future<void> _refreshLocationAccuracyStatus() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final status = await Geolocator.getLocationAccuracy()
          .timeout(const Duration(seconds: 2));
      final isApprox = status == LocationAccuracyStatus.reduced;
      if (_isApproximateLocation != isApprox) {
        _isApproximateLocation = isApprox;
        approximateLocationNotifier.value = isApprox;
      }
    } catch (_) {}
  }

  LocationSettings _buildPlatformLocationSettings({int distanceFilter = 3}) {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: distanceFilter,
        intervalDuration: const Duration(seconds: 2),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: distanceFilter,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilter,
    );
  }

  bool _pausedForBackground = false;
  bool _hadPositionStreamBeforePause = false;

  /// Pauses continuous GPS streaming and periodic address polling when the app
  /// enters background to eliminate unnecessary GPS/battery drain.
  void pauseForBackground() {
    if (_pausedForBackground) return;
    _pausedForBackground = true;
    _hadPositionStreamBeforePause = _positionSubscription != null;
    _positionSubscription?.cancel();
    _positionSubscription = null;
    _addressRefreshTimer?.cancel();
    _addressRefreshTimer = null;
  }

  /// Restores passive GPS streaming when the app returns to foreground.
  void resumeFromBackground() {
    if (!_pausedForBackground) return;
    _pausedForBackground = false;
    if (_hadPositionStreamBeforePause) {
      _hadPositionStreamBeforePause = false;
      unawaited(startPositionStreamIfPermitted());
    }
  }

  void _startPositionStream() {
    if (_pausedForBackground) {
      _hadPositionStreamBeforePause = true;
      return;
    }
    _positionSubscription?.cancel();

    final locationSettings = _buildPlatformLocationSettings(distanceFilter: 3);

    try {
      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen(
        (Position position) => _applyPosition(
          position,
          isLive: true,
          checkClockDrift: true,
        ),
        onError: (Object error) {
          debugPrint('Location stream error: $error');
          if (error is LocationServiceDisabledException) {
            _updateStatus(GpsStatus.disabled);
          } else if (error is PermissionDeniedException) {
            _updateStatus(GpsStatus.denied);
          } else {
            _loadOsLastKnownImmediate();
          }
        },
        onDone: () {
          _positionSubscription = null;
        },
      );
    } catch (e) {
      debugPrint('LocationService getPositionStream error: $e');
    }

    _loadOsLastKnownImmediate();
    getCurrentPosition();
    _startPeriodicAddressRefresh();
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
        prefs.setDouble(_keyCachedAltAcc, pos.altitudeAccuracy),
        prefs.setDouble(_keyCachedAcc, pos.accuracy),
        prefs.setInt(_keyCachedTs, pos.timestamp.millisecondsSinceEpoch),
      ]);
    } catch (_) {}
  }

  /// Saves the user's exact street/house number at the current `(lat, lng)`
  /// directly into `_addressLru` + `SharedPreferences` for instant offline hits.
  Future<void> cacheManualAddress(String address) async {
    final clean = address.trim();
    if (clean.isEmpty) return;

    double? lat;
    double? lng;
    final pos = _currentPosition;
    if (pos != null &&
        pos.latitude.isFinite &&
        pos.longitude.isFinite &&
        (pos.latitude != 0.0 || pos.longitude != 0.0)) {
      lat = pos.latitude;
      lng = pos.longitude;
    } else if (_currentAddressLat != null &&
        _currentAddressLng != null &&
        _currentAddressLat!.isFinite &&
        _currentAddressLng!.isFinite &&
        (_currentAddressLat != 0.0 || _currentAddressLng != 0.0)) {
      lat = _currentAddressLat;
      lng = _currentAddressLng;
    }

    if (lat == null || lng == null) {
      _setAddressAndNotify(clean, null, null);
      return;
    }

    _setAddressAndNotify(clean, lat, lng);

    final parsed = _parseAddressComponents(clean);
    await _saveAddressToLru(
      lat,
      lng,
      clean,
      houseNumber: parsed.houseNumber,
      road: parsed.road,
      ward: parsed.ward,
      district: parsed.district,
      province: parsed.province,
    );
  }

  Future<void> _saveAddressToLru(
    double lat,
    double lng,
    String address, {
    String? houseNumber,
    String? road,
    String? ward,
    String? district,
    String? province,
  }) async {
    final clean = address.trim();
    if (clean.isEmpty) return;

    _addressLruEpoch++;
    _addressLru.removeWhere((e) {
      final d = Geolocator.distanceBetween(lat, lng, e.lat, e.lng);
      return d < 15.0 || (e.address == clean && d < 100.0);
    });
    _addressLru.insert(
      0,
      _CachedAddressEntry(
        lat: lat,
        lng: lng,
        houseNumber: houseNumber,
        road: road,
        ward: ward,
        district: district,
        province: province,
        address: clean,
      ),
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

  static final RegExp _plusCodeTokenRegex = RegExp(r'\S*\+\S*');
  static final RegExp _multiSpaceRegex = RegExp(r'\s+');
  static final RegExp _houseNumberPrefixRegex = RegExp(
    r'^(?:Số\s+)?(\d+[A-Za-z0-9/\-]*)\s+(.+)$',
    caseSensitive: false,
  );

  static String? _cleanAddressToken(String? raw) {
    if (raw == null) return null;
    final segments = raw
        .split(',')
        .map((seg) => seg
            .trim()
            .replaceAll(_plusCodeTokenRegex, '')
            .replaceAll(_multiSpaceRegex, ' ')
            .trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return null;
    return segments.join(', ');
  }

  static bool _isVietnamCountryToken(String token) {
    final l = token.trim().toLowerCase();
    return l == 'việt nam' || l == 'viet nam' || l == 'vietnam';
  }

  static bool _isUnnamedRoadToken(String token) {
    final l = token.trim().toLowerCase();
    return l == 'unnamed road' || l == 'đường không tên';
  }

  static _ResolvedAddressCandidate _parseAddressComponents(String address) {
    final rawParts = address
        .split(',')
        .map((s) => _cleanAddressToken(s))
        .whereType<String>()
        .where((s) =>
            s.isNotEmpty &&
            !_isVietnamCountryToken(s) &&
            !_isUnnamedRoadToken(s))
        .toList();

    if (rawParts.isEmpty) {
      return const _ResolvedAddressCandidate();
    }

    String? province;
    String? district;
    String? ward;
    String? road;
    String? houseNumber;

    if (rawParts.length >= 2) {
      province = rawParts.last;
    }
    if (rawParts.length >= 3) {
      district = rawParts[rawParts.length - 2];
    }
    if (rawParts.length >= 4) {
      ward = rawParts[rawParts.length - 3];
    }

    if (rawParts.length >= 2) {
      final first = rawParts.first;
      if (first != ward && first != district && first != province) {
        final match = _houseNumberPrefixRegex.firstMatch(first);
        if (match != null) {
          houseNumber = match.group(1)?.trim();
          road = match.group(2)?.trim();
        } else {
          road = first;
        }
      }
    }

    return _ResolvedAddressCandidate(
      houseNumber: houseNumber,
      road: road,
      ward: ward,
      district: district,
      province: province,
      formatted: address,
    );
  }

  static String? _joinUniqueAddressParts(
    List<String?> rawParts, {
    bool stripVietnamWhenAdminPresent = true,
  }) {
    final parts = <String>[];
    for (final raw in rawParts) {
      final cleaned = _cleanAddressToken(raw);
      if (cleaned == null) continue;
      for (final token in cleaned
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)) {
        if (_isUnnamedRoadToken(token)) continue;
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

    if (parts.isEmpty) return null;
    final filtered = (stripVietnamWhenAdminPresent && parts.length >= 2)
        ? parts.where((p) => !_isVietnamCountryToken(p)).toList()
        : parts;
    if (filtered.isEmpty) return null;
    return filtered.join(', ');
  }

  /// Offline address resolution (saved places -> 500-entry tiered LRU cache
  /// -> 120+ Vietnam urban districts -> 63 provinces -> global places/region).
  /// Runs 100% locally with zero network requests.
  Timer? _addressRefreshTimer;

  Future<void> _refreshPermissionStatusForTimer() async {
    final permitted = await startPositionStreamIfPermitted();
    if (!permitted && _gpsStatus != GpsStatus.disabled) {
      try {
        final permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.deniedForever) {
          _updateStatus(GpsStatus.denied);
          _addressRefreshTimer?.cancel();
          _addressRefreshTimer = null;
        } else if (permission == LocationPermission.denied) {
          _updateStatus(GpsStatus.denied);
        }
      } catch (_) {}
    }
  }

  void _startPeriodicAddressRefresh() {
    _addressRefreshTimer?.cancel();
    _addressRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_positionSubscription == null) {
        unawaited(_refreshPermissionStatusForTimer());
        return;
      }
      final pos = _currentPosition;
      if (pos == null || !pos.latitude.isFinite || !pos.longitude.isFinite) {
        unawaited(getCurrentPosition(timeout: const Duration(seconds: 3)));
        return;
      }
      unawaited(
        resolveAddress(
          pos.latitude,
          pos.longitude,
          accuracy: pos.accuracy,
          force: false,
        ),
      );
    });
  }

  double? _lastOnlineGeocodeLat;
  double? _lastOnlineGeocodeLng;
  double? _lastOnlineGeocodeAccuracy;
  bool _lastOnlineGeocodeHadHouseNumber = false;
  DateTime? _lastOnlineGeocodeAt;
  String? _lastAddressSource;
  int _nativeGeocodeConsecutiveFailures = 0;
  bool _isOnlineGeocoding = false;
  double? _queuedGeocodeLat;
  double? _queuedGeocodeLng;
  double? _queuedGeocodeAccuracy;
  bool _queuedGeocodeForce = false;
  DateTime? _lastNominatimFailureTime;

  static String _normalizeRoadForCompare(String raw) {
    var s = raw.toLowerCase().trim();
    const replacements = <String, String>{
      'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
      'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
      'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
      'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
      'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
      'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
      'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
      'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
      'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
      'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
      'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
      'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
      'đ': 'd',
    };
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final ch = s[i];
      buf.write(replacements[ch] ?? ch);
    }
    s = buf.toString();
    s = s.replaceAll(
      RegExp(r'\b(pho|duong|dai lo|ngo|hem|ngach|street|st|road|rd|avenue|ave|lane|ln)\b'),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool _roadsAreCompatible(String? a, String? b) {
    if (a == null || b == null) return false;
    final na = _normalizeRoadForCompare(a);
    final nb = _normalizeRoadForCompare(b);
    if (na.isEmpty || nb.isEmpty) return false;
    if (na == nb) return true;
    if (na.length >= 4 && nb.contains(na)) return true;
    if (nb.length >= 4 && na.contains(nb)) return true;
    return false;
  }

  /// Merges a verified OSM/Photon house number onto a street-only native
  /// address (preserving Apple/Google's local Vietnamese ward/district/city).
  @visibleForTesting
  static ({String formatted, String? houseNumber, String? road})?
      mergeHouseNumberIntoNativeAddress({
    required String nativeFormatted,
    String? nativeHouseNumber,
    String? nativeRoad,
    required String? osmHouseNumber,
    required String? osmRoad,
    double? osmDistanceMeters,
  }) {
    final cleanOsmHouse = _cleanAddressToken(osmHouseNumber);
    if (cleanOsmHouse == null || cleanOsmHouse.isEmpty) return null;

    final parsedNative = _parseAddressComponents(nativeFormatted);
    final existingHouse =
        _cleanAddressToken(nativeHouseNumber) ?? parsedNative.houseNumber;
    if (existingHouse != null && existingHouse.isNotEmpty) return null;

    final cleanNativeRoad = _cleanAddressToken(nativeRoad) ?? parsedNative.road;
    final cleanOsmRoad = _cleanAddressToken(osmRoad);

    final bool compatibleRoad =
        cleanNativeRoad == null ||
        cleanOsmRoad == null ||
        _roadsAreCompatible(cleanNativeRoad, cleanOsmRoad);
    final bool veryClosePin =
        osmDistanceMeters != null && osmDistanceMeters <= 25.0;
    if (!compatibleRoad && !veryClosePin) {
      return null;
    }

    final segments = nativeFormatted
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (segments.isEmpty) return null;

    if (cleanNativeRoad != null &&
        segments.first.toLowerCase().contains(cleanNativeRoad.toLowerCase())) {
      if (segments.first.toLowerCase().startsWith(cleanOsmHouse.toLowerCase())) {
        return null;
      }
      segments[0] = '$cleanOsmHouse ${segments.first}';
      return (
        formatted: segments.join(', '),
        houseNumber: cleanOsmHouse,
        road: cleanNativeRoad,
      );
    }

    final mergedStreet = cleanOsmRoad != null
        ? '$cleanOsmHouse $cleanOsmRoad'
        : (cleanNativeRoad != null
            ? '$cleanOsmHouse $cleanNativeRoad'
            : cleanOsmHouse);
    return (
      formatted: '$mergedStreet, ${segments.join(', ')}',
      houseNumber: cleanOsmHouse,
      road: cleanOsmRoad ?? cleanNativeRoad,
    );
  }

  Future<String?> resolveAddress(
    double latitude,
    double longitude, {
    double? accuracy,
    bool force = false,
  }) async {
    if (!latitude.isFinite || !longitude.isFinite) return _currentAddress;
    if (!force) {
      _applyInstantOfflineAddress(latitude, longitude, force: false);
    }

    final double? movedSinceOnlineM =
        (_lastOnlineGeocodeLat != null && _lastOnlineGeocodeLng != null)
            ? Geolocator.distanceBetween(
                _lastOnlineGeocodeLat!,
                _lastOnlineGeocodeLng!,
                latitude,
                longitude,
              )
            : null;

    final now = DateTime.now();
    final int secondsSinceLastOnline = _lastOnlineGeocodeAt != null
        ? now.difference(_lastOnlineGeocodeAt!).inSeconds
        : 9999;

    final bool accuracySignificantlyImproved = accuracy != null &&
        accuracy.isFinite &&
        accuracy > 0 &&
        accuracy <= 20.0 &&
        (_lastOnlineGeocodeAccuracy == null ||
            _lastOnlineGeocodeAccuracy! > 30.0 ||
            (!_lastOnlineGeocodeHadHouseNumber &&
                accuracy <= _lastOnlineGeocodeAccuracy! * 0.72)) &&
        ((movedSinceOnlineM == null || movedSinceOnlineM >= 5.0) ||
            (!_lastOnlineGeocodeHadHouseNumber && secondsSinceLastOnline >= 8));

    // Keep stationary house number steady within 12m GPS jitter, refreshing
    // immediately whenever user moves >= 12m or accuracy sharpens significantly.
    if (!force &&
        !accuracySignificantlyImproved &&
        _currentAddress != null &&
        _currentAddress!.trim().isNotEmpty &&
        movedSinceOnlineM != null &&
        movedSinceOnlineM < 12.0) {
      return _currentAddress;
    }
    if (_isOnlineGeocoding) {
      _queuedGeocodeLat = latitude;
      _queuedGeocodeLng = longitude;
      _queuedGeocodeAccuracy = accuracy;
      if (force) _queuedGeocodeForce = true;
      return _currentAddress;
    }
    if (!await _isDeviceOnline(forceRefresh: force)) {
      if (force) {
        _applyInstantOfflineAddress(latitude, longitude, force: true);
      }
      return _currentAddress;
    }
    _isOnlineGeocoding = true;
    _queuedGeocodeLat = null;
    _queuedGeocodeLng = null;
    _queuedGeocodeAccuracy = null;
    _queuedGeocodeForce = false;

    try {
      String? detailed;
      String? sourceUsed;
      Map<String, dynamic>? nativeMap;
      String? enrichedHouseNumber;
      String? enrichedRoad;
      if (Platform.isAndroid || Platform.isIOS) {
        try {
          nativeMap = await _geocoderChannel
              .invokeMapMethod<String, dynamic>('reverseGeocode', {
            'latitude': latitude,
            'longitude': longitude,
          }).timeout(const Duration(seconds: 4));
          final formatted = nativeMap?['formatted'];
          if (formatted is String && formatted.trim().isNotEmpty) {
            detailed = formatted.trim();
            sourceUsed = 'native';
            _nativeGeocodeConsecutiveFailures = 0;
          } else {
            _nativeGeocodeConsecutiveFailures++;
          }
        } catch (_) {
          _nativeGeocodeConsecutiveFailures++;
        }
      }

      // Enrich missing house number via OSM Nominatim / Photon when Apple CLGeocoder
      // (especially in Vietnam) or Android Geocoder returns only a street name.
      if (detailed != null) {
        final nativeHouse =
            _CachedAddressEntry._cleanOpt(nativeMap?['houseNumber']);
        final nativeRoad = _CachedAddressEntry._cleanOpt(nativeMap?['road']);
        final parsedNative = _parseAddressComponents(detailed);
        final hasNativeHouse =
            (nativeHouse != null && nativeHouse.isNotEmpty) ||
            (parsedNative.houseNumber != null &&
                parsedNative.houseNumber!.isNotEmpty);
        final bool goodAccuracyForHouse =
            force || accuracy == null || !accuracy.isFinite || accuracy <= 45.0;
        final bool inOsmCooldown = !force &&
            _lastNominatimFailureTime != null &&
            DateTime.now().difference(_lastNominatimFailureTime!) <
                _nominatimFailureCooldown;
        if (!hasNativeHouse &&
            goodAccuracyForHouse &&
            !inOsmCooldown &&
            await _isDeviceOnline()) {
          final osm = await _fetchOsmStructuredForEnrichment(
            latitude,
            longitude,
          );
          if (osm != null &&
              osm.houseNumber != null &&
              osm.houseNumber!.isNotEmpty) {
            final merged = mergeHouseNumberIntoNativeAddress(
              nativeFormatted: detailed,
              nativeHouseNumber: nativeHouse,
              nativeRoad: nativeRoad,
              osmHouseNumber: osm.houseNumber,
              osmRoad: osm.road,
              osmDistanceMeters: osm.distanceMeters,
            );
            if (merged != null) {
              detailed = merged.formatted;
              enrichedHouseNumber = merged.houseNumber;
              enrichedRoad = merged.road;
            }
          }
        }
      }

      if (detailed == null) {
        // Avoid flickering between native Geocoder and OSM Nominatim street
        // names when stationary or after a single transient native hiccup.
        final bool keepRecentNative = !force &&
            _lastAddressSource == 'native' &&
            _currentAddress != null &&
            _currentAddress!.trim().isNotEmpty &&
            movedSinceOnlineM != null &&
            movedSinceOnlineM < 80.0 &&
            _nativeGeocodeConsecutiveFailures < 2;
        final inNominatimCooldown = !force &&
            _lastNominatimFailureTime != null &&
            DateTime.now().difference(_lastNominatimFailureTime!) <
                _nominatimFailureCooldown;
        if (!keepRecentNative &&
            !inNominatimCooldown &&
            await _isDeviceOnline(forceRefresh: force)) {
          final osm = await _fetchOsmStructuredForEnrichment(
            latitude,
            longitude,
          );
          if (osm != null &&
              osm.formatted != null &&
              osm.formatted!.isNotEmpty) {
            detailed = osm.formatted;
            enrichedHouseNumber = osm.houseNumber;
            enrichedRoad = osm.road;
            sourceUsed = 'nominatim';
            _lastNominatimFailureTime = null;
          } else {
            _lastNominatimFailureTime = DateTime.now();
          }
        }
      }
      if (detailed != null && detailed.isNotEmpty) {
        _lastOnlineGeocodeLat = latitude;
        _lastOnlineGeocodeLng = longitude;
        _lastOnlineGeocodeAccuracy = accuracy;
        _lastOnlineGeocodeAt = DateTime.now();
        if (sourceUsed != null) {
          _lastAddressSource = sourceUsed;
        }
        _setAddressAndNotify(detailed, latitude, longitude);

        final parsed = _parseAddressComponents(detailed);
        final nativeHouse = enrichedHouseNumber ??
            _CachedAddressEntry._cleanOpt(nativeMap?['houseNumber']);
        final nativeRoad = enrichedRoad ??
            _CachedAddressEntry._cleanOpt(nativeMap?['road']);
        final nativeWard =
            _CachedAddressEntry._cleanOpt(nativeMap?['subLocality']);
        final nativeProvince =
            _CachedAddressEntry._cleanOpt(nativeMap?['adminArea']);
        final rawSubAdmin =
            _CachedAddressEntry._cleanOpt(nativeMap?['subAdminArea']);
        final rawLocality =
            _CachedAddressEntry._cleanOpt(nativeMap?['locality']);
        final nativeDistrict = rawSubAdmin ??
            (rawLocality != null &&
                    (nativeProvince == null ||
                        rawLocality.toLowerCase() !=
                            nativeProvince.toLowerCase())
                ? rawLocality
                : null);

        final resolvedProvince = nativeProvince ?? parsed.province;
        final resolvedDistrict = nativeDistrict ?? parsed.district;
        final resolvedWard = nativeWard ?? parsed.ward;
        final fallbackRoad = (parsed.road != null &&
                parsed.road != resolvedWard &&
                parsed.road != resolvedDistrict &&
                parsed.road != resolvedProvince)
            ? parsed.road
            : null;
        final resolvedRoad = nativeRoad ?? fallbackRoad;
        final resolvedHouse = nativeHouse ??
            ((resolvedRoad != null && resolvedRoad == parsed.road)
                ? parsed.houseNumber
                : null);
        _lastOnlineGeocodeHadHouseNumber =
            resolvedHouse != null && resolvedHouse.isNotEmpty;

        unawaited(
          _saveAddressToLru(
            latitude,
            longitude,
            detailed,
            houseNumber: resolvedHouse,
            road: resolvedRoad,
            ward: resolvedWard,
            district: resolvedDistrict,
            province: resolvedProvince,
          ),
        );
      }
    } catch (_) {
      // Offline or timeout: never guess a vague district name.
    } finally {
      _isOnlineGeocoding = false;
      final qLat = _queuedGeocodeLat;
      final qLng = _queuedGeocodeLng;
      final qAcc = _queuedGeocodeAccuracy;
      final qForce = _queuedGeocodeForce;
      _queuedGeocodeLat = null;
      _queuedGeocodeLng = null;
      _queuedGeocodeAccuracy = null;
      _queuedGeocodeForce = false;
      if (qLat != null && qLng != null) {
        final distM = Geolocator.distanceBetween(latitude, longitude, qLat, qLng);
        if (qForce || distM >= 12.0) {
          unawaited(
            resolveAddress(qLat, qLng, accuracy: qAcc, force: qForce),
          );
        }
      }
    }
    return _currentAddress;
  }

  Future<
      ({
        String? houseNumber,
        String? road,
        String? formatted,
        double? distanceMeters,
      })?> _fetchOsmStructuredForEnrichment(
    double latitude,
    double longitude,
  ) async {
    final nom = await _fetchNominatimStructured(latitude, longitude);
    if (nom != null &&
        nom.houseNumber != null &&
        nom.houseNumber!.isNotEmpty) {
      return nom;
    }
    final photon = await _fetchPhotonStructured(latitude, longitude);
    if (photon != null &&
        photon.houseNumber != null &&
        photon.houseNumber!.isNotEmpty) {
      return photon;
    }
    return nom ?? photon;
  }

  Future<
      ({
        String? houseNumber,
        String? road,
        String? formatted,
        double? distanceMeters,
      })?> _fetchNominatimStructured(
    double latitude,
    double longitude,
  ) async {
    if (!await _isDeviceOnline()) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': latitude.toStringAsFixed(6),
        'lon': longitude.toStringAsFixed(6),
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': AppStrings.isVietnamese ? 'vi' : AppStrings.resolvedLangCode,
      });
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 3));
      req.headers.set(HttpHeaders.userAgentHeader, 'FulookFieldCamera/1.0');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        return null;
      }
      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 3));
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;

      double? distM;
      final resLat = double.tryParse('${decoded['lat'] ?? ''}');
      final resLon = double.tryParse('${decoded['lon'] ?? ''}');
      if (resLat != null &&
          resLon != null &&
          resLat.isFinite &&
          resLon.isFinite) {
        distM = Geolocator.distanceBetween(latitude, longitude, resLat, resLon);
      }

      final addr = decoded['address'];
      if (addr is Map<String, dynamic>) {
        String pick(List<String> keys) {
          for (final k in keys) {
            final v = addr[k];
            if (v is String && v.trim().isNotEmpty) return v.trim();
          }
          return '';
        }

        final house = pick(['house_number']);
        final road = pick(['road', 'pedestrian', 'footway', 'path', 'hamlet']);
        final streetLine = [
          if (house.isNotEmpty) house,
          if (road.isNotEmpty) road,
        ].join(' ');
        final ward = pick([
          'suburb',
          'quarter',
          'neighbourhood',
          'village',
          'residential',
        ]);
        final district = pick(['city_district', 'district', 'county', 'town']);
        final city = pick(['city', 'state', 'province']);

        final parts = <String>[];
        for (final p in [streetLine, ward, district, city]) {
          if (p.isEmpty) continue;
          final lower = p.toLowerCase();
          if (parts.any((e) => e.toLowerCase() == lower)) continue;
          parts.add(p);
        }
        if (parts.isNotEmpty) {
          return (
            houseNumber: house.isNotEmpty ? house : null,
            road: road.isNotEmpty ? road : null,
            formatted: parts.join(', '),
            distanceMeters: distM,
          );
        }
      }
      final display = decoded['display_name'];
      if (display is String && display.trim().isNotEmpty) {
        final segments = display
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .take(4)
            .toList();
        if (segments.isNotEmpty) {
          return (
            houseNumber: null,
            road: null,
            formatted: segments.join(', '),
            distanceMeters: distM,
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<
      ({
        String? houseNumber,
        String? road,
        String? formatted,
        double? distanceMeters,
      })?> _fetchPhotonStructured(
    double latitude,
    double longitude,
  ) async {
    if (!await _isDeviceOnline()) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3);
    try {
      final uri = Uri.https('photon.komoot.io', '/reverse', {
        'lat': latitude.toStringAsFixed(6),
        'lon': longitude.toStringAsFixed(6),
        'limit': '3',
      });
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 3));
      req.headers.set(HttpHeaders.userAgentHeader, 'FulookFieldCamera/1.0');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        return null;
      }
      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 3));
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      final features = decoded['features'];
      if (features is! List || features.isEmpty) return null;

      ({
        String? houseNumber,
        String? road,
        String? formatted,
        double? distanceMeters,
      })? bestHouse;
      ({
        String? houseNumber,
        String? road,
        String? formatted,
        double? distanceMeters,
      })? bestFallback;

      for (final rawFeat in features) {
        if (rawFeat is! Map<String, dynamic>) continue;
        final props = rawFeat['properties'];
        if (props is! Map<String, dynamic>) continue;

        double? distM;
        final geom = rawFeat['geometry'];
        if (geom is Map<String, dynamic>) {
          final coords = geom['coordinates'];
          if (coords is List && coords.length >= 2) {
            final fLon = (coords[0] as num?)?.toDouble();
            final fLat = (coords[1] as num?)?.toDouble();
            if (fLat != null && fLon != null && fLat.isFinite && fLon.isFinite) {
              distM = Geolocator.distanceBetween(latitude, longitude, fLat, fLon);
            }
          }
        }
        if (distM != null && distM > 60.0) continue;

        String pickStr(String key) {
          final v = props[key];
          return v is String ? v.trim() : '';
        }

        final house = pickStr('housenumber');
        final road = pickStr('street');
        final district = pickStr('district');
        final locality = pickStr('locality');
        final city = pickStr('city');
        final state = pickStr('state');
        final streetLine = [
          if (house.isNotEmpty) house,
          if (road.isNotEmpty) road,
        ].join(' ');
        final formatted = _joinUniqueAddressParts([
          streetLine.isNotEmpty ? streetLine : null,
          locality.isNotEmpty ? locality : null,
          district.isNotEmpty ? district : null,
          city.isNotEmpty ? city : null,
          state.isNotEmpty ? state : null,
        ]);

        final candidate = (
          houseNumber: house.isNotEmpty ? house : null,
          road: road.isNotEmpty ? road : null,
          formatted: formatted,
          distanceMeters: distM,
        );
        if (house.isNotEmpty && (distM == null || distM <= 45.0)) {
          if (bestHouse == null ||
              ((distM ?? 999) < (bestHouse.distanceMeters ?? 999))) {
            bestHouse = candidate;
          }
        } else if (bestFallback == null && formatted != null) {
          bestFallback = candidate;
        }
      }
      return bestHouse ?? bestFallback;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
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
        locationSettings: _buildPlatformLocationSettings(distanceFilter: 0),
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
        if (gotLiveFix) {
          _applyPosition(
            position,
            isLive: true,
            checkClockDrift: true,
          );
        } else {
          _applyLastKnownIfBetter(position);
        }
      }
      return _currentPosition;
    } on LocationServiceDisabledException {
      _updateStatus(GpsStatus.disabled);
      return _currentPosition;
    } on PermissionDeniedException {
      _updateStatus(GpsStatus.denied);
      return null;
    } catch (e) {
      debugPrint('LocationService getCurrentPosition error: $e');
      _loadOsLastKnownImmediate();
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
        permission = await _requestPermissionSingleFlight();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _updateStatus(GpsStatus.denied);
        return;
      }

      unawaited(_refreshLocationAccuracyStatus());

      if (_positionSubscription == null) {
        _startPositionStream();
      }

      bool gotLiveFix = true;
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: _buildPlatformLocationSettings(distanceFilter: 0),
        ).then<Position?>((p) => p).timeout(
          const Duration(seconds: 4),
          onTimeout: () async {
            gotLiveFix = false;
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
        if (gotLiveFix) {
          _applyPosition(
            position,
            isLive: true,
            resolveOnlineAddress: false,
            checkClockDrift: true,
          );
        } else {
          _applyLastKnownIfBetter(position);
        }
      }
      final activePos = _currentPosition;
      if (activePos != null &&
          activePos.latitude.isFinite &&
          activePos.longitude.isFinite) {
        final online = await _isDeviceOnline(forceRefresh: true);
        if (online) {
          await resolveAddress(
            activePos.latitude,
            activePos.longitude,
            accuracy: activePos.accuracy,
            force: true,
          ).timeout(
            const Duration(seconds: 6),
            onTimeout: () => _currentAddress,
          );
        } else {
          _applyInstantOfflineAddress(
            activePos.latitude,
            activePos.longitude,
            force: true,
          );
        }
      }
    } catch (e) {
      debugPrint('LocationService refreshLocationNow error: $e');
    }
  }

  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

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

  /// Strictly validated orthometric MSL altitude reading (rejects missing
  /// accuracy `<= 0` or noisy `> 30m` fixes, never guesses or returns bogus `0m`).
  static AltitudeReading evaluateAltitude(
    Position? position, {
    double? nativeMslMeters,
    double? nativeMslAccuracyMeters,
    AltitudeDatum? nativeDatum,
  }) {
    if (position == null) {
      return AltitudeReading(
        unavailableReason: AppStrings.t(
          'Chưa có tín hiệu GPS',
          'No GPS signal yet',
        ),
      );
    }
    if (!position.altitude.isFinite) {
      return AltitudeReading(
        unavailableReason: AppStrings.t(
          'Dữ liệu cao độ GPS không hợp lệ',
          'Invalid GPS altitude data',
        ),
      );
    }
    if (position.altitude == 0.0 && position.altitudeAccuracy <= 0.0) {
      return AltitudeReading(
        unavailableReason: AppStrings.t(
          'Chưa có dữ liệu cao độ từ GPS',
          'No GPS altitude data yet',
        ),
      );
    }
    if (!position.altitudeAccuracy.isFinite ||
        position.altitudeAccuracy <= 0.0) {
      return AltitudeReading(
        unavailableReason: AppStrings.t(
          'Thiết bị chưa cung cấp độ chính xác cao độ GPS (cần khóa vệ tinh ngoài trời)',
          'Device has not reported GPS altitude accuracy (outdoor satellite lock needed)',
        ),
      );
    }
    if (position.altitudeAccuracy > maxTrustedAltitudeAccuracyM) {
      return AltitudeReading(
        accuracyMeters: position.altitudeAccuracy,
        unavailableReason: AppStrings.t(
          'Sai số cao độ quá lớn (±${position.altitudeAccuracy.round()}m > ${maxTrustedAltitudeAccuracyM.round()}m)',
          'Altitude error too large (±${position.altitudeAccuracy.round()}m > ${maxTrustedAltitudeAccuracyM.round()}m)',
        ),
      );
    }

    if (nativeMslMeters != null && nativeMslMeters.isFinite) {
      final acc = (nativeMslAccuracyMeters != null &&
              nativeMslAccuracyMeters.isFinite &&
              nativeMslAccuracyMeters > 0)
          ? nativeMslAccuracyMeters
          : position.altitudeAccuracy;
      return AltitudeReading(
        meters: nativeMslMeters,
        accuracyMeters: acc,
        datum: nativeDatum ?? AltitudeDatum.msl,
        isValid: true,
      );
    }

    double msl = position.altitude;
    final needsGeoidCorrection =
        defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.macOS;

    AltitudeDatum datum = AltitudeDatum.msl;
    if (needsGeoidCorrection) {
      if (position.latitude.isFinite &&
          position.longitude.isFinite &&
          (position.latitude != 0.0 || position.longitude != 0.0)) {
        msl = position.altitude -
            estimateGeoidUndulation(position.latitude, position.longitude);
      } else {
        datum = AltitudeDatum.wgs84;
      }
    }

    if (msl < 0.0 &&
        position.altitudeAccuracy.isFinite &&
        position.altitudeAccuracy > 0.0 &&
        msl + position.altitudeAccuracy >= 0.0) {
      msl = 0.0;
    }

    return AltitudeReading(
      meters: msl,
      accuracyMeters: position.altitudeAccuracy,
      datum: datum,
      isValid: true,
    );
  }

  /// Orthometric MSL altitude (rejects missing accuracy or noisy >30m fixes).
  static double? effectiveAltitude(Position? position) =>
      evaluateAltitude(position).meters;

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

  /// Offline 120+ urban Vietnam district lookup (`<= 8 km`, e.g. `"Q. Cầu Giấy, Hà Nội"`).
  static String? lookupOfflineVietnamDistrict(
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

    _VietnamDistrictEntry? nearest;
    double bestKm = double.infinity;
    for (final entry in _vietnamDistricts) {
      final distKm = _haversineKm(latitude, longitude, entry.lat, entry.lng);
      if (distKm < bestKm) {
        bestKm = distKm;
        nearest = entry;
      }
    }

    if (nearest != null && bestKm <= 8.0) {
      return '${nearest.name}, ${nearest.province}';
    }
    return null;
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

  /// Offline global landmark/city lookup when outside Vietnam's 63 provinces.
  static String? lookupOfflineGlobalPlace(
    double latitude,
    double longitude,
  ) {
    if (!latitude.isFinite || !longitude.isFinite) return null;
    if (latitude == 0.0 && longitude == 0.0) return null;

    _OfflineGlobalPlaceEntry? bestEntry;
    double bestRatio = double.infinity;
    for (final entry in _globalPlaces) {
      final distKm = _haversineKm(latitude, longitude, entry.lat, entry.lng);
      if (distKm <= entry.radiusKm) {
        final ratio = distKm / entry.radiusKm;
        if (ratio < bestRatio) {
          bestRatio = ratio;
          bestEntry = entry;
        }
      }
    }
    return bestEntry?.address;
  }

  /// Coarse geographic region fallback so offline address labels remain readable
  /// everywhere without leaking raw lat/lng numbers into the address slot.
  static String lookupOfflineRegionName(double latitude, double longitude) {
    if (latitude >= -11.0 &&
        latitude <= 28.5 &&
        longitude >= 92.0 &&
        longitude <= 141.0) {
      return AppStrings.t('Khu vực Đông Nam Á', 'Southeast Asia');
    }
    if (latitude > 18.0 &&
        latitude <= 54.0 &&
        longitude >= 73.0 &&
        longitude <= 148.0) {
      return AppStrings.t('Khu vực Đông Á', 'East Asia');
    }
    if (latitude >= 5.0 &&
        latitude <= 38.0 &&
        longitude >= 60.0 &&
        longitude < 92.0) {
      return AppStrings.t('Khu vực Nam Á', 'South Asia');
    }
    if (latitude >= 12.0 &&
        latitude <= 42.0 &&
        longitude >= 34.0 &&
        longitude < 60.0) {
      return AppStrings.t('Khu vực Trung Đông', 'Middle East');
    }
    if (latitude >= 35.0 &&
        latitude <= 71.0 &&
        longitude >= -11.0 &&
        longitude <= 45.0) {
      return AppStrings.t('Khu vực Châu Âu', 'Europe');
    }
    if (latitude >= 14.0 &&
        latitude <= 72.0 &&
        longitude >= -168.0 &&
        longitude <= -52.0) {
      return AppStrings.t('Khu vực Bắc Mỹ', 'North America');
    }
    if (latitude >= -56.0 &&
        latitude < 14.0 &&
        longitude >= -82.0 &&
        longitude <= -34.0) {
      return AppStrings.t('Khu vực Nam Mỹ', 'South America');
    }
    if (latitude >= -35.0 &&
        latitude < 35.0 &&
        longitude >= -18.0 &&
        longitude <= 52.0) {
      return AppStrings.t('Khu vực Châu Phi', 'Africa');
    }
    if (latitude >= -48.0 &&
        latitude < -10.0 &&
        longitude >= 110.0 &&
        longitude <= 179.0) {
      return AppStrings.t('Khu vực Châu Đại Dương', 'Oceania');
    }
    return AppStrings.t('Khu vực Quốc tế', 'International');
  }

  /// Unified offline place name lookup (VN district -> VN province -> global city -> region).
  static String? lookupOfflineAddressLabel(
    double latitude,
    double longitude,
  ) {
    if (!latitude.isFinite || !longitude.isFinite) return null;
    if (latitude == 0.0 && longitude == 0.0) return null;
    return lookupOfflineVietnamDistrict(latitude, longitude) ??
        lookupOfflineVietnamProvince(latitude, longitude) ??
        lookupOfflineGlobalPlace(latitude, longitude) ??
        lookupOfflineRegionName(latitude, longitude);
  }

  static String formatCoordinates(Position? position) {
    if (position == null) {
      return AppStrings.t('Chưa có tín hiệu GPS', 'No GPS signal yet');
    }
    return formatCoordinatesFromLatLng(position.latitude, position.longitude);
  }

  static String formatCoordinatesFromLatLng(double latitude, double longitude) {
    if (!latitude.isFinite || !longitude.isFinite) {
      return AppStrings.t('Chưa có tín hiệu GPS', 'No GPS signal yet');
    }
    final latZero = (latitude.abs() * 10000.0).round() == 0;
    final lonZero = (longitude.abs() * 10000.0).round() == 0;
    final latDir = (latZero || latitude >= 0) ? 'N' : 'S';
    final lonDir = (lonZero || longitude >= 0) ? 'E' : 'W';
    return '${latitude.abs().toStringAsFixed(4)}° $latDir, ${longitude.abs().toStringAsFixed(4)}° $lonDir';
  }

  static String formatCoordinatesWithFormat(
    Position? pos,
    CoordinateFormat format,
  ) {
    if (pos == null) {
      return AppStrings.t('Chưa có tín hiệu GPS', 'No GPS signal yet');
    }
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
    if (!lat.isFinite || !lng.isFinite) {
      return AppStrings.t('Chưa có tín hiệu GPS', 'No GPS signal yet');
    }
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
    final dirs = AppStrings.isVietnamese
        ? const [
            'N (Bắc)',
            'NE (Đông Bắc)',
            'E (Đông)',
            'SE (Đông Nam)',
            'S (Nam)',
            'SW (Tây Nam)',
            'W (Tây)',
            'NW (Tây Bắc)',
          ]
        : const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final idx = ((deg + 22.5) ~/ 45) % 8;
    return '$deg° ${dirs[idx]}';
  }

  static String formatAccuracy(double? accuracy) {
    if (accuracy == null || !accuracy.isFinite || accuracy <= 0) return '';
    if (accuracy >= 1000) return '>1km';
    return '±${accuracy.round()}m';
  }

  void dispose() {
    _addressRefreshTimer?.cancel();
    _addressRefreshTimer = null;
    _cancelNativeEnvFetch();
    cancelDeviceSecurityCheck();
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
    // Keep broadcast StreamControllers open on the singleton unless explicitly
    // torn down, so later listeners can re-subscribe safely.
  }
}
