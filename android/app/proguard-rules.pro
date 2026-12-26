# Fulook Android Release R8 / ProGuard keep rules

# Preserve line numbers & generic signatures for Play Console crash symbolication & reflection
-keepattributes SourceFile,LineNumberTable,Signature,InnerClasses,EnclosingMethod
-renamesourcefileattribute SourceFile

# Honor @Keep annotations across app & plugins
-keep @androidx.annotation.Keep class * { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <fields>;
    @androidx.annotation.Keep <methods>;
}

# Keep native MethodChannel / EventChannel bridges and app entrypoints
-keep class com.fulook.fulook.** { *; }

# Keep AndroidX Core Location Altitude (EGM96 geoid MSL conversion)
-keep class androidx.core.location.altitude.** { *; }

# Keep CameraX (camera_android_camerax) classes
-keep class androidx.camera.** { *; }

# Keep Jetpack WindowManager & OEM WindowExtensions reflection classes (Fulook Fold V2)
-keep class androidx.window.layout.** { *; }
-keep class androidx.window.area.** { *; }
-keep class androidx.window.core.** { *; }
-keep class androidx.window.extensions.** { *; }
-dontwarn androidx.window.extensions.**

# Keep Media3 Transformer / Effect / ExoPlayer classes (video watermark burn-in & video_player_android)
-keep class androidx.media3.transformer.** { *; }
-keep class androidx.media3.effect.** { *; }
-keep class androidx.media3.common.** { *; }
-keep class androidx.media3.exoplayer.** { *; }

# Keep Flutter engine, wrapper, JNI, and io.flutter.plugins.* (camerax, lifecycle,
# inapppurchase, pathprovider, sharedpreferences, videoplayer, webviewflutter, googlemobileads)
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep WebView JS interfaces used by webview_flutter_android / AdMob
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Keep non-io.flutter.plugins native plugin packages (gal, geolocator, permission_handler,
# package_info_plus, share_plus, jni, jni_flutter)
-keep class studio.midoridesign.gal.** { *; }
-keep class com.baseflow.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

# Keep Google Mobile Ads (AdMob) & UMP consent SDK
-keep class com.google.android.gms.ads.** { *; }
-keep class com.google.android.ump.** { *; }
-keep class com.google.ads.** { *; }
-dontwarn com.google.android.gms.ads.**

# Keep AndroidX Room, WorkManager & App Startup (used by Google Mobile Ads / WorkDatabase_Impl reflection)
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class androidx.room.** { *; }
-keep class androidx.work.** { *; }
-keep class androidx.startup.** { *; }
-keep class * extends androidx.work.Worker
-keep class * extends androidx.work.ListenableWorker
-keep class * extends androidx.work.InputMerger

# Keep AndroidX DataStore & Protobuf (used by shared_preferences_android)
-keep class androidx.datastore.** { *; }
-keep class * extends com.google.protobuf.GeneratedMessageLite { *; }

# Keep Google Play Billing (in_app_purchase) classes
-keep class com.android.billingclient.** { *; }
-dontwarn com.android.billingclient.**

# Keep Google Play In-App Updates (com.google.android.play:app-update) & Binder/Parcelable callbacks
-keep class com.google.android.play.core.appupdate.** { *; }
-keep class com.google.android.play.core.install.** { *; }
-keep class com.google.android.play.core.common.** { *; }
-keep class com.google.android.play.core.listener.** { *; }
-keep class com.google.android.play.core.tasks.** { *; }

# Suppress optional Play Core deferred-component warnings from Flutter embedding
-dontwarn com.google.android.play.core.**
