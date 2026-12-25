import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/config/app_links.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime _vnDate(int y, int m, int d) =>
    DateTime.utc(y, m, d, 5, 0); // 12:00 UTC+7

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SeasonalIconService.instance.debugResetForTest();
  });

  tearDown(() {
    SeasonalIconService.instance.debugResetForTest();
  });

  group('VietnamLunarCalendar astronomical accuracy (UTC+7)', () {
    test('matches known real-world Tet, Mid-Autumn & Hung Kings dates 2025-2028',
        () {
      // Tet Nguyen Dan (1/1 Lunar)
      expect(
        VietnamLunarCalendar.solarToLunar(29, 1, 2025),
        const VietnamLunarDate(day: 1, month: 1, year: 2025),
      );
      expect(
        VietnamLunarCalendar.solarToLunar(17, 2, 2026),
        const VietnamLunarDate(day: 1, month: 1, year: 2026),
      );
      expect(
        VietnamLunarCalendar.solarToLunar(6, 2, 2027),
        const VietnamLunarDate(day: 1, month: 1, year: 2027),
      );
      expect(
        VietnamLunarCalendar.solarToLunar(26, 1, 2028),
        const VietnamLunarDate(day: 1, month: 1, year: 2028),
      );

      // Mid-Autumn (15/8 Lunar)
      expect(
        VietnamLunarCalendar.solarToLunar(6, 10, 2025),
        const VietnamLunarDate(day: 15, month: 8, year: 2025),
      );
      expect(
        VietnamLunarCalendar.solarToLunar(25, 9, 2026),
        const VietnamLunarDate(day: 15, month: 8, year: 2026),
      );
      expect(
        VietnamLunarCalendar.solarToLunar(15, 9, 2027),
        const VietnamLunarDate(day: 15, month: 8, year: 2027),
      );

      // Hung Kings Commemoration (10/3 Lunar 2026 = April 26, 2026)
      expect(
        VietnamLunarCalendar.solarToLunar(26, 4, 2026),
        const VietnamLunarDate(day: 10, month: 3, year: 2026),
      );
    });
  });

  group('SeasonalIconConfig Vietnam holiday rules & overrides', () {
    const cfg = SeasonalIconConfig();

    test('switches to Tet icon from 20 Chap through 10 Gieng (Lunar)', () {
      // 2026 Tet is 2026-02-17 (1/1 Lunar); 2025-12 Lunar has 29 days:
      // 2026-02-06 = 19/12 AL (default), 2026-02-07 = 20/12 AL (tet),
      // 2026-02-26 = 10/1 AL (tet), 2026-02-27 = 11/1 AL (default).
      expect(
        cfg.resolveForDate(_vnDate(2026, 2, 6)).icon,
        SeasonalIconId.defaultIcon,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 2, 7)).icon,
        SeasonalIconId.tet,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 2, 17)).icon,
        SeasonalIconId.tet,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 2, 26)).icon,
        SeasonalIconId.tet,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 2, 27)).icon,
        SeasonalIconId.defaultIcon,
      );
    });

    test('switches to Mid-Autumn icon from 1/8 through 16/8 (Lunar)', () {
      // 2026: 15/8 AL = 2026-09-25 -> 1/8 AL = 2026-09-11, 16/8 AL = 2026-09-26
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 10)).icon,
        SeasonalIconId.defaultIcon,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 11)).icon,
        SeasonalIconId.midAutumn,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 25)).icon,
        SeasonalIconId.midAutumn,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 26)).icon,
        SeasonalIconId.midAutumn,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 27)).icon,
        SeasonalIconId.defaultIcon,
      );
    });

    test('switches to Christmas icon from Dec 15 through Dec 26 (Solar)', () {
      expect(
        cfg.resolveForDate(_vnDate(2026, 12, 14)).icon,
        SeasonalIconId.defaultIcon,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 12, 15)).icon,
        SeasonalIconId.christmas,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 12, 24)).icon,
        SeasonalIconId.christmas,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 12, 26)).icon,
        SeasonalIconId.christmas,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 12, 27)).icon,
        SeasonalIconId.defaultIcon,
      );
    });

    test('switches to Vietnam icon on 2/9, 30/4-1/5 & Hung Kings 10/3 AL', () {
      expect(
        cfg.resolveForDate(_vnDate(2026, 9, 2)).icon,
        SeasonalIconId.vietnam,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 4, 30)).icon,
        SeasonalIconId.vietnam,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 5, 1)).icon,
        SeasonalIconId.vietnam,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 4, 26)).icon,
        SeasonalIconId.vietnam,
      );
      expect(
        cfg.resolveForDate(_vnDate(2026, 6, 15)).icon,
        SeasonalIconId.defaultIcon,
      );
    });

    test('supports remote manual force override and master kill-switch', () {
      const manual = SeasonalIconConfig(
        enabled: true,
        mode: 'manual',
        forcedIcon: SeasonalIconId.tet,
      );
      expect(
        manual.resolveForDate(_vnDate(2026, 6, 15)).icon,
        SeasonalIconId.tet,
      );

      const disabled = SeasonalIconConfig(
        enabled: false,
        mode: 'manual',
        forcedIcon: SeasonalIconId.tet,
      );
      expect(
        disabled.resolveForDate(_vnDate(2026, 12, 25)).icon,
        SeasonalIconId.defaultIcon,
      );
    });

    test('all 5 seasonal Flutter icon assets exist on disk', () {
      for (final id in SeasonalIconId.values) {
        final f = File(id.assetPath);
        expect(f.existsSync(), isTrue, reason: 'Missing ${id.assetPath}');
        expect(f.lengthSync(), greaterThan(10000));
      }
    });

    test('user local Settings toggle overrides seasonal icon cleanly',
        () async {
      final svc = SeasonalIconService.instance;
      await svc.initializeAndSync(
        now: _vnDate(2026, 12, 24),
        remoteUrl: 'invalid://skip',
      );
      expect(svc.activeIcon, SeasonalIconId.christmas);
      expect(svc.activeInAppAssetPath, SeasonalIconId.christmas.assetPath);

      await svc.setUserAutoEnabled(false);
      expect(svc.activeIcon, SeasonalIconId.defaultIcon);
      expect(svc.activeInAppAssetPath, SeasonalIconId.defaultIcon.assetPath);
    });

    test('official Fulook URLs point exclusively to fulook.phd.ap.vn and phd.ap.vn',
        () {
      expect(AppLinks.website, 'https://fulook.phd.ap.vn/');
      expect(AppLinks.supportFaq, 'https://fulook.phd.ap.vn/#ho-tro');
      expect(AppLinks.privacyPolicy, 'https://fulook.phd.ap.vn/privacy-policy');
      expect(AppLinks.termsOfUse, 'https://fulook.phd.ap.vn/terms');
      expect(
        AppLinks.seasonalIconApi,
        'https://fulook.phd.ap.vn/api/fulook/seasonal-icon',
      );
      expect(AppLinks.developerWebsite, 'https://phd.ap.vn/');
      expect(LocationService.privacyPolicyUrl, AppLinks.privacyPolicy);
      expect(LocationService.termsOfUseUrl, AppLinks.termsOfUse);
      expect(
        SeasonalIconService.defaultRemoteConfigUrl,
        AppLinks.seasonalIconApi,
      );

      for (final url in const [
        AppLinks.website,
        AppLinks.supportFaq,
        AppLinks.privacyPolicy,
        AppLinks.termsOfUse,
        AppLinks.seasonalIconApi,
        AppLinks.developerWebsite,
      ]) {
        expect(url, startsWith('https://'));
        expect(url, isNot(contains('phd-ga8r.vercel.app')));
        expect(url, isNot(contains('phddeveloper.vn')));
        expect(url, isNot(contains('localhost:3000')));
        expect(url, isNot(contains('/studio')));
      }
    });
  });
}
