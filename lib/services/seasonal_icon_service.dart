import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_links.dart';
import '../l10n/app_strings.dart';
import '../widgets/fulook_intro_overlay.dart';

/// Bundled seasonal app icon variants supported natively on Android & iOS.
enum SeasonalIconId {
  defaultIcon(
    key: 'default',
    assetPath: 'assets/images/fulook_icon.png',
    bgHex: '#FEFEFE',
  ),
  tet(
    key: 'tet',
    assetPath: 'assets/images/fulook_icon_tet.png',
    bgHex: '#FFF0DB',
  ),
  midAutumn(
    key: 'mid_autumn',
    assetPath: 'assets/images/fulook_icon_mid_autumn.png',
    bgHex: '#FFF1CD',
  ),
  vietnam(
    key: 'vietnam',
    assetPath: 'assets/images/fulook_icon_vietnam.png',
    bgHex: '#FFF5E8',
  ),
  christmas(
    key: 'christmas',
    assetPath: 'assets/images/fulook_icon_christmas.png',
    bgHex: '#EBF7EF',
  );

  final String key;
  final String assetPath;
  final String bgHex;

  const SeasonalIconId({
    required this.key,
    required this.assetPath,
    required this.bgHex,
  });

  String get displayName => switch (this) {
        SeasonalIconId.defaultIcon => AppStrings.t('Nguyên bản', 'Classic'),
        SeasonalIconId.tet => AppStrings.t('Tết · Mai vàng', 'Lunar New Year'),
        SeasonalIconId.midAutumn => AppStrings.t('Trung thu', 'Mid-Autumn'),
        SeasonalIconId.vietnam => AppStrings.t('Việt Nam', 'Vietnam National'),
        SeasonalIconId.christmas => AppStrings.t('Giáng sinh', 'Christmas'),
      };

  static SeasonalIconId fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    for (final v in SeasonalIconId.values) {
      if (v.key == normalized) return v;
    }
    return SeasonalIconId.defaultIcon;
  }
}

/// Exact Vietnamese Lunar date (UTC+7 astronomical calculation).
@immutable
class VietnamLunarDate {
  final int day;
  final int month;
  final int year;
  final bool isLeapMonth;

  const VietnamLunarDate({
    required this.day,
    required this.month,
    required this.year,
    this.isLeapMonth = false,
  });

  @override
  String toString() =>
      '$day/$month${isLeapMonth ? ' nhuận' : ''}/$year ÂL';

  @override
  bool operator ==(Object other) =>
      other is VietnamLunarDate &&
      day == other.day &&
      month == other.month &&
      year == other.year &&
      isLeapMonth == other.isLeapMonth;

  @override
  int get hashCode => Object.hash(day, month, year, isLeapMonth);
}

/// Pure-Dart Vietnamese Lunar Calendar converter (Hồ Ngọc Đức astronomical
/// algorithm at UTC+7, accurate across 1900–2100 without external packages).
abstract final class VietnamLunarCalendar {
  static const double _pi = math.pi;

  static int _jdFromDate(int dd, int mm, int yy) {
    final a = (14 - mm) ~/ 12;
    final y = yy + 4800 - a;
    final m = mm + 12 * a - 3;
    var jd = dd +
        (153 * m + 2) ~/ 5 +
        365 * y +
        y ~/ 4 -
        y ~/ 100 +
        y ~/ 400 -
        32045;
    if (jd < 2299161) {
      jd = dd + (153 * m + 2) ~/ 5 + 365 * y + y ~/ 4 - 32083;
    }
    return jd;
  }

