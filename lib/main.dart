import 'dart:async';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/ad_service.dart';
import 'package:fulook/services/daily_reminder_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/permission_coordinator.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/screen_guard_service.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_intro_overlay.dart';
import 'package:fulook/widgets/fulook_seasonal_icon_banner.dart';

/// Route observer that notifies [RouteAware] pages only when another full
/// [PageRoute] is pushed/popped over them — ignoring transient dialogs and
/// modal bottom sheets ([PopupRoute]) so [CameraScreen] does not tear down
/// its live camera session while an in-camera sheet or paywall is open.
class FulookPageRouteObserver extends RouteObserver<ModalRoute<void>> {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute<dynamic>) return;
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute<dynamic>) return;
    super.didPop(route, previousRoute);
  }
}

/// Root route observer so [CameraScreen] pauses hardware/volume listeners
/// immediately whenever another full page route covers it.
final RouteObserver<ModalRoute<void>> fulookRouteObserver =
    FulookPageRouteObserver();

/// Canonical Hero tags shared across Camera, Gallery, Settings, Stamp Studio & Hub.
abstract final class FulookHeroTags {
  /// Matches both Camera's gallery thumbnail (when `_latestPhotoOnlyPath` is set)
  /// and GalleryScreen grid/viewer Hero tags (`gallery_photo_<path>`).
  static String photoHeroTag(String path) => 'gallery_photo_$path';

  /// Shared preview Hero between SettingsScreen's live preview and StampStudioScreen.
  static const String settingsToStudioPreview =
      'fulook_settings_studio_preview';

  /// Shared Hero for SettingsScreen's GPS & Vệ tinh row -> OfflineHubScreen header/card.
  static const String settingsToHubCard = 'fulook_settings_hub_card';

  /// Optional Hero for CameraScreen settings icon -> SettingsScreen header.
  static const String cameraToSettingsBtn = 'fulook_camera_settings_btn';

  /// Optional Hero for CameraScreen -> StampStudioScreen preview transition.
  static const String cameraToStudioCard = 'fulook_camera_studio_card';
}

