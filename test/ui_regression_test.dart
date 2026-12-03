import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpAndCheckNoOverflow(WidgetTester tester, Widget child) async {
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
      theme: ThemeData.dark(useMaterial3: true),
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

  group('Cross-Platform Domain Regression Tests', () {
    test('VideoMetadata JSON roundtrip preserves recorded fields & burnedIn flag', () {
      final meta = VideoMetadata(
        timestamp: DateTime(2026, 12, 3, 21, 15, 0),
        latitude: 21.0361,
        longitude: 105.7908,
        altitude: 12.0,
        accuracy: 7.0,
        heading: 135.0,
        address: '353 Cầu Giấy, Hà Nội, Việt Nam',
        appName: 'FULOOK',
        showAppName: true,
        customNote: 'Điểm khảo sát B2',
        showCustomNote: true,
        watermarkPosition: WatermarkPosition.bottomLeft,
        burnedIn: true,
      );

      final restored = VideoMetadata.fromJson(meta.toJson());
      expect(restored, equals(meta));
      expect(restored.burnedIn, isTrue);
    });

    test('LocationService.effectiveHeading hides stationary 0° and uses live compass', () {
      final stationary = Position(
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

      expect(LocationService.instance.effectiveHeading(stationary), isNull);

      LocationService.instance.debugSetCompassHeading(312.5);
      expect(
        LocationService.instance.effectiveHeading(stationary),
        closeTo(312.5, 0.001),
      );
    });
  });

  group('SettingsScreen Layout & Overflow Regression Tests', () {
    testWidgets('renders cleanly with zero overflow in portrait (390x844)', (tester) async {
      _setViewport(tester, const Size(390, 844));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      expect(find.text('Cài đặt'), findsOneWidget);
      expect(find.text('XEM TRƯỚC ĐÓNG DẤU'), findsOneWidget);
      expect(find.text('TRẠNG THÁI GPS & LA BÀN'), findsOneWidget);
    });

    testWidgets('renders cleanly with zero overflow in compact portrait (320x568)', (tester) async {
      _setViewport(tester, const Size(320, 568));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      expect(find.text('Cài đặt'), findsOneWidget);
    });

    testWidgets('renders cleanly with zero overflow in landscape (844x390)', (tester) async {
      _setViewport(tester, const Size(844, 390));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      expect(find.text('Cài đặt'), findsOneWidget);
      expect(find.text('XEM TRƯỚC ĐÓNG DẤU'), findsOneWidget);
    });

    testWidgets('updates watermark position and persists via SettingsController', (tester) async {
      _setViewport(tester, const Size(390, 844));
      await _pumpAndCheckNoOverflow(tester, const SettingsScreen());

      final topRightBtn = find.text('Phải trên');
      await tester.ensureVisible(topRightBtn);
      await tester.tap(topRightBtn);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        SettingsController.instance.settings.watermarkPosition,
        WatermarkPosition.topRight,
      );
    });
  });

  group('GalleryScreen Layout & Overflow Regression Tests', () {
    testWidgets('renders cleanly with zero overflow in portrait (390x844) and switches tabs', (tester) async {
      _setViewport(tester, const Size(390, 844));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());

      expect(find.text('Thư viện Fulook'), findsOneWidget);
      expect(find.textContaining('Tất cả'), findsOneWidget);
      expect(find.textContaining('Ảnh'), findsWidgets);
      expect(find.textContaining('Video'), findsWidgets);

      // Switch filter tabs and verify empty states render cleanly
      await tester.tap(find.text('Video (0)'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có video nào'), findsOneWidget);

      await tester.tap(find.text('Ảnh (0)'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Chưa có ảnh nào'), findsOneWidget);
    });

    testWidgets('renders cleanly with zero overflow in compact portrait (320x568)', (tester) async {
      _setViewport(tester, const Size(320, 568));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());

      expect(find.text('Thư viện Fulook'), findsOneWidget);
    });

    testWidgets('renders cleanly with zero overflow in landscape (844x390)', (tester) async {
      _setViewport(tester, const Size(844, 390));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());

      expect(find.text('Thư viện Fulook'), findsOneWidget);
      expect(find.text('Mở máy ảnh'), findsOneWidget);
    });

    testWidgets('renders cleanly with zero overflow in compact landscape (640x360)', (tester) async {
      _setViewport(tester, const Size(640, 360));
      await _pumpAndCheckNoOverflow(tester, const GalleryScreen());

      expect(find.text('Thư viện Fulook'), findsOneWidget);
    });
  });
}
