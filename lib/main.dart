import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/theme/fulook_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Keep app-level orientations flexible for Gallery, Settings, Stamp Studio & Hub
  // (CameraScreen locks portrait while active and restores on navigation/dispose)
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Load offline persisted settings before rendering first frame so the
  // Soft Daylight (#EEF4F9) / Crisp White / Soft Dark theme applies immediately.
  await SettingsController.instance.load();

  SystemChrome.setSystemUIOverlayStyle(
    fulookSystemUiOverlay(SettingsController.instance.settings.themeMode),
  );

  runApp(const FulookApp());
}

/// Root widget wiring FULOOK Offline Pro's live 3-mode Soft Daylight theme
/// system, adaptive SystemUiOverlayStyle, and top-level routes.
class FulookApp extends StatefulWidget {
  const FulookApp({super.key});

  @override
  State<FulookApp> createState() => _FulookAppState();
}

class _FulookAppState extends State<FulookApp> {
  FulookThemeMode? _lastOverlayMode;

  @override
  void initState() {
    super.initState();
    _syncSystemUi(SettingsController.instance.settings.themeMode);
    SettingsController.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    _syncSystemUi(SettingsController.instance.settings.themeMode);
  }

  void _syncSystemUi(FulookThemeMode mode) {
    if (_lastOverlayMode == mode) return;
    _lastOverlayMode = mode;
    SystemChrome.setSystemUIOverlayStyle(fulookSystemUiOverlay(mode));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsController.instance,
      builder: (context, _) {
        final settings = SettingsController.instance.settings;
        final mode = settings.themeMode;
        final themeData = buildFulookTheme(mode);

        return MaterialApp(
          title: 'FULOOK Offline Pro',
          debugShowCheckedModeBanner: false,
          themeMode:
              mode == FulookThemeMode.dark ? ThemeMode.dark : ThemeMode.light,
          theme: themeData,
          darkTheme: themeData,
          home: const CameraScreen(),
          routes: {
            '/camera': (context) => const CameraScreen(),
            '/gallery': (context) => const GalleryScreen(),
            '/settings': (context) => const SettingsScreen(),
            '/offline-hub': (context) => const OfflineHubScreen(),
            '/stamp-studio': (context) => const StampStudioScreen(),
          },
        );
      },
    );
  }
}
