import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/gallery/offline_map_view.dart';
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

Uint8List _makeFakeOsmTilePng() {
  final tile = img.Image(width: 256, height: 256);
  img.fill(tile, color: img.ColorRgb8(226, 232, 240));
  img.fillRect(
    tile,
    x1: 0,
    y1: 118,
    x2: 255,
    y2: 138,
    color: img.ColorRgb8(255, 255, 255),
  );
  return Uint8List.fromList(img.encodePng(tile));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List fakeTilePng;

  setUpAll(() {
    fakeTilePng = _makeFakeOsmTilePng();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    MapTileCacheService.instance.debugResetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.fulook.fulook/integrity'),
      (call) async => null,
    );
  });

  tearDown(() {
    MapTileCacheService.instance.debugResetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.fulook.fulook/integrity'),
      null,
    );
  });

  group('MapTileCacheService Web Mercator & persistent offline disk cache', () {
    test('latLngToTile, tileBounds, selectZoomForBounds & visibleTilesForViewport align', () {
      const hanoiLat = 21.0285;
      const hanoiLng = 105.8542;
      final tile = MapTileCacheService.latLngToTile(hanoiLat, hanoiLng, 14);
      final bounds = MapTileCacheService.tileBounds(tile.z, tile.x, tile.y);

      expect(hanoiLat >= bounds.south && hanoiLat <= bounds.north, isTrue);
      expect(hanoiLng >= bounds.west && hanoiLng <= bounds.east, isTrue);

      final singlePtZoom = MapTileCacheService.selectZoomForBounds(
        minLat: hanoiLat,
        maxLat: hanoiLat,
        minLng: hanoiLng,
        maxLng: hanoiLng,
        viewportSize: const Size(396, 600),
      );
      expect(singlePtZoom, 15);

      final countryZoom = MapTileCacheService.selectZoomForBounds(
        minLat: 10.7769,
        maxLat: 21.0285,
        minLng: 105.8542,
        maxLng: 106.7008,
        viewportSize: const Size(396, 600),
      );
      expect(countryZoom, inInclusiveRange(4, 7));

      final visible = MapTileCacheService.visibleTilesForViewport(
        centerLat: hanoiLat,
        centerLng: hanoiLng,
        zoom: 14,
        viewportSize: const Size(396, 600),
      );
      expect(visible, isNotEmpty);
      expect(visible.any((t) => t.coord == tile), isTrue);
    });

    test('persists fetched tiles on disk and serves them offline when network is unavailable', () async {
      final tempDir = await Directory.systemTemp.createTemp('fulook_tiles_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final service = MapTileCacheService.instance;
      service.debugCacheDirectory = tempDir;
      int fetchCount = 0;
      service.debugTileFetcher = (z, x, y) async {
        fetchCount++;
        return fakeTilePng;
      };

      final first = await service.getTileBytes(14, 13008, 7220);
      expect(first, equals(fakeTilePng));
      expect(fetchCount, 1);

      final cachedFile = File(
        '${tempDir.path}${Platform.pathSeparator}14${Platform.pathSeparator}13008${Platform.pathSeparator}7220.png',
      );
      expect(await cachedFile.exists(), isTrue);

      // Clear memory cache and simulate offline (fetcher returns null):
      // disk cache must still return exact cached bytes offline!
      service.debugResetForTest();
      service.debugCacheDirectory = tempDir;
      service.debugTileFetcher = (z, x, y) async => null;

      final offlineBytes = await service.getTileBytes(14, 13008, 7220);
      expect(offlineBytes, equals(fakeTilePng));

      // Uncached coordinate when offline cleanly returns null without throwing.
      final missing = await service.getTileBytes(14, 13009, 7221);
      expect(missing, isNull);
    });
  });

  group('OfflineMapView tile layer, grid fallback & pin callout', () {
    testWidgets('renders OSM tiles & attribution when cached and falls back cleanly when uncached', (tester) async {
      _setViewport(tester, const Size(396, 858));
      final photoFile = File('C:/fake/hanoi_01.jpg');
      final meta = MediaMetadata(
        timestamp: DateTime(2026, 12, 8, 10, 30),
        latitude: 21.0285,
        longitude: 105.8542,
        address: 'Hoàn Kiếm, Hà Nội',
        appName: 'FULOOK',
        showAppName: true,
        customNote: '',
        showCustomNote: false,
        watermarkPosition: WatermarkPosition.bottomLeft,
        burnedIn: true,
      );

      // 1. Offline uncached: grid fallback renders pins cleanly without OSM attribution
      MapTileCacheService.instance.debugTileFetcher = (z, x, y) async => null;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Scaffold(
            body: OfflineMapView(
              mediaFiles: [photoFile],
              metadataByPath: {photoFile.path: meta},
              coordinateFormat: CoordinateFormat.dec,
              safePadding: EdgeInsets.zero,
              onRefresh: () async {},
              onOpenMedia: (_) {},
              photoThumbnailBuilder: (_, {width, height, cacheWidth}) =>
                  const SizedBox(),
              locationLabelBuilder: (_, _) => 'Hoàn Kiếm',
              fileNameBuilder: (_) => 'hanoi_01.jpg',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('1 điểm GPS'), findsOneWidget);
      expect(find.text('Hoàn Kiếm'), findsOneWidget);
      expect(find.byKey(const ValueKey('offline_map_osm_attribution')), findsNothing);

      // 2. Cached/fetched OSM tiles render underneath pins + show attribution + pin tap opens callout
      MapTileCacheService.instance.debugResetForTest();
      final tempDir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('fulook_map_ui_'),
      ))!;
      addTearDown(() async {
        PaintingBinding.instance.imageCache.clear();
        await tester.runAsync(() async {
          if (await tempDir.exists()) {
            try {
              await tempDir.delete(recursive: true);
            } on FileSystemException {
              // Windows may briefly retain a file handle on recently decoded tile images.
            }
          }
        });
      });
      MapTileCacheService.instance.debugCacheDirectory = tempDir;
      MapTileCacheService.instance.debugTileFetcher =
          (z, x, y) async => fakeTilePng;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildFulookTheme(FulookThemeMode.soft),
          home: Scaffold(
            body: OfflineMapView(
              key: UniqueKey(),
              mediaFiles: [photoFile],
              metadataByPath: {photoFile.path: meta},
              coordinateFormat: CoordinateFormat.dec,
              safePadding: EdgeInsets.zero,
              onRefresh: () async {},
              onOpenMedia: (_) {},
              photoThumbnailBuilder: (_, {width, height, cacheWidth}) =>
                  const SizedBox(),
              locationLabelBuilder: (_, _) => 'Hoàn Kiếm',
              fileNameBuilder: (_) => 'hanoi_01.jpg',
            ),
          ),
        ),
      );
      for (int i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find
            .byKey(const ValueKey('offline_map_osm_attribution'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.byKey(const ValueKey('offline_map_osm_attribution')),
        findsOneWidget,
      );
      expect(find.text('© OpenStreetMap'), findsOneWidget);

      await tester.tap(find.text('Hoàn Kiếm'));
      await tester.pump();
      expect(find.text('Xem'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('map_callout_open_maps_btn')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
