import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/config/app_links.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_seasonal_icon_banner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;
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

  group('iOS AppIcon & seasonal alternate icon bundle integrity', () {
    const iconSets = <String, ({int r, int g, int b})>{
      'AppIcon': (r: 254, g: 254, b: 254),
      'AppIconTet': (r: 255, g: 240, b: 219),
      'AppIconMidAutumn': (r: 255, g: 241, b: 205),
      'AppIconVietnam': (r: 255, g: 245, b: 232),
      'AppIconChristmas': (r: 235, g: 247, b: 239),
    };

    test('Assets.xcassets root and all 5 AppIcon sets are valid opaque RGB PNGs with Android-matched safe-zone padding',
        () {
      final rootManifest = File('ios/Runner/Assets.xcassets/Contents.json');
      expect(rootManifest.existsSync(), isTrue);
      final rootJson =
          jsonDecode(rootManifest.readAsStringSync()) as Map<String, dynamic>;
      expect((rootJson['info'] as Map<String, dynamic>)['version'], 1);

      for (final entry in iconSets.entries) {
        final setName = entry.key;
        final bg = entry.value;
        final setDir = 'ios/Runner/Assets.xcassets/$setName.appiconset';
        final contentsFile = File('$setDir/Contents.json');
        expect(
          contentsFile.existsSync(),
          isTrue,
          reason: 'Missing Contents.json for $setName',
        );
        final contents =
            jsonDecode(contentsFile.readAsStringSync()) as Map<String, dynamic>;
        final images = (contents['images'] as List).cast<Map<String, dynamic>>();
        expect(
          images.length,
          19,
          reason: '$setName should declare all 19 explicit iOS slots',
        );

        final checkedFiles = <String>{};
        String? master1024Path;
        for (final slot in images) {
          final filename = slot['filename'] as String;
          final sizeStr = (slot['size'] as String).split('x').first;
          final scaleStr = (slot['scale'] as String).replaceAll('x', '');
          final expectedPx = (double.parse(sizeStr) * int.parse(scaleStr)).round();
          final pngPath = '$setDir/$filename';
          if (expectedPx == 1024) master1024Path = pngPath;
          if (!checkedFiles.add(pngPath)) continue;

          final pngFile = File(pngPath);
          expect(pngFile.existsSync(), isTrue, reason: 'Missing $pngPath');
          final bytes = pngFile.readAsBytesSync();
          // PNG signature + IHDR width/height/bitDepth/colorType
          expect(bytes.length, greaterThan(33));
          expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
          final bd = ByteData.sublistView(Uint8List.fromList(bytes));
          final width = bd.getUint32(16, Endian.big);
          final height = bd.getUint32(20, Endian.big);
          final bitDepth = bytes[24];
          final colorType = bytes[25];
          expect(width, expectedPx, reason: 'Width mismatch for $pngPath');
          expect(height, expectedPx, reason: 'Height mismatch for $pngPath');
          expect(bitDepth, 8, reason: 'Expected 8-bit depth for $pngPath');
          // Color type 2 = Truecolor RGB without alpha (required by App Store ITMS-90717)
          expect(
            colorType,
            2,
            reason: 'Alpha channel detected (colorType=$colorType) in $pngPath',
          );
        }

        expect(master1024Path, isNotNull);
        final decoded = img.decodePng(File(master1024Path!).readAsBytesSync());
        expect(decoded, isNotNull);
        expect(decoded!.width, 1024);
        expect(decoded.height, 1024);
        final corner = decoded.getPixel(0, 0);
        expect(corner.r.toInt(), bg.r, reason: '$setName corner R mismatch');
        expect(corner.g.toInt(), bg.g, reason: '$setName corner G mismatch');
        expect(corner.b.toInt(), bg.b, reason: '$setName corner B mismatch');

        var x0 = 1024;
        var y0 = 1024;
        var x1 = -1;
        var y1 = -1;
        for (var y = 0; y < 1024; y += 2) {
          for (var x = 0; x < 1024; x += 2) {
            final p = decoded.getPixel(x, y);
            final diff = (p.r.toInt() - bg.r).abs() +
                (p.g.toInt() - bg.g).abs() +
                (p.b.toInt() - bg.b).abs();
            if (diff > 25) {
              if (x < x0) x0 = x;
              if (x > x1) x1 = x;
              if (y < y0) y0 = y;
              if (y > y1) y1 = y;
            }
          }
        }
        final widthRatio = (x1 - x0) / 1024.0;
        final heightRatio = (y1 - y0) / 1024.0;
        expect(
          widthRatio,
          inInclusiveRange(0.68, 0.76),
          reason:
              '$setName widthRatio=$widthRatio should match Android ~0.72-0.73 safe zone',
        );
        expect(
          heightRatio,
          inInclusiveRange(0.62, 0.70),
          reason:
              '$setName heightRatio=$heightRatio should match Android ~0.66-0.67 safe zone',
        );
      }
    });

    test('project.pbxproj declares alternate icon names & Info.plist has no conflicting manual CFBundleIcons',
        () {
      final pbxproj =
          File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(
        RegExp(r'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;')
            .allMatches(pbxproj)
            .length,
        3,
      );
      expect(
        RegExp(r'ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES;')
            .allMatches(pbxproj)
            .length,
        3,
      );
      expect(
        RegExp(
          r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "AppIconTet AppIconMidAutumn AppIconVietnam AppIconChristmas";',
        ).allMatches(pbxproj).length,
        3,
      );

      final infoPlist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(infoPlist, isNot(contains('CFBundleIcons')));
      expect(infoPlist, isNot(contains('CFBundleAlternateIcons')));
    });
  });

  group('iOS SeasonalIconService native channel sync', () {
    const channel = MethodChannel('com.fulook.fulook/seasonal_icon');
    late String nativeCurrentIcon;
    late List<String> setCalls;

    setUp(() {
      nativeCurrentIcon = 'default';
      setCalls = <String>[];
      SeasonalIconService.instance.debugForcePlatformIsIos = true;
      SeasonalIconService.instance.debugIosReadyDelay = Duration.zero;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getCurrentIcon') {
          return nativeCurrentIcon;
        }
        if (call.method == 'setSeasonalIcon') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final key = args['iconKey'] as String;
          setCalls.add(key);
          nativeCurrentIcon = key;
          return true;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('automatically applies seasonal icon on iOS launch and skips redundant calls when already active',
        () async {
      final svc = SeasonalIconService.instance;
      await svc.initializeAndSync(
        now: _vnDate(2026, 12, 24),
        remoteUrl: 'invalid://skip',
      );
      expect(setCalls, ['christmas']);
      expect(nativeCurrentIcon, 'christmas');
      expect(
        svc.latestAnnouncementNotifier.value?.icon,
        SeasonalIconId.christmas,
      );
      final firstId = svc.latestAnnouncementNotifier.value!.id;

      // Second sync on the same holiday should see getCurrentIcon == christmas and skip.
      await svc.initializeAndSync(
        now: _vnDate(2026, 12, 25),
        remoteUrl: 'invalid://skip',
      );
      expect(setCalls, ['christmas']);
      expect(svc.latestAnnouncementNotifier.value?.id, firstId);
    });

    test('reverts iOS Home Screen icon to default when user disables seasonal auto toggle',
        () async {
      nativeCurrentIcon = 'tet';
      final svc = SeasonalIconService.instance;
      await svc.setUserAutoEnabled(false);
      expect(setCalls, ['default']);
      expect(nativeCurrentIcon, 'default');
    });

    test('applies remote forced seasonal icon override on iOS even on regular dates',
        () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'version': 1,
            'enabled': true,
            'mode': 'manual',
            'forcedIcon': 'tet',
            'applyInAppLogo': true,
          }))
          ..close();
      });

      final svc = SeasonalIconService.instance;
      await svc.initializeAndSync(
        forceRemote: true,
        now: _vnDate(2026, 6, 15),
        remoteUrl: 'http://127.0.0.1:${server.port}/seasonal-icon',
      );
      expect(svc.activeIcon, SeasonalIconId.tet);
      expect(setCalls, ['tet']);
      expect(nativeCurrentIcon, 'tet');
    });

    test('superseding user toggle cancels stale delayed iOS launch sync',
        () async {
      final svc = SeasonalIconService.instance;
      svc.debugIosReadyDelay = const Duration(milliseconds: 120);

      final launchSync = svc.initializeAndSync(
        now: _vnDate(2026, 12, 24),
        remoteUrl: 'invalid://skip',
      );
      // Wait briefly while launch sync is still inside _waitForIosForegroundReady
      await Future<void>.delayed(const Duration(milliseconds: 30));
      nativeCurrentIcon = 'christmas';
      await svc.setUserAutoEnabled(false);
      await launchSync;

      expect(setCalls, ['default']);
      expect(nativeCurrentIcon, 'default');
    });

    testWidgets(
      'FulookSeasonalIconBannerHost renders celebratory card cleanly across compact/phone/Fold screens and auto-dismisses',
      (tester) async {
        for (final size in const [
          Size(320, 568),
          Size(396, 858),
          Size(816, 616),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          SeasonalIconService.instance.debugResetForTest();

          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: buildFulookTheme(
                size.width < 360
                    ? FulookThemeMode.dark
                    : FulookThemeMode.soft,
              ),
              builder: (context, child) => FulookSeasonalIconBannerHost(
                displayDuration: const Duration(milliseconds: 600),
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(body: Center(child: Text('HOME'))),
            ),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('fulook_seasonal_icon_banner')),
            findsNothing,
          );

          SeasonalIconService.instance.debugEmitAnnouncement(
            SeasonalIconId.tet,
            occasionName: 'Tết Nguyên Đán',
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));

          expect(
            find.byKey(const ValueKey('fulook_seasonal_icon_banner')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('fulook_seasonal_banner_icon')),
            findsOneWidget,
          );
          expect(find.textContaining('Chúc Mừng Năm Mới'), findsOneWidget);

          // Auto-dismisses cleanly after displayDuration + fade out
          await tester.pump(const Duration(milliseconds: 700));
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.byKey(const ValueKey('fulook_seasonal_icon_banner')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
