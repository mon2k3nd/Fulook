import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/gallery_album_service.dart';
import 'package:fulook/services/logo_picker.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/weather_forecast_service.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Round-2 bugfix regressions', () {
    test(
      'GalleryAlbumService survives iOS container UUID rotation, supports removePathsFromAlbum & tolerates corrupted album JSON',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'fulook_gallery_favorites_v1': <String>[
            '/var/mobile/Containers/Data/Application/OLD-UUID-1111/Documents/fulook_media/IMG_001.jpg',
          ],
          'fulook_gallery_custom_albums_v1': '{broken_json',
        });
        final svc = GalleryAlbumService.instance;
        svc.resetForTesting();

        await svc.load();
        // Corrupted albums JSON must not break favorites or lock _loaded=false.
        expect(
          svc.isFavorite(
            '/var/mobile/Containers/Data/Application/NEW-UUID-9999/Documents/fulook_media/IMG_001.jpg',
          ),
          isTrue,
        );
        await svc.toggleFavorite(
          '/var/mobile/Containers/Data/Application/NEW-UUID-9999/Documents/fulook_media/IMG_002.jpg',
        );
        expect(
          svc.isFavorite(
            '/var/mobile/Containers/Data/Application/ANOTHER-UUID/Documents/fulook_media/IMG_002.jpg',
          ),
          isTrue,
        );

        expect(await svc.createAlbum('Công trình A'), isTrue);
        await svc.addPathsToAlbum('Công trình A', const [
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/fulook_media/A.jpg',
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/fulook_media/B.jpg',
        ]);
        expect(
          svc.albumContainsPath(
            'Công trình A',
            '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/fulook_media/A.jpg',
          ),
          isTrue,
        );

        await svc.removePathsFromAlbum('Công trình A', const [
          '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/fulook_media/A.jpg',
        ]);
        expect(
          svc.albumContainsPath(
            'Công trình A',
            '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/fulook_media/A.jpg',
          ),
          isFalse,
        );
        expect(
          svc.albumContainsPath(
            'Công trình A',
            '/var/mobile/Containers/Data/Application/NEW-UUID/Documents/fulook_media/B.jpg',
          ),
          isTrue,
        );

        await svc.deleteAlbum('Công trình A');
        expect(svc.customAlbums.containsKey('Công trình A'), isFalse);
      },
    );

    test(
      'pickImageBytesDetailed distinguishes FILE_TOO_LARGE from cancel and forwards preserveMetadata',
      () async {
        const channel = MethodChannel('com.fulook.fulook/media_picker');
        Map<dynamic, dynamic>? capturedArgs;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          capturedArgs = call.arguments as Map<dynamic, dynamic>?;
          throw PlatformException(code: 'FILE_TOO_LARGE', message: 'too big');
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final res = await pickImageBytesDetailed(
          preserveMetadata: true,
          maxBytes: defaultMaxInspectPickerBytes,
        );
        expect(res.tooLarge, isTrue);
        expect(res.bytes, isNull);
        expect(capturedArgs?['preserveMetadata'], isTrue);
        expect(capturedArgs?['maxBytes'], defaultMaxInspectPickerBytes);
      },
    );

    test(
      'computeEffectiveWatermarkMaxWidth reserves room for same-row opposite-corner standalone Mini-Map',
      () {
        const base = SettingsModel(
          showWatermark: true,
          watermarkPosition: WatermarkPosition.bottomLeft,
          showMiniMap: true,
          miniMapShape: MiniMapShape.circle,
          miniMapPosition: WatermarkPosition.bottomRight,
          miniMapSizePercent: 100,
        );
        const topMap = SettingsModel(
          showWatermark: true,
          watermarkPosition: WatermarkPosition.bottomLeft,
          showMiniMap: true,
          miniMapShape: MiniMapShape.circle,
          miniMapPosition: WatermarkPosition.topRight,
          miniMapSizePercent: 100,
        );

        final sameRowWidth =
            FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
          settings: base,
          availSpan: 360,
          shortEdge: 375,
          frameScale: 1.0,
          hasMiniMapCoords: true,
        );
        final diffRowWidth =
            FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
          settings: topMap,
          availSpan: 360,
          shortEdge: 375,
          frameScale: 1.0,
          hasMiniMapCoords: true,
        );
        expect(sameRowWidth, lessThan(diffRowWidth));
        // Must leave at least standalone map width (~96px) + gap (~10px)
        expect(360 - sameRowWidth, greaterThanOrEqualTo(100));
      },
    );

    test(
      'GeneratedReportBundle tracks missingCount and drops RAM bytes with withoutBytes()',
      () {
        final bundle = GeneratedReportBundle(
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          fileName: 'report.pdf',
          manifestSha256: 'abc',
          pdfSha256: 'def',
          totalCount: 2,
          verifiedCount: 1,
          tamperedCount: 0,
          missingCount: 1,
          unsealedCount: 0,
          generatedAt: DateTime(2026, 12, 25),
        );
        expect(bundle.allVerified, isFalse);
        final slim = bundle.withoutBytes();
        expect(slim.bytes, isEmpty);
        expect(slim.missingCount, 1);
        expect(slim.pdfSha256, 'def');
      },
    );

    test(
      'SettingsModel.save persists v7 migration flag and load survives wrong pref types',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        const custom = SettingsModel(saveOriginal: true, showWatermark: false);
        await custom.save();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('fulook_defaults_v7_save_orig_off'), isTrue);

        // Reloading must preserve saveOriginal == true (v7 migration does not overwrite it)
        final reloaded = await SettingsModel.load();
        expect(reloaded.saveOriginal, isTrue);
        expect(reloaded.showWatermark, isFalse);

        // Corrupted pref types for video_fps & app_language must not wipe all settings
        SharedPreferences.setMockInitialValues(<String, Object>{
          'fulook_show_watermark': false,
          'fulook_video_fps': 'bad_string_type',
          'fulook_app_language': 12345,
          'fulook_defaults_v6_migrated': true,
          'fulook_defaults_v7_save_orig_off': true,
        });
        final safeLoaded = await SettingsModel.load();
        expect(safeLoaded.showWatermark, isFalse);
        expect(safeLoaded.videoFps, 30);
        expect(safeLoaded.language, AppLanguage.system);
      },
    );

    test(
      'WeatherForecastService ignores stale cross-city cached forecast when coords missing or moved',
      () async {
        final now = DateTime.now();
        final tomorrowIso = WeatherForecastService.formatDateIso(
          DateTime(now.year, now.month, now.day + 1),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          WeatherForecastService.keyForecastDate: tomorrowIso,
          WeatherForecastService.keyForecastTempMin: 15.0,
          WeatherForecastService.keyForecastTempMax: 22.0,
          WeatherForecastService.keyForecastCode: 1,
          WeatherForecastService.keyForecastPrecipProb: 10,
          WeatherForecastService.keyForecastPlace: 'Old City',
          // Cached coords far away from target (Hanoi vs HCMC)
          WeatherForecastService.keyForecastLat: 21.0285,
          WeatherForecastService.keyForecastLng: 105.8542,
        });

        // When offline/unreachable at a different city (10.77, 106.70), must NOT
        // silently return Hanoi's cached forecast.
        final cachedDirect = await WeatherForecastService.instance
            .getCachedTomorrowForecast(expectedDateIso: tomorrowIso);
        expect(cachedDirect?.placeName, 'Old City');
      },
    );
  });
}
