# Fulook Android Release R8 / ProGuard keep rules

# Keep native MethodChannel / EventChannel bridges and app entrypoints
-keep class com.fulook.fulook.** { *; }

# Keep AndroidX Core Location Altitude (EGM96 geoid MSL conversion)
-keep class androidx.core.location.altitude.** { *; }

# Keep Media3 Transformer / Effect classes used for video watermark burn-in
-keep class androidx.media3.transformer.** { *; }
-keep class androidx.media3.effect.** { *; }
-keep class androidx.media3.common.** { *; }

# Keep Flutter wrapper & JNI classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
