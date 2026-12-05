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
  static const MethodChannel _networkChannel =
      MethodChannel('com.fulook.fulook/network');
  static const MethodChannel _geocoderChannel =
      MethodChannel('com.fulook.fulook/geocoder');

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
  static const int _maxAddressLruEntries = 500;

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
  double? _anchorLatitude;
  double? _anchorLongitude;
  String? _anchorLabel;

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
  bool _hasLiveStreamPosition = false;
  DateTime? _lastOnlineResolvedTime;
  double? _lastOnlineResolvedLat;
  double? _lastOnlineResolvedLng;
  DateTime? _lastPositionCacheTime;
  double? _lastCachedPosLat;
  double? _lastCachedPosLng;

  final _statusController = StreamController<GpsStatus>.broadcast();
  final _positionController = StreamController<Position>.broadcast();
  final _addressController = StreamController<String?>.broadcast();
  final _savedPlacesController = StreamController<List<SavedPlace>>.broadcast();
  final _anchorController = StreamController<bool>.broadcast();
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

  void _init() {
    // Run offline cache load, OS last-known position, compass, and GPS stream
    // simultaneously so coordinates and province appear immediately at startup.
    _loadOfflineCacheOnStartup();
    _loadOsLastKnownImmediate();
    _ensureCompassStarted();
    checkAndRequestPermission();
  }

  void _loadOsLastKnownImmediate() {
    if (kIsWeb) return;

    Geolocator.getLastKnownPosition().then((last) {
      if (last != null) {
        _applyLastKnownIfBetter(last);
      }
    }).catchError((_) {});

    if (Platform.isAndroid) {
      _geocoderChannel
          .invokeMapMethod<String, dynamic>('fastLastKnownLocation')
          .timeout(const Duration(milliseconds: 500))
          .then((map) {
        if (map == null) return;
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
        final timeRaw = map['timeMs'];
        final acc = (accRaw is num && accRaw.toDouble().isFinite && accRaw >= 0)
            ? accRaw.toDouble()
            : 0.0;
        final alt = (altRaw is num && altRaw.toDouble().isFinite)
            ? altRaw.toDouble()
            : 0.0;
        final timeMs = timeRaw is num ? timeRaw.toInt() : 0;
        final pos = Position(
          latitude: lat,
          longitude: lng,
          timestamp: timeMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(timeMs)
              : DateTime.fromMillisecondsSinceEpoch(0),
          accuracy: acc,
          altitude: alt,
          altitudeAccuracy: 0.0,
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
    final current = _currentPosition;
    if (current == null ||
        _isUsingCachedLocation ||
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

      // Load offline saved places (highest priority)
      _loadSavedPlacesFromPrefs(prefs);

      // Load offline Distance Anchor (0m)
      _loadDistanceAnchorFromPrefs(prefs);

      // Load 500-entry structured LRU address cache into memory for fast lookup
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
            ? 'Gần ${nearest.houseNumber} ${nearest.road}'
            : 'Gần ${nearest.road}';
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
      return 'Gần ${nearest.address}';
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
      final prefs = await SharedPreferences.getInstance();
      _loadSavedPlacesFromPrefs(prefs);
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

    if (_currentPosition == null ||
        Geolocator.distanceBetween(
              _currentPosition!.latitude,
              _currentPosition!.longitude,
              lat,
              lng,
            ) <=
            65.0) {
      _setAddressAndNotify(effectiveAddress, lat, lng);
    }

    return place;
  }

  /// Delete a saved offline place by [id] and persist changes.
  Future<void> deleteSavedPlace(String id) async {
    final before = _savedPlaces.length;
    _savedPlaces.removeWhere((p) => p.id == id);
    if (_savedPlaces.length == before) return;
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

    _anchorLatitude = lat;
    _anchorLongitude = lng;
    _anchorLabel = resolvedLabel;
    if (!_anchorController.isClosed) {
      _anchorController.add(true);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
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
    _anchorLatitude = null;
    _anchorLongitude = null;
    _anchorLabel = null;
    if (!_anchorController.isClosed) {
      _anchorController.add(false);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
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

    final distStr = meters >= 1000.0
        ? '${(meters / 1000.0).toStringAsFixed(2)}km'
        : '${meters.round()}m';

    return (
      meters: meters,
      bearingDeg: bearingDeg,
      formatted: 'Cách mốc: $distStr · $degInt° $dir',
    );
  }

  /// Applies local offline address (saved places -> tiered LRU cache
  /// -> urban Vietnam districts -> 63-province lookup).
  bool _applyInstantOfflineAddress(double lat, double lng) {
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

    final bool stale = _currentAddress == null ||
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

    final tiered = _findTieredCachedAddress(lat, lng);
    if (tiered != null) {
      _setAddressAndNotify(tiered, lat, lng);
      return true;
    }

    final district = lookupOfflineVietnamDistrict(lat, lng);
    if (district != null) {
      _setAddressAndNotify(district, lat, lng);
      return true;
    }

    final province = lookupOfflineVietnamProvince(lat, lng);
    if (province != null) {
      _setAddressAndNotify(province, lat, lng);
      return true;
    }

    if (lat.isFinite && lng.isFinite && (lat != 0.0 || lng != 0.0)) {
      final offlinePlace =
          lookupOfflineGlobalPlace(lat, lng) ?? lookupOfflineRegionName(lat, lng);
      _setAddressAndNotify(offlinePlace, lat, lng);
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
      _hasLiveStreamPosition = true;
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

    // Populate local offline street/province synchronously before async geocoding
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

    _lastOnlineResolvedTime = DateTime.now();
    _lastOnlineResolvedLat = lat;
    _lastOnlineResolvedLng = lng;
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

  Future<_ResolvedAddressCandidate?> _resolveViaNativeGeocoder(
    double latitude,
    double longitude,
  ) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final raw = await _geocoderChannel
          .invokeMapMethod<String, dynamic>('reverseGeocode', {
            'latitude': latitude,
            'longitude': longitude,
          })
          .timeout(const Duration(milliseconds: 2200));
      if (raw == null) return null;

      final houseNumber = _cleanAddressToken(raw['houseNumber'] as String?);
      final road = _cleanAddressToken(raw['road'] as String?);
      final subLocality = _cleanAddressToken(raw['subLocality'] as String?);
      final locality = _cleanAddressToken(raw['locality'] as String?);
      final subAdminArea = _cleanAddressToken(raw['subAdminArea'] as String?);
      final adminArea = _cleanAddressToken(raw['adminArea'] as String?);
      final formatted = _cleanAddressToken(raw['formatted'] as String?);

      final ward = subLocality;
      final district = subAdminArea ??
          ((locality != null && locality != adminArea) ? locality : null);
      final province = adminArea ?? locality;

      final candidate = _ResolvedAddressCandidate(
        houseNumber: houseNumber,
        road: road,
        ward: ward,
        district: district,
        province: province,
        formatted: formatted,
      );
      return candidate.hasAnyData ? candidate : null;
    } catch (_) {
      return null;
    }
  }

  Future<_ResolvedAddressCandidate?> _resolveViaNominatim(
    double latitude,
    double longitude,
  ) async {
    if (kIsWeb) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1800);
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse'
        '?format=jsonv2&lat=$latitude&lon=$longitude'
        '&zoom=18&addressdetails=1&accept-language=vi',
      );
      final request = await client.getUrl(uri).timeout(
            const Duration(milliseconds: 2200),
          );
      request.headers.set(HttpHeaders.userAgentHeader, 'FulookCamera/1.0');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final response = await request.close().timeout(
            const Duration(milliseconds: 2200),
          );
      if (response.statusCode != HttpStatus.ok) return null;

      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(milliseconds: 2200));
      if (body.isEmpty) return null;

      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;

      final addr = decoded['address'];
      String? houseNumber;
      String? road;
      String? ward;
      String? district;
      String? province;

      if (addr is Map) {
        houseNumber = _cleanAddressToken(addr['house_number']?.toString());
        road = _cleanAddressToken(
          (addr['road'] ??
                  addr['pedestrian'] ??
                  addr['footway'] ??
                  addr['residential'] ??
                  addr['path'])
              ?.toString(),
        );
        final districtRaw = _cleanAddressToken(
          (addr['city_district'] ??
                  addr['district'] ??
                  addr['county'] ??
                  addr['town'])
              ?.toString(),
        );
        final quarterRaw = _cleanAddressToken(addr['quarter']?.toString());
        final suburbRaw = _cleanAddressToken(addr['suburb']?.toString());
        final villageRaw = _cleanAddressToken(
          (addr['village'] ?? addr['neighbourhood'] ?? addr['hamlet'])
              ?.toString(),
        );

        if (districtRaw == null && quarterRaw != null && suburbRaw != null) {
          ward = quarterRaw;
          district = suburbRaw;
        } else {
          ward = quarterRaw ?? suburbRaw ?? villageRaw;
          district = districtRaw;
        }

        province = _cleanAddressToken(
          (addr['city'] ?? addr['state'] ?? addr['province'])?.toString(),
        );
      }

      final displayName = _cleanAddressToken(decoded['display_name']?.toString());
      final candidate = _ResolvedAddressCandidate(
        houseNumber: houseNumber,
        road: road,
        ward: ward,
        district: district,
        province: province,
        formatted: displayName,
      );
      return candidate.hasAnyData ? candidate : null;
    } catch (_) {
      return null;
    } finally {
      try {
        client.close(force: true);
      } catch (_) {}
    }
  }

  Future<_ResolvedAddressCandidate?> _resolveViaGeocodingPlugin(
    double latitude,
    double longitude,
  ) async {
    try {
      final geocoding = Geocoding();
      final placemarks = await geocoding
          .placemarkFromCoordinates(latitude, longitude)
          .timeout(const Duration(seconds: 2));
      if (placemarks.isEmpty) return null;

      final p = placemarks.first;
      final subThoroughfare = _cleanAddressToken(p.subThoroughfare);
      final thoroughfare = _cleanAddressToken(p.thoroughfare);
      final street = _cleanAddressToken(p.street);

      var houseNumber = subThoroughfare;
      var road = thoroughfare;
      if (road == null && street != null) {
        final match = _houseNumberPrefixRegex.firstMatch(street);
        if (match != null) {
          houseNumber ??= match.group(1)?.trim();
          road = match.group(2)?.trim();
        } else {
          road = street;
        }
      }

      final ward = _cleanAddressToken(p.subLocality);
      final district = _cleanAddressToken(p.subAdministrativeArea) ??
          _cleanAddressToken(p.locality);
      final province = _cleanAddressToken(p.administrativeArea);

      final formatted = _joinUniqueAddressParts([
        street,
        road,
        ward,
        p.locality,
        p.subAdministrativeArea,
        province,
        (ward == null && district == null && province == null)
            ? p.country
            : null,
      ]);

      final candidate = _ResolvedAddressCandidate(
        houseNumber: houseNumber,
        road: road,
        ward: ward,
        district: district,
        province: province,
        formatted: formatted,
      );
      return candidate.hasAnyData ? candidate : null;
    } catch (_) {
      return null;
    }
  }

  _CachedAddressEntry? _mergeOnlineCandidates(
    double latitude,
    double longitude,
    List<_ResolvedAddressCandidate?> candidates,
  ) {
    final valid =
        candidates.whereType<_ResolvedAddressCandidate>().where((c) => c.hasAnyData).toList();
    if (valid.isEmpty) return null;

    // Prefer the candidate with houseNumber + road, else road, else first valid.
    final streetWinner = valid.firstWhere(
      (c) => c.hasHouseAndRoad,
      orElse: () => valid.firstWhere(
        (c) => c.hasRoad,
        orElse: () => valid.first,
      ),
    );

    String? firstNonEmpty(String? Function(_ResolvedAddressCandidate c) pick) {
      for (final c in valid) {
        final val = pick(c);
        if (val != null && val.isNotEmpty) return val;
      }
      return null;
    }

    final houseNumber = streetWinner.houseNumber;
    final road = streetWinner.road ?? firstNonEmpty((c) => c.road);
    final ward = firstNonEmpty((c) => c.ward);
    final district = firstNonEmpty((c) => c.district);
    final province = firstNonEmpty((c) => c.province);

    String? streetPart;
    if (houseNumber != null && road != null) {
      streetPart = road.toLowerCase().contains(houseNumber.toLowerCase())
          ? road
          : '$houseNumber $road';
    } else {
      streetPart = road ?? houseNumber;
    }

    final hasAdmin = (ward != null && ward.isNotEmpty) ||
        (district != null && district.isNotEmpty) ||
        (province != null && province.isNotEmpty);

    var formatted = _joinUniqueAddressParts(
      [streetPart, ward, district, province],
      stripVietnamWhenAdminPresent: true,
    );

    if (formatted == null) {
      final rawFallback = streetWinner.formatted ?? firstNonEmpty((c) => c.formatted);
      if (rawFallback != null) {
        formatted = _joinUniqueAddressParts(
          [rawFallback],
          stripVietnamWhenAdminPresent: hasAdmin,
        );
      }
    }

    if (formatted == null || formatted.isEmpty) return null;
    if (hasAdmin && _isVietnamCountryToken(formatted)) return null;

    return _CachedAddressEntry(
      lat: latitude,
      lng: longitude,
      houseNumber: houseNumber,
      road: road,
      ward: ward,
      district: district,
      province: province,
      address: formatted,
    );
  }

  /// Offline-first address resolution (500-entry tiered LRU cache + 120+
  /// Vietnam urban districts + 63 provinces), enriching online via Native
  /// Android Geocoder + OSM Nominatim in parallel (with `geocoding` fallback)
  /// ONLY when native network is validated online.
  Future<String?> resolveAddress(
    double latitude,
    double longitude, {
    bool force = false,
  }) async {
    if (!latitude.isFinite || !longitude.isFinite) return _currentAddress;

    // Immediate local saved-place/district/province resolution
    _applyInstantOfflineAddress(latitude, longitude);

    // Strict local offline enforcement: never hit network/sockets when offlineMode is enabled
    if (SettingsController.instance.settings.offlineMode) {
      return _currentAddress;
    }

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
      final results = await Future.wait<_ResolvedAddressCandidate?>([
        _resolveViaNativeGeocoder(latitude, longitude),
        _resolveViaNominatim(latitude, longitude),
      ]);

      var merged = _mergeOnlineCandidates(latitude, longitude, results);
      if (merged == null ||
          (merged.houseNumber == null && merged.road == null)) {
        final pluginCandidate =
            await _resolveViaGeocodingPlugin(latitude, longitude);
        if (pluginCandidate != null) {
          merged = _mergeOnlineCandidates(
            latitude,
            longitude,
            [...results, pluginCandidate],
          );
        }
      }

      if (merged != null) {
        _setAddressAndNotify(merged.address, latitude, longitude);
        _saveAddressToLru(
          latitude,
          longitude,
          merged.address,
          houseNumber: merged.houseNumber,
          road: merged.road,
          ward: merged.ward,
          district: merged.district,
          province: merged.province,
        );
        return merged.address;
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
      return 'Khu vực Đông Nam Á';
    }
    if (latitude > 18.0 &&
        latitude <= 54.0 &&
        longitude >= 73.0 &&
        longitude <= 148.0) {
      return 'Khu vực Đông Á';
    }
    if (latitude >= 5.0 &&
        latitude <= 38.0 &&
        longitude >= 60.0 &&
        longitude < 92.0) {
      return 'Khu vực Nam Á';
    }
    if (latitude >= 12.0 &&
        latitude <= 42.0 &&
        longitude >= 34.0 &&
        longitude < 60.0) {
      return 'Khu vực Trung Đông';
    }
    if (latitude >= 35.0 &&
        latitude <= 71.0 &&
        longitude >= -11.0 &&
        longitude <= 45.0) {
      return 'Khu vực Châu Âu';
    }
    if (latitude >= 14.0 &&
        latitude <= 72.0 &&
        longitude >= -168.0 &&
        longitude <= -52.0) {
      return 'Khu vực Bắc Mỹ';
    }
    if (latitude >= -56.0 &&
        latitude < 14.0 &&
        longitude >= -82.0 &&
        longitude <= -34.0) {
      return 'Khu vực Nam Mỹ';
    }
    if (latitude >= -35.0 &&
        latitude < 35.0 &&
        longitude >= -18.0 &&
        longitude <= 52.0) {
      return 'Khu vực Châu Phi';
    }
    if (latitude >= -48.0 &&
        latitude < -10.0 &&
        longitude >= 110.0 &&
        longitude <= 179.0) {
      return 'Khu vực Châu Đại Dương';
    }
    return 'Khu vực Quốc tế';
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
    if (!_savedPlacesController.isClosed) _savedPlacesController.close();
    if (!_anchorController.isClosed) _anchorController.close();
    if (!_headingController.isClosed) _headingController.close();
    if (!_gnssController.isClosed) _gnssController.close();
    if (!_levelController.isClosed) _levelController.close();
    if (!_envController.isClosed) _envController.close();
  }
}
