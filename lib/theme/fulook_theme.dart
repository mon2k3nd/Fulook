import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/app_strings.dart';

/// Visual themes for FULOOK.
/// Default is [FulookThemeMode.soft] ("Sáng dịu" Soft Daylight).
enum FulookThemeMode {
  soft,
  white,
  dark;

  String get displayName {
    switch (this) {
      case FulookThemeMode.soft:
        return AppStrings.t('Sáng dịu', 'Soft');
      case FulookThemeMode.white:
        return AppStrings.t('Sáng trắng', 'Light');
      case FulookThemeMode.dark:
        return AppStrings.t('Tối dịu', 'Dark');
    }
  }

  bool get isDark => this == FulookThemeMode.dark;
}

/// Design-system color tokens exposed via `context.fulook`.
@immutable
class FulookColors extends ThemeExtension<FulookColors> {
  final Color bgChrome;
  final Color bgElevated;
  final Color bgCard;
  final Color bgControl;
  final Color sky;
  final Color skyDeep;
  final Color skyText;
  final Color skyTint;
  final Color ink;
  final Color ink2;
  final Color muted;
  final Color hairline;
  final Color shutterCore;
  final Color shutterBorder;
  final Color dialFade;
  final bool isDark;

  const FulookColors({
    required this.bgChrome,
    required this.bgElevated,
    required this.bgCard,
    required this.bgControl,
    required this.sky,
    required this.skyDeep,
    required this.skyText,
    required this.skyTint,
    required this.ink,
    required this.ink2,
    required this.muted,
    required this.hairline,
    required this.shutterCore,
    required this.shutterBorder,
    required this.dialFade,
    required this.isDark,
  });

  /// Soft Daylight (default): warm alabaster / eye-comfort paper canvas.
  static const FulookColors soft = FulookColors(
    bgChrome: Color(0xFFF6F1E7),
    bgElevated: Color(0xFFFDFBF7),
    bgCard: Color(0xFFFDFBF7),
    bgControl: Color(0xFFEBE4D6),
    sky: Color(0xFFFDFBF7),
    skyDeep: Color(0xFF292524),
    skyText: Color(0xFF292524),
    skyTint: Color(0xFFEDE6D8),
    ink: Color(0xFF1C1917),
    ink2: Color(0xFF57534E),
    muted: Color(0xFF8C8479),
    hairline: Color(0x181C1917),
    shutterCore: Color(0xFFFDFBF7),
    shutterBorder: Color(0xFFC8BFB0),
    dialFade: Color(0xFFF6F1E7),
    isDark: false,
  );

  /// Crisp White: `#FFFFFF` unified pure daylight canvas.
  static const FulookColors white = FulookColors(
    bgChrome: Color(0xFFFFFFFF),
    bgElevated: Color(0xFFFFFFFF),
    bgCard: Color(0xFFFFFFFF),
    bgControl: Color(0xFFF4F4F5),
    sky: Color(0xFFFFFFFF),
    skyDeep: Color(0xFF0F172A),
    skyText: Color(0xFF0F172A),
    skyTint: Color(0xFFF4F4F5),
    ink: Color(0xFF0F172A),
    ink2: Color(0xFF475569),
    muted: Color(0xFF94A3B8),
    hairline: Color(0x140F172A),
    shutterCore: Color(0xFFFFFFFF),
    shutterBorder: Color(0xFFD4D4D8),
    dialFade: Color(0xFFFFFFFF),
    isDark: false,
  );

  /// Soft Dark: `#0E141B` unified low-glare dark canvas with high-contrast text.
  static const FulookColors dark = FulookColors(
    bgChrome: Color(0xFF0E141B),
    bgElevated: Color(0xFF131B25),
    bgCard: Color(0xFF1B2633),
    bgControl: Color(0xFF223042),
    sky: Color(0xFFFFFFFF),
    skyDeep: Color(0xFFFFFFFF),
    skyText: Color(0xFFFFFFFF),
    skyTint: Color(0x2EFFFFFF),
    ink: Color(0xFFF8FAFC),
    ink2: Color(0xFFCBD5E1),
    muted: Color(0xFF94A3B8),
    hairline: Color(0x24FFFFFF),
    shutterCore: Color(0xFFFFFFFF),
    shutterBorder: Color(0xB3FFFFFF),
    dialFade: Color(0xFF0E141B),
    isDark: true,
  );

