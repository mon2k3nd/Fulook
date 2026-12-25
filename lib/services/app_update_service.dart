import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lifecycle states for Google Play Flexible/Immediate updates & App Store checks.
enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  downloaded,
  installing,
  storeOnly,
  offline,
  unavailable,
  error,
}

/// Manages seamless background Flexible updates (Google Play In-App Updates),
/// iOS App Store lookup checks, and native Store Auto-Update discovery.
class AppUpdateService extends ChangeNotifier {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  static const MethodChannel _updateCh =
      MethodChannel('com.fulook.fulook/app_update');
  static const MethodChannel _legacyCh =
      MethodChannel('com.fulook.fulook/camera_lens');
  static const MethodChannel _networkCh =
      MethodChannel('com.fulook.fulook/network');

  static const String _keyAutoBgUpdate = 'fulook_auto_background_update';
  static const String _keyLastCheckedMs = 'fulook_update_last_checked_ms';
  static const String _bundleId = 'com.fulook.fulook';
  static const String iosAppStoreId = String.fromEnvironment(
    'FULOOK_IOS_APP_STORE_ID',
    defaultValue: '',
  );

  static String get defaultIosStoreUrl => iosAppStoreId.trim().isNotEmpty
      ? 'https://apps.apple.com/app/id${iosAppStoreId.trim()}'
      : 'https://apps.apple.com/search?term=Fulook';

  bool _initialized = false;
  Future<void>? _initInFlight;
  bool _handlerRegistered = false;

  String _versionName = '1.0.4';
  int _buildNumber = 14;
  String _installerPackage = '';
  AppUpdateStatus _status = AppUpdateStatus.idle;
  int? _availableVersionCode;
  String? _availableStoreVersion;
  String? _iosStoreTrackUrl;
  int _bytesDownloaded = 0;
  int _totalBytesToDownload = 0;
  DateTime? _lastCheckedAt;
  bool _autoDownloadUpdates = true;

  String get versionName => _versionName;
  int get buildNumber => _buildNumber;
  String get installerPackage => _installerPackage;
  AppUpdateStatus get status => _status;
  int? get availableVersionCode => _availableVersionCode;
  String? get availableStoreVersion => _availableStoreVersion;
  int get bytesDownloaded => _bytesDownloaded;
  int get totalBytesToDownload => _totalBytesToDownload;
  DateTime? get lastCheckedAt => _lastCheckedAt;
  bool get autoDownloadUpdates => _autoDownloadUpdates;

  bool get isInstalledFromPlayStore =>
      Platform.isAndroid && _installerPackage == 'com.android.vending';

  bool get isSideloadedAndroid =>
      Platform.isAndroid &&
      _installerPackage.isNotEmpty &&
      _installerPackage != 'com.android.vending';

  bool get isChecking => _status == AppUpdateStatus.checking;
  bool get isDownloading => _status == AppUpdateStatus.downloading;
  bool get isUpdateReadyToInstall => _status == AppUpdateStatus.downloaded;
  bool get hasActionableUpdate =>
      _status == AppUpdateStatus.available ||
      _status == AppUpdateStatus.downloaded ||
      _status == AppUpdateStatus.storeOnly;

  double? get downloadProgress {
    if (_totalBytesToDownload <= 0) return null;
    return (_bytesDownloaded / _totalBytesToDownload).clamp(0.0, 1.0);
  }

  /// Semantic version comparator: returns `true` if [candidate] > [current].
  static bool isNewerSemver(String candidate, String current) {
    List<int> parseParts(String raw) {
      final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
      return clean
          .split('.')
          .map((seg) => int.tryParse(seg.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
    }

    final a = parseParts(candidate);
    final b = parseParts(current);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av > bv;
    }
    return false;
  }

  Future<void> init() {
    _ensureHandlerRegistered();
    if (_initialized) return Future<void>.value();
    return _initInFlight ??= _initImpl();
  }

  Future<void> _initImpl() async {
    try {
      try {
        final prefs = await SharedPreferences.getInstance();
        _autoDownloadUpdates = prefs.getBool(_keyAutoBgUpdate) ?? true;
        final lastMs = prefs.getInt(_keyLastCheckedMs);
        if (lastMs != null && lastMs > 0) {
          _lastCheckedAt = DateTime.fromMillisecondsSinceEpoch(lastMs);
        }
      } catch (_) {}

      await refreshBuildInfo();
      _initialized = true;
      notifyListeners();
    } finally {
      _initInFlight = null;
    }
  }

  void _ensureHandlerRegistered() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _updateCh.setMethodCallHandler((call) async {
      if (call.method == 'onUpdateState' && call.arguments is Map) {
        _handleNativeUpdateState(Map<String, dynamic>.from(call.arguments as Map));
      }
    });
  }

