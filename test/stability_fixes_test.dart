import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/main.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/scan_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _fix({
  required double lat,
  required double lng,
  required DateTime ts,
  double accuracy = 6.0,
  double speed = 0.0,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: ts,
    accuracy: accuracy,
    altitude: 15.0,
    altitudeAccuracy: 6.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: speed,
    speedAccuracy: 0.0,
  );
}

class _RouteAwareProbe extends StatefulWidget {
  final VoidCallback onPushNext;
  final VoidCallback onPopNext;

  const _RouteAwareProbe({
    required this.onPushNext,
    required this.onPopNext,
  });

  @override
  State<_RouteAwareProbe> createState() => _RouteAwareProbeState();
}

class _RouteAwareProbeState extends State<_RouteAwareProbe> with RouteAware {
  ModalRoute<void>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    if (r is ModalRoute<void> && r != _route) {
      if (_route != null) fulookRouteObserver.unsubscribe(this);
      _route = r;
      fulookRouteObserver.subscribe(this, r);
    }
  }

  @override
  void dispose() {
    fulookRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPushNext() => widget.onPushNext();

  @override
  void didPopNext() => widget.onPopNext();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          ElevatedButton(
            key: const ValueKey('open_dialog_btn'),
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(title: Text('Dialog Title')),
              );
            },
            child: const Text('Open Dialog'),
          ),
          ElevatedButton(
            key: const ValueKey('open_sheet_btn'),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                builder: (_) =>
                    const SizedBox(height: 120, child: Text('Sheet Content')),
              );
            },
            child: const Text('Open Sheet'),
          ),
          ElevatedButton(
            key: const ValueKey('open_page_btn'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('Next Page')),
                ),
              );
            },
            child: const Text('Page'),
          ),
        ],
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocationService.instance.debugResetEnvironmentForTest();
  });

  tearDown(() {
    LocationService.instance.debugResetEnvironmentForTest();
  });

  group('LocationService GPS jump & jitter stabilization', () {
    test('rejects stale non-live fix and coarse cell-tower bounce over live GPS',
        () {
      final loc = LocationService.instance;
      final t0 = DateTime.now();

      final initial = _fix(lat: 21.0285, lng: 105.8542, ts: t0, accuracy: 6.0);
      loc.debugApplyPositionForTest(initial, isLive: true);
      expect(loc.currentPosition?.latitude, closeTo(21.0285, 1e-6));

      // Non-live last-known fix must NEVER overwrite live GPS fix.
      final staleLastKnown = _fix(
        lat: 21.0500,
        lng: 105.8000,
        ts: t0.add(const Duration(seconds: 2)),
        accuracy: 10.0,
      );
      loc.debugApplyPositionForTest(staleLastKnown, isLive: false);
      expect(loc.currentPosition?.latitude, closeTo(21.0285, 1e-6));

      // Coarse cell-tower bounce (>100m accuracy) must be rejected.
      final cellBounce = _fix(
        lat: 21.0330,
        lng: 105.8600,
        ts: t0.add(const Duration(seconds: 3)),
        accuracy: 180.0,
      );
      loc.debugApplyPositionForTest(cellBounce, isLive: true);
      expect(loc.currentPosition?.latitude, closeTo(21.0285, 1e-6));

      // Out-of-order older timestamp (>2s older) must be rejected.
      final outOfOrder = _fix(
        lat: 21.0295,
        lng: 105.8555,
        ts: t0.subtract(const Duration(seconds: 5)),
        accuracy: 6.0,
      );
      loc.debugApplyPositionForTest(outOfOrder, isLive: true);
      expect(loc.currentPosition?.latitude, closeTo(21.0285, 1e-6));
    });

    test('blocks single-frame teleport glitch and accepts 2-hit confirmed move',
        () {
      final loc = LocationService.instance;
      final t0 = DateTime.now();

      loc.debugApplyPositionForTest(
        _fix(lat: 21.0285, lng: 105.8542, ts: t0, accuracy: 8.0),
        isLive: true,
      );

      // Single 500m jump in 2 seconds (~250 m/s > 65 m/s) with worse accuracy -> held.
      loc.debugApplyPositionForTest(
        _fix(
          lat: 21.0330,
          lng: 105.8542,
          ts: t0.add(const Duration(seconds: 2)),
          accuracy: 18.0,
        ),
        isLive: true,
      );
      expect(loc.currentPosition?.latitude, closeTo(21.0285, 1e-6));

      // Second consecutive fix at the new spot -> confirmed and accepted.
      loc.debugApplyPositionForTest(
        _fix(
          lat: 21.03305,
          lng: 105.8542,
          ts: t0.add(const Duration(seconds: 4)),
          accuracy: 16.0,
        ),
        isLive: true,
      );
      expect(loc.currentPosition?.latitude, closeTo(21.03305, 1e-6));
    });

    test('holds stationary micro-drift steady but accepts sharper accuracy fix',
        () {
      final loc = LocationService.instance;
      final t0 = DateTime.now();

      loc.debugApplyPositionForTest(
        _fix(lat: 21.028500, lng: 105.854200, ts: t0, accuracy: 12.0, speed: 0.0),
        isLive: true,
      );

      // ~2.2m stationary jitter with same accuracy -> ignored by deadband.
      loc.debugApplyPositionForTest(
        _fix(
          lat: 21.028520,
          lng: 105.854200,
          ts: t0.add(const Duration(seconds: 2)),
          accuracy: 12.0,
          speed: 0.2,
        ),
        isLive: true,
      );
      expect(loc.currentPosition?.latitude, closeTo(21.028500, 1e-6));

      // Sharper accuracy fix (12m -> 5m) -> accepted immediately.
      loc.debugApplyPositionForTest(
        _fix(
          lat: 21.028515,
          lng: 105.854205,
          ts: t0.add(const Duration(seconds: 4)),
          accuracy: 5.0,
          speed: 0.1,
        ),
        isLive: true,
      );
      expect(loc.currentPosition?.latitude, closeTo(21.028515, 1e-6));
      expect(loc.currentPosition?.accuracy, closeTo(5.0, 1e-6));
    });
  });

  group('FulookPageRouteObserver popup vs page isolation', () {
    testWidgets(
      'ignores Dialog and BottomSheet popups but notifies on PageRoute navigation',
      (tester) async {
        int pushNextCount = 0;
        int popNextCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [fulookRouteObserver],
            home: _RouteAwareProbe(
              onPushNext: () => pushNextCount++,
              onPopNext: () => popNextCount++,
            ),
          ),
        );

        // Open and close Dialog -> MUST NOT pause camera route.
        await tester.tap(find.byKey(const ValueKey('open_dialog_btn')));
        await tester.pumpAndSettle();
        expect(pushNextCount, 0);
        Navigator.of(tester.element(find.text('Dialog Title'))).pop();
        await tester.pumpAndSettle();
        expect(popNextCount, 0);

        // Open and close BottomSheet -> MUST NOT pause camera route.
        await tester.tap(find.byKey(const ValueKey('open_sheet_btn')));
        await tester.pumpAndSettle();
        expect(pushNextCount, 0);
        Navigator.of(tester.element(find.text('Sheet Content'))).pop();
        await tester.pumpAndSettle();
        expect(popNextCount, 0);

        // Push and pop a full PageRoute -> MUST notify didPushNext & didPopNext.
        await tester.tap(find.byKey(const ValueKey('open_page_btn')));
        await tester.pumpAndSettle();
        expect(pushNextCount, 1);
        Navigator.of(tester.element(find.text('Next Page'))).pop();
        await tester.pumpAndSettle();
        expect(popNextCount, 1);
      },
    );
  });

  group('Landscape camera zoom bar visibility', () {
    testWidgets(
      'renders 0.5x/1x zoom controls cleanly in landscape viewport without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(858, 396);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        LocationService.instance.debugSecurityCheckOverride =
            DeviceSecurityCheckResult(checkedAt: DateTime(2026, 12, 24));
        addTearDown(() {
          LocationService.instance.debugSecurityCheckOverride = null;
        });

        CameraScreenDebugBridge? bridge;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildFulookTheme(FulookThemeMode.soft),
            navigatorObservers: [fulookRouteObserver],
            home: CameraScreen(
              key: UniqueKey(),
              debugBridgeCallback: (b) => bridge = b,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        bridge?.enableDemoMode();
        await tester.pump(const Duration(milliseconds: 250));

        final uwFinder = find.text('0.5');
        expect(uwFinder, findsOneWidget);
        expect(find.text('1×'), findsOneWidget);
        final rect = tester.getRect(uwFinder);
        expect(rect.height, greaterThan(10.0));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );
  });

  group('Production hardening regressions (45° scan quad, JPEG APP1/COM order, GPS background pause)', () {
    test('orderCornersClockwise produces a convex quad even on a 45-degree diamond', () {
      final diamond = const [
        Offset(0.5, 0.1),
        Offset(0.9, 0.5),
        Offset(0.5, 0.9),
        Offset(0.1, 0.5),
      ];
      final quad = ScanService.orderCornersClockwise(diamond);
      expect(quad.isConvex, isTrue);
    });

    test('embedFulookMetadataInImageBytes inserts COM after APP1 Exif and round-trips metadata', () {
      // Minimal valid JPEG: SOI (FF D8) + APP1 (FF E1, len 8, "Exif\0\0") + EOI (FF D9)
      final syntheticExifJpeg = Uint8List.fromList(<int>[
        0xFF, 0xD8,
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00,
        0xFF, 0xD9,
      ]);
      final meta = MediaMetadata(
        timestamp: DateTime(2026, 12, 25, 10, 30, 0),
        latitude: 21.0285,
        longitude: 105.8542,
        address: 'Hà Nội',
      );
      final embedded = StorageService.embedFulookMetadataInImageBytes(
        syntheticExifJpeg,
        meta,
      );
      // Bytes 0..1 = SOI (FF D8), Bytes 2..3 = APP1 (FF E1), followed by COM (FF FE)
      expect(embedded[0], 0xFF);
      expect(embedded[1], 0xD8);
      expect(embedded[2], 0xFF);
      expect(embedded[3], 0xE1);
      expect(embedded[12], 0xFF);
      expect(embedded[13], 0xFE);

      final parsed = StorageService.extractFulookMetadataFromImageBytes(embedded);
      expect(parsed, isNotNull);
      expect(parsed!.address, 'Hà Nội');
      expect(parsed.latitude, closeTo(21.0285, 1e-6));
    });

    test('LocationService pauseForBackground and resumeFromBackground toggle cleanly', () {
      final loc = LocationService.instance;
      expect(() => loc.pauseForBackground(), returnsNormally);
      expect(() => loc.pauseForBackground(), returnsNormally);
      expect(() => loc.resumeFromBackground(), returnsNormally);
      expect(() => loc.resumeFromBackground(), returnsNormally);
    });
  });
}