  /// Resolve the [FulookColors] palette for a given [FulookThemeMode].
  static FulookColors forMode(FulookThemeMode mode) {
    switch (mode) {
      case FulookThemeMode.soft:
        return soft;
      case FulookThemeMode.white:
        return white;
      case FulookThemeMode.dark:
        return dark;
    }
  }

  /// Convenience semantic aliases derived from the core palette.
  Color get onAccent =>
      skyDeep.computeLuminance() > 0.6 ? bgChrome : Colors.white;
  Color get zoomActiveBg => skyTint;
  Color get emerald =>
      isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
  Color get emeraldTint =>
      isDark ? const Color(0x2610B981) : const Color(0xFFD1FAE5);
  Color get danger => const Color(0xFFEF4444);
  Color get dangerTint =>
      isDark ? const Color(0x29EF4444) : const Color(0xFFFEE2E2);
  Color get warning =>
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

  @override
  FulookColors copyWith({
    Color? bgChrome,
    Color? bgElevated,
    Color? bgCard,
    Color? bgControl,
    Color? sky,
    Color? skyDeep,
    Color? skyText,
    Color? skyTint,
    Color? ink,
    Color? ink2,
    Color? muted,
    Color? hairline,
    Color? shutterCore,
    Color? shutterBorder,
    Color? dialFade,
    bool? isDark,
  }) {
    return FulookColors(
      bgChrome: bgChrome ?? this.bgChrome,
      bgElevated: bgElevated ?? this.bgElevated,
      bgCard: bgCard ?? this.bgCard,
      bgControl: bgControl ?? this.bgControl,
      sky: sky ?? this.sky,
      skyDeep: skyDeep ?? this.skyDeep,
      skyText: skyText ?? this.skyText,
      skyTint: skyTint ?? this.skyTint,
      ink: ink ?? this.ink,
      ink2: ink2 ?? this.ink2,
      muted: muted ?? this.muted,
      hairline: hairline ?? this.hairline,
      shutterCore: shutterCore ?? this.shutterCore,
      shutterBorder: shutterBorder ?? this.shutterBorder,
      dialFade: dialFade ?? this.dialFade,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  FulookColors lerp(ThemeExtension<FulookColors>? other, double t) {
    if (other is! FulookColors) return this;
    return FulookColors(
      bgChrome: Color.lerp(bgChrome, other.bgChrome, t) ?? bgChrome,
      bgElevated: Color.lerp(bgElevated, other.bgElevated, t) ?? bgElevated,
      bgCard: Color.lerp(bgCard, other.bgCard, t) ?? bgCard,
      bgControl: Color.lerp(bgControl, other.bgControl, t) ?? bgControl,
      sky: Color.lerp(sky, other.sky, t) ?? sky,
      skyDeep: Color.lerp(skyDeep, other.skyDeep, t) ?? skyDeep,
      skyText: Color.lerp(skyText, other.skyText, t) ?? skyText,
      skyTint: Color.lerp(skyTint, other.skyTint, t) ?? skyTint,
      ink: Color.lerp(ink, other.ink, t) ?? ink,
      ink2: Color.lerp(ink2, other.ink2, t) ?? ink2,
      muted: Color.lerp(muted, other.muted, t) ?? muted,
      hairline: Color.lerp(hairline, other.hairline, t) ?? hairline,
      shutterCore: Color.lerp(shutterCore, other.shutterCore, t) ?? shutterCore,
      shutterBorder:
          Color.lerp(shutterBorder, other.shutterBorder, t) ?? shutterBorder,
      dialFade: Color.lerp(dialFade, other.dialFade, t) ?? dialFade,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

/// Convenient BuildContext accessor for FULOOK design tokens.
extension FulookThemeContext on BuildContext {
  FulookColors get fulook =>
      Theme.of(this).extension<FulookColors>() ?? FulookColors.soft;
}

/// Matching system status bar & navigation bar overlay style for each theme.
/// Dark icons on light `soft`/`white` chrome; light icons on `dark` chrome.
SystemUiOverlayStyle fulookSystemUiOverlay(FulookThemeMode mode) {
  final colors = FulookColors.forMode(mode);
  if (colors.isDark) {
    return const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    );
  }
  return const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
  );
}

/// Smooth cross-platform slide+fade page transition builder.
class FulookSmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const FulookSmoothPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0.16, 0.0),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(
        opacity: curved,
        child: child,
      ),
    );
  }
}