  static int _getNewMoonDay(int k, double timeZone) {
    final t = k / 1236.85;
    final t2 = t * t;
    final t3 = t2 * t;
    const dr = _pi / 180.0;
    var jd1 = 2415020.75933 + 29.53058868 * k + 0.0001178 * t2 - 0.000000155 * t3;
    jd1 += 0.00033 * math.sin((166.56 + 132.87 * t - 0.009173 * t2) * dr);
    final m = 359.2242 + 29.10535608 * k - 0.0000333 * t2 - 0.00000347 * t3;
    final mpr = 306.0253 + 385.81691806 * k + 0.0107306 * t2 + 0.00001236 * t3;
    final f = 21.2964 + 390.67050646 * k - 0.0016528 * t2 - 0.00000239 * t3;
    var c1 = (0.1734 - 0.000393 * t) * math.sin(m * dr) +
        0.0021 * math.sin(2 * dr * m);
    c1 -= 0.4068 * math.sin(mpr * dr) + 0.0161 * math.sin(dr * 2 * mpr);
    c1 -= 0.0004 * math.sin(dr * 3 * mpr);
    c1 += 0.0104 * math.sin(dr * 2 * f) - 0.0051 * math.sin(dr * (m + mpr));
    c1 -= 0.0074 * math.sin(dr * (m - mpr)) + 0.0004 * math.sin(dr * (2 * f + m));
    c1 -= 0.0004 * math.sin(dr * (2 * f - m)) - 0.0006 * math.sin(dr * (2 * f + mpr));
    c1 += 0.0010 * math.sin(dr * (2 * f - mpr)) + 0.0005 * math.sin(dr * (2 * mpr + m));
    final double deltat;
    if (t < -11) {
      deltat = 0.001 + 0.000839 * t + 0.0002261 * t2 - 0.00000845 * t3 - 0.000000081 * t * t3;
    } else {
      deltat = -0.000278 + 0.000265 * t + 0.000262 * t2;
    }
    final jdNew = jd1 + c1 - deltat;
    return (jdNew + 0.5 + timeZone / 24.0).floor();
  }

  static int _getSunLongitude(int jdn, double timeZone) {
    final t = (jdn - 2451545.5 - timeZone / 24.0) / 36525.0;
    final t2 = t * t;
    const dr = _pi / 180.0;
    final m = 357.52910 + 35999.05030 * t - 0.0001559 * t2 - 0.00000048 * t * t2;
    final l0 = 280.46645 + 36000.76983 * t + 0.0003032 * t2;
    var dl = (1.914600 - 0.004817 * t - 0.000014 * t2) * math.sin(dr * m);
    dl += (0.019993 - 0.000101 * t) * math.sin(dr * 2 * m) +
        0.000290 * math.sin(dr * 3 * m);
    var l = (l0 + dl) * dr;
    l -= _pi * 2 * (l / (_pi * 2)).floor();
    return (l / _pi * 6).floor();
  }

  static int _getLunarMonth11(int yy, double timeZone) {
    final off = _jdFromDate(31, 12, yy) - 2415021;
    final k = (off / 29.530588853).floor();
    var nm = _getNewMoonDay(k, timeZone);
    final sunLong = _getSunLongitude(nm, timeZone);
    if (sunLong >= 9) {
      nm = _getNewMoonDay(k - 1, timeZone);
    }
    return nm;
  }

  static int _getLeapMonthOffset(int a11, double timeZone) {
    final k = ((a11 - 2415021.076998695) / 29.530588853 + 0.5).floor();
    var last = 0;
    var i = 1;
    var arc = _getSunLongitude(_getNewMoonDay(k + i, timeZone), timeZone);
    do {
      last = arc;
      i++;
      arc = _getSunLongitude(_getNewMoonDay(k + i, timeZone), timeZone);
    } while (arc != last && i < 14);
    return i - 1;
  }