/// Shared, physics-tuned smooth page transitions for all FULOOK screens.
abstract final class FulookTransitions {
  static PageRoute<T> slideFadeRoute<T>({
    required Widget page,
    Offset beginOffset = const Offset(0.06, 0.0),
    Duration duration = const Duration(milliseconds: 240),
    Duration reverseDuration = const Duration(milliseconds: 200),
    double beginScale = 0.985,
  }) {
    if (!kIsWeb && Platform.isIOS) {
      return CupertinoPageRoute<T>(builder: (_) => page);
    }
    return PageRouteBuilder<T>(
      transitionDuration: duration,
      reverseTransitionDuration: reverseDuration,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, animation, _, child) {
        final inCurve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutQuart,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: beginOffset,
            end: Offset.zero,
          ).animate(inCurve),
          child: FadeTransition(
            opacity: inCurve,
            child: ScaleTransition(
              scale: Tween<double>(begin: beginScale, end: 1.0).animate(inCurve),
              child: child,
            ),
          ),
        );
      },
    );
  }

  static PageRoute<T> verticalSheetRoute<T>({
    required Widget page,
    Duration duration = const Duration(milliseconds: 260),
    Duration reverseDuration = const Duration(milliseconds: 210),
  }) =>
      slideFadeRoute<T>(
        page: page,
        beginOffset: const Offset(0.0, 0.06),
        duration: duration,
        reverseDuration: reverseDuration,
        beginScale: 0.975,
      );

  static PageRoute<T> fadeScaleRoute<T>({
    required Widget page,
    Duration duration = const Duration(milliseconds: 230),
    Duration reverseDuration = const Duration(milliseconds: 190),
    double beginScale = 0.96,
  }) {
    if (!kIsWeb && Platform.isIOS) {
      return CupertinoPageRoute<T>(builder: (_) => page);
    }
    return PageRouteBuilder<T>(
      transitionDuration: duration,
      reverseTransitionDuration: reverseDuration,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutQuart,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: beginScale, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Bound decoded image cache so gallery/thumbnails stay snappy without risking Android LMK kills.
  PaintingBinding.instance.imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 48 << 20;

  final launchViews = WidgetsBinding.instance.platformDispatcher.views;
  final isWideLaunchViewport = launchViews.isNotEmpty &&
      launchViews.first.devicePixelRatio > 0 &&
      !launchViews.first.physicalSize.isEmpty &&
      (launchViews.first.physicalSize.shortestSide /
              launchViews.first.devicePixelRatio) >=
          600.0;

  await Future.wait<void>([
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
    // Start portrait-locked on phones (CameraScreen is root) so launching while
    // tilted sideways on iOS never flashes a landscape camera frame; secondary
    // screens (Gallery, Settings, Stamp Studio, Hub) unlock landscape on push.
    SystemChrome.setPreferredOrientations(
      (!kIsWeb && Platform.isIOS && !isWideLaunchViewport)
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.portraitUp,
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    ),
    // Load persisted settings before rendering first frame so the active theme applies immediately.
    SettingsController.instance.load(),
  ]);
  // Defer store billing & AdMob SDK init slightly after first frame so Activity & Camera launch cleanly.
  unawaited(
    ProService.instance.load().catchError((Object e, StackTrace _) {
      debugPrint('ProService.load error: $e');
    }),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      unawaited(
        AdService.instance.initialize().catchError((Object e, StackTrace _) {
          debugPrint('AdService.initialize error: $e');
        }),
      );
    });
  });

  SystemChrome.setSystemUIOverlayStyle(
    fulookSystemUiOverlay(SettingsController.instance.settings.themeMode),
  );

  // Pre-warm saved places and gallery/metadata index in the background.
  unawaited(
    LocationService.instance.loadSavedPlaces().catchError((Object e, StackTrace _) {
      debugPrint('LocationService.loadSavedPlaces error: $e');
    }),
  );
  unawaited(
    StorageService.instance.prewarmIndex().catchError((Object e, StackTrace _) {
      debugPrint('StorageService.prewarmIndex error: $e');
    }),
  );
  unawaited(
    PermissionCoordinator.instance.onAppLaunched().catchError((
      Object e,
      StackTrace _,
    ) {
      debugPrint('PermissionCoordinator.onAppLaunched error: $e');
      return 1;
    }),
  );
  unawaited(
    DailyReminderService.instance
        .initialize()
        .then((_) => DailyReminderService.instance.refreshAndReschedule())
        .catchError((Object e, StackTrace _) {
      debugPrint('DailyReminderService.initialize error: $e');
    }),
  );
  unawaited(
    SeasonalIconService.instance.initializeAndSync().catchError((
      Object e,
      StackTrace _,
    ) {
      debugPrint('SeasonalIconService.initializeAndSync error: $e');
    }),
  );

  runApp(const FulookApp());
}

/// Root widget wiring FULOOK's 3-mode theme and top-level routes
/// with zero redundant MaterialApp/ThemeData rebuilds on non-theme setting changes.
class FulookApp extends StatefulWidget {
  const FulookApp({super.key});

  @override
  State<FulookApp> createState() => _FulookAppState();
}

class _FulookAppState extends State<FulookApp> with WidgetsBindingObserver {
  static final Map<String, WidgetBuilder> _routes = {
    '/camera': (_) => const CameraScreen(),
    '/gallery': (_) => const GalleryScreen(),
    '/settings': (_) => const SettingsScreen(),
    '/offline-hub': (_) => const OfflineHubScreen(),
    '/stamp-studio': (_) => const StampStudioScreen(),
  };
  static final List<NavigatorObserver> _navigatorObservers = [
    fulookRouteObserver,
  ];

  static const MethodChannel _iosKeepScreenOnCh = MethodChannel(
    'com.fulook.fulook/camera_lens',
  );
  static const MethodChannel _androidKeepScreenOnCh = MethodChannel(
    'com.fulook.fulook/volume_shutter_ctrl',
  );

