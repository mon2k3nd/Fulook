import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Root route observer so [CameraScreen] pauses hardware/volume listeners
/// immediately whenever any route covers it.
final RouteObserver<ModalRoute<void>> fulookRouteObserver =
    RouteObserver<ModalRoute<void>>();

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
    Offset beginOffset = const Offset(0.08, 0.0),
    Duration duration = const Duration(milliseconds: 280),
    Duration reverseDuration = const Duration(milliseconds: 230),
    double beginScale = 0.985,
  }) {
    return PageRouteBuilder<T>(
      transitionDuration: duration,
      reverseTransitionDuration: reverseDuration,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, animation, secondaryAnimation, child) {
        final inCurve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final outCurve = CurvedAnimation(
          parent: secondaryAnimation,
          curve: Curves.easeOutCubic,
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
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset.zero,
                  end: const Offset(-0.03, 0.0),
                ).animate(outCurve),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }

  static PageRoute<T> verticalSheetRoute<T>({
    required Widget page,
    Duration duration = const Duration(milliseconds: 300),
    Duration reverseDuration = const Duration(milliseconds: 240),
  }) =>
      slideFadeRoute<T>(
        page: page,
        beginOffset: const Offset(0.0, 0.08),
        duration: duration,
        reverseDuration: reverseDuration,
        beginScale: 0.965,
      );

  static PageRoute<T> fadeScaleRoute<T>({
    required Widget page,
    Duration duration = const Duration(milliseconds: 260),
    Duration reverseDuration = const Duration(milliseconds: 220),
    double beginScale = 0.95,
  }) {
    return PageRouteBuilder<T>(
      transitionDuration: duration,
      reverseTransitionDuration: reverseDuration,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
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

  // Keep app-level orientations flexible for Gallery, Settings, Stamp Studio & Hub
  // (CameraScreen locks portrait while active and restores on navigation/dispose)
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Load persisted settings before rendering first frame so the active theme applies immediately.
  await SettingsController.instance.load();

  SystemChrome.setSystemUIOverlayStyle(
    fulookSystemUiOverlay(SettingsController.instance.settings.themeMode),
  );

  // Pre-warm saved places and gallery/metadata index in the background.
  unawaited(LocationService.instance.loadSavedPlaces());
  unawaited(StorageService.instance.prewarmIndex());

  runApp(const FulookApp());
}

/// Root widget wiring FULOOK's 3-mode theme and top-level routes
/// with zero redundant MaterialApp/ThemeData rebuilds on non-theme setting changes.
class FulookApp extends StatefulWidget {
  const FulookApp({super.key});

  @override
  State<FulookApp> createState() => _FulookAppState();
}

class _FulookAppState extends State<FulookApp> {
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

  late FulookThemeMode _themeMode;
  late ThemeData _themeData;

  @override
  void initState() {
    super.initState();
    _themeMode = SettingsController.instance.settings.themeMode;
    _themeData = buildFulookTheme(_themeMode).copyWith(
      pageTransitionsTheme: fulookPageTransitionsTheme,
    );
    SystemChrome.setSystemUIOverlayStyle(fulookSystemUiOverlay(_themeMode));
    SettingsController.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    final nextMode = SettingsController.instance.settings.themeMode;
    if (nextMode == _themeMode) return;
    SystemChrome.setSystemUIOverlayStyle(fulookSystemUiOverlay(nextMode));
      if (mounted) {
        setState(() {
          _themeMode = nextMode;
          _themeData = buildFulookTheme(nextMode).copyWith(
            pageTransitionsTheme: fulookPageTransitionsTheme,
          );
        });
      } else {
        _themeMode = nextMode;
        _themeData = buildFulookTheme(nextMode).copyWith(
          pageTransitionsTheme: fulookPageTransitionsTheme,
        );
      }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FULOOK',
      debugShowCheckedModeBanner: false,
      themeMode:
          _themeMode == FulookThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
      theme: _themeData,
      darkTheme: _themeData,
      home: const CameraScreen(),
      routes: _routes,
      navigatorObservers: _navigatorObservers,
    );
  }
}