  /// Converts a solar date to Vietnamese Lunar date (UTC+7).
  static VietnamLunarDate solarToLunar(int dd, int mm, int yy, {double timeZone = 7.0}) {
    final dayNumber = _jdFromDate(dd, mm, yy);
    final k = ((dayNumber - 2415021.076998695) / 29.530588853).floor();
    var monthStart = _getNewMoonDay(k + 1, timeZone);
    if (monthStart > dayNumber) {
      monthStart = _getNewMoonDay(k, timeZone);
    }
    var a11 = _getLunarMonth11(yy, timeZone);
    var b11 = a11;
    final int lunarYear;
    if (a11 >= monthStart) {
      lunarYear = yy;
      a11 = _getLunarMonth11(yy - 1, timeZone);
    } else {
      lunarYear = yy + 1;
      b11 = _getLunarMonth11(yy + 1, timeZone);
    }
    final lunarDay = dayNumber - monthStart + 1;
    final diff = ((monthStart - a11) / 29.0).floor();
    var lunarLeap = false;
    var lunarMonth = diff + 11;
    if (b11 - a11 > 365) {
      final leapMonthDiff = _getLeapMonthOffset(a11, timeZone);
      if (diff >= leapMonthDiff) {
        lunarMonth = diff + 10;
        if (diff == leapMonthDiff) {
          lunarLeap = true;
        }
      }
    }
    if (lunarMonth > 12) {
      lunarMonth -= 12;
    }
    if (lunarMonth >= 11 && diff < 4) {
      return VietnamLunarDate(
        day: lunarDay,
        month: lunarMonth,
        year: lunarYear - 1,
        isLeapMonth: lunarLeap,
      );
    }
    return VietnamLunarDate(
      day: lunarDay,
      month: lunarMonth,
      year: lunarYear,
      isLeapMonth: lunarLeap,
    );
  }
}

/// Single holiday/seasonal icon schedule rule (solar or lunar).
@immutable
class SeasonalIconRule {
  final String id;
  final String name;
  final SeasonalIconId icon;
  final bool isLunar;
  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;
  final int priority;
  final bool enabled;

  const SeasonalIconRule({
    required this.id,
    required this.name,
    required this.icon,
    required this.isLunar,
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
    required this.priority,
    this.enabled = true,
  });

  bool matches({
    required DateTime solarVn,
    required VietnamLunarDate lunarVn,
  }) {
    if (!enabled) return false;
    final int m;
    final int d;
    if (isLunar) {
      if (lunarVn.isLeapMonth) return false;
      m = lunarVn.month;
      d = lunarVn.day;
    } else {
      m = solarVn.month;
      d = solarVn.day;
    }
    final cur = m * 100 + d;
    final start = startMonth * 100 + startDay;
    final end = endMonth * 100 + endDay;
    if (start <= end) {
      return cur >= start && cur <= end;
    }
    // Cross-year range (e.g. Tết: 20/12 ÂL -> 10/1 ÂL).
    return cur >= start || cur <= end;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'icon': icon.key,
        'calendar': isLunar ? 'lunar' : 'solar',
        'startMonth': startMonth,
        'startDay': startDay,
        'endMonth': endMonth,
        'endDay': endDay,
        'priority': priority,
        'enabled': enabled,
      };

  static SeasonalIconRule? fromMap(Map<String, dynamic> map) {
    final id = (map['id'] as String?)?.trim() ?? '';
    final name = (map['name'] as String?)?.trim() ?? '';
    final sm = (map['startMonth'] as num?)?.toInt();
    final sd = (map['startDay'] as num?)?.toInt();
    final em = (map['endMonth'] as num?)?.toInt();
    final ed = (map['endDay'] as num?)?.toInt();
    if (id.isEmpty || sm == null || sd == null || em == null || ed == null) {
      return null;
    }
    if (sm < 1 || sm > 12 || em < 1 || em > 12 || sd < 1 || sd > 31 || ed < 1 || ed > 31) {
      return null;
    }
    return SeasonalIconRule(
      id: id,
      name: name.isEmpty ? id : name,
      icon: SeasonalIconId.fromKey(map['icon'] as String?),
      isLunar: (map['calendar'] as String?)?.toLowerCase() == 'lunar',
      startMonth: sm,
      startDay: sd,
      endMonth: em,
      endDay: ed,
      priority: (map['priority'] as num?)?.toInt() ?? 50,
      enabled: map['enabled'] is bool ? map['enabled'] as bool : true,
    );
  }
}

