import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_strings.dart';
import 'weather_forecast_service.dart';

/// Manages Fulook's daily 21:00 reminder notification, capture counters,
/// strict 21:00–21:05 delivery window, and native Android/iOS channel helpers.
class DailyReminderService {
  DailyReminderService._();

  static final DailyReminderService instance = DailyReminderService._();

  static const MethodChannel _channel = MethodChannel(
    'com.fulook.fulook/daily_reminder',
  );

  static const String channelId = 'fulook_daily_21h';
  static const String channelName = 'Nhắc nhở hằng ngày 21:00';
  static const String channelDescription =
      'Tổng kết ảnh/video trong ngày và dự báo thời tiết ngày mai lúc 21:00';

  static const int notificationId = 2100;
  static const int previewNotificationId = 2199;
  static const int targetHour = 21;
  static const int targetMinute = 0;
  static const int graceMinutes = 5;

  // SharedPreferences keys (shared with Android native FlutterSharedPreferences).
  static const String keyEnabled = 'fulook_daily_reminder_enabled_v1';
  static const String keyCountDate = 'fulook_daily_count_date_v1';
  static const String keyPhotoCount = 'fulook_daily_photo_count_v1';
  static const String keyVideoCount = 'fulook_daily_video_count_v1';
  static const String keySentDate = 'fulook_daily_reminder_sent_date_v1';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  bool _tzInitialized = false;
  Future<void> _opQueue = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opQueue = _opQueue.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Initializes local notifications, timezone database, and Android channel.
  Future<void> initialize() async {
    if (_initialized) return;

    _ensureTimeZoneInitialized();

    const androidSettings = AndroidInitializationSettings(
      '@drawable/ic_stat_fulook',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _plugin.initialize(settings: initSettings);

    if (Platform.isAndroid) {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.createNotificationChannel(
        AndroidNotificationChannel(
          channelId,
          AppStrings.current.dailyReminderChannelName,
          description: AppStrings.current.dailyReminderChannelDesc,
          importance: Importance.high,
        ),
      );
    }

    _initialized = true;
  }

  /// Returns whether the daily 21:00 reminder is enabled (defaults to `true`).
  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(keyEnabled) ?? true;
  }

