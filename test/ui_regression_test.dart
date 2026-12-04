import 'dart:io';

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
                address: '353 Cầu Giấy, Hà Nội, Việt Nam',
                compassHeading: 135.0,
                shortHash: 'SHA256:BA7816BF...15AD',
              ),
            ),
          ),
        );
      }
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
              address: '353 Cầu Giấy, Hà Nội, Việt Nam',
              sha256Hash:
                  'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
              customNote: 'Nghiệm thu cột C4',
              showCustomNote: true,
            );
            await _pumpAndCheckNoOverflow(
              tester,
              OfflineReportModal(
                projectName: 'NT-CG26 • Nghiệm thu Cầu Giấy',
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

    testWidgets('StampStudioScreen switches tabs and updates corner position',
        (tester) async {
      _setViewport(tester, const Size(396, 858));
      await _pumpAndCheckNoOverflow(tester, const StampStudioScreen());

      await tester.tap(find.text('Dữ liệu'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Giờ & Ngày nguyên tử'), findsOneWidget);
      expect(find.text('Địa chỉ Offline GNSS'), findsOneWidget);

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
  });
}