/// Remote / offline configuration for seasonal icon resolution.
@immutable
class SeasonalIconConfig {
  final int version;
  final bool enabled;
  final String mode; // 'auto' | 'manual'
  final SeasonalIconId forcedIcon;
  final bool applyInAppLogo;
  final List<SeasonalIconRule> rules;
  final String? updatedAt;

  const SeasonalIconConfig({
    this.version = 1,
    this.enabled = true,
    this.mode = 'auto',
    this.forcedIcon = SeasonalIconId.defaultIcon,
    this.applyInAppLogo = true,
    this.rules = defaultVietnamRules,
    this.updatedAt,
  });

  static const List<SeasonalIconRule> defaultVietnamRules = [
    SeasonalIconRule(
      id: 'tet_nguyen_dan',
      name: 'Tết Nguyên Đán',
      icon: SeasonalIconId.tet,
      isLunar: true,
      startMonth: 12,
      startDay: 20,
      endMonth: 1,
      endDay: 10,
      priority: 100,
    ),
    SeasonalIconRule(
      id: 'trung_thu',
      name: 'Tết Trung Thu',
      icon: SeasonalIconId.midAutumn,
      isLunar: true,
      startMonth: 8,
      startDay: 1,
      endMonth: 8,
      endDay: 16,
      priority: 90,
    ),
    SeasonalIconRule(
      id: 'quoc_khanh_2_9',
      name: 'Quốc Khánh 2/9',
      icon: SeasonalIconId.vietnam,
      isLunar: false,
      startMonth: 8,
      startDay: 30,
      endMonth: 9,
      endDay: 3,
      priority: 85,
    ),
    SeasonalIconRule(
      id: 'giang_sinh',
      name: 'Giáng Sinh',
      icon: SeasonalIconId.christmas,
      isLunar: false,
      startMonth: 12,
      startDay: 15,
      endMonth: 12,
      endDay: 26,
      priority: 80,
    ),
    SeasonalIconRule(
      id: 'thong_nhat_30_4',
      name: 'Giải phóng miền Nam 30/4 & 1/5',
      icon: SeasonalIconId.vietnam,
      isLunar: false,
      startMonth: 4,
      startDay: 28,
      endMonth: 5,
      endDay: 2,
      priority: 75,
    ),
    SeasonalIconRule(
      id: 'gio_to_hung_vuong',
      name: 'Giỗ Tổ Hùng Vương 10/3 ÂL',
      icon: SeasonalIconId.vietnam,
      isLunar: true,
      startMonth: 3,
      startDay: 9,
      endMonth: 3,
      endDay: 11,
      priority: 75,
    ),
  ];

  /// Resolves the active icon and matched occasion name for [dateTime] in UTC+7.
  ({SeasonalIconId icon, String? occasionName}) resolveForDate(
    DateTime dateTime,
  ) {
    if (!enabled) {
      return (icon: SeasonalIconId.defaultIcon, occasionName: null);
    }
    if (mode == 'manual') {
      return (
        icon: forcedIcon,
        occasionName: forcedIcon == SeasonalIconId.defaultIcon
            ? null
            : forcedIcon.displayName,
      );
    }
    final vn = dateTime.toUtc().add(const Duration(hours: 7));
    final lunar = VietnamLunarCalendar.solarToLunar(vn.day, vn.month, vn.year);
    SeasonalIconRule? best;
    for (final rule in rules) {
      if (!rule.matches(solarVn: vn, lunarVn: lunar)) continue;
      if (best == null || rule.priority > best.priority) {
        best = rule;
      }
    }
    if (best == null) {
      return (icon: SeasonalIconId.defaultIcon, occasionName: null);
    }
    return (icon: best.icon, occasionName: best.name);
  }

