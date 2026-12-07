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