/// Smooth cross-platform page transitions for screen pushes/pops.
/// Uses native [CupertinoPageTransitionsBuilder] on Apple platforms so iPhone's
/// interactive left-edge swipe-back gesture works across all routes.
const PageTransitionsTheme fulookPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: FulookSmoothPageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.windows: FulookSmoothPageTransitionsBuilder(),
    TargetPlatform.linux: FulookSmoothPageTransitionsBuilder(),
    TargetPlatform.fuchsia: FulookSmoothPageTransitionsBuilder(),
  },
);

/// Build the complete Material 3 [ThemeData] for a given [FulookThemeMode].
ThemeData buildFulookTheme(FulookThemeMode mode) {
  final c = FulookColors.forMode(mode);
  final brightness = c.isDark ? Brightness.dark : Brightness.light;
  final overlayStyle = fulookSystemUiOverlay(mode);

  final colorScheme = c.isDark
      ? ColorScheme.dark(
          primary: c.skyDeep,
          onPrimary: const Color(0xFF0E141B),
          secondary: c.sky,
          onSecondary: const Color(0xFF0E141B),
          surface: c.bgCard,
          onSurface: c.ink,
          surfaceContainerHighest: c.bgControl,
          outline: c.hairline,
          error: c.danger,
          onError: Colors.white,
        )
      : ColorScheme.light(
          primary: c.skyDeep,
          onPrimary: Colors.white,
          secondary: c.sky,
          onSecondary: c.sky.computeLuminance() > 0.6 ? c.ink : Colors.white,
          surface: c.bgCard,
          onSurface: c.ink,
          surfaceContainerHighest: c.bgControl,
          outline: c.hairline,
          error: c.danger,
          onError: Colors.white,
        );

  return ThemeData(
    brightness: brightness,
    useMaterial3: true,
    scaffoldBackgroundColor: c.bgChrome,
    canvasColor: c.bgChrome,
    primaryColor: c.skyDeep,
    colorScheme: colorScheme,
    pageTransitionsTheme: fulookPageTransitionsTheme,
    extensions: <ThemeExtension<dynamic>>[c],
    appBarTheme: AppBarTheme(
      backgroundColor: c.bgChrome,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      systemOverlayStyle: overlayStyle,
      iconTheme: IconThemeData(color: c.ink),
      titleTextStyle: TextStyle(
        color: c.ink,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
    ),
    cardTheme: CardThemeData(
      color: c.bgCard,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: c.hairline,
      thickness: 1,
      space: 1,
    ),
    iconTheme: IconThemeData(color: c.ink),
    textTheme: (c.isDark ? Typography.whiteCupertino : Typography.blackCupertino)
        .apply(
      bodyColor: c.ink,
      displayColor: c.ink,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.skyDeep,
      inactiveTrackColor: c.bgControl,
      thumbColor: c.skyDeep,
      overlayColor: c.sky.withValues(alpha: 0.16),
      trackHeight: 4,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.bgControl,
      hintStyle: TextStyle(color: c.muted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: c.skyDeep, width: 1.4),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bgChrome,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: c.bgChrome,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.bgCard,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      titleTextStyle: TextStyle(
        color: c.ink,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(
        color: c.ink2,
        fontSize: 14,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.isDark ? const Color(0xFF1E293B) : const Color(0xFF0F172A),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Crisp iOS-style pill toggle switch (`44×26`, `22×22` white shadow knob, 240ms).
class FulookIosSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final double scale;

  const FulookIosSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.scale = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final s = scale.clamp(0.6, 1.5);
    final width = 44.0 * s;
    final height = 26.0 * s;
    final knobSize = 22.0 * s;
    final pad = 2.0 * s;
    final enabled = onChanged != null;

    return Semantics(
      toggled: value,
      enabled: enabled,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onChanged!(!value);
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: width,
            height: height,
            padding: EdgeInsets.all(pad),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(height / 2),
              color: value ? c.skyDeep : c.bgControl,
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (c.isDark && value) ? c.bgChrome : Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.16),
                      blurRadius: 4 * s,
                      offset: Offset(0, 1.5 * s),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 1 * s,
                      offset: Offset(0, 0.5 * s),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