  Map<String, dynamic> toMap() => {
        'version': version,
        'enabled': enabled,
        'mode': mode,
        'forcedIcon': forcedIcon.key,
        'applyInAppLogo': applyInAppLogo,
        'rules': rules.map((r) => r.toMap()).toList(),
        if (updatedAt != null) 'updatedAt': updatedAt,
      };

  factory SeasonalIconConfig.fromMap(Map<String, dynamic> map) {
    final rawRules = map['rules'];
    final parsedRules = <SeasonalIconRule>[];
    if (rawRules is List) {
      for (final item in rawRules) {
        if (item is Map) {
          final r = SeasonalIconRule.fromMap(Map<String, dynamic>.from(item));
          if (r != null) parsedRules.add(r);
        }
      }
    }
    final rawMode = (map['mode'] as String?)?.trim().toLowerCase();
    return SeasonalIconConfig(
      version: (map['version'] as num?)?.toInt() ?? 1,
      enabled: map['enabled'] is bool ? map['enabled'] as bool : true,
      mode: rawMode == 'manual' ? 'manual' : 'auto',
      forcedIcon: SeasonalIconId.fromKey(map['forcedIcon'] as String?),
      applyInAppLogo:
          map['applyInAppLogo'] is bool ? map['applyInAppLogo'] as bool : true,
      rules: parsedRules.isNotEmpty ? parsedRules : defaultVietnamRules,
      updatedAt: map['updatedAt'] as String?,
    );
  }
}

/// Announcement payload emitted once whenever the launcher icon transitions
/// to a new seasonal variant (driving Fulook's rich in-app celebratory banner).
@immutable
class SeasonalIconAnnouncement {
  final int id;
  final SeasonalIconId icon;
  final String? occasionName;

  const SeasonalIconAnnouncement({
    required this.id,
    required this.icon,
    this.occasionName,
  });

  String get badgeLabel => switch (icon) {
        SeasonalIconId.tet => AppStrings.t('TẾT NGUYÊN ĐÁN', 'LUNAR NEW YEAR'),
        SeasonalIconId.midAutumn => AppStrings.t('TẾT TRUNG THU', 'MID-AUTUMN'),
        SeasonalIconId.vietnam =>
          (occasionName != null && occasionName!.trim().isNotEmpty)
              ? occasionName!.trim().toUpperCase()
              : AppStrings.t('NGÀY LỄ VIỆT NAM', 'VIETNAM CELEBRATION'),
        SeasonalIconId.christmas => AppStrings.t('GIÁNG SINH', 'CHRISTMAS'),
        SeasonalIconId.defaultIcon => AppStrings.t('BIỂU TƯỢNG MỚI', 'APP ICON'),
      };

  String get title => switch (icon) {
        SeasonalIconId.tet => AppStrings.t(
            'Chúc Mừng Năm Mới · Áo Mai Vàng',
            'Happy Lunar New Year · New Icon',
          ),
        SeasonalIconId.midAutumn => AppStrings.t(
            'Đêm Trăng Đoàn Viên · Biểu tượng Trung Thu',
            'Happy Mid-Autumn · Festive Icon',
          ),
        SeasonalIconId.vietnam => AppStrings.t(
            'Tự hào Việt Nam · Biểu tượng Lễ Hội',
            'Vietnam Pride · Commemorative Icon',
          ),
        SeasonalIconId.christmas => AppStrings.t(
            'Giáng Sinh An Lành · Biểu tượng Mới',
            'Merry Christmas · Festive Icon',
          ),
        SeasonalIconId.defaultIcon => AppStrings.t(
            'Fulook trở về Biểu tượng Nguyên bản',
            'Fulook Classic Icon Restored',
          ),
      };

