import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/report_modal.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpAndCheckNoOverflow(
  WidgetTester tester,
  Widget child, {
  FulookThemeMode themeMode = FulookThemeMode.soft,
}) async {
  final errors = <FlutterErrorDetails>[];
  final prevHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details);
  };

  try {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildFulookTheme(themeMode),
        home: child,
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
  } finally {
    FlutterError.onError = prevHandler;
  }

  expect(
    errors,
    isEmpty,
    reason: errors.map((e) => e.exceptionAsString()).join('\n'),
  );
}

Position _hanoiPosition() {
  return Position(
    latitude: 21.0361,
    longitude: 105.7908,
    timestamp: DateTime(2026, 12, 3, 21, 0, 0),
    accuracy: 7.0,
    altitude: -15.0,
    altitudeAccuracy: 10.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: 0.0,
    speedAccuracy: 0.0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    SettingsController.instance.debugResetForTest();
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() {
    LocationService.instance.debugSetCompassHeading(null);
    LocationService.instance.debugResetSavedPlacesForTest();
    StorageService.instance.clearMemoryCacheForTest();
    for (final ch in [
      'com.fulook.fulook/compass',
      'com.fulook.fulook/gnss',
      'com.fulook.fulook/level',
      'com.fulook.fulook/env',
      'com.fulook.fulook/environment',
      'com.fulook.fulook/orientation',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), null);
    }
  });

  group('FulookWatermarkWidget 5-Style & Theme Regression Tests', () {
    testWidgets('renders all 5 watermark styles cleanly without overflow',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      final pos = _hanoiPosition();

      for (int style = 0; style <= 4; style++) {
        final settings = SettingsModel(
          watermarkStyle: style,
          showHash: true,
          showProject: true,
          showInspector: true,
          inspectorName: 'KS. An',
          showCustomNote: true,
          customNote: 'Kiểm tra style $style',
          stampBgOpacity: style == 4 ? 0.35 : 0.0,
        );

        await _pumpAndCheckNoOverflow(
          tester,
          Scaffold(
            body: Center(
              child: FulookWatermarkWidget(
                settings: settings,
                timestamp: DateTime(2026, 12, 3, 21, 30, 5),
                position: pos,
                address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
                compassHeading: 135.0,
                shortHash: 'SHA256:BA7816BF...15AD',
              ),
            ),
          ),
        );
      }

      // Master toggle showWatermark == false renders zero-size widget
      await _pumpAndCheckNoOverflow(
        tester,
        Scaffold(
          body: Center(
            child: FulookWatermarkWidget(
              settings: const SettingsModel(showWatermark: false),
              timestamp: DateTime(2026, 12, 3, 21, 30, 5),
              position: pos,
              address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FulookWatermarkWidget)), Size.zero);
    });
  });

  group('Multi-Theme & Multi-Viewport Zero-Overflow Smoke Tests', () {
    const viewports = <String, Size>{
      'narrow_portrait_320x568': Size(320, 568),
      'phone_portrait_396x858': Size(396, 858),
      'phone_landscape_858x396': Size(858, 396),
    };

    for (final themeMode in FulookThemeMode.values) {
      for (final vp in viewports.entries) {
        testWidgets(
          'StampStudioScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const StampStudioScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Studio Chỉnh sửa Ghim'), findsOneWidget);
          },
        );

        testWidgets(
          'OfflineHubScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const OfflineHubScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Trung tâm Offline & Vệ tinh GNSS'), findsOneWidget);
            expect(find.text('Sai số'), findsOneWidget);
            expect(find.text('Cao độ MSL'), findsOneWidget);
            expect(find.text('Làm mới định vị'), findsOneWidget);
            expect(find.textContaining('Hỗ trợ tra cứu 63 tỉnh thành'), findsNothing);
            expect(find.textContaining('100% Cục bộ'), findsNothing);
            expect(find.textContaining('Offline Pro'), findsNothing);
          },
        );

        testWidgets(
          'SettingsScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const SettingsScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Cài đặt'), findsOneWidget);
            expect(find.text('Làm mới').evaluate().length, lessThanOrEqualTo(1));
            expect(find.textContaining('Offline Pro'), findsNothing);
          },
        );

        testWidgets(
          'GalleryScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const GalleryScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Thư viện & Dự án'), findsOneWidget);
          },
        );

        testWidgets(
          'OfflineReportModal zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp.value);
            final sampleMeta = MediaMetadata(
              timestamp: DateTime(2026, 12, 3, 21, 15, 0),
              latitude: 21.0361,
              longitude: 105.7908,
              address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
              sha256Hash:
                  'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
              customNote: 'Nghiệm thu cột C4',
              showCustomNote: true,
            );
            await _pumpAndCheckNoOverflow(
              tester,
              OfflineReportModal(
                projectName: 'DA-01 • Trạm biến áp',
                inspectorName: 'KS. Minh',
                items: [
                  ReportEvidenceItem(
                    file: File('sample_missing_evidence.jpg'),
                    metadata: sampleMeta,
                  ),
                ],
              ),
              themeMode: themeMode,
            );
            expect(find.text('Báo cáo Hiện trường'), findsOneWidget);
            expect(find.text('Báo cáo Hiện trường Offline'), findsNothing);
            expect(find.textContaining('SHA-256'), findsNothing);
          },
        );
      }
    }
  });

  group('Interactive Screen Behavior Regression Tests', () {
    testWidgets('StampStudioScreen toggles master watermark, switches tabs, toggles DateTime/Address freely, and updates corner position',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const StampStudioScreen());

      // Master toggle for showWatermark
      expect(find.text('Hiển thị tem trên ảnh & video'), findsOneWidget);
      final masterSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Hiển thị tem trên ảnh & video'),
          matching: find.byType(Row),
        ).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(masterSwitch);
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.showWatermark, isFalse);
      await tester.tap(masterSwitch);
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.showWatermark, isTrue);

      await tester.tap(find.text('Dữ liệu'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Ngày & Giờ'), findsOneWidget);
      expect(find.text('Địa chỉ'), findsOneWidget);

      // Verify DateTime & Address are freely toggleable with zero lock barriers
      final dateTimeSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Ngày & Giờ'),
          matching: find.byType(Row),
        ).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(dateTimeSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.showDateTime, isFalse);

      final addressSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Địa chỉ'),
          matching: find.byType(Row),
        ).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(addressSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.showAddress, isFalse);

      // Re-enable Address and verify Tự động GPS <-> Tự nhập địa chỉ flow
      await tester.tap(addressSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.showAddress, isTrue);

      // Address is strictly automatic from GPS: no manual entry UI exists.
      expect(find.text('Tự nhập địa chỉ'), findsNothing);
      expect(
        find.byKey(const ValueKey('studio_auto_gps_address_notice')),
        findsOneWidget,
      );
      expect(SettingsController.instance.settings.useCustomAddress, isFalse);
      expect(SettingsController.instance.settings.customAddress, isEmpty);

      await tester.tap(find.text('Giao diện'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Tỉ lệ cả cụm tem'), findsOneWidget);
      final preset160 = find.text('160%');
      await tester.ensureVisible(preset160);
      await tester.pump();
      await tester.tap(preset160);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.fontScalePercent, 160.0);

      final topRight = find.text('Phải trên');
      await tester.ensureVisible(topRight);
      await tester.pump();
      await tester.tap(topRight);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        SettingsController.instance.settings.watermarkPosition,
        WatermarkPosition.topRight,
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    });

    testWidgets('SettingsScreen switches theme mode and cycles coordinate format',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      await tester.tap(find.text('Tối dịu'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.themeMode, FulookThemeMode.dark);

      final scrollable = find.byType(Scrollable).first;
      final coordRow = find.text('Định dạng tọa độ');
      await tester.scrollUntilVisible(coordRow, 200.0, scrollable: scrollable);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(coordRow);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        SettingsController.instance.settings.coordinateFormat,
        CoordinateFormat.dms,
      );

      // Volume key shutter & front camera mirror toggles
      final volRow = find.text('Chụp bằng nút Âm lượng');
      await tester.scrollUntilVisible(volRow, 200.0, scrollable: scrollable);
      await tester.pump(const Duration(milliseconds: 100));
      final volSwitch = find.descendant(
        of: find.ancestor(of: volRow, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(volSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.volumeKeyShutter, isFalse);

      final mirrorRow = find.text('Lật gương camera trước');
      await tester.scrollUntilVisible(mirrorRow, 200.0, scrollable: scrollable);
      await tester.pump(const Duration(milliseconds: 100));
      final mirrorSwitch = find.descendant(
        of: find.ancestor(of: mirrorRow, matching: find.byType(Row)).first,
        matching: find.byType(FulookIosSwitch),
      );
      await tester.tap(mirrorSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(SettingsController.instance.settings.mirrorFrontCamera, isFalse);

      // Video quality segmented selector (720p | 1080p | 4K)
      final q4k = find.text('4K');
      await tester.scrollUntilVisible(q4k, 200.0, scrollable: scrollable);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(q4k);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        SettingsController.instance.settings.videoQuality,
        VideoQualityPreset.uhd4k,
      );
      await tester.tap(find.text('720p'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        SettingsController.instance.settings.videoQuality,
        VideoQualityPreset.hd720,
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    });

    testWidgets('GalleryScreen switches between Ảnh and Bản đồ Offline and filters',
        (tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('fulook_empty_gal_'),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'getApplicationDocumentsDirectory') {
            return tempDir!.path;
          }
          return null;
        },
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        try {
          if (tempDir != null && tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });

      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());
      for (int i = 0;
          i < 20 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);

      expect(find.text('Thư viện & Dự án'), findsOneWidget);
      expect(find.text('Tất cả'), findsOneWidget);

      await tester.ensureVisible(find.text('Video'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Video'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có video nào'), findsOneWidget);

      await tester.tap(find.text('Bản đồ Offline'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có điểm GPS trên bản đồ'), findsOneWidget);
    });

    testWidgets('GalleryScreen instant search bar toggles and filters media live',
        (tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('fulook_search_ui_'),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'getApplicationDocumentsDirectory') {
            return tempDir!.path;
          }
          return null;
        },
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        try {
          if (tempDir != null && tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });

      await tester.runAsync(() async {
        final imgData = img.Image(width: 48, height: 36);
        img.fill(imgData, color: img.ColorRgba8(40, 140, 210, 255));
        final jpgBytes = Uint8List.fromList(img.encodeJpg(imgData));
        final rawFile = File('${tempDir!.path}/search_item.jpg');
        await rawFile.writeAsBytes(jpgBytes);
        await StorageService.instance.savePhoto(
          rawFile,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 4, 14, 0, 0),
            latitude: 21.0361,
            longitude: 105.7908,
            address: 'Cầu Giấy, Hà Nội',
            customNote: 'Cột điện số 18',
            showCustomNote: true,
            burnedIn: true,
          ),
        );
      });

      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());
      for (int i = 0;
          i < 20 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(GridView), findsOneWidget);

      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pump(const Duration(milliseconds: 200));

      final searchField = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.hintText == 'Tìm địa chỉ, ghi chú, dự án, ngày...',
      );
      expect(searchField, findsOneWidget);

      await tester.enterText(searchField, 'Cầu Giấy');
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Không tìm thấy kết quả phù hợp'), findsNothing);

      await tester.enterText(searchField, 'KhôngTồnTạiXYZ');
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Không tìm thấy kết quả phù hợp'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Không tìm thấy kết quả phù hợp'), findsNothing);
    });

    testWidgets('FulookWatermarkWidget handles tight 220px maxWidth with 115% scale, 12h+seconds, and all-off empty state',
        (tester) async {
      _setViewport(tester, const Size(320, 568));
      final pos = _hanoiPosition();

      for (int style = 0; style <= 4; style++) {
        final tightSettings = SettingsModel(
          watermarkStyle: style,
          use24HourFormat: false,
          showSeconds: true,
          showWeekday: true,
          fontScalePercent: 115.0,
          coordinateFormat: CoordinateFormat.utm,
          showHash: true,
          showProject: true,
          projectName: 'Dự án Trạm biến áp 2026',
          showInspector: true,
          inspectorName: 'KS. Nguyễn Văn An',
          showSensorData: true,
          showCustomNote: true,
          customNote: 'Ghi chú dài kiểm tra xuống dòng an toàn tại hiện trường',
          stampBgOpacity: 0.35,
        );

        await _pumpAndCheckNoOverflow(
          tester,
          Scaffold(
            body: Center(
              child: FulookWatermarkWidget(
                settings: tightSettings,
                timestamp: DateTime(2026, 12, 3, 21, 30, 5),
                position: pos,
                address: 'Phố Tràng Tiền, Quận Hoàn Kiếm, Hà Nội, Việt Nam',
                compassHeading: 135.0,
                shortHash: 'SHA256:BA7816BF...15AD',
                maxWidth: 220.0,
              ),
            ),
          ),
        );
      }

      // All content toggles disabled -> renders zero-size SizedBox.shrink()
      const allOff = SettingsModel(
        showAppName: false,
        showDateTime: false,
        showCoordinates: false,
        showAltitude: false,
        showAddress: false,
        showHeading: false,
        showAccuracy: false,
        showCustomNote: false,
        showHash: false,
        showProject: false,
        showInspector: false,
        showSensorData: false,
      );
      await _pumpAndCheckNoOverflow(
        tester,
        Scaffold(
          body: Center(
            child: FulookWatermarkWidget(
              settings: allOff,
              timestamp: DateTime(2026, 12, 3, 21, 30, 5),
              maxWidth: 220.0,
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FulookWatermarkWidget)), Size.zero);

      // Live preview when showAddress == true: shows pending GPS label if position == null,
      // and GPS coordinate address fallback if valid non-VN position has null street address.
      const kTech = SettingsModel(
        watermarkStyle: 2,
        showAddress: true,
        showCoordinates: false,
      );
      await _pumpAndCheckNoOverflow(
        tester,
        Scaffold(
          body: Center(
            child: FulookWatermarkWidget(
              settings: kTech,
              timestamp: DateTime(2026, 12, 5, 22, 45, 0),
              maxWidth: 260.0,
            ),
          ),
        ),
      );
      expect(find.text('Đang định vị GPS...'), findsOneWidget);

      final outsideVnPos = Position(
        longitude: -122.084,
        latitude: 37.422,
        timestamp: DateTime(2026, 12, 5, 22, 45, 0),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 0.0,
        headingAccuracy: 1.0,
        speed: 0.0,
        speedAccuracy: 0.0,
      );
      await _pumpAndCheckNoOverflow(
        tester,
        Scaffold(
          body: Center(
            child: FulookWatermarkWidget(
              settings: kTech,
              timestamp: DateTime(2026, 12, 5, 22, 45, 0),
              position: outsideVnPos,
              maxWidth: 260.0,
            ),
          ),
        ),
      );
      expect(
        find.text('Amphitheatre Pkwy, Mountain View, California'),
        findsOneWidget,
      );
      expect(find.textContaining('37.4220'), findsNothing);
      expect(
        FulookWatermarkFormatter.resolveDisplayAddress(
          settings: kTech,
          position: null,
          address: null,
          includePendingPlaceholder: false,
        ).text,
        isEmpty,
      );
    });

    testWidgets('GalleryScreen Offline Map handles co-located pins (span == 0) & long project filter without overflow',
        (tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('fulook_map_ui_'),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'getApplicationDocumentsDirectory') {
            return tempDir!.path;
          }
          return null;
        },
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        try {
          if (tempDir != null && tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });

      const longProject = 'DuAnNghiemThuTramBienAp2026LongName';
      await tester.runAsync(() => SettingsController.instance.updateSettings(
            projectName: longProject,
          ));

      await tester.runAsync(() async {
        final imgData = img.Image(width: 64, height: 48);
        img.fill(imgData, color: img.ColorRgba8(30, 120, 200, 255));
        final jpgBytes = Uint8List.fromList(img.encodeJpg(imgData));

        // Save 3 photos at the EXACT same coordinate (latSpan == 0, lngSpan == 0)
        for (int i = 0; i < 3; i++) {
          final rawFile = File('${tempDir!.path}/pin_$i.jpg');
          await rawFile.writeAsBytes(jpgBytes);
          await StorageService.instance.savePhoto(
            rawFile,
            metadata: MediaMetadata(
              timestamp: DateTime(2026, 12, 4, 10, i, 0),
              latitude: 21.0361,
              longitude: 105.7908,
              address: 'Hoàn Kiếm, Hà Nội',
              projectName: longProject,
              burnedIn: true,
            ),
          );
        }
      });

      for (final vp in [const Size(320, 568), const Size(858, 396)]) {
        _setViewport(tester, vp);
        await _pumpAndCheckNoOverflow(tester, GalleryScreen(key: UniqueKey()));
        for (int i = 0;
            i < 20 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.tap(find.text('Bản đồ Offline'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Chưa có điểm GPS trên bản đồ'), findsNothing);
      }

      // Switch back to Ảnh and verify long project filter (>18 chars) still matches all 3 photos
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, GalleryScreen(key: UniqueKey()));
      for (int i = 0;
          i < 20 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(GridView), findsOneWidget);
      final projectChip = find.textContaining('DuAnNghiemThuTra');
      expect(projectChip, findsOneWidget);
      await tester.tap(projectChip);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Chưa có ảnh thuộc dự án này'), findsNothing);
    });

    testWidgets('OfflineReportModal renders video-only breakdown cleanly without overflow',
        (tester) async {
      _setViewport(tester, const Size(320, 568));
      final sampleMeta = MediaMetadata(
        timestamp: DateTime(2026, 12, 4, 11, 0, 0),
        latitude: 21.0361,
        longitude: 105.7908,
        address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
        sha256Hash:
            'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
      );
      await _pumpAndCheckNoOverflow(
        tester,
        OfflineReportModal(
          projectName: 'DA-01 • Trạm biến áp',
          inspectorName: 'KS. Minh',
          items: [
            ReportEvidenceItem(
              file: File('sample_missing_clip.mp4'),
              metadata: sampleMeta,
              isVideo: true,
            ),
          ],
        ),
      );
      expect(find.textContaining('1 video'), findsWidgets);
      expect(find.textContaining('ảnh chứng cứ'), findsNothing);
    });

    testWidgets('StampStudioScreen survives simulated soft keyboard without overflow in portrait and landscape',
        (tester) async {
      for (final vp in [const Size(320, 568), const Size(858, 396)]) {
        _setViewport(tester, vp);
        await _pumpAndCheckNoOverflow(
          tester,
          MediaQuery(
            data: MediaQueryData(
              size: vp,
              viewInsets: const EdgeInsets.only(bottom: 240),
            ),
            child: const StampStudioScreen(),
          ),
        );
      }
    });
  });

  group('Responsive Phone & Tablet Layout Regression Tests', () {
    const responsiveViewports = <String, Size>{
      'tall_phone_412x915': Size(412, 915),
      'tablet_portrait_768x1024': Size(768, 1024),
      'tablet_landscape_1024x768': Size(1024, 768),
    };

    for (final vp in responsiveViewports.entries) {
      testWidgets(
        'GalleryScreen, SettingsScreen & StampStudioScreen render cleanly on ${vp.key}',
        (tester) async {
          _setViewport(tester, vp.value);

          await _pumpAndCheckNoOverflow(tester, const GalleryScreen());
          expect(find.text('Thư viện & Dự án'), findsOneWidget);

          await _pumpAndCheckNoOverflow(tester, const SettingsScreen());
          expect(find.text('Cài đặt'), findsOneWidget);

          await _pumpAndCheckNoOverflow(tester, const StampStudioScreen());
          expect(find.text('Studio Chỉnh sửa Ghim'), findsOneWidget);

          await _pumpAndCheckNoOverflow(tester, const OfflineHubScreen());
          expect(find.text('Trung tâm Offline & Vệ tinh GNSS'), findsOneWidget);
        },
      );
    }

    testWidgets(
      'GalleryScreen adapts grid columns cleanly across phone & tablet widths (3/4/5/6)',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('fulook_grid_cols_'),
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir!.path;
            }
            return null;
          },
        );
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          try {
            if (tempDir != null && tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });

        await tester.runAsync(() async {
          final imgData = img.Image(width: 40, height: 30);
          img.fill(imgData, color: img.ColorRgba8(60, 150, 220, 255));
          final jpgBytes = Uint8List.fromList(img.encodeJpg(imgData));
          final rawFile = File('${tempDir!.path}/grid_item.jpg');
          await rawFile.writeAsBytes(jpgBytes);
          await StorageService.instance.savePhoto(
            rawFile,
            metadata: MediaMetadata(
              timestamp: DateTime(2026, 12, 5, 10, 0, 0),
              latitude: 21.0361,
              longitude: 105.7908,
              address: 'Cầu Giấy, Hà Nội',
              burnedIn: true,
            ),
          );
        });

        const expectedCols = <(Size, int)>[
          (Size(412, 915), 3),
          (Size(768, 1024), 4),
          (Size(858, 396), 5),
          (Size(1024, 768), 6),
        ];

        for (final (vp, cols) in expectedCols) {
          _setViewport(tester, vp);
          await _pumpAndCheckNoOverflow(
            tester,
            GalleryScreen(key: UniqueKey()),
          );
          for (int i = 0;
              i < 20 &&
                  find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
              i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)));
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(find.byType(CircularProgressIndicator), findsNothing);
          final grid = tester.widget<GridView>(find.byType(GridView));
          final delegate = grid.gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
          expect(delegate.crossAxisCount, cols, reason: 'width=${vp.width}');
        }
      },
    );

    testWidgets(
      'CameraScreen renders unified bgChrome canvas without overflow across all 4 aspect ratios & viewports',
      (tester) async {
        const viewports = <Size>[
          Size(320, 568),
          Size(396, 858),
          Size(412, 915),
          Size(858, 396),
          Size(1024, 768),
        ];

        for (final vp in viewports) {
          _setViewport(tester, vp);
          for (final ratio in CameraAspectRatio.values) {
            await tester.runAsync(() => SettingsController.instance
                .updateSettings(aspectRatio: ratio));
            await _pumpAndCheckNoOverflow(
              tester,
              CameraScreen(key: UniqueKey()),
            );
            final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
            expect(scaffold.backgroundColor, const Color(0xFFFFFFFF));
          }
        }
      },
    );

    testWidgets(
      'FulookWatermarkWidget scales whole cluster proportionally across 60%, 100%, 180% without overflow',
      (tester) async {
        _setViewport(tester, const Size(1200, 900));
        final pos = _hanoiPosition();

        Future<Size> measureForScale(double pct, {double maxWidth = 1100.0}) async {
          await _pumpAndCheckNoOverflow(
            tester,
            Scaffold(
              body: Center(
                child: FulookWatermarkWidget(
                  settings: SettingsModel(
                    fontScalePercent: pct,
                    stampBgOpacity: 0.28,
                  ),
                  timestamp: DateTime(2026, 12, 5, 10, 15, 0),
                  position: pos,
                  address: 'Q. Cầu Giấy, Hà Nội',
                  maxWidth: maxWidth,
                ),
              ),
            ),
          );
          return tester.getSize(find.byType(FulookWatermarkWidget));
        }

        final size60 = await measureForScale(60.0);
        final size100 = await measureForScale(100.0);
        final size180 = await measureForScale(180.0);

        expect(size60.width, lessThan(size100.width));
        expect(size100.width, lessThan(size180.width));
        expect(size60.height, lessThan(size100.height));
        expect(size100.height, lessThan(size180.height));

        // Phone-width cap (396 * 0.88) at 180% wraps cleanly without overflow
        _setViewport(tester, const Size(396, 858));
        final size180Capped = await measureForScale(
          180.0,
          maxWidth: 396.0 * FulookWatermarkFormatter.maxWidthFraction,
        );
        expect(size180Capped.width,
            lessThanOrEqualTo(396.0 * FulookWatermarkFormatter.maxWidthFraction));
        expect(size180Capped.height, greaterThan(size100.height));
      },
    );

    testWidgets(
      'FulookWatermarkWidget ignores OS MediaQuery.textScaler so preview matches WatermarkService 1:1',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        final pos = _hanoiPosition();

        Future<Size> measureWithTextScaler(TextScaler scaler) async {
          await _pumpAndCheckNoOverflow(
            tester,
            MediaQuery(
              data: MediaQueryData(textScaler: scaler),
              child: Scaffold(
                body: Center(
                  child: FulookWatermarkWidget(
                    settings: const SettingsModel(
                      watermarkStyle: 0,
                      stampBgOpacity: 0.0,
                    ),
                    timestamp: DateTime(2026, 12, 8, 0, 7, 0),
                    position: pos,
                    address:
                        '40 P. Vĩnh Phúc, Ngọc Hà, Hà Nội, Việt Nam, Phố Vĩnh Phúc',
                    maxWidth: 396.0 * FulookWatermarkFormatter.maxWidthFraction,
                  ),
                ),
              ),
            ),
          );
          return tester.getSize(find.byType(FulookWatermarkWidget));
        }

        final baseSize = await measureWithTextScaler(TextScaler.noScaling);
        final smallSize =
            await measureWithTextScaler(const TextScaler.linear(0.75));
        final largeSize =
            await measureWithTextScaler(const TextScaler.linear(1.5));

        expect(smallSize, baseSize);
        expect(largeSize, baseSize);
      },
    );

    testWidgets(
      'CameraScreen Quick-Tools drawer renders Cỡ tem slider & presets (60%..180%) without overflow',
      (tester) async {
        for (final vp in const [
          Size(320, 568),
          Size(396, 858),
          Size(858, 396),
        ]) {
          _setViewport(tester, vp);
          await tester.runAsync(() => SettingsController.instance.resetToDefaults());
          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          final toolsBtn = find.byIcon(Icons.tune_rounded);
          expect(toolsBtn, findsOneWidget);
          await tester.tap(toolsBtn);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.text('Cỡ tem'), findsOneWidget);
          expect(find.text('75%'), findsOneWidget);
          expect(find.text('100%'), findsWidgets);
          expect(find.text('130%'), findsOneWidget);
          expect(find.text('160%'), findsOneWidget);

          final preset130 = find.text('130%');
          await tester.ensureVisible(preset130);
          await tester.pump();
          await tester.tap(preset130);
          await tester.pump(const Duration(milliseconds: 200));
          expect(SettingsController.instance.settings.fontScalePercent, 130.0);

          final plusBtn = find.byIcon(Icons.add_rounded);
          await tester.ensureVisible(plusBtn);
          await tester.pump();
          await tester.tap(plusBtn);
          await tester.pump(const Duration(milliseconds: 200));
          expect(SettingsController.instance.settings.fontScalePercent, 135.0);
        }
      },
    );

    testWidgets(
      'CameraScreen Quick-Tools drawer provides one-tap reset for custom logo, scales, note, place & full defaults',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          await SettingsController.instance.updateSettings(
            customLogoBase64:
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==',
            fontScalePercent: 140.0,
            logoSizePercent: 160.0,
            showProject: true,
            projectName: 'DA-01',
            showCustomNote: true,
            customNote: 'Ghi chú test',
            useCustomAddress: true,
            customAddress: 'Hà Nội',
          );
        });

        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );

        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pump(const Duration(milliseconds: 300));

        for (final key in const [
          ValueKey('quick_reset_font_scale'),
          ValueKey('quick_reset_logo_scale'),
          ValueKey('quick_reset_custom_logo'),
          ValueKey('quick_reset_note'),
          ValueKey('quick_reset_saved_place'),
        ]) {
          final finder = find.byKey(key);
          await tester.ensureVisible(finder);
          await tester.pump();
          await tester.tap(finder);
          await tester.pump(const Duration(milliseconds: 160));
        }

        final s = SettingsController.instance.settings;
        expect(s.fontScalePercent, 100.0);
        expect(s.logoSizePercent, 100.0);
        expect(s.customLogoBase64, '');
        expect(s.showProject, isFalse);
        expect(s.projectName, '');
        expect(s.showCustomNote, isFalse);
        expect(s.customNote, '');
        expect(s.useCustomAddress, isFalse);

        // Global reset with confirmation dialog
        await tester.runAsync(() => SettingsController.instance.updateSettings(
              showCoordinates: false,
            ));
        await tester.pump();
        final resetAllFinder = find.byKey(const ValueKey('quick_reset_all_btn'));
        await tester.ensureVisible(resetAllFinder);
        await tester.pump();
        await tester.tap(resetAllFinder);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const ValueKey('quick_reset_all_confirm')),
            findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('quick_reset_all_confirm')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(SettingsController.instance.settings.showCoordinates, isTrue);
      },
    );

    testWidgets(
      'StampStudioScreen Tab 3 cluster scale presets (60%..180%) render cleanly without overflow across viewports',
      (tester) async {
        for (final vp in const [
          Size(320, 568),
          Size(396, 858),
          Size(858, 396),
        ]) {
          _setViewport(tester, vp);
          await tester.runAsync(() => SettingsController.instance.resetToDefaults());
          await _pumpAndCheckNoOverflow(
            tester,
            StampStudioScreen(key: UniqueKey()),
          );

          await tester.tap(find.text('Giao diện'));
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.text('Tỉ lệ cả cụm tem'), findsOneWidget);
          for (final label in const ['75%', '100%', '130%', '160%']) {
            expect(find.text(label), findsOneWidget);
          }

          final slider = tester.widget<Slider>(find.byType(Slider).first);
          expect(slider.min, 60.0);
          expect(slider.max, 180.0);
          expect(slider.divisions, 24);

          final preset75 = find.text('75%');
          await tester.ensureVisible(preset75);
          await tester.pump();
          await tester.tap(preset75);
          await tester.pump(const Duration(milliseconds: 200));
          expect(SettingsController.instance.settings.fontScalePercent, 75.0);
        }
      },
    );

    testWidgets(
      'FullScreenPhotoViewer & EXIF drawer render cleanly across themes & viewports without hash badges',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('fulook_viewer_ui_'),
        );
        final files = <File>[];
        await tester.runAsync(() async {
          final imgData = img.Image(width: 64, height: 48);
          img.fill(imgData, color: img.ColorRgba8(50, 130, 210, 255));
          final jpgBytes = Uint8List.fromList(img.encodeJpg(imgData));
          for (int i = 0; i < 2; i++) {
            final f = File('${tempDir!.path}/viewer_$i.jpg');
            await f.writeAsBytes(jpgBytes);
            files.add(f);
          }
        });
        addTearDown(() async {
          try {
            if (tempDir != null && tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });

        final meta = MediaMetadata(
          timestamp: DateTime(2026, 12, 5, 9, 30, 0),
          latitude: 21.0361,
          longitude: 105.7908,
          altitude: 12.5,
          accuracy: 5.2,
          heading: 90.0,
          address: 'Hoàn Kiếm, Hà Nội, Việt Nam',
          projectName: 'DA-01',
          inspectorName: 'KS. Minh',
          sha256Hash:
              'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
          burnedIn: true,
        );
        final initialMetadata = <String, MediaMetadata?>{
          for (final f in files) f.path: meta,
        };

        const viewerViewports = <Size>[
          Size(320, 568),
          Size(396, 858),
          Size(858, 396),
        ];

        for (final themeMode in FulookThemeMode.values) {
          for (final vp in viewerViewports) {
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            _setViewport(tester, vp);
            await _pumpAndCheckNoOverflow(
              tester,
              FullScreenPhotoViewer(
                key: UniqueKey(),
                photos: files,
                initialIndex: 0,
                initialMetadata: initialMetadata,
              ),
              themeMode: themeMode,
            );

            expect(find.text('1 / 2'), findsOneWidget);
            expect(find.byTooltip('Thông số'), findsOneWidget);

            await tester.tap(find.byIcon(Icons.info_outline_rounded));
            await tester.pump(const Duration(milliseconds: 250));

            expect(find.text('Sao chép GPS'), findsOneWidget);
            expect(find.text('Hoàn Kiếm, Hà Nội, Việt Nam'), findsOneWidget);
            expect(find.textContaining('SHA-256 hợp lệ'), findsNothing);
            expect(find.textContaining('Tệp đã thay đổi'), findsNothing);
            expect(find.textContaining('Chưa có dấu SHA-256'), findsNothing);
            expect(find.textContaining('SHA256:'), findsNothing);
          }
        }
      },
    );

    testWidgets(
      'CameraScreen Quick-Tools drawer categorized sections, pruned clutter & field tools render cleanly across themes & 320x568/858x396',
      (tester) async {
        LocationService.instance.debugSetCompassHeading(135.0);
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              CameraScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            await tester.tap(find.byIcon(Icons.tune_rounded));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));

            for (final header in const [
              'CHỤP & KHUNG HÌNH',
              'TEM ẢNH & HIỆN TRƯỜNG',
            ]) {
              expect(find.text(header), findsOneWidget,
                  reason: '${themeMode.name} @ $vp missing section $header');
            }

            for (final pruned in const [
              '100% Cục bộ',
              'Âm thanh',
              'Gương selfie',
              'Đèn selfie',
              'Chất lượng Video',
            ]) {
              expect(find.text(pruned), findsNothing,
                  reason: '${themeMode.name} @ $vp should prune $pruned');
            }

            for (final label in const [
              'Hiện tem ảnh',
              'Hiện tọa độ',
              'Khóa nét & sáng',
              'Thước cân bằng',
              'Số thứ tự #001',
              'Ghi chú / Dự án',
              'Địa điểm hiển thị',
              'Tâm điểm',
              'Chạm để chụp',
              'Chụp 3×',
              'La bàn nổi',
              'Vị trí đặt tem',
              'Nền khung tem',
              'Cỡ tem',
              'Cỡ logo',
              'Ảnh logo & Giao diện tem',
              'Đo khoảng cách từ mốc 0m',
              'Vệ tinh GNSS & Thực địa',
              'Sửa mẫu tem',
            ]) {
              expect(find.text(label), findsOneWidget,
                  reason: '${themeMode.name} @ $vp missing $label');
            }

            Future<void> tapChip(String label) async {
              final finder = find.text(label);
              await tester.ensureVisible(finder);
              await tester.pump();
              await tester.tap(finder);
              await tester.pump(const Duration(milliseconds: 200));
            }

            await tapChip('Tâm điểm');
            expect(
              SettingsController.instance.settings.gridType,
              GridOverlayType.crosshair,
            );

            await tapChip('Chạm để chụp');
            expect(
              SettingsController.instance.settings.touchToCapture,
              isTrue,
            );

            await tapChip('Chụp 3×');
            expect(SettingsController.instance.settings.burstMode, isTrue);

            await tapChip('Khóa nét & sáng');
            expect(find.text('Khóa nét/sáng (AE/AF)'), findsWidgets);
            await tapChip('Khóa nét & sáng');
            expect(find.text('Khóa nét/sáng (AE/AF)'), findsNothing);

            await tapChip('Hiện tọa độ');
            expect(
              SettingsController.instance.settings.showCoordinates,
              isTrue,
            );

            await tapChip('La bàn nổi');
            expect(
              SettingsController.instance.settings.showCompassHud,
              isTrue,
            );
            expect(find.textContaining('135°'), findsWidgets);

            await tapChip('Hiện tem ảnh');
            expect(
              SettingsController.instance.settings.showWatermark,
              isFalse,
            );
          }
        }
      },
    );

    testWidgets(
      'StampStudioScreen Tối giản/Đầy đủ presets & Saved Places render cleanly across themes & 320x568/858x396',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              LocationService.instance.debugResetSavedPlacesForTest();
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
              await LocationService.instance.savePlace(
                name: 'Trạm A1',
                address: '12 Xuân Thủy, Cầu Giấy, Hà Nội',
                latitude: 21.0368,
                longitude: 105.7830,
              );
            });

            await _pumpAndCheckNoOverflow(
              tester,
              StampStudioScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            await tester.tap(find.text('Dữ liệu'));
            await tester.pump(const Duration(milliseconds: 250));

            expect(find.text('Tối giản'), findsOneWidget);
            expect(find.text('Đầy đủ'), findsOneWidget);

            // Switch to Đầy đủ preset
            await tester.ensureVisible(find.text('Đầy đủ'));
            await tester.pump();
            await tester.tap(find.text('Đầy đủ'));
            await tester.pump(const Duration(milliseconds: 200));
            var s = SettingsController.instance.settings;
            expect(s.showDateTime, isTrue);
            expect(s.showAddress, isTrue);
            expect(s.showCoordinates, isTrue);
            expect(s.showAltitude, isTrue);
            expect(s.showAccuracy, isTrue);
            expect(s.showHeading, isTrue);

            // Switch back to Tối giản preset
            await tester.ensureVisible(find.text('Tối giản'));
            await tester.pump();
            await tester.tap(find.text('Tối giản'));
            await tester.pump(const Duration(milliseconds: 200));
            s = SettingsController.instance.settings;
            expect(s.showDateTime, isTrue);
            expect(s.showAddress, isTrue);
            expect(s.showCoordinates, isFalse);
            expect(s.showAltitude, isFalse);
            expect(s.showAccuracy, isFalse);
            expect(s.showHeading, isFalse);

            // Saved Places section & pill tap-to-apply + delete
            final savedHeader = find.text('Địa điểm đã lưu');
            await tester.ensureVisible(savedHeader);
            await tester.pump();
            expect(savedHeader, findsOneWidget);
            expect(find.text('+ Ghim vị trí này'), findsOneWidget);

            final placePill = find.text('Trạm A1');
            await tester.ensureVisible(placePill);
            await tester.pump();
            expect(placePill, findsOneWidget);

            await tester.tap(placePill);
            await tester.pump(const Duration(milliseconds: 200));
            // Saved places only set the 0m reference anchor; the stamp address
            // always stays automatic GPS.
            expect(
              SettingsController.instance.settings.customAddress,
              isEmpty,
            );
            expect(
              SettingsController.instance.settings.useCustomAddress,
              isFalse,
            );
            expect(LocationService.instance.hasDistanceAnchor, isTrue);

            final deletePillIcon = find.byIcon(Icons.close_rounded).last;
            await tester.ensureVisible(deletePillIcon);
            await tester.pump(const Duration(milliseconds: 100));
            await tester.tap(deletePillIcon);
            await tester.pump(const Duration(milliseconds: 200));
            expect(LocationService.instance.savedPlaces, isEmpty);
          }
        }
      },
    );

    testWidgets(
      'SettingsScreen new offline/grid/camera toggles work across themes & 320x568/858x396 without overflow',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              SettingsScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            final scrollable = find.byType(Scrollable).first;

            Future<void> scrollAndToggleSwitch(String title) async {
              final titleFinder = find.text(title);
              await tester.scrollUntilVisible(
                titleFinder,
                180.0,
                scrollable: scrollable,
              );
              await tester.pump(const Duration(milliseconds: 100));
              expect(titleFinder, findsOneWidget);
              final sw = find.descendant(
                of: find.ancestor(of: titleFinder, matching: find.byType(Row)).first,
                matching: find.byType(FulookIosSwitch),
              );
              await tester.tap(sw);
              await tester.pump(const Duration(milliseconds: 150));
            }

            expect(
              find.text('Chế độ 100% Cục bộ (Không dùng mạng)'),
              findsNothing,
            );
            expect(SettingsController.instance.settings.offlineMode, isTrue);

            final gridTitle = find.text('Kiểu lưới');
            await tester.scrollUntilVisible(
              gridTitle,
              180.0,
              scrollable: scrollable,
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(gridTitle, findsOneWidget);
            await tester.tap(find.text('Tâm điểm'));
            await tester.pump(const Duration(milliseconds: 150));
            expect(
              SettingsController.instance.settings.gridType,
              GridOverlayType.crosshair,
            );

            await scrollAndToggleSwitch('Chạm màn hình chụp');
            expect(
              SettingsController.instance.settings.touchToCapture,
              isTrue,
            );

            await scrollAndToggleSwitch('Chụp nhanh 3 ảnh');
            expect(SettingsController.instance.settings.burstMode, isTrue);

            await scrollAndToggleSwitch('La bàn nổi trên màn hình');
            expect(
              SettingsController.instance.settings.showCompassHud,
              isTrue,
            );

            await scrollAndToggleSwitch('Nền tối cho la bàn');
            expect(
              SettingsController.instance.settings.compassHudBackground,
              isTrue,
            );
          }
        }
      },
    );

    testWidgets(
      'OfflineHubScreen ĐỊA ĐIỂM ĐÃ LƯU section renders, applies, and deletes across themes & 320x568/858x396',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              LocationService.instance.debugResetSavedPlacesForTest();
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
              await LocationService.instance.savePlace(
                name: 'Kho vật tư B2',
                address: '45 Bạch Đằng, Hải Châu, Đà Nẵng',
                latitude: 16.0604,
                longitude: 108.2165,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              OfflineHubScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            final scrollable = find.byType(Scrollable).first;
            final sectionHeader = find.text('ĐỊA ĐIỂM ĐÃ LƯU');
            await tester.scrollUntilVisible(
              sectionHeader,
              180.0,
              scrollable: scrollable,
            );
            await tester.pump(const Duration(milliseconds: 150));

            expect(sectionHeader, findsOneWidget);
            expect(find.text('+ Lưu vị trí hiện tại'), findsOneWidget);

            final placeRow = find.text('Kho vật tư B2');
            await tester.scrollUntilVisible(
              placeRow,
              150.0,
              scrollable: scrollable,
            );
            await tester.pump(const Duration(milliseconds: 150));
            expect(placeRow, findsOneWidget);
            expect(
              find.text('45 Bạch Đằng, Hải Châu, Đà Nẵng'),
              findsOneWidget,
            );

            await tester.tap(placeRow);
            await tester.pump(const Duration(milliseconds: 200));
            expect(
              SettingsController.instance.settings.customAddress,
              isEmpty,
            );
            expect(LocationService.instance.hasDistanceAnchor, isTrue);

            final deleteBtn = find.byTooltip('Xóa địa điểm');
            await tester.ensureVisible(deleteBtn);
            await tester.pump();
            await tester.tap(deleteBtn);
            await tester.pump(const Duration(milliseconds: 200));
            expect(LocationService.instance.savedPlaces, isEmpty);
            expect(
              find.text('Chưa có địa điểm nào được lưu trên thiết bị.'),
              findsOneWidget,
            );
          }
        }
      },
    );
  });

  group('Local Field Toolkit UI Regression Tests', () {
    setUp(() async {
      await LocationService.instance.clearDistanceAnchor();
    });

    tearDown(() async {
      await LocationService.instance.clearDistanceAnchor();
    });

    testWidgets(
      'FulookWatermarkWidget renders #001 counter & Distance Anchor telemetry cleanly across all 5 styles',
      (tester) async {
        await tester.runAsync(
          () => LocationService.instance.setDistanceAnchor(
            label: 'Mốc 0',
            latitude: 21.0361,
            longitude: 105.7908,
          ),
        );
        final pos = Position(
          latitude: 21.0371,
          longitude: 105.7908,
          timestamp: DateTime(2026, 12, 5, 14, 0, 0),
          accuracy: 5.0,
          altitude: 10.0,
          altitudeAccuracy: 5.0,
          heading: 0.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );

        _setViewport(tester, const Size(320, 568));
        for (int style = 0; style <= 4; style++) {
          final settings = SettingsModel(
            watermarkStyle: style,
            showCounter: true,
            photoCounter: 1,
            showAnchorDistance: true,
            showCoordinates: true,
            showAddress: true,
          );
          await _pumpAndCheckNoOverflow(
            tester,
            Scaffold(
              body: Center(
                child: FulookWatermarkWidget(
                  settings: settings,
                  timestamp: DateTime(2026, 12, 5, 14, 0, 0),
                  position: pos,
                  address: 'Cầu Giấy, Hà Nội',
                  photoNumber: 1,
                  maxWidth: 220.0,
                ),
              ),
            ),
          );
          expect(find.textContaining('#001'), findsOneWidget);
          expect(find.textContaining('Cách mốc:'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'CameraScreen Quick-Tools filters, #001 counter & 0m anchor render & toggle cleanly across themes & 320x568/858x396',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await LocationService.instance.clearDistanceAnchor();
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              CameraScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            await tester.tap(find.byIcon(Icons.tune_rounded));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));

            expect(find.text('Bộ lọc'), findsOneWidget);
            for (final label in const [
              'Gốc',
              'Rõ nét',
              'Tài liệu',
              'Sáng đêm',
              'Phim dịu',
              'Đếm #001',
              'Đo mốc 0m',
              'Đặt mốc 0m',
            ]) {
              expect(
                find.text(label),
                findsOneWidget,
                reason: '${themeMode.name} @ $vp missing $label',
              );
            }

            Future<void> tapTool(String label) async {
              final finder = find.text(label);
              await tester.ensureVisible(finder);
              await tester.pump();
              await tester.tap(finder);
              await tester.pump(const Duration(milliseconds: 200));
            }

            await tapTool('Rõ nét');
            expect(
              SettingsController.instance.settings.colorFilter,
              CameraFilterPreset.vivid,
            );

            await tapTool('Tài liệu');
            expect(
              SettingsController.instance.settings.colorFilter,
              CameraFilterPreset.document,
            );

            await tapTool('Đếm #001');
            expect(SettingsController.instance.settings.showCounter, isTrue);

            await tapTool('Đo mốc 0m');
            expect(
              SettingsController.instance.settings.showAnchorDistance,
              isTrue,
            );

            await tapTool('Đặt mốc 0m');
            expect(find.textContaining('mốc 0m'), findsWidgets);
          }
        }
      },
    );

    testWidgets(
      'StampStudioScreen Tab 2 counter (#001 reset) & 0m anchor switches work across themes & 320x568/858x396 without overflow',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
                photoCounter: 14,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              StampStudioScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            await tester.tap(find.text('Dữ liệu'));
            await tester.pump(const Duration(milliseconds: 250));

            final tabScrollable = find.descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            ).first;

            final counterLabel = find.text('Số thứ tự ảnh (#001)');
            await tester.scrollUntilVisible(
              counterLabel,
              180.0,
              scrollable: tabScrollable,
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(counterLabel, findsOneWidget);
            expect(find.text('Hiện tại: #014'), findsOneWidget);

            final counterSwitch = find.descendant(
              of: find.ancestor(
                of: counterLabel,
                matching: find.byType(Row),
              ).first,
              matching: find.byType(FulookIosSwitch),
            );
            await tester.tap(counterSwitch);
            await tester.pump(const Duration(milliseconds: 200));
            expect(SettingsController.instance.settings.showCounter, isTrue);
            expect(find.textContaining('#014'), findsWidgets);

            final resetCounterBtn = find.text('Đặt lại #001');
            await tester.ensureVisible(resetCounterBtn);
            await tester.pump();
            await tester.tap(resetCounterBtn);
            await tester.pump(const Duration(milliseconds: 200));
            expect(SettingsController.instance.settings.photoCounter, 1);
            expect(find.text('Hiện tại: #001'), findsOneWidget);

            final anchorLabel = find.text('Khoảng cách từ mốc 0m');
            await tester.scrollUntilVisible(
              anchorLabel,
              180.0,
              scrollable: tabScrollable,
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(anchorLabel, findsOneWidget);
            final anchorSwitch = find.descendant(
              of: find.ancestor(
                of: anchorLabel,
                matching: find.byType(Row),
              ).first,
              matching: find.byType(FulookIosSwitch),
            );
            await tester.tap(anchorSwitch);
            await tester.pump(const Duration(milliseconds: 200));
            expect(
              SettingsController.instance.settings.showAnchorDistance,
              isTrue,
            );
          }
        }
      },
    );

    testWidgets(
      'SettingsScreen filter chips, #001 counter & 0m anchor switches work across themes & 320x568/858x396 without overflow',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              SettingsScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            final scrollable = find.byType(Scrollable).first;
            final filterTitle = find.text('Bộ lọc màu');
            await tester.scrollUntilVisible(
              filterTitle,
              180.0,
              scrollable: scrollable,
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(filterTitle, findsOneWidget);

            await tester.tap(find.text('Phim dịu'));
            await tester.pump(const Duration(milliseconds: 150));
            expect(
              SettingsController.instance.settings.colorFilter,
              CameraFilterPreset.warm,
            );

            Future<void> scrollAndToggleSwitch(String title) async {
              final finder = find.text(title);
              await tester.scrollUntilVisible(
                finder,
                180.0,
                scrollable: scrollable,
              );
              await tester.pump(const Duration(milliseconds: 100));
              expect(finder, findsOneWidget);
              final sw = find.descendant(
                of: find.ancestor(of: finder, matching: find.byType(Row)).first,
                matching: find.byType(FulookIosSwitch),
              );
              await tester.tap(sw);
              await tester.pump(const Duration(milliseconds: 150));
            }

            await scrollAndToggleSwitch('Đếm số thứ tự (#001)');
            expect(SettingsController.instance.settings.showCounter, isTrue);

            await scrollAndToggleSwitch('Đo khoảng cách mốc 0m');
            expect(
              SettingsController.instance.settings.showAnchorDistance,
              isTrue,
            );
          }
        }
      },
    );

    testWidgets(
      'GalleryScreen multi-select Xuất CSV & Ghép 2 ảnh bar and FullScreenPhotoViewer Cắt 1:1 & Làm nét work across themes & 320x568/858x396',
      (tester) async {
        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('fulook_gal_pro_'),
        );
        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir!.path;
            }
            return null;
          },
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall methodCall) async {
            if (methodCall.method == 'Clipboard.setData') {
              final args = methodCall.arguments as Map<dynamic, dynamic>?;
              copiedClipboardText = args?['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
          try {
            if (tempDir != null && tempDir.existsSync()) {
              tempDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        });

        final savedPhotos = <File>[];
        await tester.runAsync(() async {
          final imgA = img.Image(width: 120, height: 80);
          img.fill(imgA, color: img.ColorRgba8(40, 120, 210, 255));
          final rawA = File('${tempDir!.path}/gal_a.jpg');
          await rawA.writeAsBytes(img.encodeJpg(imgA, quality: 90));
          savedPhotos.add(
            await StorageService.instance.savePhoto(
              rawA,
              metadata: MediaMetadata(
                timestamp: DateTime(2026, 12, 5, 16, 0, 0),
                latitude: 21.0361,
                longitude: 105.7908,
                address: 'Cầu Giấy, Hà Nội',
                customNote: 'Ảnh 1',
                showCustomNote: true,
              ),
            ),
          );

          final imgB = img.Image(width: 120, height: 80);
          img.fill(imgB, color: img.ColorRgba8(210, 90, 50, 255));
          final rawB = File('${tempDir.path}/gal_b.jpg');
          await rawB.writeAsBytes(img.encodeJpg(imgB, quality: 90));
          savedPhotos.add(
            await StorageService.instance.savePhoto(
              rawB,
              metadata: MediaMetadata(
                timestamp: DateTime(2026, 12, 5, 16, 1, 0),
                latitude: 21.0365,
                longitude: 105.7910,
                address: 'Cầu Giấy, Hà Nội',
                customNote: 'Ảnh 2',
                showCustomNote: true,
              ),
            ),
          );
        });

        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() => SettingsController.instance.updateSettings(
                  themeMode: themeMode,
                ));
            await _pumpAndCheckNoOverflow(
              tester,
              GalleryScreen(key: UniqueKey()),
              themeMode: themeMode,
            );
            for (int i = 0;
                i < 20 &&
                    find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
                i++) {
              await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 50)));
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect(find.byType(GridView), findsOneWidget);

            await tester.tap(find.text('Chọn'));
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.text('Xuất CSV'), findsOneWidget);

            final gridTiles = find.descendant(
              of: find.byType(GridView),
              matching: find.byType(Image),
            );
            expect(gridTiles.evaluate().length, greaterThanOrEqualTo(2));
            await tester.tap(
              find
                  .ancestor(
                    of: gridTiles.at(0),
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            );
            await tester.pump(const Duration(milliseconds: 150));
            await tester.tap(
              find
                  .ancestor(
                    of: gridTiles.at(1),
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            );
            await tester.pump(const Duration(milliseconds: 200));

            expect(find.text('Ghép 2 ảnh'), findsOneWidget);
            expect(find.text('Xuất CSV'), findsOneWidget);

            // Export CSV copies RFC-4180 log to clipboard
            await tester.ensureVisible(find.text('Xuất CSV'));
            await tester.pump();
            await tester.tap(find.text('Xuất CSV'));
            await tester.pump(const Duration(milliseconds: 200));
            expect(
              copiedClipboardText,
              contains('STT,Tep,ThoiGian,ViDo,KinhDo,DiaChi,GhiChu'),
            );
            expect(copiedClipboardText, contains('21.036100,105.790800'));
            // Dismiss SnackBar cleanly before next viewport iteration
            ScaffoldMessenger.of(
              tester.element(find.byType(GalleryScreen)),
            ).clearSnackBars();
            await tester.pump(const Duration(milliseconds: 300));
          }
        }

        // Verify stitch action & FullScreenPhotoViewer Cắt 1:1 + Làm nét on narrow viewport
        _setViewport(tester, const Size(320, 568));
        await _pumpAndCheckNoOverflow(
          tester,
          GalleryScreen(key: UniqueKey()),
        );
        for (int i = 0;
            i < 20 &&
                find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.tap(find.text('Chọn'));
        await tester.pump(const Duration(milliseconds: 200));
        final tiles = find.descendant(
          of: find.byType(GridView),
          matching: find.byType(Image),
        );
        await tester.tap(
          find
              .ancestor(
                of: tiles.at(0),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        await tester.pump(const Duration(milliseconds: 150));
        await tester.tap(
          find
              .ancestor(
                of: tiles.at(1),
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        await tester.pump(const Duration(milliseconds: 150));

        await tester.ensureVisible(find.text('Ghép 2 ảnh'));
        await tester.pump();
        await tester.tap(find.text('Ghép 2 ảnh'));
        await tester.pump(const Duration(milliseconds: 50));
        for (int i = 0;
            i < 40 &&
                find.text('Đã ghép 2 ảnh đối chiếu').evaluate().isEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Đã ghép 2 ảnh đối chiếu'), findsOneWidget);
        expect(
          (await tester.runAsync(
            () => StorageService.instance.getSavedPhotos(),
          ))!
              .length,
          3,
        );
        ScaffoldMessenger.of(
          tester.element(find.byType(GalleryScreen)),
        ).clearSnackBars();
        await tester.pump(const Duration(milliseconds: 200));

        // FullScreenPhotoViewer Cắt 1:1 & Làm nét actions across 320x568 & 858x396
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await _pumpAndCheckNoOverflow(
            tester,
            FullScreenPhotoViewer(
              key: UniqueKey(),
              photos: [savedPhotos.first],
              initialIndex: 0,
            ),
          );
          expect(find.byTooltip('Cắt khung ảnh'), findsOneWidget);
          expect(find.byTooltip('Làm nét ảnh'), findsOneWidget);
          if (vp.height > vp.width) {
            expect(find.text('Cắt 1:1'), findsOneWidget);
            expect(find.text('Làm nét'), findsOneWidget);
          }
        }

        _setViewport(tester, const Size(320, 568));
        await _pumpAndCheckNoOverflow(
          tester,
          FullScreenPhotoViewer(
            key: UniqueKey(),
            photos: [savedPhotos.first],
            initialIndex: 0,
          ),
        );

        await tester.ensureVisible(find.text('Cắt 1:1'));
        await tester.pump();
        await tester.tap(find.text('Cắt 1:1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Cắt tỉ lệ khung hình'), findsOneWidget);
        expect(find.text('1:1'), findsOneWidget);
        expect(find.text('4:3'), findsOneWidget);
        expect(find.text('16:9'), findsOneWidget);

        await tester.tap(find.text('1:1'));
        await tester.pump(const Duration(milliseconds: 50));
        for (int i = 0;
            i < 40 && find.textContaining('Đã cắt ảnh').evaluate().isEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.textContaining('Đã cắt ảnh'), findsOneWidget);
        ScaffoldMessenger.of(
          tester.element(find.byType(FullScreenPhotoViewer)),
        ).clearSnackBars();
        await tester.pump(const Duration(milliseconds: 200));
        final croppedBytes = await tester.runAsync(
          () => savedPhotos.first.readAsBytes(),
        );
        final croppedDecoded = img.decodeImage(croppedBytes!);
        expect(croppedDecoded!.width, croppedDecoded.height);

        await tester.ensureVisible(find.text('Làm nét'));
        await tester.pump();
        await tester.tap(find.text('Làm nét'));
        await tester.pump(const Duration(milliseconds: 50));
        for (int i = 0;
            i < 40 &&
                find
                    .text('Đã tăng độ nét & tương phản ảnh')
                    .evaluate()
                    .isEmpty;
            i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          find.text('Đã tăng độ nét & tương phản ảnh'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'OfflineHubScreen THƯỚC ĐO KHOẢNG CÁCH GPS (0M) section renders & clears across themes & 320x568/858x396',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(858, 396)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
              await LocationService.instance.setDistanceAnchor(
                label: 'Cổng Trạm A',
                latitude: 21.0361,
                longitude: 105.7908,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              OfflineHubScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            final scrollable = find.byType(Scrollable).first;
            final sectionHeader = find.text('THƯỚC ĐO KHOẢNG CÁCH GPS (0M)');
            await tester.scrollUntilVisible(
              sectionHeader,
              180.0,
              scrollable: scrollable,
            );
            await tester.pump(const Duration(milliseconds: 150));

            expect(sectionHeader, findsOneWidget);
            expect(find.text('Đặt mốc 0m'), findsOneWidget);
            expect(find.text('Xóa mốc'), findsOneWidget);
            expect(find.textContaining('Cổng Trạm A'), findsOneWidget);

            final clearBtn = find.text('Xóa mốc');
            await tester.ensureVisible(clearBtn);
            await tester.pump();
            await tester.tap(clearBtn);
            await tester.pump(const Duration(milliseconds: 200));

            expect(LocationService.instance.hasDistanceAnchor, isFalse);
            expect(
              find.text('Đặt mốc 0m tại vị trí đứng để đo khoảng cách thực tế'),
              findsOneWidget,
            );
          }
        }
      },
    );

    testWidgets(
      'FullScreenPhotoViewer keeps comfortable action button widths + web:// thumbnails render in StampStudio & OfflineReportModal',
      (tester) async {
        final storage = StorageService.instance;
        storage.clearMemoryCacheForTest();
        final sampleImg = img.Image(width: 120, height: 90);
        img.fill(sampleImg, color: img.ColorRgb8(24, 96, 176));
        final sampleJpg = Uint8List.fromList(img.encodeJpg(sampleImg));
        final webPhoto = await tester.runAsync(
          () => storage.savePhotoBytesForWeb(
            sampleJpg,
            metadata: MediaMetadata(
              timestamp: DateTime(2026, 12, 5, 16, 30, 0),
              latitude: 21.0361,
              longitude: 105.7908,
              address: 'Trạm Web 01',
              customNote: 'Kiểm tra web:// UI',
              showCustomNote: true,
            ),
          ),
        );
        expect(webPhoto, isNotNull);

        _setViewport(tester, const Size(360, 780));
        await _pumpAndCheckNoOverflow(
          tester,
          FullScreenPhotoViewer(
            key: UniqueKey(),
            photos: [webPhoto!],
            initialIndex: 0,
          ),
        );
        final reportSize = tester.getSize(find.byTooltip('Xuất PDF'));
        expect(reportSize.width, greaterThanOrEqualTo(58.0));

        await _pumpAndCheckNoOverflow(
          tester,
          StampStudioScreen(key: UniqueKey(), previewPhotoFile: webPhoto),
        );
        expect(find.byType(Image), findsWidgets);

        await _pumpAndCheckNoOverflow(
          tester,
          OfflineReportModal(
            key: UniqueKey(),
            projectName: 'Web Report Preview',
            items: [ReportEvidenceItem(file: webPhoto)],
          ),
        );
        expect(find.byType(Image), findsWidgets);
        expect(find.textContaining('Trạm Web 01'), findsOneWidget);

        storage.clearMemoryCacheForTest();
      },
    );

    testWidgets(
      'CameraScreen aspect ratio switching (4:3 -> 16:9 -> 1:1 -> Full) animates mid-frame cleanly without overflow & offers Quick-Tools Tỷ lệ row',
      (tester) async {
        for (final vp in const [Size(396, 858), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
          });
          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );
          expect(
            SettingsController.instance.settings.aspectRatio,
            CameraAspectRatio.ratio4_3,
          );

          final aspectBtn = find.byTooltip('Tỷ lệ khung hình');
          for (final expected in const [
            CameraAspectRatio.ratio16_9,
            CameraAspectRatio.ratio1_1,
            CameraAspectRatio.ratioFull,
            CameraAspectRatio.ratio4_3,
          ]) {
            await tester.tap(aspectBtn);
            await tester.pump(const Duration(milliseconds: 60));
            expect(tester.takeException(), isNull);
            await tester.pump(const Duration(milliseconds: 90));
            expect(tester.takeException(), isNull);
            await tester.pump(const Duration(milliseconds: 220));
            expect(tester.takeException(), isNull);
            expect(SettingsController.instance.settings.aspectRatio, expected);
          }

          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Tỷ lệ'), findsOneWidget);
          final chip169 = find.text('16:9');
          await tester.ensureVisible(chip169);
          await tester.pump();
          await tester.tap(chip169);
          await tester.pump(const Duration(milliseconds: 320));
          expect(tester.takeException(), isNull);
          expect(
            SettingsController.instance.settings.aspectRatio,
            CameraAspectRatio.ratio16_9,
          );
        }
      },
    );

    testWidgets(
      'CameraScreen tap-to-focus reticle, EV drag, tap-to-reset EV & smooth fade-out work cleanly without overflow',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
        });
        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );

        // Tap center of viewfinder to trigger focus reticle + EV slider
        await tester.tapAt(const Offset(198, 400));
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.wb_sunny_rounded), findsOneWidget);

        // Drag EV sun control upward -> non-zero EV pill becomes visible
        final sunFinder = find.byIcon(Icons.wb_sunny_rounded);
        await tester.drag(sunFinder, const Offset(0, -45));
        await tester.pump(const Duration(milliseconds: 160));
        expect(tester.takeException(), isNull);
        expect(find.textContaining('EV'), findsOneWidget);

        // Tap EV badge/slider to reset EV back to 0.0
        await tester.tap(find.textContaining('EV'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        // Advance past auto-hide timer (2.6s + 280ms reverse fade)
        await tester.pump(const Duration(milliseconds: 3100));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CameraScreen smooth zoom glide, active-stop Vernier dial expand, drag & reset work across 320x568 and 858x396 without overflow',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
          });
          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          expect(find.byKey(const ValueKey('compact_zoom')), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('compact_zoom')),
              matching: find.text('1×'),
            ),
            findsOneWidget,
          );

          // Tap '2' preset -> smoothly glides zoom to 2× without overflow
          final stop2 = find.descendant(
            of: find.byKey(const ValueKey('compact_zoom')),
            matching: find.text('2'),
          );
          await tester.tap(stop2);
          await tester.pump(const Duration(milliseconds: 110));
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(milliseconds: 220));
          expect(tester.takeException(), isNull);
          final active2 = find.descendant(
            of: find.byKey(const ValueKey('compact_zoom')),
            matching: find.text('2×'),
          );
          expect(active2, findsOneWidget);

          // Tap active '2×' preset -> expands rotating circular Arc Zoom Ring
          await tester.tap(active2);
          await tester.pump(const Duration(milliseconds: 260));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('expanded_vernier')), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('expanded_vernier')),
              matching: find.byType(CustomPaint),
            ),
            findsWidgets,
          );

          // Drag horizontally on Vernier dial -> zoom updates smoothly without overflow
          await tester.drag(
            find.byKey(const ValueKey('expanded_vernier')),
            const Offset(-65, 0),
          );
          await tester.pump(const Duration(milliseconds: 120));
          expect(tester.takeException(), isNull);

          // Auto-collapse after 2.0s returns cleanly to compact zoom pill
          await tester.pump(const Duration(milliseconds: 2200));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('compact_zoom')), findsOneWidget);
        }
      },
    );

    testWidgets(
      'CameraScreen expanded zoom arc clears bottom watermark without overlapping or reloading camera',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() => SettingsController.instance.resetToDefaults());
        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );

        final active1 = find.descendant(
          of: find.byKey(const ValueKey('compact_zoom')),
          matching: find.text('1×'),
        );
        await tester.tap(active1);
        await tester.pump(const Duration(milliseconds: 260));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('expanded_vernier')), findsOneWidget);

        final wmRect = tester.getRect(find.byType(FulookWatermarkWidget));
        final dialRect =
            tester.getRect(find.byKey(const ValueKey('expanded_vernier')));
        expect(wmRect.bottom, lessThanOrEqualTo(dialRect.top + 0.5));
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'CameraScreen defaults showLevel OFF and horizontal viewfinder/mode-bar swipe switches ẢNH <-> VIDEO <-> TRƯỚC-SAU smoothly',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
        });
        expect(SettingsController.instance.settings.showLevel, isFalse);

        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );
        expect(find.text('0.0°'), findsNothing);

        bool isVideoModeActive() {
          final videoText = tester.widget<Text>(find.text('VIDEO'));
          return videoText.style?.fontWeight == FontWeight.w700;
        }

        // Mode order is TRƯỚC-SAU, ẢNH, VIDEO, SCAN (ẢNH+VIDEO centered).
        // Horizontal swipe left on viewfinder switches ẢNH -> VIDEO -> SCAN
        expect(isVideoModeActive(), isFalse);
        await tester.dragFrom(const Offset(260, 320), const Offset(-120, 0));
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(isVideoModeActive(), isTrue);

        await tester.dragFrom(const Offset(260, 320), const Offset(-120, 0));
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Text>(find.text('SCAN')).style?.fontWeight,
          FontWeight.w700,
        );

        // Swipe right goes back SCAN -> VIDEO -> ẢNH
        await tester.dragFrom(const Offset(120, 320), const Offset(120, 0));
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(isVideoModeActive(), isTrue);

        await tester.dragFrom(const Offset(120, 320), const Offset(120, 0));
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Text>(find.text('ẢNH')).style?.fontWeight,
          FontWeight.w700,
        );
      },
    );

    testWidgets(
      'CameraScreen TRƯỚC-SAU compare bar renders backgroundless controls cleanly',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );

        await tester.tap(find.text('TRƯỚC-SAU'));
        await tester.pump(const Duration(milliseconds: 280));
        expect(tester.takeException(), isNull);

        expect(find.text('Mờ'), findsOneWidget);
        expect(find.text('Chia đôi'), findsOneWidget);
        expect(find.text('40%'), findsOneWidget);
        expect(find.byType(Slider), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsOneWidget);

        final darkPillAncestors = find.ancestor(
          of: find.text('Mờ'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).color ==
                    const Color(0xCC0F172A),
          ),
        );
        expect(darkPillAncestors, findsNothing);

        await tester.tap(find.text('Chia đôi'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.text('50%'), findsOneWidget);
      },
    );

    testWidgets(
      'CameraScreen moves tools button to header-left, removes floating left rail & opens 3/4 Left Push Drawer across themes & 320x568/396x858 without overflow',
      (tester) async {
        for (final themeMode in FulookThemeMode.values) {
          for (final vp in const [Size(320, 568), Size(396, 858)]) {
            _setViewport(tester, vp);
            await tester.runAsync(() async {
              await SettingsController.instance.resetToDefaults();
              await SettingsController.instance.updateSettings(
                themeMode: themeMode,
              );
            });
            await _pumpAndCheckNoOverflow(
              tester,
              CameraScreen(key: UniqueKey()),
              themeMode: themeMode,
            );

            // Floating portrait left rail must be removed so viewfinder stays clean
            expect(
              find.byKey(const ValueKey('portrait_left_rail')),
              findsNothing,
            );

            // Tools button (previously 4th slot) sits far-left before center Filter button
            final toolsBtn = find.byKey(const ValueKey('top_left_tools_btn'));
            final filterBtn = find.byKey(const ValueKey('top_filter_btn'));
            expect(toolsBtn, findsOneWidget);
            expect(filterBtn, findsOneWidget);
            expect(
              tester.getCenter(toolsBtn).dx,
              lessThan(tester.getCenter(filterBtn).dx),
            );

            // Open 3/4 Left Push Drawer
            await tester.tap(toolsBtn);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);

            final drawer = find.byKey(const ValueKey('left_push_drawer'));
            expect(drawer, findsOneWidget);
            final drawerBox = tester.getRect(drawer);
            expect(drawerBox.left, closeTo(0.0, 1.0));
            expect(drawerBox.width, closeTo(vp.width * 0.75, 2.0));
            expect(find.text('Bảng điều khiển'), findsOneWidget);

            // Tap 'Khóa nét & sáng' inside Left Push Drawer
            final aeAfChip = find.text('Khóa nét & sáng');
            await tester.ensureVisible(aeAfChip);
            await tester.pump();
            await tester.tap(aeAfChip);
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.text('Khóa nét/sáng (AE/AF)'), findsWidgets);
            await tester.tap(aeAfChip);
            await tester.pump(const Duration(milliseconds: 200));
            expect(find.text('Khóa nét/sáng (AE/AF)'), findsNothing);

            // Verify redesigned drawer controls: corner, background, logo scale, GNSS shortcut
            expect(find.text('Vệ tinh GNSS & Thực địa'), findsOneWidget);
            expect(find.text('Cỡ logo'), findsOneWidget);

            final topRightSeg = find.text('T.Phải');
            await tester.ensureVisible(topRightSeg);
            await tester.pump();
            await tester.tap(topRightSeg);
            await tester.pump(const Duration(milliseconds: 160));
            expect(
              SettingsController.instance.settings.watermarkPosition,
              WatermarkPosition.topRight,
            );

            final softBgSeg = find.text('Mờ nhẹ');
            await tester.ensureVisible(softBgSeg);
            await tester.pump();
            await tester.tap(softBgSeg);
            await tester.pump(const Duration(milliseconds: 160));
            expect(
              SettingsController.instance.settings.stampBgOpacity,
              closeTo(0.35, 0.01),
            );

            // Grid selection '3×3'
            final grid3x3 = find.text('3×3');
            await tester.ensureVisible(grid3x3);
            await tester.pump();
            await tester.tap(grid3x3);
            await tester.pump(const Duration(milliseconds: 180));
            expect(
              SettingsController.instance.settings.gridType,
              GridOverlayType.thirds,
            );

            // Tap pushed right 1/4 edge -> closes Left Push Drawer cleanly
            await tester.tapAt(Offset(vp.width - 12.0, vp.height * 0.5));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 280));
            expect(tester.takeException(), isNull);
            expect(find.byKey(const ValueKey('left_push_drawer')), findsNothing);
          }
        }

        // Open Quick Survey Note sheet from 3/4 Left Push Drawer & save project + note
        _setViewport(tester, const Size(320, 568));
        await tester.runAsync(() => SettingsController.instance.resetToDefaults());
        await _pumpAndCheckNoOverflow(
          tester,
          CameraScreen(key: UniqueKey()),
        );
        await tester.tap(find.byKey(const ValueKey('top_left_tools_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final noteChip = find.text('Ghi chú / Dự án');
        await tester.ensureVisible(noteChip);
        await tester.pump();
        await tester.tap(noteChip);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        expect(find.text('Ghi chú & Dự án'), findsOneWidget);

        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(2));
        await tester.enterText(fields.at(0), 'DA-02');
        await tester.enterText(fields.at(1), 'Móng trụ T4');
        await tester.pump(const Duration(milliseconds: 120));

        await tester.tap(find.text('Lưu'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        expect(SettingsController.instance.settings.projectName, 'DA-02');
        expect(SettingsController.instance.settings.showProject, isTrue);
        expect(SettingsController.instance.settings.customNote, 'Móng trụ T4');
        expect(SettingsController.instance.settings.showCustomNote, isTrue);
      },
    );

    testWidgets(
      'CameraScreen Quick-Tools Saved Places picker & Video quality row work across themes & viewports without overflow',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            LocationService.instance.debugResetSavedPlacesForTest();
            await LocationService.instance.savePlace(
              name: 'Trạm A1',
              address: '12 Cầu Giấy, Hà Nội',
              latitude: 21.0361,
              longitude: 105.7908,
            );
            await SettingsController.instance.resetToDefaults();
          });
          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          // Switch to VIDEO mode -> Chất lượng Video appears in Quick-Tools
          await tester.tap(vp.width > vp.height ? find.text('VID') : find.text('VIDEO'));
          await tester.pump(const Duration(milliseconds: 220));
          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Chất lượng Video'), findsOneWidget);
          expect(find.text('4K'), findsOneWidget);

          // Open Saved Places picker from Quick-Tools
          final placesChip = find.text('Địa điểm');
          await tester.ensureVisible(placesChip);
          await tester.pump();
          await tester.tap(placesChip);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
          expect(find.text('Địa điểm đã lưu'), findsOneWidget);
          expect(find.text('Trạm A1'), findsOneWidget);

          await tester.tap(find.text('Trạm A1'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
          expect(SettingsController.instance.settings.useCustomAddress, isFalse);
          expect(
            SettingsController.instance.settings.customAddress,
            isEmpty,
          );
          expect(LocationService.instance.hasDistanceAnchor, isTrue);
        }
      },
    );

    testWidgets(
      'CameraScreen live mechanical compass HUD rotates smoothly across North (355° -> 5°) and toggles compact/expanded dial across 320x568 and 858x396 without overflow',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            LocationService.instance.debugSetCompassHeading(null);
            await SettingsController.instance.resetToDefaults();
            await SettingsController.instance.updateSettings(
              showCompassHud: true,
              themeMode: vp.width > vp.height
                  ? FulookThemeMode.dark
                  : FulookThemeMode.soft,
            );
          });

          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          expect(find.textContaining('🧭'), findsNothing);
          expect(find.byKey(const ValueKey('compass_hud_compact')), findsOneWidget);
          expect(find.text('--°'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('compass_hud_compact')),
              matching: find.byType(CustomPaint),
            ),
            findsOneWidget,
          );

          // Live heading update to 263° W settles smoothly via SpringSimulation
          LocationService.instance.debugSetCompassHeading(263.0);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 520));
          expect(tester.takeException(), isNull);
          expect(find.text('263°'), findsOneWidget);
          expect(find.text('W'), findsOneWidget);

          // Shortest-path angular unwrap crossing North (355° -> 5°) must NOT show S
          LocationService.instance.debugSetCompassHeading(355.0);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 520));
          expect(find.text('355°'), findsOneWidget);

          LocationService.instance.debugSetCompassHeading(5.0);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          expect(find.text('S'), findsNothing);
          await tester.pump(const Duration(milliseconds: 450));
          expect(tester.takeException(), isNull);
          expect(find.text('5°'), findsOneWidget);
          expect(find.text('N'), findsOneWidget);

          // Tap compact pill -> opens full rotating 360° field compass bezel
          await tester.tap(find.byKey(const ValueKey('compass_hud_compact')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 280));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('compass_hud_expanded')), findsOneWidget);
          expect(find.text('5° N · Bắc'), findsOneWidget);
          expect(
            SettingsController.instance.settings.compassHudBackground,
            isFalse,
          );
          final bgToggle = find.byKey(const ValueKey('compass_bg_toggle'));
          expect(bgToggle, findsOneWidget);
          await tester.tap(bgToggle);
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            SettingsController.instance.settings.compassHudBackground,
            isTrue,
          );
          await tester.tap(bgToggle);
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            SettingsController.instance.settings.compassHudBackground,
            isFalse,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('compass_hud_expanded')),
              matching: find.byType(CustomPaint),
            ),
            findsOneWidget,
          );

          // Tap expanded bezel -> collapses cleanly back to compact pill
          await tester.tap(find.byKey(const ValueKey('compass_hud_expanded')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 280));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('compass_hud_compact')), findsOneWidget);
        }

        LocationService.instance.debugSetCompassHeading(null);
      },
    );

    testWidgets(
      'SettingsScreen and CameraScreen Quick-Tools enforce hardware video quality capabilities and reject unsupported 4K cleanly',
      (tester) async {
        // 1. SettingsScreen blocks tapping unsupported 4K and surfaces hardware ceiling
        _setViewport(tester, const Size(396, 858));
        await tester.runAsync(() async {
          await SettingsController.instance.resetToDefaults();
          SettingsController.instance.debugSetVideoQualityCapabilities(
            {
              '0': {
                VideoQualityPreset.hd720,
                VideoQualityPreset.fhd1080,
              },
            },
            activeCameraId: '0',
          );
        });

        await _pumpAndCheckNoOverflow(
          tester,
          const SettingsScreen(),
        );

        final scrollable = find.byType(Scrollable).first;
        final rowTitle = find.text('Phần cứng hỗ trợ tối đa 1080p');
        await tester.scrollUntilVisible(rowTitle, 200.0, scrollable: scrollable);
        await tester.pump(const Duration(milliseconds: 120));
        expect(rowTitle, findsOneWidget);

        await tester.tap(find.text('4K'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);
        expect(
          SettingsController.instance.settings.videoQuality,
          VideoQualityPreset.fhd1080,
        );
        expect(
          find.text('Camera hiện tại không hỗ trợ 4K (tối đa 1080p)'),
          findsOneWidget,
        );

        await tester.tap(find.text('720p'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          SettingsController.instance.settings.videoQuality,
          VideoQualityPreset.hd720,
        );

        // 2. CameraScreen Quick-Tools dims unsupported 4K and allows only supported presets
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
            SettingsController.instance.debugSetVideoQualityCapabilities(
              {
                '0': {
                  VideoQualityPreset.hd720,
                  VideoQualityPreset.fhd1080,
                },
              },
              activeCameraId: '0',
            );
          });

          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          await tester.tap(vp.width > vp.height ? find.text('VID') : find.text('VIDEO'));
          await tester.pump(const Duration(milliseconds: 220));
          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);

          final chip4k = find.text('4K');
          await tester.ensureVisible(chip4k);
          await tester.pump();
          await tester.tap(chip4k);
          await tester.pump(const Duration(milliseconds: 160));
          expect(tester.takeException(), isNull);
          expect(
            SettingsController.instance.settings.videoQuality,
            VideoQualityPreset.fhd1080,
          );

          final chip720 = find.text('720p');
          await tester.ensureVisible(chip720);
          await tester.pump();
          await tester.tap(chip720);
          await tester.pump(const Duration(milliseconds: 160));
          expect(
            SettingsController.instance.settings.videoQuality,
            VideoQualityPreset.hd720,
          );
        }

        SettingsController.instance.debugSetVideoQualityCapabilities(const {});
      },
    );

    testWidgets(
      'CameraScreen middle top-bar filter button opens live Filter Picker strip and switches ColorFilter cleanly across 320x568 and 858x396 without overflow',
      (tester) async {
        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
          });

          await _pumpAndCheckNoOverflow(
            tester,
            CameraScreen(key: UniqueKey()),
          );

          final filterBtn = find.byKey(const ValueKey('top_filter_btn'));
          expect(filterBtn, findsOneWidget);
          expect(find.byTooltip('Bộ lọc màu'), findsOneWidget);
          expect(find.byKey(const ValueKey('filter_picker_bar')), findsNothing);

          // Tap middle filter button -> opens backgroundless top filter strip
          await tester.tap(filterBtn);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(tester.takeException(), isNull);
          final filterBarFinder = find.byKey(const ValueKey('filter_picker_bar'));
          expect(filterBarFinder, findsOneWidget);

          final filterRect = tester.getRect(filterBarFinder);
          expect(filterRect.top, lessThan(vp.height * 0.4));
          final wmRect = tester.getRect(find.byType(FulookWatermarkWidget));
          expect(wmRect.top, greaterThanOrEqualTo(filterRect.bottom - 0.5));
          final darkFilterBox = find.descendant(
            of: filterBarFinder,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).color ==
                      const Color(0xD90B1120),
            ),
          );
          expect(darkFilterBox, findsNothing);

          // All 5 filter swatches render cleanly
          for (final preset in CameraFilterPreset.values) {
            expect(
              find.byKey(ValueKey('filter_swatch_${preset.name}')),
              findsOneWidget,
            );
          }

          // Tap 'Tài liệu' swatch -> updates colorFilter live with micro-toast
          await tester.tap(find.byKey(const ValueKey('filter_swatch_document')));
          await tester.pump(const Duration(milliseconds: 180));
          expect(tester.takeException(), isNull);
          expect(
            SettingsController.instance.settings.colorFilter,
            CameraFilterPreset.document,
          );

          // Tap 'Phim dịu' swatch (ensureVisible handles narrow 320px scroll)
          final warmSwatch = find.byKey(const ValueKey('filter_swatch_warm'));
          await tester.ensureVisible(warmSwatch);
          await tester.pump();
          await tester.tap(warmSwatch);
          await tester.pump(const Duration(milliseconds: 180));
          expect(tester.takeException(), isNull);
          expect(
            SettingsController.instance.settings.colorFilter,
            CameraFilterPreset.warm,
          );

          // Tap middle filter button again -> closes filter bar cleanly
          await tester.tap(filterBtn);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('filter_picker_bar')), findsNothing);
        }
      },
    );

    testWidgets(
      'StampStudioScreen defaults to 0% frameless stamp background and customizes logo image + logo size cleanly across 320x568 and 858x396 without overflow',
      (tester) async {
        // 1x1 red PNG in Base64 for offline custom logo verification
        const samplePngB64 =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==';

        for (final vp in const [Size(320, 568), Size(858, 396)]) {
          _setViewport(tester, vp);
          await tester.runAsync(() async {
            await SettingsController.instance.resetToDefaults();
          });

          await _pumpAndCheckNoOverflow(
            tester,
            const StampStudioScreen(),
          );

          // Open Tab 3 ('Giao diện')
          await tester.tap(find.text('Giao diện'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          expect(tester.takeException(), isNull);

          final scrollable = find.byType(Scrollable).first;
          final bgLabel = find.text('0% (Không nền)');
          await tester.scrollUntilVisible(bgLabel, 200.0, scrollable: scrollable);
          expect(bgLabel, findsOneWidget);

          final logoHeader = find.text('Logo & Tên thương hiệu');
          await tester.scrollUntilVisible(logoHeader, 200.0, scrollable: scrollable);
          await tester.pump();
          expect(logoHeader, findsOneWidget);
          expect(find.byKey(const ValueKey('studio_pick_logo_btn')), findsOneWidget);
          expect(find.byKey(const ValueKey('studio_logo_size_slider')), findsOneWidget);

          // Resize logo via 160% and 240% pills (40..300% range)
          final pill160 = find.text('160%');
          await tester.ensureVisible(pill160);
          await tester.pump();
          await tester.tap(pill160);
          await tester.pump(const Duration(milliseconds: 160));
          expect(SettingsController.instance.settings.logoSizePercent, 160.0);

          final pill240 = find.text('240%');
          await tester.ensureVisible(pill240);
          await tester.pump();
          await tester.tap(pill240);
          await tester.pump(const Duration(milliseconds: 160));
          expect(SettingsController.instance.settings.logoSizePercent, 240.0);

          // Apply custom Base64 logo + verify live preview + reset button appear
          await tester.runAsync(() async {
            await SettingsController.instance.updateSettings(
              customLogoBase64: samplePngB64,
            );
          });
          await tester.pump();
          expect(tester.takeException(), isNull);
          final resetBtn = find.byKey(const ValueKey('studio_reset_logo_btn'));
          await tester.ensureVisible(resetBtn);
          await tester.pump();
          expect(resetBtn, findsOneWidget);

          await tester.tap(resetBtn);
          await tester.pump(const Duration(milliseconds: 160));
          expect(SettingsController.instance.settings.customLogoBase64, '');
        }

        // Corrupted Base64 custom logo in FulookWatermarkWidget renders cleanly via fallback without crashing
        _setViewport(tester, const Size(320, 568));
        await _pumpAndCheckNoOverflow(
          tester,
          Scaffold(
            body: Center(
              child: FulookWatermarkWidget(
                settings: const SettingsModel(
                  showAppName: true,
                  customLogoBase64: '!!!corrupted_base64!!!',
                ),
                timestamp: DateTime(2026, 12, 6, 10, 0, 0),
                address: 'Cầu Giấy, Hà Nội',
                maxWidth: 240.0,
              ),
            ),
          ),
        );
        expect(find.byType(FulookWatermarkWidget), findsOneWidget);
      },
    );

    testWidgets(
      'StampStudioScreen(initialTab: 2) opens directly to Giao diện tab without overflow',
      (tester) async {
        _setViewport(tester, const Size(396, 858));
        await _pumpAndCheckNoOverflow(
          tester,
          const StampStudioScreen(initialTab: 2),
        );
        expect(find.text('0% (Không nền)'), findsOneWidget);
        expect(find.text('Logo & Tên thương hiệu'), findsOneWidget);
        expect(find.byKey(const ValueKey('studio_logo_size_slider')), findsOneWidget);
      },
    );
  });
}