  Future<void> _setAppKeepScreenOn(bool enabled) async {
    if (kIsWeb || (!Platform.isIOS && !Platform.isAndroid)) return;
    try {
      final ch = Platform.isIOS ? _iosKeepScreenOnCh : _androidKeepScreenOnCh;
      await ch.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {}
  }

  late FulookThemeMode _themeMode;
  late ThemeData _themeData;
  late AppLanguage _language;

  @override
  void initState() {
    super.initState();
    _themeMode = SettingsController.instance.settings.themeMode;
    _language = SettingsController.instance.settings.language;
    _themeData = buildFulookTheme(_themeMode).copyWith(
      pageTransitionsTheme: fulookPageTransitionsTheme,
    );
    SystemChrome.setSystemUIOverlayStyle(fulookSystemUiOverlay(_themeMode));
    SettingsController.instance.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_setAppKeepScreenOn(true));
        ScreenGuardService.instance.start();
      }
    });
  }

  @override
  void dispose() {
    unawaited(_setAppKeepScreenOn(false));
    WidgetsBinding.instance.removeObserver(this);
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    WatermarkService.trimMemoryCaches();
    MapTileCacheService.instance.trimMemoryCache();
    GalleryScreen.trimMemoryCaches();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      unawaited(_setAppKeepScreenOn(false));
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_setAppKeepScreenOn(false));
      LocationService.instance.pauseForBackground();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_setAppKeepScreenOn(true));
      unawaited(ScreenGuardService.instance.syncNow(force: true));
      LocationService.instance.resumeFromBackground();
      unawaited(
        DailyReminderService.instance.refreshAndReschedule().catchError((
          Object e,
          StackTrace _,
        ) {
          debugPrint('DailyReminderService.refreshAndReschedule error: $e');
        }),
      );
      unawaited(
        SeasonalIconService.instance.initializeAndSync().catchError((
          Object e,
          StackTrace _,
        ) {
          debugPrint('SeasonalIconService.initializeAndSync error: $e');
        }),
      );
      unawaited(
        ProService.instance.verifyEntitlementIfNeeded().catchError((
          Object e,
          StackTrace _,
        ) {
          debugPrint('ProService.verifyEntitlementIfNeeded error: $e');
        }),
      );
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_language == AppLanguage.system) {
      final sysLocale = (locales != null && locales.isNotEmpty)
          ? locales.first
          : View.of(context).platformDispatcher.locale;
      AppStrings.updateFromLanguage(_language, sysLocale);
      unawaited(AppStrings.syncResolvedLanguageToPrefs());
      if (mounted) setState(() {});
    }
  }

  void _onSettingsChanged() {
    final s = SettingsController.instance.settings;
    final nextMode = s.themeMode;
    final nextLang = s.language;
    if (nextMode == _themeMode && nextLang == _language) return;
    if (nextMode != _themeMode) {
      SystemChrome.setSystemUIOverlayStyle(fulookSystemUiOverlay(nextMode));
    }
    if (nextLang != _language) {
      final sysLocale = mounted
          ? View.of(context).platformDispatcher.locale
          : null;
      AppStrings.updateFromLanguage(nextLang, sysLocale);
    }
    if (mounted) {
      setState(() {
        _themeMode = nextMode;
        _language = nextLang;
        _themeData = buildFulookTheme(nextMode).copyWith(
          pageTransitionsTheme: fulookPageTransitionsTheme,
        );
      });
    } else {
      _themeMode = nextMode;
      _language = nextLang;
      _themeData = buildFulookTheme(nextMode).copyWith(
        pageTransitionsTheme: fulookPageTransitionsTheme,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    AppStrings.updateFromLanguage(
      _language,
      View.of(context).platformDispatcher.locale,
    );
    return MaterialApp(
      title: 'Fulook',
      debugShowCheckedModeBanner: false,
      locale: switch (_language) {
        AppLanguage.vi => const Locale('vi'),
        AppLanguage.en => const Locale('en'),
        AppLanguage.zh => const Locale('zh'),
        AppLanguage.ja => const Locale('ja'),
        AppLanguage.ko => const Locale('ko'),
        AppLanguage.fr => const Locale('fr'),
        AppLanguage.es => const Locale('es'),
        AppLanguage.system => null,
      },
      supportedLocales: const [
        Locale('en'),
        Locale('vi'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
        Locale('ja'),
        Locale('ko'),
        Locale('fr'),
        Locale('es'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode:
          _themeMode == FulookThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
      theme: _themeData,
      darkTheme: _themeData,
      builder: (context, child) => FulookSeasonalIconBannerHost(
        child: child ?? const SizedBox.shrink(),
      ),
      home: FulookIntroOverlay(
        themeMode: _themeMode,
        child: const CameraScreen(),
      ),
      routes: _routes,
      navigatorObservers: _navigatorObservers,
    );
  }
}