  String get subtitle => switch (icon) {
        SeasonalIconId.tet => AppStrings.t(
            'Fulook đã đổi biểu tượng Tết trên màn hình chính. Chúc bạn năm mới vạn sự hanh thông!',
            'Fulook updated its Home Screen icon for Lunar New Year. Wishing you a joyful, prosperous year!',
          ),
        SeasonalIconId.midAutumn => AppStrings.t(
            'Fulook khoác sắc trăng rằm trên màn hình chính — chúc bạn mùa Trung Thu ấm áp bên gia đình.',
            'Fulook dressed up for Mid-Autumn on your Home Screen — wishing you a warm celebration.',
          ),
        SeasonalIconId.vietnam => AppStrings.t(
            'Fulook tự hào khoác sắc đỏ sao vàng cùng bạn ghi lại những khoảnh khắc ý nghĩa.',
            'Fulook proudly celebrates with the commemorative Vietnam icon on your Home Screen.',
          ),
        SeasonalIconId.christmas => AppStrings.t(
            'Fulook vừa đổi biểu tượng Giáng Sinh trên màn hình chính — chúc bạn mùa lễ hội an lành!',
            'Fulook switched to its Christmas Home Screen icon — wishing you a warm holiday season!',
          ),
        SeasonalIconId.defaultIcon => AppStrings.t(
            'Mùa lễ hội đã khép lại — biểu tượng Fulook quen thuộc đã sẵn sàng trên màn hình chính.',
            'The festive season wrapped up — the signature Fulook icon is back on your Home Screen.',
          ),
      };
}

/// Manages automatic seasonal launcher & in-app icon switching with offline
/// Vietnamese solar/lunar defaults + optional remote override from PHD Developer.
class SeasonalIconService {
  SeasonalIconService._();
  static final SeasonalIconService instance = SeasonalIconService._();

  static const MethodChannel _channel =
      MethodChannel('com.fulook.fulook/seasonal_icon');

  static const String defaultRemoteConfigUrl = AppLinks.seasonalIconApi;

  static const String _prefRemoteConfigKey = 'fulook_seasonal_remote_cfg_v1';
  static const String _prefLastFetchMsKey = 'fulook_seasonal_last_fetch_ms_v1';
  static const String _prefUserAutoEnabledKey = 'fulook_seasonal_icon_auto_v1';
  static const String _prefLastIosAppliedKey =
      'fulook_seasonal_ios_last_applied_v1';
  static const Duration _remoteFetchCooldown = Duration(hours: 6);

  SeasonalIconConfig _config = const SeasonalIconConfig();
  bool _userAutoEnabled = true;
  String? _activeOccasionName;
  bool _syncInFlight = false;
  int _iosSyncGeneration = 0;
  int _announcementSeq = 0;

  @visibleForTesting
  bool? debugForcePlatformIsIos;

  @visibleForTesting
  Duration? debugIosReadyDelay;

  /// Reactive notifier for the active seasonal icon (drives in-app logo UI).
  final ValueNotifier<SeasonalIconId> activeIconNotifier =
      ValueNotifier<SeasonalIconId>(SeasonalIconId.defaultIcon);

  /// Emits a rich celebratory announcement whenever the launcher icon transitions
  /// to a different seasonal icon (replacing Apple's plain OK-only alert on iOS).
  final ValueNotifier<SeasonalIconAnnouncement?> latestAnnouncementNotifier =
      ValueNotifier<SeasonalIconAnnouncement?>(null);

  void dismissAnnouncement() {
    if (latestAnnouncementNotifier.value != null) {
      latestAnnouncementNotifier.value = null;
    }
  }

  @visibleForTesting
  void debugEmitAnnouncement(
    SeasonalIconId icon, {
    String? occasionName,
  }) {
    latestAnnouncementNotifier.value = SeasonalIconAnnouncement(
      id: ++_announcementSeq,
      icon: icon,
      occasionName: occasionName,
    );
  }