  void _handleNativeUpdateState(Map<String, dynamic> data) {
    final state = data['state']?.toString() ?? '';
    final bytes = (data['bytesDownloaded'] as num?)?.toInt();
    final total = (data['totalBytesToDownload'] as num?)?.toInt();
    final availCode = (data['availableVersionCode'] as num?)?.toInt();
    if (availCode != null && availCode > 0) {
      _availableVersionCode = availCode;
    }

    switch (state) {
      case 'pending':
      case 'downloading':
        _status = AppUpdateStatus.downloading;
        if (bytes != null && bytes >= 0) _bytesDownloaded = bytes;
        if (total != null && total >= 0) _totalBytesToDownload = total;
        break;
      case 'downloaded':
        _status = AppUpdateStatus.downloaded;
        if (_totalBytesToDownload > 0) {
          _bytesDownloaded = _totalBytesToDownload;
        }
        break;
      case 'installing':
        _status = AppUpdateStatus.installing;
        break;
      case 'installed':
        _status = AppUpdateStatus.upToDate;
        _bytesDownloaded = 0;
        _totalBytesToDownload = 0;
        break;
      case 'canceled':
        _status = _availableVersionCode != null
            ? AppUpdateStatus.available
            : AppUpdateStatus.idle;
        _bytesDownloaded = 0;
        _totalBytesToDownload = 0;
        break;
      case 'failed':
        _status = AppUpdateStatus.error;
        break;
      default:
        return;
    }
    notifyListeners();
  }