  /// Enables or disables the daily 21:00 reminder and reschedules immediately.
  Future<void> setEnabled(bool enabled) {
    return _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(keyEnabled, enabled);
      await _refreshAndRescheduleLocked();
    });
  }

  /// Returns today's `(photos, videos)` capture count from `SharedPreferences`.
  Future<({int photos, int videos})> getTodayCaptureCounts() async {
    final prefs = await SharedPreferences.getInstance();
    final todayIso = WeatherForecastService.formatDateIso(DateTime.now());
    if (prefs.getString(keyCountDate) != todayIso) {
      return (photos: 0, videos: 0);
    }
    return (
      photos: prefs.getInt(keyPhotoCount) ?? 0,
      videos: prefs.getInt(keyVideoCount) ?? 0,
    );
  }

  /// Increments today's photo or video capture counter and updates schedule.
  Future<void> recordCapture({required bool isVideo}) {
    return _enqueue(() async {
      final prefs = await SharedPreferences.getInstance();
      final todayIso = WeatherForecastService.formatDateIso(DateTime.now());
      final storedDate = prefs.getString(keyCountDate);

      int photos = 0;
      int videos = 0;
      if (storedDate == todayIso) {
        photos = prefs.getInt(keyPhotoCount) ?? 0;
        videos = prefs.getInt(keyVideoCount) ?? 0;
      }

      if (isVideo) {
        videos += 1;
      } else {
        photos += 1;
      }

      await prefs.setString(keyCountDate, todayIso);
      await prefs.setInt(keyPhotoCount, photos);
      await prefs.setInt(keyVideoCount, videos);

      await _refreshAndRescheduleLocked();
    });
  }

  /// Reconciles today's photo/video counts from actual saved media [files].
  Future<void> reconcileTodayCountFromFiles(
    List<File> files,
    bool Function(File) isVideoFile,
  ) {
    return _enqueue(() async {
      final now = DateTime.now();
      final todayIso = WeatherForecastService.formatDateIso(now);

      int photos = 0;
      int videos = 0;
      for (final file in files) {
        try {
          final modified = file.lastModifiedSync();
          if (modified.year == now.year &&
              modified.month == now.month &&
              modified.day == now.day) {
            if (isVideoFile(file)) {
              videos += 1;
            } else {
              photos += 1;
            }
          }
        } catch (_) {
          // Ignore unreadable/transient files.
        }
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyCountDate, todayIso);
      await prefs.setInt(keyPhotoCount, photos);
      await prefs.setInt(keyVideoCount, videos);
    });
  }

  /// Refreshes tomorrow's weather forecast (when needed) and reschedules
  /// the 21:00 daily reminder, enforcing the strict 21:00–21:05 rule.
  Future<void> refreshAndReschedule() {
    return _enqueue(_refreshAndRescheduleLocked);
  }

  Future<void> _refreshAndRescheduleLocked() async {
    await initialize();

    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(keyEnabled) ?? true;

    if (!enabled) {
      await _plugin.cancel(id: notificationId);
      await _invokeNativeCancel();
      return;
    }

    final now = DateTime.now();
    final todayIso = WeatherForecastService.formatDateIso(now);
    final sentDate = prefs.getString(keySentDate);

    // Compute next 21:00 slot (if before 21:00 today -> today 21:00;
    // if >= 21:00 today -> tomorrow 21:00).
    final nextSlot = _nextReminderSlot(now);

    // Schedule native Android AlarmManager immediately before any weather HTTP
    // fetch so offline/captive-portal timeouts never stall alarm scheduling.
    if (Platform.isAndroid && !isWithinGraceWindow(now)) {
      final nativeScheduled = await _invokeNativeSchedule(enabled: true);
      if (nativeScheduled) {
        await _plugin.cancel(id: notificationId);
        unawaited(() async {
          final counts = await getTodayCaptureCounts();
          if (counts.photos + counts.videos == 0) {
            await WeatherForecastService.instance.getTomorrowForecast();
          }
        }());
        return;
      }
    }

    // Pre-fetch real tomorrow forecast if today has 0 captures so native
    // receivers and iOS scheduled notifications have fresh data ready.
    final counts = await getTodayCaptureCounts();
    TomorrowWeatherForecast? forecast;
    if (counts.photos + counts.videos == 0) {
      forecast = await WeatherForecastService.instance.getTomorrowForecast();
    }

    // Strict 21:00..21:05 delivery window if app is active during the window.
    // Persist keySentDate before _showNow inside the serialized lock so
    // concurrent or native checks cannot double-fire.
    if (isWithinGraceWindow(now) && sentDate != todayIso) {
      await prefs.setString(keySentDate, todayIso);
      final copy = _buildNotificationCopy(
        photos: counts.photos,
        videos: counts.videos,
        forecast: forecast,
      );
      await _showNow(
        id: notificationId,
        title: copy.title,
        body: copy.body,
      );
    }

    if (Platform.isAndroid) {
      final nativeScheduled = await _invokeNativeSchedule(enabled: true);
      if (nativeScheduled) {
        // Cancel duplicate Flutter-plugin alarm when native AlarmManager owns it.
        await _plugin.cancel(id: notificationId);
        return;
      }
    } else if (Platform.isIOS) {
      // Re-arm iOS BGAppRefreshTask whenever the user turns Daily Reminder back on.
      await _invokeNativeSchedule(enabled: true);
    }

    // iOS (and local fallback on Android if native scheduler is unavailable).
    final isForToday =
        nextSlot.year == now.year &&
        nextSlot.month == now.month &&
        nextSlot.day == now.day;

    final scheduledCopy = isForToday
        ? _buildNotificationCopy(
            photos: counts.photos,
            videos: counts.videos,
            forecast: forecast,
          )
        : _buildNotificationCopy(
            photos: 0,
            videos: 0,
            forecast: await WeatherForecastService.instance
                .getForecastForDayOffset(2),
          );

    await _scheduleLocalPluginNotification(
      scheduledLocal: nextSlot,
      title: scheduledCopy.title,
      body: scheduledCopy.body,
    );
  }

  /// Sends an immediate preview notification using real today counts or real
  /// tomorrow weather forecast so the user can test in Settings.
  Future<void> sendTestPreviewNow() async {
    await initialize();

    final counts = await getTodayCaptureCounts();
    TomorrowWeatherForecast? forecast;
    if (counts.photos + counts.videos == 0) {
      forecast = await WeatherForecastService.instance.getTomorrowForecast();
    }

    final copy = _buildNotificationCopy(
      photos: counts.photos,
      videos: counts.videos,
      forecast: forecast,
    );

    await _showNow(
      id: previewNotificationId,
      title: copy.title,
      body: copy.body,
    );
  }

  /// Returns `true` if [dt] is strictly inside the 21:00–21:05 local window.
  @visibleForTesting
  static bool isWithinGraceWindow(DateTime dt) {
    return dt.hour == targetHour &&
        dt.minute >= targetMinute &&
        dt.minute <= targetMinute + graceMinutes;
  }

  Future<bool> canScheduleExactAlarms() async {
    return _invokeBoolMethod('canScheduleExactAlarms', fallback: true);
  }

  Future<bool> requestExactAlarmPermission() async {
    return _invokeBoolMethod('requestExactAlarmPermission', fallback: false);
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    return _invokeBoolMethod(
      'isIgnoringBatteryOptimizations',
      fallback: true,
    );
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    return _invokeBoolMethod(
      'requestIgnoreBatteryOptimizations',
      fallback: false,
    );
  }

  Future<bool> areNotificationsEnabled() async {
    if (Platform.isAndroid) {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final pluginEnabled = await androidPlugin?.areNotificationsEnabled();
      if (pluginEnabled != null) return pluginEnabled;
    }
    return _invokeBoolMethod('areNotificationsEnabled', fallback: true);
  }

  Future<bool> openNotificationSettings() async {
    return _invokeBoolMethod('openNotificationSettings', fallback: false);
  }

  Future<bool> _invokeBoolMethod(
    String method, {
    required bool fallback,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>(method);
      return result ?? fallback;
    } catch (_) {
      return fallback;
    }
  }

  Future<bool> _invokeNativeSchedule({required bool enabled}) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'scheduleDailyReminder',
        <String, dynamic>{
          'hour': targetHour,
          'minute': targetMinute,
          'graceMinutes': graceMinutes,
          'enabled': enabled,
        },
      );
      return result ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _invokeNativeCancel() async {
    try {
      await _channel.invokeMethod<void>('cancelDailyReminder');
    } catch (_) {
      // Ignore if native handler is unavailable (e.g. unit tests / web).
    }
  }

  DateTime _nextReminderSlot(DateTime now) {
    final todaySlot = DateTime(
      now.year,
      now.month,
      now.day,
      targetHour,
      targetMinute,
    );
    if (now.isBefore(todaySlot)) {
      return todaySlot;
    }
    return DateTime(
      now.year,
      now.month,
      now.day + 1,
      targetHour,
      targetMinute,
    );
  }

  Future<void> _scheduleLocalPluginNotification({
    required DateTime scheduledLocal,
    required String title,
    required String body,
  }) async {
    _ensureTimeZoneInitialized();
    final tzDate = tz.TZDateTime(
      tz.local,
      scheduledLocal.year,
      scheduledLocal.month,
      scheduledLocal.day,
      scheduledLocal.hour,
      scheduledLocal.minute,
    );

    await _plugin.zonedSchedule(
      id: notificationId,
      title: title,
      body: body,
      scheduledDate: tzDate,
      notificationDetails: _buildNotificationDetails(title: title, body: body),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  Future<void> _showNow({
    required int id,
    required String title,
    required String body,
  }) async {
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _buildNotificationDetails(title: title, body: body),
    );
  }

  NotificationDetails _buildNotificationDetails({
    required String title,
    required String body,
  }) {
    final s = AppStrings.current;
    final androidDetails = AndroidNotificationDetails(
      channelId,
      s.dailyReminderChannelName,
      channelDescription: s.dailyReminderChannelDesc,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@drawable/ic_stat_fulook',
      largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
      color: const Color(0xFF0284C7),
      subText: AppStrings.t('Tổng kết 21:00', '9:00 PM Summary'),
      styleInformation: BigTextStyleInformation(
        body,
        contentTitle: title,
        summaryText: 'Fulook',
      ),
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.active,
      threadIdentifier: channelId,
    );

    return NotificationDetails(android: androidDetails, iOS: darwinDetails);
  }

  ({String title, String body}) _buildNotificationCopy({
    required int photos,
    required int videos,
    required TomorrowWeatherForecast? forecast,
  }) {
    final s = AppStrings.current;
    if (photos + videos >= 1) {
      if (photos > 0 && videos > 0) {
        return (
          title: s.dailyReminderTitleCount,
          body: s.dailyReminderBodyBoth(photos, videos),
        );
      }
      if (photos > 0) {
        return (
          title: s.dailyReminderTitlePhotos,
          body: s.dailyReminderBodyPhotos(photos),
        );
      }
      return (
        title: s.dailyReminderTitleVideos,
        body: s.dailyReminderBodyVideos(videos),
      );
    }

    if (forecast != null) {
      return (
        title: s.dailyReminderTitleWeather(
          forecast.emoji,
          forecast.formattedDateDdMm,
        ),
        body: s.dailyReminderBodyWeather(
          ddMm: forecast.formattedDateDdMm,
          placeName: forecast.placeName,
          tempMinC: forecast.tempMinC.round(),
          tempMaxC: forecast.tempMaxC.round(),
          descriptionLower: forecast.descriptionVi.toLowerCase(),
          precipProbability: forecast.precipProbability,
          tip: forecast.zaloTipVi,
        ),
      );
    }

    return (
      title: s.dailyReminderTitleFallback,
      body: s.dailyReminderBodyFallback,
    );
  }

  void _ensureTimeZoneInitialized() {
    if (_tzInitialized) return;
    tz_data.initializeTimeZones();

    final now = DateTime.now();
    final nowOffset = now.timeZoneOffset;
    final janOffset = DateTime(now.year, 1, 1).timeZoneOffset;
    final julOffset = DateTime(now.year, 7, 1).timeZoneOffset;
    final tzName = now.timeZoneName;

    tz.Location? bestMatch;
    tz.Location? dstMatch;
    tz.Location? offsetFallback;

    for (final location in tz.timeZoneDatabase.locations.values) {
      final locNow = tz.TZDateTime.from(now, location);
      if (locNow.timeZoneOffset != nowOffset) continue;

      offsetFallback ??= location;

      final locJan = tz.TZDateTime(location, now.year, 1, 1);
      final locJul = tz.TZDateTime(location, now.year, 7, 1);
      if (locJan.timeZoneOffset == janOffset &&
          locJul.timeZoneOffset == julOffset) {
        dstMatch ??= location;
        if (locNow.timeZoneName == tzName) {
          bestMatch = location;
          break;
        }
      }
    }

    final chosen = bestMatch ?? dstMatch ?? offsetFallback;
    if (chosen != null) {
      tz.setLocalLocation(chosen);
    }
    _tzInitialized = true;
  }
}