  SeasonalIconConfig get config => _config;
  bool get userAutoEnabled => _userAutoEnabled;
  SeasonalIconId get activeIcon => activeIconNotifier.value;
  String? get activeOccasionName => _activeOccasionName;

  /// Asset path for in-app logo widgets (respects `applyInAppLogo` & user toggle).
  String get activeInAppAssetPath {
    if (!_userAutoEnabled || !_config.applyInAppLogo) {
      return SeasonalIconId.defaultIcon.assetPath;
    }
    return activeIconNotifier.value.assetPath;
  }

  /// Loads cached remote config & user preference, resolves today's seasonal
  /// icon immediately offline, queues launcher update, then refreshes remote
  /// config quietly in background if cooldown elapsed.
  Future<void> initializeAndSync({
    bool forceRemote = false,
    String? remoteUrl,
    DateTime? now,
  }) async {
    if (_syncInFlight && !forceRemote) return;
    _syncInFlight = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _userAutoEnabled = prefs.getBool(_prefUserAutoEnabledKey) ?? true;

      final cachedJson = prefs.getString(_prefRemoteConfigKey);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(cachedJson);
          if (decoded is Map<String, dynamic>) {
            _config = SeasonalIconConfig.fromMap(decoded);
          }
        } catch (_) {}
      }

      // 1. Apply offline / cached config immediately with zero network wait.
      await _applyResolvedIcon(now: now ?? DateTime.now());

      // 2. Refresh remote config in background (throttled to every 6h).
      final lastFetchMs = prefs.getInt(_prefLastFetchMsKey) ?? 0;
      final elapsedMs = DateTime.now().millisecondsSinceEpoch - lastFetchMs;
      if (forceRemote || elapsedMs >= _remoteFetchCooldown.inMilliseconds) {
        final fetched = await _fetchRemoteConfig(
          remoteUrl ?? defaultRemoteConfigUrl,
        );
        if (fetched != null) {
          _config = fetched;
          await prefs.setString(
            _prefRemoteConfigKey,
            jsonEncode(fetched.toMap()),
          );
          await prefs.setInt(
            _prefLastFetchMsKey,
            DateTime.now().millisecondsSinceEpoch,
          );
          await _applyResolvedIcon(now: now ?? DateTime.now());
        }
      }
    } catch (e) {
      debugPrint('SeasonalIconService.initializeAndSync error: $e');
    } finally {
      _syncInFlight = false;
    }
  }

  /// Enables or disables automatic seasonal icons locally from Settings.
  Future<void> setUserAutoEnabled(bool enabled) async {
    _userAutoEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefUserAutoEnabledKey, enabled);
    } catch (_) {}
    await _applyResolvedIcon(
      now: DateTime.now(),
      applyImmediatelyOnAndroid: false,
      userInitiatedOnIos: true,
    );
  }

  Future<void> _applyResolvedIcon({
    required DateTime now,
    bool applyImmediatelyOnAndroid = false,
    bool userInitiatedOnIos = false,
  }) async {
    final resolved = _userAutoEnabled
        ? _config.resolveForDate(now)
        : (icon: SeasonalIconId.defaultIcon, occasionName: null);
    _activeOccasionName = resolved.occasionName;
    if (activeIconNotifier.value != resolved.icon) {
      activeIconNotifier.value = resolved.icon;
    }
    await _syncNativeLauncherIcon(
      resolved.icon,
      applyImmediately: applyImmediatelyOnAndroid,
      userInitiatedOnIos: userInitiatedOnIos,
    );
  }

  Future<void> _syncNativeLauncherIcon(
    SeasonalIconId target, {
    bool applyImmediately = false,
    bool userInitiatedOnIos = false,
  }) async {
    final isIos = debugForcePlatformIsIos ?? (!kIsWeb && Platform.isIOS);
    final isAndroid = !isIos && !kIsWeb && Platform.isAndroid;
    if (!isAndroid && !isIos) return;
    try {
      if (isIos) {
        final gen = ++_iosSyncGeneration;
        if (!userInitiatedOnIos) {
          await _waitForIosForegroundReady();
          if (gen != _iosSyncGeneration) return;
        }
        final currentRaw = await _channel
            .invokeMethod<String>('getCurrentIcon')
            .timeout(const Duration(seconds: 2));
        if (gen != _iosSyncGeneration) return;
        final current = SeasonalIconId.fromKey(currentRaw);
        if (current == target) return;

        final ok = await _channel
            .invokeMethod<bool>('setSeasonalIcon', {
              'iconKey': target.key,
              'applyImmediately': true,
            })
            .timeout(const Duration(seconds: 5), onTimeout: () => false);
        if (ok == true) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefLastIosAppliedKey, target.key);
          latestAnnouncementNotifier.value = SeasonalIconAnnouncement(
            id: ++_announcementSeq,
            icon: target,
            occasionName: _activeOccasionName,
          );
        }
        return;
      }

      final currentRaw = await _channel
          .invokeMethod<String>('getCurrentIcon')
          .timeout(const Duration(seconds: 2));
      final current = SeasonalIconId.fromKey(currentRaw);
      if (current == target) return;

      // Android: queue safely so MainActivity.onStop() switches aliases without killing active camera.
      await _channel.invokeMethod<bool>('setSeasonalIcon', {
        'iconKey': target.key,
        'applyImmediately': applyImmediately,
      });
    } catch (_) {
      // Safe no-op in headless tests or unsupported platforms.
    }
  }

  Future<void> _waitForIosForegroundReady() async {
    if (debugIosReadyDelay != null) {
      if (debugIosReadyDelay! > Duration.zero) {
        await Future<void>.delayed(debugIosReadyDelay!);
      }
      return;
    }
    // Give runApp() time to mount FulookIntroOverlay before checking whether
    // the launch intro is actively playing.
    await Future<void>.delayed(const Duration(milliseconds: 450));
    const step = Duration(milliseconds: 250);
    const maxWaitSteps = 28; // up to 7 seconds while launch intro / scene settles
    for (int i = 0; i < maxWaitSteps; i++) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final isForeground =
          lifecycle == null || lifecycle == AppLifecycleState.resumed;
      if (!FulookIntroOverlay.isCurrentlyShowing && isForeground) break;
      await Future<void>.delayed(step);
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  Future<SeasonalIconConfig?> _fetchRemoteConfig(String urlStr) async {
    final uri = Uri.tryParse(urlStr);
    if (uri == null) return null;
    final isLoopback = uri.host == 'localhost' || uri.host == '127.0.0.1';
    if (!uri.isScheme('https') && !(uri.isScheme('http') && isLoopback)) {
      return null;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      req.followRedirects = true;
      req.maxRedirects = 3;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'FulookFieldCamera/1.0');
      final res = await req.close().timeout(const Duration(seconds: 4));
      if (res.statusCode != HttpStatus.ok || res.contentLength > 262144) {
        await res.drain<void>().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        return null;
      }
      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 4));
      if (body.length > 262144) return null;
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      final cfgMap = decoded['config'] is Map<String, dynamic>
          ? decoded['config'] as Map<String, dynamic>
          : decoded;
      return SeasonalIconConfig.fromMap(cfgMap);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @visibleForTesting
  void debugResetForTest() {
    _config = const SeasonalIconConfig();
    _userAutoEnabled = true;
    _activeOccasionName = null;
    _syncInFlight = false;
    _iosSyncGeneration = 0;
    _announcementSeq = 0;
    debugForcePlatformIsIos = null;
    debugIosReadyDelay = null;
    activeIconNotifier.value = SeasonalIconId.defaultIcon;
    latestAnnouncementNotifier.value = null;
  }
}