  Future<void> refreshBuildInfo() async {
    try {
      final info = await _updateCh.invokeMapMethod<String, dynamic>(
        'getAppBuildInfo',
      );
      if (info != null) {
        final v = info['versionName']?.toString().trim();
        if (v != null && v.isNotEmpty) _versionName = v;
        final code = (info['versionCode'] as num?)?.toInt();
        if (code != null && code > 0) _buildNumber = code;
        _installerPackage = info['installerPackage']?.toString().trim() ?? '';
        notifyListeners();
        return;
      }
    } catch (_) {}

    try {
      final legacyVer = await _legacyCh.invokeMethod<String>('getAppVersion');
      if (legacyVer != null && legacyVer.trim().isNotEmpty) {
        _versionName = legacyVer.trim();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setAutoDownloadUpdates(bool enabled) async {
    if (_autoDownloadUpdates == enabled) return;
    _autoDownloadUpdates = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyAutoBgUpdate, enabled);
    } catch (_) {}
  }

  Future<bool> _isDeviceOnline() async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final online = await _networkCh
            .invokeMethod<bool>('isOnline')
            .timeout(const Duration(milliseconds: 500));
        if (online != null) return online;
      } catch (_) {}
    }
    return true;
  }

  Future<void> _recordCheckedNow() async {
    final now = DateTime.now();
    _lastCheckedAt = now;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyLastCheckedMs, now.millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Checks for a newer version.
  ///
  /// When [background] is `true`, automatically starts a silent Google Play
  /// `FLEXIBLE` background download (or `IMMEDIATE` for urgent updates) without
  /// blocking the live camera viewfinder.
  Future<AppUpdateStatus> checkForUpdate({bool background = false}) async {
    await init();
    if (background && !_autoDownloadUpdates) {
      return _status;
    }
    if (_status == AppUpdateStatus.checking ||
        _status == AppUpdateStatus.downloading ||
        _status == AppUpdateStatus.installing) {
      return _status;
    }

    if (!background) {
      _status = AppUpdateStatus.checking;
      notifyListeners();
    }

    final online = await _isDeviceOnline();
    if (!online) {
      if (!background) {
        _status = AppUpdateStatus.offline;
        notifyListeners();
      }
      return AppUpdateStatus.offline;
    }

    if (Platform.isIOS) {
      return _checkIosAppStore(background: background);
    }

    try {
      final raw = await _updateCh.invokeMapMethod<String, dynamic>(
        'checkUpdate',
        {
          'autoStart': background,
          'preferFlexible': true,
        },
      );
      await _recordCheckedNow();
      final st = raw?['status']?.toString() ?? 'unavailable';
      final availCode = (raw?['availableVersionCode'] as num?)?.toInt();
      if (availCode != null && availCode > 0) {
        _availableVersionCode = availCode;
      }
      switch (st) {
        case 'downloaded':
          _status = AppUpdateStatus.downloaded;
          break;
        case 'downloading':
          _status = AppUpdateStatus.downloading;
          break;
        case 'updating_immediate':
        case 'installing':
          _status = AppUpdateStatus.installing;
          break;
        case 'available':
          _status = AppUpdateStatus.available;
          break;
        case 'available_store':
          _status = AppUpdateStatus.storeOnly;
          break;
        case 'up_to_date':
          _status = AppUpdateStatus.upToDate;
          break;
        default:
          _status = background ? _status : AppUpdateStatus.unavailable;
          break;
      }
      notifyListeners();
      return _status;
    } catch (_) {
      if (!background) {
        _status = AppUpdateStatus.unavailable;
        notifyListeners();
      }
      return _status;
    }
  }

  Future<AppUpdateStatus> _checkIosAppStore({required bool background}) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 4);

      Future<({int statusCode, Map<String, dynamic>? firstItem})> queryLookup(
        Uri uri,
      ) async {
        final req = await client!.getUrl(uri).timeout(const Duration(seconds: 4));
        final res = await req.close().timeout(const Duration(seconds: 4));
        if (res.statusCode != 200) {
          await res.drain<void>().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          return (statusCode: res.statusCode, firstItem: null);
        }
        final body = await utf8
            .decodeStream(res)
            .timeout(const Duration(seconds: 4));
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          final results = decoded['results'];
          if (results is List && results.isNotEmpty && results.first is Map) {
            return (
              statusCode: 200,
              firstItem: Map<String, dynamic>.from(results.first as Map),
            );
          }
        }
        return (statusCode: 200, firstItem: null);
      }

      // Query global storefront first; fall back to Vietnam storefront if empty.
      var lookup = await queryLookup(
        Uri.parse('https://itunes.apple.com/lookup?bundleId=$_bundleId'),
      );
      if (lookup.statusCode == 200 && lookup.firstItem == null) {
        lookup = await queryLookup(
          Uri.parse(
            'https://itunes.apple.com/lookup?bundleId=$_bundleId&country=vn',
          ),
        );
      }

      if (lookup.statusCode == 200 && lookup.firstItem != null) {
        final item = lookup.firstItem!;
        final storeVer = item['version']?.toString().trim() ?? '';
        final trackUrl = item['trackViewUrl']?.toString().trim();
        if (trackUrl != null && trackUrl.isNotEmpty) {
          _iosStoreTrackUrl = trackUrl;
        }
        await _recordCheckedNow();
        if (storeVer.isNotEmpty && isNewerSemver(storeVer, _versionName)) {
          _availableStoreVersion = storeVer;
          _status = AppUpdateStatus.storeOnly;
        } else {
          _status = AppUpdateStatus.upToDate;
        }
        notifyListeners();
        return _status;
      }

      if (!background) {
        _status = AppUpdateStatus.unavailable;
        notifyListeners();
      }
      return _status;
    } catch (_) {
      if (!background) {
        _status = AppUpdateStatus.unavailable;
        notifyListeners();
      }
      return _status;
    } finally {
      client?.close(force: true);
    }
  }

  /// Starts a Google Play Flexible background download (Android) or opens App Store (iOS).
  Future<void> startUpdate() async {
    await init();
    if (_status == AppUpdateStatus.downloaded) {
      await completeDownloadedUpdate();
      return;
    }
    if (Platform.isIOS) {
      await openStoreListing();
      return;
    }

    try {
      final res = await _updateCh.invokeMethod<String>('startFlexibleUpdate');
      switch (res) {
        case 'downloading':
          _status = AppUpdateStatus.downloading;
          notifyListeners();
          break;
        case 'downloaded':
          _status = AppUpdateStatus.downloaded;
          notifyListeners();
          break;
        case 'updating_immediate':
          _status = AppUpdateStatus.installing;
          notifyListeners();
          break;
        case 'up_to_date':
          _status = AppUpdateStatus.upToDate;
          notifyListeners();
          break;
        default:
          await openStoreListing();
          break;
      }
    } catch (_) {
      await openStoreListing();
    }
  }

  /// Installs an already-downloaded Google Play Flexible update and restarts the app.
  Future<bool> completeDownloadedUpdate() async {
    if (Platform.isIOS) return false;
    try {
      _status = AppUpdateStatus.installing;
      notifyListeners();
      final ok =
          await _updateCh.invokeMethod<bool>('completeFlexibleUpdate') ?? false;
      if (!ok) {
        _status = AppUpdateStatus.downloaded;
        notifyListeners();
      }
      return ok;
    } catch (_) {
      _status = AppUpdateStatus.downloaded;
      notifyListeners();
      return false;
    }
  }

  /// Opens Fulook's store listing directly on Google Play / App Store so users
  /// can either update manually or enable Store Auto-Update over Wi-Fi.
  Future<bool> openStoreListing() async {
    final iosUrl = _iosStoreTrackUrl ?? defaultIosStoreUrl;
    try {
      final ok = await _updateCh.invokeMethod<bool>(
        'openStoreListing',
        Platform.isIOS ? {'url': iosUrl} : null,
      );
      if (ok == true) return true;
    } catch (_) {}

    try {
      if (Platform.isIOS) {
        return (await _legacyCh.invokeMethod<bool>('openExternalUrl', {
              'url': iosUrl,
            })) ==
            true;
      }
      return (await _legacyCh.invokeMethod<bool>('openExternalUrl', {
            'url': 'market://details?id=$_bundleId',
            'fallbackUrl':
                'https://play.google.com/store/apps/details?id=$_bundleId',
          })) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  void debugSetStateForTest({
    AppUpdateStatus? status,
    String? versionName,
    int? buildNumber,
    String? installerPackage,
    int? availableVersionCode,
    int? bytesDownloaded,
    int? totalBytesToDownload,
    bool? autoDownloadUpdates,
    DateTime? lastCheckedAt,
  }) {
    if (status != null) _status = status;
    if (versionName != null) _versionName = versionName;
    if (buildNumber != null) _buildNumber = buildNumber;
    if (installerPackage != null) _installerPackage = installerPackage;
    if (availableVersionCode != null) {
      _availableVersionCode = availableVersionCode;
    }
    if (bytesDownloaded != null) _bytesDownloaded = bytesDownloaded;
    if (totalBytesToDownload != null) {
      _totalBytesToDownload = totalBytesToDownload;
    }
    if (autoDownloadUpdates != null) {
      _autoDownloadUpdates = autoDownloadUpdates;
    }
    if (lastCheckedAt != null) _lastCheckedAt = lastCheckedAt;
    notifyListeners();
  }

  @visibleForTesting
  void debugResetForTest() {
    _initialized = false;
    _initInFlight = null;
    _versionName = '1.0.4';
    _buildNumber = 14;
    _installerPackage = '';
    _status = AppUpdateStatus.idle;
    _availableVersionCode = null;
    _availableStoreVersion = null;
    _iosStoreTrackUrl = null;
    _bytesDownloaded = 0;
    _totalBytesToDownload = 0;
    _lastCheckedAt = null;
    _autoDownloadUpdates = true;
    notifyListeners();
  }
}
