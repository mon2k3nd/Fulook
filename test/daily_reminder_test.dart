import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/services/daily_reminder_service.dart';
import 'package:fulook/services/weather_forecast_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const notificationsChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const dailyReminderChannel = MethodChannel(
    'com.fulook.fulook/daily_reminder',
  );

  setUpAll(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async {
      switch (call.method) {
        case 'initialize':
        case 'createNotificationChannel':
          return true;
        case 'areNotificationsEnabled':
          return true;
        default:
          return null;
      }
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dailyReminderChannel, (call) async {
      switch (call.method) {
        case 'scheduleDailyReminder':
        case 'canScheduleExactAlarms':
        case 'isIgnoringBatteryOptimizations':
        case 'areNotificationsEnabled':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(dailyReminderChannel, null);
  });

  group('DailyReminderService.isWithinGraceWindow', () {
    test('enforces strict 21:00 to 21:05 inclusive window', () {
      expect(
        DailyReminderService.isWithinGraceWindow(DateTime(2026, 12, 20, 20, 59)),
        isFalse,
      );
      expect(
        DailyReminderService.isWithinGraceWindow(DateTime(2026, 12, 20, 21, 0)),
        isTrue,
      );
      expect(
        DailyReminderService.isWithinGraceWindow(DateTime(2026, 12, 20, 21, 5)),
        isTrue,
      );
      expect(
        DailyReminderService.isWithinGraceWindow(
          DateTime(2026, 12, 20, 21, 5, 59),
        ),
        isTrue,
      );
      expect(
        DailyReminderService.isWithinGraceWindow(DateTime(2026, 12, 20, 21, 6)),
        isFalse,
      );
    });
  });

  group('DailyReminderService capture counters & reconciliation', () {
    test('recordCapture increments photo and video counts for today', () async {
      await DailyReminderService.instance.recordCapture(isVideo: false);
      await DailyReminderService.instance.recordCapture(isVideo: false);
      await DailyReminderService.instance.recordCapture(isVideo: true);

      final counts = await DailyReminderService.instance.getTodayCaptureCounts();
      expect(counts.photos, 2);
      expect(counts.videos, 1);
    });

    test('recordCapture resets stale counts on date rollover', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final yesterdayIso = WeatherForecastService.formatDateIso(yesterday);
      SharedPreferences.setMockInitialValues(<String, Object>{
        DailyReminderService.keyCountDate: yesterdayIso,
        DailyReminderService.keyPhotoCount: 7,
        DailyReminderService.keyVideoCount: 3,
      });

      final beforeCapture =
          await DailyReminderService.instance.getTodayCaptureCounts();
      expect(beforeCapture.photos, 0);
      expect(beforeCapture.videos, 0);

      await DailyReminderService.instance.recordCapture(isVideo: true);
      final afterCapture =
          await DailyReminderService.instance.getTodayCaptureCounts();
      expect(afterCapture.photos, 0);
      expect(afterCapture.videos, 1);
    });

    test('reconcileTodayCountFromFiles counts only today files accurately',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_daily_test');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final now = DateTime.now();
      final photo1 = File('${tempDir.path}/FUL_1.jpg')..writeAsStringSync('a');
      final photo2 = File('${tempDir.path}/FUL_2.jpg')..writeAsStringSync('b');
      final video1 = File('${tempDir.path}/VID_1.mp4')..writeAsStringSync('c');
      final oldPhoto = File('${tempDir.path}/FUL_old.jpg')
        ..writeAsStringSync('d');
      await oldPhoto.setLastModified(now.subtract(const Duration(days: 2)));

      await DailyReminderService.instance.reconcileTodayCountFromFiles(
        [photo1, photo2, video1, oldPhoto],
        (f) => f.path.endsWith('.mp4'),
      );

      final counts = await DailyReminderService.instance.getTodayCaptureCounts();
      expect(counts.photos, 2);
      expect(counts.videos, 1);
    });
  });

  group('WeatherForecastService', () {
    test('returns null honestly when coordinates and cache are missing',
        () async {
      final forecast =
          await WeatherForecastService.instance.getTomorrowForecast();
      expect(forecast, isNull);
    });

    test('parses valid Open-Meteo daily JSON for tomorrow', () {
      const tomorrowIso = '2026-12-21';
      const body = '''
      {
        "daily": {
          "time": ["2026-12-20", "2026-12-21"],
          "weather_code": [3, 61],
          "temperature_2m_max": [29.0, 26.5],
          "temperature_2m_min": [22.0, 19.8],
          "precipitation_probability_max": [15, 75]
        }
      }
      ''';

      final parsed =
          WeatherForecastService.instance.parseOpenMeteoTomorrowResponse(
        body,
        tomorrowIso: tomorrowIso,
        placeName: 'Quận 1, TP.HCM',
      );

      expect(parsed, isNotNull);
      expect(parsed!.dateIso, tomorrowIso);
      expect(parsed.formattedDateDdMm, '21/12');
      expect(parsed.tempMinC, closeTo(19.8, 0.001));
      expect(parsed.tempMaxC, closeTo(26.5, 0.001));
      expect(parsed.weatherCode, 61);
      expect(parsed.precipProbability, 75);
      expect(parsed.placeName, 'Quận 1, TP.HCM');
    });

    test('describeWmoCodeVi, emojiForWmoCode, and buildZaloTipVi', () {
      expect(WeatherForecastService.describeWmoCodeVi(0), 'Trời quang nắng đẹp');
      expect(WeatherForecastService.emojiForWmoCode(0), '☀️');

      expect(WeatherForecastService.describeWmoCodeVi(95), 'Có giông');
      expect(WeatherForecastService.emojiForWmoCode(95), '⛈️');

      const rainy = TomorrowWeatherForecast(
        dateIso: '2026-12-21',
        tempMinC: 21,
        tempMaxC: 27,
        weatherCode: 61,
        precipProbability: 80,
      );
      expect(rainy.zaloTipVi, contains('80%'));
      expect(rainy.zaloTipVi.toLowerCase(), contains('ô'));

      const cold = TomorrowWeatherForecast(
        dateIso: '2026-12-21',
        tempMinC: 14,
        tempMaxC: 21,
        weatherCode: 2,
        precipProbability: 10,
      );
      expect(cold.zaloTipVi, contains('14°C'));
    });
  });
}
