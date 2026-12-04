import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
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
  addTearDown(() {
    FlutterError.onError = prevHandler;
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: buildFulookTheme(themeMode),
      home: child,
    ),
  );
  await tester.pump(const Duration(milliseconds: 250));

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
    LocationService.instance.debugSetCompassHeading(null);
    await SettingsController.instance.resetToDefaults();
  });

  tearDown(() {
    LocationService.instance.debugSetCompassHeading(null);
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
            await SettingsController.instance.updateSettings(
              themeMode: themeMode,
            );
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
            await SettingsController.instance.updateSettings(
              themeMode: themeMode,
            );
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const OfflineHubScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Trung tâm Offline & Vệ tinh GNSS'), findsOneWidget);
          },
        );

        testWidgets(
          'SettingsScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await SettingsController.instance.updateSettings(
              themeMode: themeMode,
            );
            _setViewport(tester, vp.value);
            await _pumpAndCheckNoOverflow(
              tester,
              const SettingsScreen(),
              themeMode: themeMode,
            );
            expect(find.text('Cài đặt'), findsOneWidget);
          },
        );

        testWidgets(
          'GalleryScreen zero overflow [${themeMode.name} @ ${vp.key}]',
          (tester) async {
            await SettingsController.instance.updateSettings(
              themeMode: themeMode,
            );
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
            await SettingsController.instance.updateSettings(
              themeMode: themeMode,
            );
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
            expect(find.text('Báo cáo Hiện trường Offline'), findsOneWidget);
          },
        );
      }
    }
  });

  group('Interactive Screen Behavior Regression Tests', () {
    testWidgets('SettingsScreen switches theme mode and cycles coordinate format',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      await tester.tap(find.text('Tối dịu'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(SettingsController.instance.settings.themeMode, FulookThemeMode.dark);

      final coordRow = find.text('Định dạng tọa độ');
      await tester.ensureVisible(coordRow);
      await tester.tap(coordRow);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        SettingsController.instance.settings.coordinateFormat,
        CoordinateFormat.dms,
      );
    });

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

      await tester.tap(find.text('Giao diện'));
      await tester.pump(const Duration(milliseconds: 250));
      final topRight = find.text('Phải trên');
      await tester.ensureVisible(topRight);
      await tester.tap(topRight);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        SettingsController.instance.settings.watermarkPosition,
        WatermarkPosition.topRight,
      );
    });

    testWidgets('GalleryScreen switches between Ảnh and Bản đồ Offline and filters',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());

      expect(find.text('Thư viện & Dự án'), findsOneWidget);
      expect(find.text('Tất cả'), findsOneWidget);

      await tester.tap(find.text('Video'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có video nào'), findsOneWidget);

      await tester.tap(find.text('Bản đồ Offline'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có điểm GPS trên bản đồ'), findsOneWidget);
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
    });

    testWidgets('GalleryScreen Offline Map handles co-located pins (span == 0) & long project filter without overflow',
        (tester) async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_map_ui_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async {
          if (methodCall.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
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
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      const longProject = 'DuAnNghiemThuTramBienAp2026LongName';
      await SettingsController.instance.updateSettings(
        projectName: longProject,
      );

      final imgData = img.Image(width: 64, height: 48);
      img.fill(imgData, color: img.ColorRgba8(30, 120, 200, 255));
      final jpgBytes = Uint8List.fromList(img.encodeJpg(imgData));

      // Save 3 photos at the EXACT same coordinate (latSpan == 0, lngSpan == 0)
      for (int i = 0; i < 3; i++) {
        final rawFile = File('${tempDir.path}/pin_$i.jpg');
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

      for (final vp in [const Size(320, 568), const Size(858, 396)]) {
        _setViewport(tester, vp);
        await _pumpAndCheckNoOverflow(tester, const GalleryScreen());
        await tester.tap(find.text('Bản đồ Offline'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Chưa có điểm GPS trên bản đồ'), findsNothing);
      }

      // Switch back to Ảnh and verify long project filter (>18 chars) still matches all 3 photos
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());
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
}
