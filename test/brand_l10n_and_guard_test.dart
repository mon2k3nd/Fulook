import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/screen_guard_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Fulook brand naming & 7-language Android/iOS localization config', () {
    test('Android strings.xml & AndroidManifest.xml enforce non-translatable Fulook', () {
      final stringsEn = File('android/app/src/main/res/values/strings.xml').readAsStringSync();
      final stringsVi = File('android/app/src/main/res/values-vi/strings.xml').readAsStringSync();
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

      expect(
        stringsEn,
        contains('<string name="app_name" translatable="false">Fulook</string>'),
      );
      expect(stringsVi.contains('name="app_name"'), isFalse);

      final labelMatches = RegExp(r'android:label="@string/app_name"').allMatches(manifest).length;
      // <application> + 5 seasonal <activity-alias> entries
      expect(labelMatches, greaterThanOrEqualTo(6));
      expect(manifest.contains('android:label="Fulook:'), isFalse);
    });

    test('iOS Info.plist, 7 .lproj InfoPlist.strings & project.pbxproj are complete and keep Fulook DisplayName', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        plist,
        matches(RegExp(r'<key>CFBundleDisplayName</key>\s*<string>Fulook</string>')),
      );
      expect(
        plist,
        matches(RegExp(r'<key>CFBundleName</key>\s*<string>Fulook</string>')),
      );
      expect(plist.contains('<string>fulook</string>'), isFalse);
      expect(plist.contains('<key>CFBundleLocalizations</key>'), isTrue);

      const expectedLangs = ['en', 'vi', 'zh-Hans', 'ja', 'ko', 'fr', 'es'];
      const requiredKeys = [
        'NSCameraUsageDescription',
        'NSMicrophoneUsageDescription',
        'NSLocationWhenInUseUsageDescription',
        'NSPhotoLibraryUsageDescription',
        'NSPhotoLibraryAddUsageDescription',
        'NSMotionUsageDescription',
        'SHORTCUT_PHOTO_TITLE',
        'SHORTCUT_VIDEO_TITLE',
        'SHORTCUT_SCAN_TITLE',
      ];
      final pbx = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();

      for (final lang in expectedLangs) {
        expect(plist, contains('<string>$lang</string>'));
        final f = File('ios/Runner/$lang.lproj/InfoPlist.strings');
        expect(f.existsSync(), isTrue, reason: 'Missing $lang.lproj/InfoPlist.strings');
        final content = f.readAsStringSync();
        expect(
          content.contains('CFBundleDisplayName'),
          isFalse,
          reason: '$lang.lproj/InfoPlist.strings must not override CFBundleDisplayName',
        );
        for (final key in requiredKeys) {
          expect(content, contains('"$key" = "'), reason: 'Missing $key in $lang');
        }
        expect(pbx, contains('$lang.lproj/InfoPlist.strings'));
      }

      // Check pbxproj delimiter balance
      expect('{'.allMatches(pbx).length, '}'.allMatches(pbx).length);
      expect('('.allMatches(pbx).length, ')'.allMatches(pbx).length);
    });

    test('All 6 docs/store-listing documents exist with official store names', () {
      const expectedFiles = [
        'docs/store-listing/BRAND_GUIDELINES.md',
        'docs/store-listing/GOOGLE_PLAY_SETUP_VI.md',
        'docs/store-listing/APP_STORE_SETUP_VI.md',
        'docs/store-listing/STORE_METADATA_VI.md',
        'docs/store-listing/STORE_METADATA_EN.md',
        'docs/store-listing/RELEASE_CHECKLIST.md',
      ];
      for (final path in expectedFiles) {
        final f = File(path);
        expect(f.existsSync(), isTrue, reason: 'Missing $path');
        expect(f.readAsStringSync().trim(), isNotEmpty);
      }
      final viMeta = File('docs/store-listing/STORE_METADATA_VI.md').readAsStringSync();
      final enMeta = File('docs/store-listing/STORE_METADATA_EN.md').readAsStringSync();
      expect(viMeta, contains('Fulook: Chụp ảnh GPS'));
      expect(enMeta, contains('Fulook: GPS Camera'));
    });

    test('AppStrings resolves all 7 languages including zh-Hans and new UI strings', () {
      AppStrings.updateFromLanguage(
        AppLanguage.system,
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      );
      expect(AppStrings.resolvedLangCode, 'zh');
      expect(AppStrings.t('Chi tiết', 'Details'), '详情');

      AppStrings.updateFromLanguage(AppLanguage.ja);
      expect(AppStrings.t('Kiểm tra tính toàn vẹn', 'Integrity Verification'), '整合性チェック');

      AppStrings.updateFromLanguage(AppLanguage.vi);
    });

    test('iOS AppDelegate & DefaultCamera enforce iOS 17/18 safe screen guard, virtual zoom & SwiftPM safety', () {
      final appDelegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      final defaultCamera = File(
        'packages/camera_avfoundation/darwin/camera_avfoundation/Sources/camera_avfoundation/DefaultCamera.swift',
      ).readAsStringSync();

      // iOS screen guard must strictly use official UIKit APIs (NEVER reparent UIWindow.layer into UITextField)
      expect(appDelegate, contains('isLocalScreenSecureEnabled'));
      expect(appDelegate, contains('capturedDidChangeNotification'));
      expect(appDelegate, contains('screen.isCaptured'));
      expect(appDelegate.contains('addSublayer(window.layer)'), isFalse);
      expect(appDelegate.contains('field.layer.sublayers'), isFalse);
      expect(appDelegate, contains('alert.preferredStyle == .alert'));

      // iOS hardware CoreMotion orientation channel (works even when iOS Portrait Lock is ON)
      expect(appDelegate, contains('com.fulook.fulook/orientation'));
      expect(appDelegate, contains('FulookMotionHub'));
      expect(appDelegate, contains('FulookOrientationStreamHandler'));
      expect(appDelegate, contains('updatePhysicalQuarterTurns'));

      // iOS native reverse geocoder extracts house numbers from subThoroughfare, postalAddress.street & name
      expect(appDelegate, contains('import Contacts'));
      expect(appDelegate, contains('buildBestPlacemarkPayload'));
      expect(appDelegate, contains('postalAddress?.street'));
      expect(appDelegate, contains('extractLeadingHouseNumber'));

      // CameraScreen subscribes orientation on both Android & iOS, rotates spirit level, and unlocks ScanReviewScreen
      final cameraScreen = File('lib/screens/camera_screen.dart').readAsStringSync();
      expect(
        cameraScreen,
        matches(RegExp(r'if \(_isMobile\)\s*\{\s*try\s*\{\s*_subs\.add\(_orientationCh\.receiveBroadcastStream')),
      );
      expect(cameraScreen, contains('rotateImageBytesQuarterTurns'));
      expect(cameraScreen, contains('_buildHorizonSpiritLevel(colors, geo, iconTurns)'));

      // DefaultCamera SwiftPM safety & atomic photo config guards
      expect(defaultCamera, contains('ProcessInfo.processInfo.systemUptime'));
      expect(defaultCamera.contains('CACurrentMediaTime()'), isFalse);
      expect(defaultCamera, contains('photoOut.isResponsiveCaptureEnabled && photoOut.isFastCapturePrioritizationSupported'));
      expect(defaultCamera, contains('minExp.isNumeric && maxExp.isNumeric'));
    });

    test('LocationService merges missing Vietnamese house number cleanly from OSM/Photon onto native address', () {
      final merged = LocationService.mergeHouseNumberIntoNativeAddress(
        nativeFormatted: 'Phố Vĩnh Phúc, Phường Ngọc Hà, Hà Nội',
        nativeRoad: 'Phố Vĩnh Phúc',
        osmHouseNumber: '42A',
        osmRoad: 'Đường Vĩnh Phúc',
        osmDistanceMeters: 14.0,
      );
      expect(merged, isNotNull);
      expect(merged!.formatted, '42A Phố Vĩnh Phúc, Phường Ngọc Hà, Hà Nội');
      expect(merged.houseNumber, '42A');

      // Already has house number -> do not duplicate
      final alreadyNumbered = LocationService.mergeHouseNumberIntoNativeAddress(
        nativeFormatted: '18 Phố Vĩnh Phúc, Phường Ngọc Hà, Hà Nội',
        nativeHouseNumber: '18',
        nativeRoad: 'Phố Vĩnh Phúc',
        osmHouseNumber: '42A',
        osmRoad: 'Phố Vĩnh Phúc',
        osmDistanceMeters: 10.0,
      );
      expect(alreadyNumbered, isNull);

      // Unrelated distant street (> 25m and different road) -> reject merge
      final unrelatedFar = LocationService.mergeHouseNumberIntoNativeAddress(
        nativeFormatted: 'Phố Vĩnh Phúc, Phường Ngọc Hà, Hà Nội',
        nativeRoad: 'Phố Vĩnh Phúc',
        osmHouseNumber: '99',
        osmRoad: 'Đường Hoàng Hoa Thám',
        osmDistanceMeters: 42.0,
      );
      expect(unrelatedFar, isNull);
    });
  });

  group('ScreenGuardService Free vs Pro screenshot protection & FulookApp title', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await SharedPreferences.getInstance();
      ScreenGuardService.instance.resetForTesting();
      await ProService.instance.setProStatus(false);
    });

    tearDown(() async {
      ScreenGuardService.instance.resetForTesting();
      await ProService.instance.setProStatus(false);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/camera_lens'),
        null,
      );
    });

    test('blocks screenshots for Free users and unlocks live when Pro is activated', () async {
      final calls = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/camera_lens'),
        (call) async {
          if (call.method == 'setGlobalScreenGuard') {
            calls.add((call.arguments as Map)['secure'] == true);
          }
          return null;
        },
      );

      ScreenGuardService.instance.debugForceSupportedPlatform = true;
      ScreenGuardService.instance.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ScreenGuardService.instance.shouldProtectScreen, isTrue);
      expect(calls, [true]);

      await ProService.instance.setProStatus(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ScreenGuardService.instance.shouldProtectScreen, isFalse);
      expect(calls, [true, false]);

      await ProService.instance.setProStatus(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(calls, [true, false, true]);
    });

    testWidgets('FulookApp sets MaterialApp.title to Fulook and registers Cupertino localizations', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.fulook.fulook/integrity'),
        (call) async => null,
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.fulook.fulook/integrity'),
          null,
        );
      });
      SettingsController.instance.debugResetForTest();
      await SettingsController.instance.resetToDefaults();
      await tester.pumpWidget(const FulookApp());
      await tester.pump(const Duration(milliseconds: 100));

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.title, 'Fulook');
      expect(
        app.localizationsDelegates,
        contains(GlobalCupertinoLocalizations.delegate),
      );
      expect(
        app.supportedLocales,
        contains(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans')),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    test('iOS AppDelegate never reparents UIWindow.layer into UITextField (prevents iOS 17/18/26 black screen)', () {
      final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(swift, isNot(contains('addSublayer(window.layer)')));
      expect(swift, isNot(contains('window.layer.superlayer')));
      expect(swift, contains('capturedDidChangeNotification'));
      expect(swift, contains('screen.isCaptured'));
    });
  });
}
