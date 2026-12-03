import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/camera_screen.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/settings_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Set immersive system UI overlays for pitch-black theme
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  // Keep app-level orientations flexible for Gallery & Settings
  // (CameraScreen locks portrait while active and unlocks on navigation/dispose)
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Load offline persisted settings
  await SettingsController.instance.load();

  runApp(const FulookApp());
}

/// Root widget configuring dark aesthetic, routes, and smooth transitions.
class FulookApp extends StatelessWidget {
  const FulookApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fulook',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: _buildDarkTheme(),
      darkTheme: _buildDarkTheme(),
      home: const CameraScreen(),
      routes: {
        '/camera': (context) => const CameraScreen(),
        '/gallery': (context) => const GalleryScreen(),
        '/settings': (context) => const SettingsScreen(),
      },
    );
  }

  ThemeData _buildDarkTheme() {
    const pitchBlack = Color(0xFF000000);
    const surfaceDark = Color(0xFF0F172A);
    const cardDark = Color(0xFF1E293B);
    const cobaltBlue = Color(0xFF2563EB);
    const coralAccent = Color(0xFFF97316);

    final baseTheme = ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: pitchBlack,
      canvasColor: pitchBlack,
    );

    return baseTheme.copyWith(
      scaffoldBackgroundColor: pitchBlack,
      canvasColor: pitchBlack,
      primaryColor: cobaltBlue,
      colorScheme: const ColorScheme.dark(
        primary: cobaltBlue,
        onPrimary: Colors.white,
        secondary: coralAccent,
        onSecondary: Colors.white,
        surface: surfaceDark,
        onSurface: Colors.white,
        surfaceContainerHighest: cardDark,
        outline: Color(0xFF334155),
        error: Color(0xFFEF4444),
        onError: Colors.white,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return const Color(0xFFCBD5E1);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return cobaltBlue;
          return const Color(0xFF334155);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        trackOutlineWidth: WidgetStateProperty.all(0),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surfaceDark,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surfaceDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: pitchBlack,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        iconTheme: IconThemeData(color: Colors.white),
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardDark,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF334155), width: 1),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFF334155),
        thickness: 1,
        space: 1,
      ),
      iconTheme: const IconThemeData(
        color: Colors.white,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF1E293B),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
