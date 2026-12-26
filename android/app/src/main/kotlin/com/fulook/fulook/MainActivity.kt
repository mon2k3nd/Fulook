package com.fulook.fulook

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.location.Address
import android.location.Geocoder
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioManager
import android.media.CamcorderProfile
import android.media.MediaActionSound
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.SoundEffectConstants
import android.view.WindowManager
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationCompat
import androidx.core.location.altitude.AltitudeConverterCompat
import androidx.core.view.WindowCompat
import com.google.android.play.core.appupdate.AppUpdateManager
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.InstallStateUpdatedListener
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.InstallStatus
import com.google.android.play.core.install.model.UpdateAvailability
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.Crop
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.atan
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.round
import kotlin.math.sin

class MainActivity : FlutterActivity() {

    companion object {
        private const val ORIENTATION_CHANNEL = "com.fulook.fulook/orientation"
        private const val COMPASS_CHANNEL = "com.fulook.fulook/compass"
        private const val VIDEO_WATERMARK_CHANNEL = "com.fulook.fulook/video_watermark"
        private const val GNSS_CHANNEL = "com.fulook.fulook/gnss"
        private const val LEVEL_CHANNEL = "com.fulook.fulook/level"
        private const val ENV_CHANNEL = "com.fulook.fulook/env"
        private const val ENV_CTRL_CHANNEL = "com.fulook.fulook/env_ctrl"
        private const val AUDIO_CHANNEL = "com.fulook.fulook/audio"
        private const val IMAGE_ENCODE_CHANNEL = "com.fulook.fulook/image_encode"
        private const val NETWORK_CHANNEL = "com.fulook.fulook/network"
        private const val GEOCODER_CHANNEL = "com.fulook.fulook/geocoder"
        private const val VOLUME_SHUTTER_CHANNEL = "com.fulook.fulook/volume_shutter"
        private const val VOLUME_SHUTTER_CTRL_CHANNEL = "com.fulook.fulook/volume_shutter_ctrl"
        private const val CAMERA_LENS_CHANNEL = "com.fulook.fulook/camera_lens"
        private const val APP_UPDATE_CHANNEL = "com.fulook.fulook/app_update"
        private const val MEDIA_PICKER_CHANNEL = "com.fulook.fulook/media_picker"
        private const val DAILY_REMINDER_CHANNEL = "com.fulook.fulook/daily_reminder"
        private const val SEASONAL_ICON_CHANNEL = "com.fulook.fulook/seasonal_icon"
        private const val REQ_PICK_LOGO_IMAGE = 7401
        private const val REQ_DELETE_DCIM_MEDIA = 9402
        private const val MAX_LOGO_PICKER_BYTES = 12 * 1024 * 1024
        private const val MAX_INSPECT_PICKER_BYTES = 40 * 1024 * 1024
        private const val GEOCODER_API33_TIMEOUT_MS = 4000L

        // Orientation hysteresis: switch only when within <= 30 deg of the new cardinal angle
        // (deadband +/- 15 deg around 45 / 135 / 225 / 315 deg).
        private const val ORIENTATION_SWITCH_THRESHOLD_DEG = 30

        // Compass circular low-pass smoothing & UI throttle (~10 Hz / >= 1 deg delta).
        private const val COMPASS_SMOOTHING_ALPHA = 0.22
        private const val COMPASS_MIN_EMIT_INTERVAL_MS = 100L
        private const val COMPASS_MIN_EMIT_DELTA_DEG = 1.0
        private const val ACCEL_MAG_LOW_PASS_ALPHA = 0.18f

        // GNSS skyplot throttle (~1 Hz without skipping nominal 980..1000 ms hardware ticks).
        private const val GNSS_MIN_EMIT_INTERVAL_MS = 900L

        // Horizon spirit level smoothing, cardinal hysteresis, & throttle (~20 Hz / >= 0.2 deg delta).
        private const val LEVEL_GRAVITY_ALPHA = 0.22
        private const val LEVEL_ACCEL_ALPHA = 0.16
        private const val LEVEL_MIN_EMIT_INTERVAL_MS = 50L
        private const val LEVEL_MIN_EMIT_DELTA_DEG = 0.2
        private const val LEVEL_FLAT_XY_THRESHOLD = 1.0
        private const val LEVEL_CARDINAL_SWITCH_DEG = 52.0

        // Environmental sensors (barometer & ambient thermometer) throttle (~0.5 Hz).
        private const val ENV_MIN_EMIT_INTERVAL_MS = 2000L

        // Vernier dial micro-tick rate limit & subtle volume.
        private const val AUDIO_TICK_MIN_INTERVAL_MS = 25L
        private const val AUDIO_TICK_VOLUME = 0.35f

        private val PLUS_CODE_TOKEN_REGEX = Regex("\\S*\\+\\S*")
        private val WHITESPACE_REGEX = Regex("\\s+")
        private val LEADING_HOUSE_NUMBER_REGEX = Regex("^(?:Số\\s+)?(\\d+[A-Za-z0-9/\\-]*)\\b")
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    // Shared system services
    private var sensorManager: SensorManager? = null
    private var locationManager: LocationManager? = null
    private var audioManager: AudioManager? = null
    private var connectivityManager: ConnectivityManager? = null

    // Active orientation listener state
    private var orientationEventListener: OrientationEventListener? = null
    private var orientationSink: EventChannel.EventSink? = null
    private var lastQuarterTurns: Int? = null

    // Active compass listener state
    private var compassListener: SensorEventListener? = null
    private var compassSink: EventChannel.EventSink? = null
    private var compassActive = false
    @Volatile
    private var compassDeclinationDeg = 0.0
    @Volatile
    private var compassHasDeclination = false
    private var lastDeclinationProbeElapsedMs = 0L

    // Active GNSS skyplot callback state (stored as Any? for API 21-23 class-verifier safety)
    private var gnssCallback: Any? = null
    private var gnssSink: EventChannel.EventSink? = null
    private var gnssWakeLocationListener: LocationListener? = null

    // Active horizon spirit level listener state
    private var levelListener: SensorEventListener? = null
    private var levelSink: EventChannel.EventSink? = null

    // Active environmental sensor listener state
    private var envListener: SensorEventListener? = null
    private var envSink: EventChannel.EventSink? = null
    private var envActive = false
    private var latestEnvPressureHpa: Double? = null
    private var latestEnvAmbientTempC: Double? = null
    private var envHasBarometer = false
    private var envHasAmbientTemp = false

    // Hardware volume key shutter state
    private var volumeShutterEnabled = false
    private var volumeShutterSink: EventChannel.EventSink? = null
    @Volatile
    private var isActivityInForeground = false
    private var pendingLogoPickerResult: MethodChannel.Result? = null
    private var pendingLogoPickerMaxBytes: Int = MAX_LOGO_PICKER_BYTES
    private data class BoundedUriReadResult(
        val bytes: ByteArray? = null,
        val tooLarge: Boolean = false
    )
    private data class QueuedDcimDelete(
        val uris: List<Uri>,
        val alreadyDeletedCount: Int,
        val result: MethodChannel.Result
    )

    private var pendingDeleteDcimResult: MethodChannel.Result? = null
    private var pendingDeleteDcimCount: Int = 0
    private val queuedDcimDeletes = ArrayDeque<QueuedDcimDelete>()
    private var appUpdateManager: AppUpdateManager? = null
    private var appUpdateChannel: MethodChannel? = null
    private var installStateListener: InstallStateUpdatedListener? = null
    private val inAppUpdateReqCode = 9042

    // Cached native audio resources
    private var mediaActionSound: MediaActionSound? = null
    private var lastTickTimeMs = 0L

    // Background decoder & sequential Media3 Transformer queue (prevents hardware codec exhaustion)
    private val videoBurnExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Dedicated background executor for fast native RGBA -> JPEG compression
    private val imageEncodeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Dedicated background executor for off-main-thread Android Geocoder reverse geocoding
    private val geocoderExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Dedicated background executor for offline MSL altitude conversion (isolated from Geocoder IPC)
    private val mslExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Bounded background executor for MediaStore DCIM sync, listing, deletion, and video frame extraction
    private val mediaIoExecutor: ExecutorService = Executors.newFixedThreadPool(3)
    // Dedicated multi-threaded executor for camera/sensor/location capability probes (never starved by JPEG encoding)
    private val cameraProbeExecutor: ExecutorService = Executors.newFixedThreadPool(3)
    private val burnJobQueue = ArrayDeque<PendingBurnJob>()
    private var activeBurnJob: ActiveBurnJob? = null
    @Volatile
    private var isActivityDestroyed = false

    private var pendingLaunchMode: String? = null
    private var cameraLensChannel: MethodChannel? = null
    private var integrityBridge: IntegrityBridge? = null
    private var foldableWindowBridge: FoldableWindowBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        pendingLaunchMode = intent?.getStringExtra("fulook_launch_mode")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val mode = intent.getStringExtra("fulook_launch_mode")
        if (!mode.isNullOrBlank()) {
            pendingLaunchMode = mode
            cameraLensChannel?.let { ch ->
                Handler(Looper.getMainLooper()).post {
                    try {
                        ch.invokeMethod("onLaunchModeChanged", mode)
                    } catch (_: Exception) {}
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "com.fulook.fulook/native_camera_view",
            FulookNativeCameraFactory(this, messenger)
        )

        // Preload native shutter sound asynchronously so first capture click has zero latency
        getOrCreateMediaActionSound()

        // 1. Hardware Orientation EventChannel (works even when Android Auto-Rotate is OFF)
        EventChannel(messenger, ORIENTATION_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    stopOrientationListener()
                    orientationSink = events
                    startOrientationListener()
                }

                override fun onCancel(arguments: Any?) {
                    stopOrientationListener()
                }
            }
        )

        // 2. Real Magnetometer / Rotation-Vector Compass EventChannel
        EventChannel(messenger, COMPASS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    stopCompassListener()
                    compassSink = events
                    startCompassListener()
                }

                override fun onCancel(arguments: Any?) {
                    stopCompassListener()
                }
            }
        )

        // 3. Hardware-Accelerated Media3 Transformer Video Watermark Burn-In MethodChannel
        MethodChannel(messenger, VIDEO_WATERMARK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "burnWatermark" -> handleBurnWatermark(call, result)
                else -> result.notImplemented()
            }
        }

        // 4. Real GNSS Satellite Skyplot EventChannel (API 24+, fine location guarded)
        EventChannel(messenger, GNSS_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    stopGnssListener()
                    gnssSink = events
                    startGnssListener()
                }

                override fun onCancel(arguments: Any?) {
                    stopGnssListener()
                }
            }
        )

        // 5. Real Horizon Spirit Level EventChannel (Gravity / Accelerometer fallback)
        EventChannel(messenger, LEVEL_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    stopLevelListener()
                    levelSink = events
                    startLevelListener()
                }

                override fun onCancel(arguments: Any?) {
                    stopLevelListener()
                }
            }
        )

        // 6. Real Hardware Barometer & Ambient Temperature EventChannel + One-Shot MethodChannel
        EventChannel(messenger, ENV_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    stopEnvListener()
                    envSink = events
                    startEnvListener()
                }

                override fun onCancel(arguments: Any?) {
                    stopEnvListener()
                }
            }
        )

        MethodChannel(messenger, ENV_CTRL_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getEnvironmentNow" -> handleGetEnvironmentNow(result)
                else -> result.notImplemented()
            }
        }

        // 7. Crisp Native Shutter & Vernier Dial Micro-Tick Audio MethodChannel
        MethodChannel(messenger, AUDIO_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "playShutter", "playShutterSound" -> handlePlayShutter(result)
                "playTick" -> handlePlayTick(result)
                else -> result.notImplemented()
            }
        }

        // 8. Native Hardware/libjpeg-turbo RGBA -> JPEG Encoder MethodChannel
        MethodChannel(messenger, IMAGE_ENCODE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "encodeRgbaToJpeg" -> handleEncodeRgbaToJpeg(call, result)
                "compositePhotoWithOverlay" -> handleCompositePhotoWithOverlay(call, result)
                else -> result.notImplemented()
            }
        }

        // 9. Fast <1ms Native Online Connectivity Check MethodChannel
        MethodChannel(messenger, NETWORK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isOnline" -> handleIsOnline(result)
                else -> result.notImplemented()
            }
        }

        // 9b. Native Android Geocoder, Fast Last-Known Location & Offline MSL Altitude MethodChannel
        MethodChannel(messenger, GEOCODER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "reverseGeocode" -> handleReverseGeocode(call, result)
                "fastLastKnownLocation" -> handleFastLastKnownLocation(result)
                "convertToMslAltitude" -> handleConvertToMslAltitude(call, result)
                else -> result.notImplemented()
            }
        }

        // 10. Hardware Volume Key Shutter EventChannel & Control MethodChannel
        EventChannel(messenger, VOLUME_SHUTTER_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    volumeShutterSink = events
                }

                override fun onCancel(arguments: Any?) {
                    volumeShutterSink = null
                    volumeShutterEnabled = false
                }
            }
        )

        MethodChannel(messenger, VOLUME_SHUTTER_CTRL_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    volumeShutterEnabled = call.argument<Boolean>("enabled") ?: false
                    result.success(null)
                }
                "isEnabled" -> result.success(volumeShutterEnabled && isActivityInForeground)
                "setKeepScreenOn" -> {
                    val keepOn = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (keepOn) {
                            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // 11. Back Camera Physical Focal Length Specs, Flash & Video Resolution Capabilities
        val lensChannel = MethodChannel(messenger, CAMERA_LENS_CHANNEL)
        cameraLensChannel = lensChannel
        lensChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeLaunchMode" -> {
                    val mode = pendingLaunchMode
                    pendingLaunchMode = null
                    result.success(mode)
                }
                "getBackCameraFocalSpecs" -> handleGetBackCameraFocalSpecs(result)
                "getVideoQualityCapabilities" -> handleGetVideoQualityCapabilities(result)
                "getCameraHardwareSpecs" -> handleGetCameraHardwareSpecs(result)
                "getFlashCapabilities" -> handleGetFlashCapabilities(result)
                "saveToDcimAlbum" -> {
                    val path = call.argument<String>("path")
                    val album = call.argument<String>("album") ?: "Fulook"
                    val isVideo = call.argument<Boolean>("isVideo") ?: false
                    handleSaveToDcimAlbum(path, album, isVideo, result)
                }
                "listDcimAlbumPaths" -> {
                    val album = call.argument<String>("album") ?: "Fulook"
                    handleListDcimAlbumPaths(album, result)
                }
                "deleteFromDcimAlbum" -> {
                    val fileNames = call.argument<List<String>>("fileNames") ?: emptyList()
                    val album = call.argument<String>("album") ?: "Fulook"
                    handleDeleteFromDcimAlbum(fileNames, album, result)
                }
                "extractVideoFrame" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val maxWidth = call.argument<Number>("maxWidth")?.toInt()
                    handleExtractVideoFrame(videoPath, positionMs, maxWidth, result)
                }
                "setSecureScreen" -> {
                    val secure = call.argument<Boolean>("secure") ?: false
                    secureScreenDesired = secure
                    runOnUiThread { applySecureScreenFlag() }
                    result.success(null)
                }
                "setGlobalScreenGuard" -> {
                    val secure = call.argument<Boolean>("secure") ?: false
                    globalScreenGuardDesired = secure
                    runOnUiThread { applySecureScreenFlag() }
                    result.success(null)
                }
                "moveTaskToBack" -> {
                    runOnUiThread { moveTaskToBack(true) }
                    result.success(true)
                }
                "setWindowBrightness" -> {
                    val b = (call.argument<Number>("brightness") ?: -1.0).toFloat()
                    runOnUiThread {
                        if (isActivityDestroyed || isDestroyed || isFinishing) return@runOnUiThread
                        try {
                            val lp = window.attributes
                            lp.screenBrightness = if (!b.isFinite() || b < 0f) {
                                WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            } else {
                                b.coerceIn(0.0f, 1.0f)
                            }
                            window.attributes = lp
                        } catch (_: Exception) {}
                    }
                    result.success(true)
                }
                "openExternalUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        val fallbackUrl = call.argument<String>("fallbackUrl")
                        if (!fallbackUrl.isNullOrBlank()) {
                            try {
                                val fallbackIntent = Intent(
                                    Intent.ACTION_VIEW,
                                    Uri.parse(fallbackUrl),
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(fallbackIntent)
                                result.success(true)
                                return@setMethodCallHandler
                            } catch (_: Exception) {}
                        }
                        result.success(false)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "getAppVersion" -> {
                    val ver = try {
                        packageManager.getPackageInfo(packageName, 0).versionName ?: "1.0.5"
                    } catch (_: Exception) {
                        "1.0.5"
                    }
                    result.success(ver)
                }
                "checkForAppUpdate" -> {
                    handleLegacyCheckForAppUpdate(result)
                }
                else -> result.notImplemented()
            }
        }

        // 11b. Dedicated Google Play Flexible + Immediate In-App Update MethodChannel
        val updateChannel = MethodChannel(messenger, APP_UPDATE_CHANNEL)
        appUpdateChannel = updateChannel
        updateChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppBuildInfo" -> handleGetAppBuildInfo(result)
                "checkUpdate" -> {
                    val autoStart = call.argument<Boolean>("autoStart") ?: false
                    val preferFlexible = call.argument<Boolean>("preferFlexible") ?: true
                    handleCheckAppUpdate(autoStart, preferFlexible, result)
                }
                "startFlexibleUpdate" -> handleStartFlexibleUpdate(result)
                "completeFlexibleUpdate" -> handleCompleteFlexibleUpdate(result)
                "openStoreListing" -> handleOpenStoreListing(result)
                else -> result.notImplemented()
            }
        }

        // 12. Native Offline Logo Image Picker (zero external plugin dependency)
        MethodChannel(messenger, MEDIA_PICKER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickImageBytes" -> {
                    if (isActivityDestroyed || isDestroyed || isFinishing || pendingLogoPickerResult != null) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    pendingLogoPickerResult = result
                    val requestedMax = call.argument<Int>("maxBytes") ?: MAX_LOGO_PICKER_BYTES
                    pendingLogoPickerMaxBytes = requestedMax.coerceIn(1024 * 1024, MAX_INSPECT_PICKER_BYTES)
                    val docIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        type = "image/*"
                    }
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(docIntent, REQ_PICK_LOGO_IMAGE)
                    } catch (_: ActivityNotFoundException) {
                        try {
                            val fallbackIntent = Intent(Intent.ACTION_GET_CONTENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                type = "image/*"
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(fallbackIntent, REQ_PICK_LOGO_IMAGE)
                        } catch (_: Exception) {
                            pendingLogoPickerResult = null
                            result.success(null)
                        }
                    } catch (_: Exception) {
                        pendingLogoPickerResult = null
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 13. Hardware-Backed Android Keystore HMAC-SHA256 & Anti-Tamper Integrity Channel
        integrityBridge = IntegrityBridge(this).also { it.register(messenger) }

        // 13b. Jetpack WindowManager FoldingFeature & WindowAreaController Bridge (Fulook Fold V2)
        foldableWindowBridge = FoldableWindowBridge(this).also { it.register(messenger) }

        // 14. Daily 21:00 Reminder AlarmManager & Permission MethodChannel
        MethodChannel(messenger, DAILY_REMINDER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleDailyReminder" -> {
                    val hour = call.argument<Number>("hour")?.toInt() ?: 21
                    val minute = call.argument<Number>("minute")?.toInt() ?: 0
                    val enabled = call.argument<Boolean>("enabled")
                        ?: DailyReminderScheduler.isEnabled(this)
                    if (enabled) {
                        DailyReminderScheduler.schedule(this, hour = hour, minute = minute)
                    } else {
                        DailyReminderScheduler.cancel(this)
                    }
                    result.success(true)
                }
                "cancelDailyReminder" -> {
                    DailyReminderScheduler.cancel(this)
                    result.success(true)
                }
                "canScheduleExactAlarms" -> {
                    result.success(DailyReminderScheduler.canScheduleExactAlarms(this))
                }
                "requestExactAlarmPermission" -> {
                    result.success(openExactAlarmSettings())
                }
                "isIgnoringBatteryOptimizations" -> {
                    result.success(isIgnoringBatteryOptimizationsCompat())
                }
                "requestIgnoreBatteryOptimizations" -> {
                    result.success(openIgnoreBatteryOptimizationSettings())
                }
                "areNotificationsEnabled" -> {
                    result.success(areNotificationsEnabledCompat())
                }
                "openNotificationSettings" -> {
                    result.success(openAppNotificationSettings())
                }
                else -> result.notImplemented()
            }
        }

        // 15. Seasonal Dynamic Launcher Icon Channel (applied cleanly on background/onStop)
        MethodChannel(messenger, SEASONAL_ICON_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCurrentIcon" -> {
                    result.success(SeasonalIconManager.getActiveIconKey(applicationContext))
                }
                "setSeasonalIcon" -> {
                    val iconKey = call.argument<String>("iconKey") ?: "default"
                    val applyNow = call.argument<Boolean>("applyImmediately") ?: false
                    if (applyNow) {
                        result.success(SeasonalIconManager.applyIcon(applicationContext, iconKey))
                    } else {
                        SeasonalIconManager.queuePendingIcon(applicationContext, iconKey)
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openExactAlarmSettings(): Boolean {
        // Play Store compliance: do not request restricted SCHEDULE_EXACT_ALARM;
        // direct user to standard app notification settings instead.
        return openAppNotificationSettings()
    }

    private fun isIgnoringBatteryOptimizationsCompat(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    private fun openIgnoreBatteryOptimizationSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        // Play Store compliance: avoid ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
        // (which requires the restricted REQUEST_IGNORE_BATTERY_OPTIMIZATIONS permission).
        // Open standard App Info settings where the user may adjust battery mode voluntarily.
        return try {
            val appDetailsIntent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(appDetailsIntent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun areNotificationsEnabledCompat(): Boolean {
        val enabled = NotificationManagerCompat.from(this).areNotificationsEnabled()
        if (!enabled) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun openAppNotificationSettings(): Boolean {
        return try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
            } else {
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                )
            }.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_LOGO_IMAGE) {
            val pending = pendingLogoPickerResult
            val maxBytes = pendingLogoPickerMaxBytes
            pendingLogoPickerResult = null
            pendingLogoPickerMaxBytes = MAX_LOGO_PICKER_BYTES
            if (pending != null) {
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null || isActivityDestroyed || isDestroyed || isFinishing) {
                    if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                        try {
                            pending.success(null)
                        } catch (_: Exception) {
                            // Ignore if engine already detached
                        }
                    }
                    return
                }
                val replied = AtomicBoolean(false)
                fun replyOnMain(res: BoundedUriReadResult) {
                    mainHandler.post {
                        if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                            replied.compareAndSet(false, true)
                        ) {
                            if (res.tooLarge) {
                                pending.error("FILE_TOO_LARGE", "Image exceeds size limit", null)
                            } else {
                                pending.success(res.bytes)
                            }
                        }
                    }
                }
                try {
                    imageEncodeExecutor.execute {
                        if (isActivityDestroyed) {
                            replyOnMain(BoundedUriReadResult())
                            return@execute
                        }
                        val valid = try {
                            readBoundedUriBytes(uri, maxBytes)
                        } catch (_: Throwable) {
                            BoundedUriReadResult()
                        }
                        replyOnMain(valid)
                    }
                } catch (_: Exception) {
                    if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                        replied.compareAndSet(false, true)
                    ) {
                        try {
                            pending.success(null)
                        } catch (_: Exception) {
                            // Ignore if engine already detached
                        }
                    }
                }
                return
            }
        }
        if (requestCode == inAppUpdateReqCode) {
            if (resultCode != Activity.RESULT_OK) {
                emitAppUpdateState(state = "canceled")
            }
            return
        }
        if (requestCode == REQ_DELETE_DCIM_MEDIA) {
            val pending = pendingDeleteDcimResult
            val count = pendingDeleteDcimCount
            pendingDeleteDcimResult = null
            pendingDeleteDcimCount = 0
            if (pending != null && !isActivityDestroyed && !isDestroyed && !isFinishing) {
                try {
                    pending.success(if (resultCode == Activity.RESULT_OK) count else 0)
                } catch (_: Exception) {
                    // Ignore if engine already detached
                }
            }
            drainQueuedDcimDelete()
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun readBoundedUriBytes(uri: Uri, maxBytes: Int): BoundedUriReadResult {
        return contentResolver.openInputStream(uri)?.use { stream ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16384)
            var total = 0
            while (true) {
                if (isActivityDestroyed) return@use BoundedUriReadResult()
                val read = stream.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) return@use BoundedUriReadResult(tooLarge = true)
                out.write(buffer, 0, read)
            }
            if (total == 0) BoundedUriReadResult() else BoundedUriReadResult(bytes = out.toByteArray())
        } ?: BoundedUriReadResult()
    }

    override fun onStart() {
        super.onStart()
        SeasonalIconManager.isAppForeground = true
        // Resume any subscribed native hardware streams paused when the Activity entered onStop()
        if (orientationSink != null && orientationEventListener == null) {
            startOrientationListener()
        }
        if (compassSink != null && !compassActive) {
            startCompassListener()
        }
        if (gnssSink != null && gnssCallback == null) {
            startGnssListener()
        }
        if (levelSink != null && levelListener == null) {
            startLevelListener()
        }
        if (envSink != null && !envActive) {
            startEnvListener()
        }
        foldableWindowBridge?.onStart()
    }

    private var secureScreenDesired = false
    private var globalScreenGuardDesired = false

    private fun applySecureScreenFlag() {
        val effectiveSecure = globalScreenGuardDesired || (secureScreenDesired && isActivityInForeground)
        if (effectiveSecure) {
            window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityInForeground = true
        applySecureScreenFlag()
        // If Flutter subscribed to GNSS before location permission was granted, automatically
        // attach the callback as soon as the user dismisses the permission dialog.
        if (gnssSink != null && gnssCallback == null) {
            startGnssListener()
        }
        appUpdateManager?.appUpdateInfo?.addOnSuccessListener { info ->
            if (info.installStatus() == InstallStatus.DOWNLOADED) {
                emitAppUpdateState(
                    state = "downloaded",
                    availableVersionCode = info.availableVersionCode(),
                )
            } else if (info.updateAvailability() ==
                UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
            ) {
                try {
                    appUpdateManager?.startUpdateFlowForResult(
                        info,
                        this,
                        AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build(),
                        inAppUpdateReqCode,
                    )
                } catch (_: Exception) {}
            }
        }
    }

    private fun ensureAppUpdateManager(): AppUpdateManager {
        appUpdateManager?.let { return it }
        val mgr = AppUpdateManagerFactory.create(this)
        val listener = InstallStateUpdatedListener { state ->
            val mapped = when (state.installStatus()) {
                InstallStatus.PENDING -> "pending"
                InstallStatus.DOWNLOADING -> "downloading"
                InstallStatus.DOWNLOADED -> "downloaded"
                InstallStatus.INSTALLING -> "installing"
                InstallStatus.INSTALLED -> "installed"
                InstallStatus.FAILED -> "failed"
                InstallStatus.CANCELED -> "canceled"
                else -> "unknown"
            }
            emitAppUpdateState(
                state = mapped,
                bytesDownloaded = state.bytesDownloaded(),
                totalBytesToDownload = state.totalBytesToDownload(),
                errorCode = state.installErrorCode(),
            )
        }
        try {
            mgr.registerListener(listener)
        } catch (_: Exception) {}
        installStateListener = listener
        appUpdateManager = mgr
        return mgr
    }

    private fun emitAppUpdateState(
        state: String,
        bytesDownloaded: Long? = null,
        totalBytesToDownload: Long? = null,
        availableVersionCode: Int? = null,
        errorCode: Int? = null,
    ) {
        mainHandler.post {
            if (isActivityDestroyed || isDestroyed || isFinishing) return@post
            try {
                val payload = HashMap<String, Any>()
                payload["state"] = state
                if (bytesDownloaded != null) payload["bytesDownloaded"] = bytesDownloaded
                if (totalBytesToDownload != null) payload["totalBytesToDownload"] = totalBytesToDownload
                if (availableVersionCode != null) payload["availableVersionCode"] = availableVersionCode
                if (errorCode != null) payload["errorCode"] = errorCode
                appUpdateChannel?.invokeMethod("onUpdateState", payload)
            } catch (_: Exception) {}
        }
    }

    private fun handleGetAppBuildInfo(result: MethodChannel.Result) {
        try {
            val pkgInfo = packageManager.getPackageInfo(packageName, 0)
            val versionName = pkgInfo.versionName ?: "1.0.5"
            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pkgInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pkgInfo.versionCode.toLong()
            }
            val installer = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    packageManager.getInstallSourceInfo(packageName).installingPackageName
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getInstallerPackageName(packageName)
                }
            } catch (_: Exception) {
                null
            }
            result.success(
                mapOf(
                    "versionName" to versionName,
                    "versionCode" to versionCode,
                    "installerPackage" to (installer ?: ""),
                    "packageName" to packageName,
                    "sdkInt" to Build.VERSION.SDK_INT,
                ),
            )
        } catch (_: Exception) {
            result.success(
                mapOf(
                    "versionName" to "1.0.5",
                    "versionCode" to 15L,
                    "installerPackage" to "",
                    "packageName" to packageName,
                    "sdkInt" to Build.VERSION.SDK_INT,
                ),
            )
        }
    }

    private fun handleLegacyCheckForAppUpdate(result: MethodChannel.Result) {
        handleCheckAppUpdate(autoStart = true, preferFlexible = true, result = object : MethodChannel.Result {
            override fun success(res: Any?) {
                val map = res as? Map<*, *>
                val st = map?.get("status")?.toString() ?: "unavailable"
                val legacy = when (st) {
                    "downloading", "updating_immediate", "installing", "downloaded" -> "updating"
                    "available", "available_store" -> "available_store"
                    "up_to_date" -> "up_to_date"
                    else -> "unavailable"
                }
                result.success(legacy)
            }

            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                result.success("unavailable")
            }

            override fun notImplemented() {
                result.success("unavailable")
            }
        })
    }

    private fun handleCheckAppUpdate(
        autoStart: Boolean,
        preferFlexible: Boolean,
        result: MethodChannel.Result,
    ) {
        try {
            val manager = ensureAppUpdateManager()
            manager.appUpdateInfo
                .addOnSuccessListener { info ->
                    if (isActivityDestroyed || isDestroyed || isFinishing) {
                        result.success(mapOf("status" to "unavailable"))
                        return@addOnSuccessListener
                    }
                    val avail = info.updateAvailability()
                    val installStatus = info.installStatus()
                    val availCode = info.availableVersionCode()
                    val priority = info.updatePriority()
                    val staleness = info.clientVersionStalenessDays() ?: 0
                    val canFlex = info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE)
                    val canImm = info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)

                    if (installStatus == InstallStatus.DOWNLOADED) {
                        emitAppUpdateState(state = "downloaded", availableVersionCode = availCode)
                        result.success(
                            mapOf(
                                "status" to "downloaded",
                                "availableVersionCode" to availCode,
                            ),
                        )
                        return@addOnSuccessListener
                    }

                    if (installStatus == InstallStatus.DOWNLOADING || installStatus == InstallStatus.PENDING) {
                        result.success(
                            mapOf(
                                "status" to "downloading",
                                "availableVersionCode" to availCode,
                            ),
                        )
                        return@addOnSuccessListener
                    }

                    if (avail == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS && canImm) {
                        try {
                            manager.startUpdateFlowForResult(
                                info,
                                this,
                                AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build(),
                                inAppUpdateReqCode,
                            )
                            result.success(
                                mapOf(
                                    "status" to "updating_immediate",
                                    "availableVersionCode" to availCode,
                                ),
                            )
                        } catch (_: Exception) {
                            result.success(mapOf("status" to "available_store", "availableVersionCode" to availCode))
                        }
                        return@addOnSuccessListener
                    }

                    if (avail == UpdateAvailability.UPDATE_AVAILABLE) {
                        if (autoStart) {
                            val urgent = canImm && (priority >= 4 || staleness >= 14)
                            val targetType = when {
                                urgent -> AppUpdateType.IMMEDIATE
                                preferFlexible && canFlex -> AppUpdateType.FLEXIBLE
                                canImm -> AppUpdateType.IMMEDIATE
                                else -> null
                            }
                            if (targetType != null) {
                                try {
                                    manager.startUpdateFlowForResult(
                                        info,
                                        this,
                                        AppUpdateOptions.newBuilder(targetType).build(),
                                        inAppUpdateReqCode,
                                    )
                                    val statusStr = if (targetType == AppUpdateType.FLEXIBLE) {
                                        "downloading"
                                    } else {
                                        "updating_immediate"
                                    }
                                    result.success(
                                        mapOf(
                                            "status" to statusStr,
                                            "availableVersionCode" to availCode,
                                            "updateType" to if (targetType == AppUpdateType.FLEXIBLE) "flexible" else "immediate",
                                        ),
                                    )
                                } catch (_: Exception) {
                                    result.success(mapOf("status" to "available_store", "availableVersionCode" to availCode))
                                }
                            } else {
                                result.success(mapOf("status" to "available_store", "availableVersionCode" to availCode))
                            }
                        } else {
                            result.success(
                                mapOf(
                                    "status" to "available",
                                    "availableVersionCode" to availCode,
                                    "canFlexible" to canFlex,
                                    "canImmediate" to canImm,
                                    "priority" to priority,
                                    "stalenessDays" to staleness,
                                ),
                            )
                        }
                        return@addOnSuccessListener
                    }

                    result.success(mapOf("status" to "up_to_date"))
                }
                .addOnFailureListener {
                    result.success(mapOf("status" to "unavailable"))
                }
        } catch (_: Exception) {
            result.success(mapOf("status" to "unavailable"))
        }
    }

    private fun handleStartFlexibleUpdate(result: MethodChannel.Result) {
        try {
            val manager = ensureAppUpdateManager()
            manager.appUpdateInfo
                .addOnSuccessListener { info ->
                    if (isActivityDestroyed || isDestroyed || isFinishing) {
                        result.success("unavailable")
                        return@addOnSuccessListener
                    }
                    if (info.installStatus() == InstallStatus.DOWNLOADED) {
                        emitAppUpdateState(state = "downloaded", availableVersionCode = info.availableVersionCode())
                        result.success("downloaded")
                        return@addOnSuccessListener
                    }
                    if (info.updateAvailability() != UpdateAvailability.UPDATE_AVAILABLE &&
                        info.updateAvailability() != UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
                    ) {
                        result.success("up_to_date")
                        return@addOnSuccessListener
                    }
                    val targetType = when {
                        info.isUpdateTypeAllowed(AppUpdateType.FLEXIBLE) -> AppUpdateType.FLEXIBLE
                        info.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE) -> AppUpdateType.IMMEDIATE
                        else -> null
                    }
                    if (targetType == null) {
                        result.success("available_store")
                        return@addOnSuccessListener
                    }
                    try {
                        manager.startUpdateFlowForResult(
                            info,
                            this,
                            AppUpdateOptions.newBuilder(targetType).build(),
                            inAppUpdateReqCode,
                        )
                        result.success(if (targetType == AppUpdateType.FLEXIBLE) "downloading" else "updating_immediate")
                    } catch (_: Exception) {
                        result.success("available_store")
                    }
                }
                .addOnFailureListener {
                    result.success("unavailable")
                }
        } catch (_: Exception) {
            result.success("unavailable")
        }
    }

    private fun handleCompleteFlexibleUpdate(result: MethodChannel.Result) {
        try {
            val manager = ensureAppUpdateManager()
            emitAppUpdateState(state = "installing")
            manager.completeUpdate()
                .addOnSuccessListener { result.success(true) }
                .addOnFailureListener { result.success(false) }
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun handleOpenStoreListing(result: MethodChannel.Result) {
        val marketUri = Uri.parse("market://details?id=$packageName")
        val webUri = Uri.parse("https://play.google.com/store/apps/details?id=$packageName")
        try {
            val intent = Intent(Intent.ACTION_VIEW, marketUri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            try {
                val webIntent = Intent(Intent.ACTION_VIEW, webUri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(webIntent)
                result.success(true)
            } catch (_: Exception) {
                result.success(false)
            }
        }
    }

    override fun onPause() {
        isActivityInForeground = false
        applySecureScreenFlag()
        try {
            val lp = window?.attributes
            if (lp != null && lp.screenBrightness >= 0f) {
                lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                window?.attributes = lp
            }
        } catch (_: Exception) {}
        super.onPause()
    }

    override fun onStop() {
        SeasonalIconManager.isAppForeground = false
        // Pause all native hardware listeners while invisible/screen-off to avoid battery drain,
        // preserving EventSinks so onStart() seamlessly re-attaches active Flutter subscriptions.
        pauseOrientationListener()
        pauseCompassListener()
        pauseGnssListener()
        pauseLevelListener()
        pauseEnvListener()
        foldableWindowBridge?.onStop(isChangingConfigurations)
        // Never switch launcher <activity-alias> during configuration changes,
        // active system pickers/dialogs, or video watermark burn jobs, because
        // some Android OEM launchers terminate the task when the active alias
        // is disabled mid-transition.
        val isBusyWithModalOrWork = isChangingConfigurations ||
            pendingLogoPickerResult != null ||
            pendingDeleteDcimResult != null ||
            activeBurnJob != null ||
            burnJobQueue.isNotEmpty()
        if (!isBusyWithModalOrWork) {
            SeasonalIconManager.applyPendingIfNeeded(applicationContext)
        }
        super.onStop()
    }

    override fun onDestroy() {
        isActivityDestroyed = true
        volumeShutterEnabled = false
        volumeShutterSink = null
        pendingLogoPickerResult?.let { pending ->
            pendingLogoPickerResult = null
            try {
                pending.success(null)
            } catch (_: Exception) {
                // Ignore if engine already detached
            }
        }
        pendingDeleteDcimResult?.let { pending ->
            pendingDeleteDcimResult = null
            pendingDeleteDcimCount = 0
            try {
                pending.success(0)
            } catch (_: Exception) {
                // Ignore if engine already detached
            }
        }
        while (queuedDcimDeletes.isNotEmpty()) {
            val q = queuedDcimDeletes.removeFirst()
            try {
                q.result.success(q.alreadyDeletedCount)
            } catch (_: Exception) {
                // Ignore if engine already detached
            }
        }
        stopOrientationListener()
        stopCompassListener()
        stopGnssListener()
        stopLevelListener()
        stopEnvListener()
        releaseAudioResources()
        cancelAllTransformers()
        integrityBridge?.dispose()
        integrityBridge = null
        foldableWindowBridge?.dispose()
        foldableWindowBridge = null
        cameraLensChannel = null
        appUpdateChannel = null
        installStateListener?.let { listener ->
            try {
                appUpdateManager?.unregisterListener(listener)
            } catch (_: Exception) {}
        }
        installStateListener = null
        appUpdateManager = null
        videoBurnExecutor.shutdownNow()
        imageEncodeExecutor.shutdownNow()
        geocoderExecutor.shutdownNow()
        mslExecutor.shutdownNow()
        mediaIoExecutor.shutdownNow()
        cameraProbeExecutor.shutdownNow()
        connectivityManager = null
        mainHandler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        val targetSink = volumeShutterSink
        if (isActivityInForeground && volumeShutterEnabled && targetSink != null &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if ((event?.repeatCount ?: 0) == 0) {
                val keyName = if (keyCode == KeyEvent.KEYCODE_VOLUME_UP) "volume_up" else "volume_down"
                mainHandler.post {
                    if (isActivityInForeground && volumeShutterEnabled && volumeShutterSink === targetSink) {
                        volumeShutterSink?.success(keyName)
                    }
                }
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        if (isActivityInForeground && volumeShutterEnabled && volumeShutterSink != null &&
            (keyCode == KeyEvent.KEYCODE_VOLUME_UP || keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    private fun getOrCreateSensorManager(): SensorManager? {
        sensorManager?.let { return it }
        return (applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager)
            .also { sensorManager = it }
    }

    // =========================================================================
    // 1. Hardware Orientation Sensor (Hysteresis, Auto-Rotate Independent)
    // =========================================================================

    private fun startOrientationListener() {
        val targetSink = orientationSink ?: return
        val listener = object : OrientationEventListener(applicationContext, SensorManager.SENSOR_DELAY_UI) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientationEventListener !== this) return
                if (orientation == ORIENTATION_UNKNOWN) return

                val normalized = ((orientation % 360) + 360) % 360
                val current = lastQuarterTurns
                val next = computeQuarterTurnsWithHysteresis(normalized, current)

                if (next != null && next != current) {
                    lastQuarterTurns = next
                    mainHandler.post {
                        if (orientationEventListener === this && orientationSink === targetSink) {
                            targetSink.success(next)
                        }
                    }
                }
            }
        }

        if (listener.canDetectOrientation()) {
            orientationEventListener = listener
            listener.enable()
            lastQuarterTurns?.let { initial ->
                mainHandler.post {
                    if (orientationEventListener === listener && orientationSink === targetSink) {
                        targetSink.success(initial)
                    }
                }
            }
        } else {
            // Fallback for devices/emulators without accelerometer orientation support
            lastQuarterTurns = 0
            mainHandler.post {
                if (orientationSink === targetSink) {
                    targetSink.success(0)
                }
            }
        }
    }

    private fun pauseOrientationListener() {
        orientationEventListener?.disable()
        orientationEventListener = null
    }

    private fun stopOrientationListener() {
        pauseOrientationListener()
        orientationSink = null
        lastQuarterTurns = null
    }

    /**
     * Maps Android [OrientationEventListener] degrees [0..359] to Flutter `RotatedBox.quarterTurns`:
     * - ~0 deg   (natural portrait upright)                    -> 0 (portraitUp)
     * - ~270 deg (right edge at top, top of phone on LEFT)     -> 1 (landscapeLeft, rotate UI 90 deg CW)
     * - ~180 deg (upside down)                                 -> 2 (portraitDown)
     * - ~90 deg  (left edge at top, top of phone on RIGHT)     -> 3 (landscapeRight, rotate UI 270 deg CW)
     */
    private fun computeQuarterTurnsWithHysteresis(angleDeg: Int, currentTurns: Int?): Int? {
        val candidates = arrayOf(
            0 to 0,    // portraitUp
            3 to 90,   // landscapeRight
            2 to 180,  // portraitDown
            1 to 270   // landscapeLeft
        )

        if (currentTurns == null) {
            // Initial lock: pick nearest cardinal within 45 deg
            var bestTurns = 0
            var bestDist = 360
            for ((turns, center) in candidates) {
                val dist = angularDistanceInt(angleDeg, center)
                if (dist < bestDist) {
                    bestDist = dist
                    bestTurns = turns
                }
            }
            return bestTurns
        }

        // Hysteresis: switch only once angle is within <= 30 deg of a new cardinal
        // (i.e. >= 15 deg past the 45 deg boundary).
        for ((turns, center) in candidates) {
            if (turns == currentTurns) continue
            if (angularDistanceInt(angleDeg, center) <= ORIENTATION_SWITCH_THRESHOLD_DEG) {
                return turns
            }
        }
        return currentTurns
    }

    private fun angularDistanceInt(a: Int, b: Int): Int {
        val diff = abs(a - b) % 360
        return if (diff > 180) 360 - diff else diff
    }

    // =========================================================================
    // 2. Real Magnetometer / Rotation-Vector Compass (Gimbal-Lock-Free + Declination)
    // =========================================================================

    @SuppressLint("MissingPermission")
    private fun resolveMagneticDeclinationDeg(): Pair<Double, Boolean> {
        return try {
            val lm = (locationManager
                ?: applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager)
                .also { locationManager = it } ?: return 0.0 to false
            val providers = arrayOf(
                LocationManager.GPS_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.PASSIVE_PROVIDER
            )
            var best: Location? = null
            for (p in providers) {
                val loc = try {
                    lm.getLastKnownLocation(p)
                } catch (_: Exception) {
                    null
                } ?: continue
                if (!loc.latitude.isFinite() || !loc.longitude.isFinite()) continue
                if (loc.latitude == 0.0 && loc.longitude == 0.0) continue
                if (best == null || loc.time > best.time) {
                    best = loc
                }
            }
            val chosen = best ?: return 0.0 to false
            val field = GeomagneticField(
                chosen.latitude.toFloat(),
                chosen.longitude.toFloat(),
                if (chosen.hasAltitude()) chosen.altitude.toFloat() else 0f,
                System.currentTimeMillis()
            )
            val dec = field.declination.toDouble()
            if (dec.isFinite()) dec to true else (0.0 to false)
        } catch (_: Exception) {
            0.0 to false
        }
    }

    private fun updateCompassDeclinationFromLocation(loc: Location) {
        if (!loc.latitude.isFinite() || !loc.longitude.isFinite()) return
        if (loc.latitude == 0.0 && loc.longitude == 0.0) return
        try {
            val field = GeomagneticField(
                loc.latitude.toFloat(),
                loc.longitude.toFloat(),
                if (loc.hasAltitude()) loc.altitude.toFloat() else 0f,
                System.currentTimeMillis()
            )
            val dec = field.declination.toDouble()
            if (dec.isFinite()) {
                compassDeclinationDeg = dec
                compassHasDeclination = true
            }
        } catch (_: Exception) {
            // Ignore GeomagneticField computation failures
        }
    }

    private fun startCompassListener() {
        val targetSink = compassSink ?: return
        val sm = getOrCreateSensorManager()

        val rotationVectorSensor = sm?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        val accelSensor = sm?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val magSensor = sm?.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)

        if (sm == null || (rotationVectorSensor == null && (accelSensor == null || magSensor == null))) {
            // Device has no compass hardware — emit explicit hardware=false status instead of faking 0 deg
            compassActive = true
            mainHandler.post {
                if (compassActive && compassSink === targetSink) {
                    targetSink.success(
                        hashMapOf<String, Any?>(
                            "heading" to null,
                            "accuracy" to -1,
                            "hasHardware" to false,
                            "isTrueNorth" to false
                        )
                    )
                }
            }
            return
        }

        val (declinationDeg, hasDeclination) = resolveMagneticDeclinationDeg()
        compassDeclinationDeg = declinationDeg
        compassHasDeclination = hasDeclination
        lastDeclinationProbeElapsedMs = SystemClock.elapsedRealtime()
        compassActive = true

        val listener = object : SensorEventListener {
            private val rotationMatrix = FloatArray(9)
            private val gravity = FloatArray(3)
            private val geomagnetic = FloatArray(3)
            private var hasGravity = false
            private var hasGeomagnetic = false

            private var filterInitialized = false
            private var smoothSin = 0.0
            private var smoothCos = 1.0
            private var lastEmittedDeg: Double? = null
            private var lastEmittedAccuracy: Int? = null
            private var lastEmittedTrueNorth: Boolean? = null
            private var lastEmitTimeMs = 0L
            private var currentAccuracy = SensorManager.SENSOR_STATUS_ACCURACY_MEDIUM

            // Hysteresis for switching between upright camera bearing (-Z) and flat table bearing (+Y)
            private var isFlatMode = false

            private fun emitAccuracyUnavailableIfNeeded(accuracy: Int) {
                val nowMs = SystemClock.elapsedRealtime()
                if (lastEmittedAccuracy == accuracy &&
                    lastEmittedDeg == null &&
                    nowMs - lastEmitTimeMs < 1000L
                ) {
                    return
                }
                lastEmittedAccuracy = accuracy
                lastEmittedDeg = null
                lastEmitTimeMs = nowMs
                val trueNorth = compassHasDeclination
                lastEmittedTrueNorth = trueNorth
                mainHandler.post {
                    if (compassActive && compassListener === this && compassSink === targetSink) {
                        targetSink.success(
                            hashMapOf<String, Any?>(
                                "heading" to null,
                                "accuracy" to accuracy,
                                "hasHardware" to true,
                                "isTrueNorth" to trueNorth
                            )
                        )
                    }
                }
            }

            override fun onSensorChanged(event: SensorEvent) {
                if (!compassActive || compassListener !== this) return
                if (event.values.size < 3) return
                for (i in 0..2) {
                    if (!event.values[i].isFinite()) return
                }

                if (event.sensor.type == Sensor.TYPE_ROTATION_VECTOR ||
                    event.sensor.type == Sensor.TYPE_MAGNETIC_FIELD
                ) {
                    currentAccuracy = event.accuracy
                }

                if (currentAccuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
                    emitAccuracyUnavailableIfNeeded(currentAccuracy)
                    return
                }

                var matrixReady = false
                when (event.sensor.type) {
                    Sensor.TYPE_ROTATION_VECTOR -> {
                        SensorManager.getRotationMatrixFromVector(rotationMatrix, event.values)
                        matrixReady = true
                    }
                    Sensor.TYPE_ACCELEROMETER -> {
                        if (!hasGravity) {
                            System.arraycopy(event.values, 0, gravity, 0, 3)
                            hasGravity = true
                        } else {
                            for (i in 0..2) {
                                gravity[i] += ACCEL_MAG_LOW_PASS_ALPHA * (event.values[i] - gravity[i])
                            }
                        }
                        if (hasGeomagnetic) {
                            matrixReady = SensorManager.getRotationMatrix(rotationMatrix, null, gravity, geomagnetic)
                        }
                    }
                    Sensor.TYPE_MAGNETIC_FIELD -> {
                        if (!hasGeomagnetic) {
                            System.arraycopy(event.values, 0, geomagnetic, 0, 3)
                            hasGeomagnetic = true
                        } else {
                            for (i in 0..2) {
                                geomagnetic[i] += ACCEL_MAG_LOW_PASS_ALPHA * (event.values[i] - geomagnetic[i])
                            }
                        }
                        if (hasGravity) {
                            matrixReady = SensorManager.getRotationMatrix(rotationMatrix, null, gravity, geomagnetic)
                        }
                    }
                }

                if (!matrixReady) return

                val absZUp = abs(rotationMatrix[8])
                if (!isFlatMode && absZUp > 0.90f) {
                    isFlatMode = true
                } else if (isFlatMode && absZUp < 0.82f) {
                    isFlatMode = false
                }

                val azimuthRad: Double = if (isFlatMode) {
                    val east = rotationMatrix[1].toDouble()
                    val north = rotationMatrix[4].toDouble()
                    if (east * east + north * north < 1e-6) return
                    atan2(east, north)
                } else {
                    val east = -rotationMatrix[2].toDouble()
                    val north = -rotationMatrix[5].toDouble()
                    if (east * east + north * north < 1e-6) return
                    atan2(east, north)
                }

                val sinVal = sin(azimuthRad)
                val cosVal = cos(azimuthRad)
                if (!filterInitialized) {
                    smoothSin = sinVal
                    smoothCos = cosVal
                    filterInitialized = true
                } else {
                    smoothSin = COMPASS_SMOOTHING_ALPHA * sinVal + (1.0 - COMPASS_SMOOTHING_ALPHA) * smoothSin
                    smoothCos = COMPASS_SMOOTHING_ALPHA * cosVal + (1.0 - COMPASS_SMOOTHING_ALPHA) * smoothCos
                }

                val nowMs = SystemClock.elapsedRealtime()
                if (!compassHasDeclination && nowMs - lastDeclinationProbeElapsedMs >= 5000L) {
                    lastDeclinationProbeElapsedMs = nowMs
                    val (resolvedDec, resolvedOk) = resolveMagneticDeclinationDeg()
                    if (resolvedOk) {
                        compassDeclinationDeg = resolvedDec
                        compassHasDeclination = true
                    }
                }

                val trueNorth = compassHasDeclination
                val activeDeclinationDeg = compassDeclinationDeg
                val magneticDeg = ((Math.toDegrees(atan2(smoothSin, smoothCos)) % 360.0) + 360.0) % 360.0
                val filteredDeg = ((magneticDeg + activeDeclinationDeg) % 360.0 + 360.0) % 360.0
                if (filteredDeg.isNaN() || filteredDeg.isInfinite()) return

                val prev = lastEmittedDeg
                val accuracyChanged = lastEmittedAccuracy != currentAccuracy
                val trueNorthChanged = lastEmittedTrueNorth != trueNorth
                val shouldEmit = prev == null ||
                    accuracyChanged ||
                    trueNorthChanged ||
                    (nowMs - lastEmitTimeMs >= COMPASS_MIN_EMIT_INTERVAL_MS &&
                        angularDistanceDouble(filteredDeg, prev) >= COMPASS_MIN_EMIT_DELTA_DEG)

                if (shouldEmit) {
                    lastEmittedDeg = filteredDeg
                    lastEmittedAccuracy = currentAccuracy
                    lastEmittedTrueNorth = trueNorth
                    lastEmitTimeMs = nowMs
                    val acc = currentAccuracy
                    mainHandler.post {
                        if (compassActive && compassListener === this && compassSink === targetSink) {
                            targetSink.success(
                                hashMapOf<String, Any?>(
                                    "heading" to filteredDeg,
                                    "accuracy" to acc,
                                    "hasHardware" to true,
                                    "isTrueNorth" to trueNorth
                                )
                            )
                        }
                    }
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
                if (!compassActive || compassListener !== this) return
                if (sensor?.type == Sensor.TYPE_ROTATION_VECTOR ||
                    sensor?.type == Sensor.TYPE_MAGNETIC_FIELD
                ) {
                    currentAccuracy = accuracy
                    if (accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
                        emitAccuracyUnavailableIfNeeded(accuracy)
                    }
                }
            }
        }

        compassListener = listener
        try {
            if (rotationVectorSensor != null) {
                sm.registerListener(listener, rotationVectorSensor, SensorManager.SENSOR_DELAY_UI)
            } else {
                sm.registerListener(listener, accelSensor, SensorManager.SENSOR_DELAY_UI)
                sm.registerListener(listener, magSensor, SensorManager.SENSOR_DELAY_UI)
            }
        } catch (_: Exception) {
            pauseCompassListener()
        }
    }

    private fun pauseCompassListener() {
        compassActive = false
        val listener = compassListener
        compassListener = null
        if (listener != null) {
            try {
                sensorManager?.unregisterListener(listener)
            } catch (_: Exception) {
                // Ignore teardown exceptions
            }
        }
    }

    private fun stopCompassListener() {
        pauseCompassListener()
        compassSink = null
    }

    private fun angularDistanceDouble(a: Double, b: Double): Double {
        val diff = abs(a - b) % 360.0
        return if (diff > 180.0) 360.0 - diff else diff
    }

    // =========================================================================
    // 3. Jetpack Media3 Transformer Video Watermark Burn-In
    // =========================================================================

    @OptIn(UnstableApi::class)
    private fun handleBurnWatermark(call: MethodCall, result: MethodChannel.Result) {
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            result.error("CANCELLED", "Activity destroyed before watermark burn-in started.", null)
            return
        }
        val inputPath = call.argument<String>("inputPath")?.trim().orEmpty()
        val outputPath = call.argument<String>("outputPath")?.trim().orEmpty()
        val watermarkPngPath = call.argument<String>("watermarkPngPath")?.trim().orEmpty()
        val position = call.argument<String>("position")?.trim().orEmpty().ifEmpty { "bottomLeft" }
        val marginFraction = (call.argument<Number>("marginFraction")?.toDouble() ?: 0.014)
            .coerceIn(0.0, 0.25)
        val referenceWidth = (call.argument<Number>("referenceWidth")?.toDouble() ?: 720.0)
            .coerceIn(240.0, 3840.0)
        val overlayPadPx = (call.argument<Number>("overlayPadPx")?.toFloat() ?: 0f)
            .coerceIn(0f, 512f)
        val secondaryPngPath = call.argument<String>("secondaryPngPath")?.trim().orEmpty()
        val secondaryPosition = call.argument<String>("secondaryPosition")?.trim().orEmpty().ifEmpty { "bottomRight" }
        val secondaryOverlayPadPx = (call.argument<Number>("secondaryOverlayPadPx")?.toFloat() ?: 0f)
            .coerceIn(0f, 512f)
        val tertiaryPngPath = call.argument<String>("tertiaryPngPath")?.trim().orEmpty()
        val tertiaryPosition = call.argument<String>("tertiaryPosition")?.trim().orEmpty().ifEmpty { "topRight" }
        val tertiaryOverlayPadPx = (call.argument<Number>("tertiaryOverlayPadPx")?.toFloat() ?: 0f)
            .coerceIn(0f, 512f)
        val targetAspectRatio = call.argument<Number>("targetAspectRatio")?.toDouble()
            ?.takeIf { it.isFinite() && it in 0.2..5.0 }

        if (inputPath.isEmpty() || outputPath.isEmpty() ||
            (watermarkPngPath.isEmpty() && tertiaryPngPath.isEmpty() && targetAspectRatio == null)
        ) {
            result.error("INVALID_ARGS", "inputPath, outputPath, and watermark/compass PNG or targetAspectRatio are required.", null)
            return
        }

        val replied = AtomicBoolean(false)
        fun replyErrorOnMain(code: String, message: String, details: Any? = null) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    result.error(code, message, details)
                }
            }
        }

        try {
            videoBurnExecutor.execute {
                var watermarkBitmap: Bitmap? = null
                var secondaryBitmapLocal: Bitmap? = null
                var tertiaryBitmapLocal: Bitmap? = null
                try {
                    if (isActivityDestroyed) {
                        replyErrorOnMain("CANCELLED", "Activity destroyed before watermark burn-in started.")
                        return@execute
                    }

                    val inputFile = File(inputPath)
                    val finalOutputFile = File(outputPath).absoluteFile

                    if (!inputFile.exists() || inputFile.length() == 0L) {
                        replyErrorOnMain("INPUT_NOT_FOUND", "Input video not found: $inputPath")
                        return@execute
                    }

                    var decodedBitmap: Bitmap? = null
                    if (watermarkPngPath.isNotEmpty()) {
                        val watermarkFile = File(watermarkPngPath)
                        if (!watermarkFile.exists() || watermarkFile.length() == 0L) {
                            replyErrorOnMain("WATERMARK_NOT_FOUND", "Watermark PNG not found: $watermarkPngPath")
                            return@execute
                        }

                        // Decode watermark PNG off the UI thread, guarding invalid/corrupted bitmaps
                        val bitmapOptions = BitmapFactory.Options().apply {
                            inPreferredConfig = Bitmap.Config.ARGB_8888
                        }
                        decodedBitmap = try {
                            BitmapFactory.decodeFile(watermarkFile.absolutePath, bitmapOptions)
                        } catch (_: OutOfMemoryError) {
                            null
                        } ?: run {
                            replyErrorOnMain("DECODE_ERROR", "Failed to decode watermark PNG: $watermarkPngPath")
                            return@execute
                        }
                        watermarkBitmap = decodedBitmap

                        if (decodedBitmap.width <= 0 || decodedBitmap.height <= 0) {
                            decodedBitmap.recycle()
                            watermarkBitmap = null
                            replyErrorOnMain("DECODE_ERROR", "Decoded watermark bitmap has invalid dimensions.")
                            return@execute
                        }
                    }

                    var decodedSecondaryBitmap: Bitmap? = null
                    if (secondaryPngPath.isNotEmpty()) {
                        val secFile = File(secondaryPngPath)
                        if (secFile.exists() && secFile.length() > 0L) {
                            val secOpts = BitmapFactory.Options().apply {
                                inPreferredConfig = Bitmap.Config.ARGB_8888
                            }
                            decodedSecondaryBitmap = try {
                                BitmapFactory.decodeFile(secFile.absolutePath, secOpts)
                            } catch (_: OutOfMemoryError) {
                                null
                            }
                            if (decodedSecondaryBitmap != null &&
                                (decodedSecondaryBitmap.width <= 0 || decodedSecondaryBitmap.height <= 0)
                            ) {
                                decodedSecondaryBitmap.recycle()
                                decodedSecondaryBitmap = null
                            }
                            secondaryBitmapLocal = decodedSecondaryBitmap
                        }
                    }

                    var decodedTertiaryBitmap: Bitmap? = null
                    if (tertiaryPngPath.isNotEmpty()) {
                        val terFile = File(tertiaryPngPath)
                        if (terFile.exists() && terFile.length() > 0L) {
                            val terOpts = BitmapFactory.Options().apply {
                                inPreferredConfig = Bitmap.Config.ARGB_8888
                            }
                            decodedTertiaryBitmap = try {
                                BitmapFactory.decodeFile(terFile.absolutePath, terOpts)
                            } catch (_: OutOfMemoryError) {
                                null
                            }
                            if (decodedTertiaryBitmap != null &&
                                (decodedTertiaryBitmap.width <= 0 || decodedTertiaryBitmap.height <= 0)
                            ) {
                                decodedTertiaryBitmap.recycle()
                                decodedTertiaryBitmap = null
                            }
                            tertiaryBitmapLocal = decodedTertiaryBitmap
                        }
                    }

                    // Inspect video display dimensions (accounting for rotation metadata!)
                    val (rawDisplayW, rawDisplayH) = readVideoDisplaySize(inputFile)
                    var displayW = rawDisplayW
                    var displayH = rawDisplayH
                    var cropEffect: Crop? = null
                    var presentationEffect: Presentation? = null

                    if (targetAspectRatio != null && rawDisplayW > 0 && rawDisplayH > 0) {
                        val currentAspect = rawDisplayW.toDouble() / rawDisplayH.toDouble()
                        if (kotlin.math.abs(currentAspect - targetAspectRatio) > 0.015) {
                            if (targetAspectRatio < currentAspect) {
                                val keepX = (targetAspectRatio / currentAspect).toFloat().coerceIn(0.15f, 1.0f)
                                cropEffect = Crop(-keepX, keepX, -1f, 1f)
                                displayW = ((rawDisplayW * keepX).toInt() and 0x7FFFFFFE).coerceAtLeast(16)
                            } else {
                                val keepY = (currentAspect / targetAspectRatio).toFloat().coerceIn(0.15f, 1.0f)
                                cropEffect = Crop(-1f, 1f, -keepY, keepY)
                                displayH = ((rawDisplayH * keepY).toInt() and 0x7FFFFFFE).coerceAtLeast(16)
                            }
                            presentationEffect = Presentation.createForWidthAndHeight(
                                displayW,
                                displayH,
                                Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP
                            )
                        }
                    }

                    fun buildOverlaySettingsFor(
                        bmp: Bitmap,
                        pos: String,
                        padPx: Float
                    ): StaticOverlaySettings {
                        val minDim = min(displayW, displayH).toFloat()
                        val maxMargin = minDim * 0.25f
                        val minMargin = min(8f, maxMargin)
                        val marginPx = (minDim * marginFraction.toFloat()).coerceIn(minMargin, maxMargin)
                        val targetScale = (minDim / referenceWidth.toFloat()).coerceIn(0.6f, 6.0f)

                        val safePadX = padPx.coerceAtMost((bmp.width - 2) * 0.45f).coerceAtLeast(0f)
                        val safePadY = padPx.coerceAtMost((bmp.height - 2) * 0.45f).coerceAtLeast(0f)
                        val contentW = (bmp.width.toFloat() - 2f * safePadX).coerceAtLeast(1f)
                        val contentH = (bmp.height.toFloat() - 2f * safePadY).coerceAtLeast(1f)

                        val maxAvailWidth = (displayW.toFloat() - 2f * marginPx).coerceAtLeast(displayW * 0.5f)
                        val maxAvailHeight = displayH.toFloat() * 0.45f
                        val maxScaleX = maxAvailWidth / contentW
                        val maxScaleY = maxAvailHeight / contentH
                        val finalScale = minOf(targetScale, maxScaleX, maxScaleY).coerceAtLeast(0.05f)

                        val marginNdcX = ((marginPx / displayW.toFloat()) * 2f).coerceIn(0f, 0.5f)
                        val marginNdcY = ((marginPx / displayH.toFloat()) * 2f).coerceIn(0f, 0.5f)
                        val padNdcX = ((safePadX / bmp.width.toFloat()) * 2f).coerceIn(0f, 0.9f)
                        val padNdcY = ((safePadY / bmp.height.toFloat()) * 2f).coerceIn(0f, 0.9f)
                        val ovLeft = -1f + padNdcX
                        val ovRight = 1f - padNdcX
                        val ovBottom = -1f + padNdcY
                        val ovTop = 1f - padNdcY

                        val (bgAnchorX, bgAnchorY, ovAnchorX, ovAnchorY) = when (pos) {
                            "bottomRight" -> Quad(1f - marginNdcX, -1f + marginNdcY, ovRight, ovBottom)
                            "topLeft" -> Quad(-1f + marginNdcX, 1f - marginNdcY, ovLeft, ovTop)
                            "topRight" -> Quad(1f - marginNdcX, 1f - marginNdcY, ovRight, ovTop)
                            else -> Quad(-1f + marginNdcX, -1f + marginNdcY, ovLeft, ovBottom)
                        }

                        return StaticOverlaySettings.Builder()
                            .setBackgroundFrameAnchor(bgAnchorX, bgAnchorY)
                            .setOverlayFrameAnchor(ovAnchorX, ovAnchorY)
                            .setScale(finalScale, finalScale)
                            .setAlphaScale(1.0f)
                            .build()
                    }

                    val overlaySettings: StaticOverlaySettings? =
                        decodedBitmap?.let { buildOverlaySettingsFor(it, position, overlayPadPx) }
                    val secondaryOverlaySettings: StaticOverlaySettings? =
                        decodedSecondaryBitmap?.let {
                            buildOverlaySettingsFor(it, secondaryPosition, secondaryOverlayPadPx)
                        }
                    val tertiaryOverlaySettings: StaticOverlaySettings? =
                        decodedTertiaryBitmap?.let {
                            buildOverlaySettingsFor(it, tertiaryPosition, tertiaryOverlayPadPx)
                        }

                    // Ensure parent directory exists and handle in-place overwrite safely via temp output file
                    val outputParent = finalOutputFile.parentFile
                    outputParent?.mkdirs()
                    val needsTempSwap = try {
                        inputFile.canonicalPath == finalOutputFile.canonicalPath
                    } catch (_: Exception) {
                        inputFile.absolutePath == finalOutputFile.absolutePath
                    }
                    val workOutputFile = if (needsTempSwap) {
                        File(outputParent, "${finalOutputFile.nameWithoutExtension}_wm_tmp_${System.nanoTime()}.mp4")
                    } else {
                        finalOutputFile
                    }

                    val job = PendingBurnJob(
                        inputFile = inputFile,
                        finalOutputFile = finalOutputFile,
                        workOutputFile = workOutputFile,
                        needsTempSwap = needsTempSwap,
                        bitmap = decodedBitmap,
                        overlaySettings = overlaySettings,
                        secondaryBitmap = decodedSecondaryBitmap,
                        secondaryOverlaySettings = secondaryOverlaySettings,
                        tertiaryBitmap = decodedTertiaryBitmap,
                        tertiaryOverlaySettings = tertiaryOverlaySettings,
                        cropEffect = cropEffect,
                        presentationEffect = presentationEffect,
                        result = result,
                        replied = replied
                    )
                    // Ownership transferred to PendingBurnJob / main-thread queue
                    watermarkBitmap = null
                    secondaryBitmapLocal = null
                    tertiaryBitmapLocal = null

                    mainHandler.post {
                        if (isActivityDestroyed || isDestroyed || isFinishing) {
                            decodedBitmap?.let { bmp ->
                                if (!bmp.isRecycled) bmp.recycle()
                            }
                            decodedSecondaryBitmap?.let { bmp ->
                                if (!bmp.isRecycled) bmp.recycle()
                            }
                            decodedTertiaryBitmap?.let { bmp ->
                                if (!bmp.isRecycled) bmp.recycle()
                            }
                            if (replied.compareAndSet(false, true)) {
                                result.error("CANCELLED", "Activity destroyed before watermark export started.", null)
                            }
                            return@post
                        }
                        burnJobQueue.addLast(job)
                        startNextBurnJobIfIdle()
                    }
                } catch (t: Throwable) {
                    watermarkBitmap?.let { bmp ->
                        if (!bmp.isRecycled) {
                            bmp.recycle()
                        }
                    }
                    secondaryBitmapLocal?.let { bmp ->
                        if (!bmp.isRecycled) {
                            bmp.recycle()
                        }
                    }
                    tertiaryBitmapLocal?.let { bmp ->
                        if (!bmp.isRecycled) {
                            bmp.recycle()
                        }
                    }
                    replyErrorOnMain("BURN_PREPARE_ERROR", t.message ?: "Failed to prepare video watermark burn-in.")
                }
            }
        } catch (_: Exception) {
            replyErrorOnMain("BURN_INIT_ERROR", "Unable to schedule video watermark burn-in.")
        }
    }

    @OptIn(UnstableApi::class)
    private fun startNextBurnJobIfIdle() {
        if (activeBurnJob != null || isActivityDestroyed || isDestroyed || isFinishing) return
        val job = if (burnJobQueue.isEmpty()) null else burnJobQueue.removeFirst()
        if (job == null) return

        var transformerRef: Transformer? = null
        try {
            if (job.workOutputFile.exists()) {
                job.workOutputFile.delete()
            }

            val videoEffects = mutableListOf<Effect>()
            job.cropEffect?.let { videoEffects.add(it) }
            job.presentationEffect?.let { videoEffects.add(it) }
            val overlays = mutableListOf<TextureOverlay>()
            if (job.bitmap != null && job.overlaySettings != null) {
                overlays.add(BitmapOverlay.createStaticBitmapOverlay(job.bitmap, job.overlaySettings))
            }
            if (job.secondaryBitmap != null && job.secondaryOverlaySettings != null) {
                overlays.add(BitmapOverlay.createStaticBitmapOverlay(job.secondaryBitmap, job.secondaryOverlaySettings))
            }
            if (job.tertiaryBitmap != null && job.tertiaryOverlaySettings != null) {
                overlays.add(BitmapOverlay.createStaticBitmapOverlay(job.tertiaryBitmap, job.tertiaryOverlaySettings))
            }
            if (overlays.isNotEmpty()) {
                videoEffects.add(OverlayEffect(overlays))
            }
            val effects = Effects(
                /* audioProcessors = */ emptyList(),
                /* videoEffects = */ videoEffects
            )
            val editedMediaItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(job.inputFile)))
                .setEffects(effects)
                .build()

            val transformer = Transformer.Builder(applicationContext)
                .setLooper(Looper.getMainLooper())
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        if (activeBurnJob?.transformer === transformerRef) {
                            activeBurnJob = null
                        }
                        job.bitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }
                        job.secondaryBitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }
                        job.tertiaryBitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }

                        var finalSuccess = true
                        var swapError: String? = null
                        if (job.needsTempSwap) {
                            try {
                                if (!job.workOutputFile.exists() || job.workOutputFile.length() == 0L) {
                                    finalSuccess = false
                                    swapError = "Exported temporary video file is missing or empty."
                                    job.workOutputFile.delete()
                                } else if (!job.workOutputFile.renameTo(job.finalOutputFile)) {
                                    job.workOutputFile.copyTo(job.finalOutputFile, overwrite = true)
                                    job.workOutputFile.delete()
                                }
                            } catch (e: Exception) {
                                finalSuccess = false
                                swapError = e.message ?: "Failed to finalize output video"
                                job.workOutputFile.delete()
                            }
                        }

                        if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                            job.replied.compareAndSet(false, true)
                        ) {
                            try {
                                if (finalSuccess && job.finalOutputFile.exists() && job.finalOutputFile.length() > 0L) {
                                    job.result.success(job.finalOutputFile.absolutePath)
                                } else {
                                    job.result.error(
                                        "EXPORT_EMPTY",
                                        swapError ?: "Exported video file is missing or empty.",
                                        null
                                    )
                                }
                            } catch (_: Exception) {}
                        }
                        startNextBurnJobIfIdle()
                    }

                    override fun onError(
                        composition: Composition,
                        exportResult: ExportResult,
                        exportException: ExportException
                    ) {
                        if (activeBurnJob?.transformer === transformerRef) {
                            activeBurnJob = null
                        }
                        job.bitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }
                        job.secondaryBitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }
                        job.tertiaryBitmap?.let { bmp ->
                            if (!bmp.isRecycled) bmp.recycle()
                        }
                        if (job.workOutputFile.exists()) {
                            job.workOutputFile.delete()
                        }
                        if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                            job.replied.compareAndSet(false, true)
                        ) {
                            try {
                                job.result.error(
                                    "TRANSFORMER_ERROR",
                                    exportException.message ?: "Video watermark export failed",
                                    exportException.errorCodeName
                                )
                            } catch (_: Exception) {}
                        }
                        startNextBurnJobIfIdle()
                    }
                })
                .build()

            transformerRef = transformer
            activeBurnJob = ActiveBurnJob(
                transformer = transformer,
                bitmap = job.bitmap,
                secondaryBitmap = job.secondaryBitmap,
                tertiaryBitmap = job.tertiaryBitmap,
                workOutputFile = job.workOutputFile,
                result = job.result,
                replied = job.replied
            )
            transformer.start(editedMediaItem, job.workOutputFile.absolutePath)
        } catch (t: Throwable) {
            if (activeBurnJob?.transformer === transformerRef) {
                activeBurnJob = null
            }
            job.bitmap?.let { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            job.secondaryBitmap?.let { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            if (job.workOutputFile.exists()) {
                job.workOutputFile.delete()
            }
            if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                job.replied.compareAndSet(false, true)
            ) {
                try {
                    job.result.error("BURN_INIT_ERROR", t.message ?: "Failed to start video watermark burn-in", null)
                } catch (_: Exception) {}
            }
            startNextBurnJobIfIdle()
        }
    }

    @OptIn(UnstableApi::class)
    private fun cancelAllTransformers() {
        while (burnJobQueue.isNotEmpty()) {
            val pending = burnJobQueue.removeFirst()
            pending.bitmap?.let { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            pending.secondaryBitmap?.let { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            pending.tertiaryBitmap?.let { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            if (pending.replied.compareAndSet(false, true)) {
                pending.result.error("CANCELLED", "Video watermark export cancelled on teardown.", null)
            }
        }

        val current = activeBurnJob
        activeBurnJob = null
        if (current != null) {
            try {
                current.transformer.cancel()
            } catch (_: Exception) {
                // Ignore cancellation exceptions during teardown
            }
            if (current.workOutputFile.exists()) {
                current.workOutputFile.delete()
            }
            if (current.replied.compareAndSet(false, true)) {
                try {
                    current.result.error("CANCELLED", "Video watermark export cancelled on teardown.", null)
                } catch (_: Exception) {}
            }
        }
    }

    /**
     * Reads the input video's visual display dimensions (width x height), automatically swapping
     * width and height when rotation metadata is 90 or 270 degrees.
     */
    private fun readVideoDisplaySize(videoFile: File): Pair<Int, Int> {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(videoFile.absolutePath)
            val rawW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 1080
            val rawH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 1920
            val rawRotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
            val normRotation = ((rawRotation % 360) + 360) % 360

            val safeW = if (rawW > 0) rawW else 1080
            val safeH = if (rawH > 0) rawH else 1920
            if (normRotation == 90 || normRotation == 270) {
                Pair(safeH, safeW)
            } else {
                Pair(safeW, safeH)
            }
        } catch (_: Exception) {
            Pair(1080, 1920)
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
                // Ignore release errors
            }
        }
    }

    // =========================================================================
    // 4. Real GNSS Satellite Skyplot Stream (API 24+, Fine Location Guarded)
    // =========================================================================

    private fun startGnssListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        startGnssListenerApi24()
    }

    @RequiresApi(Build.VERSION_CODES.N)
    @SuppressLint("MissingPermission")
    private fun startGnssListenerApi24() {
        val targetSink = gnssSink ?: return
        val lm = (locationManager
            ?: applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager)
            .also { locationManager = it }

        val isGpsEnabled = try {
            lm?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true
        } catch (_: Exception) {
            false
        }

        if (applicationContext.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
            != PackageManager.PERMISSION_GRANTED
        ) {
            // Permission not granted yet — emit explicit status so UI explains why GNSS is empty
            mainHandler.post {
                if (gnssSink === targetSink) {
                    targetSink.success(
                        hashMapOf<String, Any?>(
                            "usedCount" to 0,
                            "totalCount" to 0,
                            "satellites" to emptyList<Map<String, Any>>(),
                            "isProviderActive" to false,
                            "permissionGranted" to false,
                            "gpsProviderEnabled" to isGpsEnabled,
                            "avgCn0DbHz" to null,
                            "status" to "permission_denied"
                        )
                    )
                }
            }
            return
        }

        if (lm == null) return

        // Actively request GPS_PROVIDER updates while GNSS monitoring is active so Android
        // powers on the GNSS baseband chip even when FusedLocationProvider is on Wi-Fi/cell.
        var gpsWakeActive = false
        if (isGpsEnabled) {
            val wakeListener = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    if (!compassHasDeclination) {
                        updateCompassDeclinationFromLocation(location)
                    }
                }

                override fun onProviderEnabled(provider: String) {}
                override fun onProviderDisabled(provider: String) {}
                @Deprecated("Deprecated in Java")
                override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            }
            try {
                gnssWakeLocationListener?.let { prev ->
                    try {
                        lm.removeUpdates(prev)
                    } catch (_: Exception) {
                    }
                }
                gnssWakeLocationListener = wakeListener
                lm.requestLocationUpdates(
                    LocationManager.GPS_PROVIDER,
                    1000L,
                    0f,
                    wakeListener,
                    Looper.getMainLooper()
                )
                gpsWakeActive = true
            } catch (_: Exception) {
                gnssWakeLocationListener = null
                gpsWakeActive = false
            }
        }

        val callback = object : GnssStatus.Callback() {
            private var lastEmitTimeMs = 0L

            private fun emitEmptyState(statusTag: String) {
                val nowGpsEnabled = try {
                    lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
                } catch (_: Exception) {
                    isGpsEnabled
                }
                val payload = hashMapOf<String, Any?>(
                    "usedCount" to 0,
                    "totalCount" to 0,
                    "satellites" to emptyList<Map<String, Any>>(),
                    "isProviderActive" to (gpsWakeActive && nowGpsEnabled),
                    "permissionGranted" to true,
                    "gpsProviderEnabled" to nowGpsEnabled,
                    "avgCn0DbHz" to null,
                    "status" to statusTag
                )
                mainHandler.post {
                    if (gnssCallback === this && gnssSink === targetSink) {
                        targetSink.success(payload)
                    }
                }
            }

            override fun onStarted() {
                if (gnssCallback === this) {
                    emitEmptyState("acquiring")
                }
            }

            override fun onStopped() {
                if (gnssCallback === this) {
                    emitEmptyState("stopped")
                }
            }

            override fun onSatelliteStatusChanged(status: GnssStatus) {
                if (gnssCallback !== this) return

                val nowMs = SystemClock.elapsedRealtime()
                if (lastEmitTimeMs != 0L && nowMs - lastEmitTimeMs < GNSS_MIN_EMIT_INTERVAL_MS) {
                    return
                }
                lastEmitTimeMs = nowMs

                val totalCount = status.satelliteCount.coerceAtLeast(0)
                var usedCount = 0
                var cn0Sum = 0.0
                var cn0Count = 0
                val satellites = ArrayList<Map<String, Any>>(totalCount)

                for (i in 0 until totalCount) {
                    val usedInFix = status.usedInFix(i)
                    if (usedInFix) usedCount++

                    val constellationType = status.getConstellationType(i)
                    val constellation = when (constellationType) {
                        GnssStatus.CONSTELLATION_GPS -> "gps"
                        GnssStatus.CONSTELLATION_GLONASS -> "glonass"
                        GnssStatus.CONSTELLATION_GALILEO -> "galileo"
                        GnssStatus.CONSTELLATION_BEIDOU -> "beidou"
                        GnssStatus.CONSTELLATION_QZSS -> "qzss"
                        GnssStatus.CONSTELLATION_SBAS -> "sbas"
                        else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                            constellationType == GnssStatus.CONSTELLATION_IRNSS
                        ) {
                            "irnss"
                        } else {
                            "other"
                        }
                    }

                    val rawAz = status.getAzimuthDegrees(i).toDouble()
                    val azimuth = if (rawAz.isFinite()) {
                        ((rawAz % 360.0) + 360.0) % 360.0
                    } else {
                        0.0
                    }

                    val rawEl = status.getElevationDegrees(i).toDouble()
                    val elevation = if (rawEl.isFinite()) {
                        rawEl.coerceIn(0.0, 90.0)
                    } else {
                        0.0
                    }

                    val rawCn0 = status.getCn0DbHz(i).toDouble()
                    val cn0 = if (rawCn0.isFinite()) {
                        rawCn0.coerceAtLeast(0.0)
                    } else {
                        0.0
                    }
                    if (cn0 > 0.0) {
                        cn0Sum += cn0
                        cn0Count++
                    }

                    satellites.add(
                        mapOf(
                            "constellation" to constellation,
                            "azimuth" to azimuth,
                            "elevation" to elevation,
                            "cn0" to cn0,
                            "usedInFix" to usedInFix
                        )
                    )
                }

                val nowGpsEnabled = try {
                    lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
                } catch (_: Exception) {
                    isGpsEnabled
                }
                val avgCn0DbHz = if (cn0Count > 0) cn0Sum / cn0Count else null
                val statusTag = when {
                    usedCount > 0 -> "locked"
                    totalCount > 0 -> "tracking"
                    !nowGpsEnabled -> "provider_disabled"
                    else -> "acquiring"
                }

                val payload = hashMapOf<String, Any?>(
                    "usedCount" to usedCount,
                    "totalCount" to totalCount,
                    "satellites" to satellites,
                    "isProviderActive" to (gpsWakeActive && nowGpsEnabled),
                    "permissionGranted" to true,
                    "gpsProviderEnabled" to nowGpsEnabled,
                    "avgCn0DbHz" to avgCn0DbHz,
                    "status" to statusTag
                )

                mainHandler.post {
                    if (gnssCallback === this && gnssSink === targetSink) {
                        targetSink.success(payload)
                    }
                }
            }
        }

        try {
            gnssCallback = callback
            val registered = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                lm.registerGnssStatusCallback(applicationContext.mainExecutor, callback)
            } else {
                @Suppress("DEPRECATION")
                lm.registerGnssStatusCallback(callback, mainHandler)
            }
            if (!registered) {
                gnssCallback = null
            } else {
                val initialPayload = hashMapOf<String, Any?>(
                    "usedCount" to 0,
                    "totalCount" to 0,
                    "satellites" to emptyList<Map<String, Any>>(),
                    "isProviderActive" to gpsWakeActive,
                    "permissionGranted" to true,
                    "gpsProviderEnabled" to isGpsEnabled,
                    "avgCn0DbHz" to null,
                    "status" to if (!isGpsEnabled) "provider_disabled" else "acquiring"
                )
                mainHandler.post {
                    if (gnssCallback === callback && gnssSink === targetSink) {
                        targetSink.success(initialPayload)
                    }
                }
            }
        } catch (_: SecurityException) {
            gnssCallback = null
        } catch (_: Exception) {
            gnssCallback = null
        }
    }

    private fun pauseGnssListener() {
        val wakeListener = gnssWakeLocationListener
        gnssWakeLocationListener = null
        if (wakeListener != null) {
            try {
                locationManager?.removeUpdates(wakeListener)
            } catch (_: Exception) {
                // Ignore teardown exceptions
            }
        }
        val cb = gnssCallback
        gnssCallback = null
        if (cb != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopGnssListenerApi24(cb)
        }
    }

    private fun stopGnssListener() {
        pauseGnssListener()
        gnssSink = null
    }

    @RequiresApi(Build.VERSION_CODES.N)
    private fun stopGnssListenerApi24(callback: Any) {
        try {
            val gnssCb = callback as? GnssStatus.Callback ?: return
            locationManager?.unregisterGnssStatusCallback(gnssCb)
        } catch (_: Exception) {
            // Ignore teardown exceptions
        }
    }

    // =========================================================================
    // 5. Real Horizon Spirit Level Stream (Gravity / Accelerometer Fallback)
    // =========================================================================

    private fun startLevelListener() {
        val targetSink = levelSink ?: return
        val sm = getOrCreateSensorManager() ?: return
        val gravitySensor = sm.getDefaultSensor(Sensor.TYPE_GRAVITY)
        val fallbackAccel = if (gravitySensor == null) {
            sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        } else {
            null
        }
        val activeSensor = gravitySensor ?: fallbackAccel ?: return
        val alpha = if (gravitySensor != null) LEVEL_GRAVITY_ALPHA else LEVEL_ACCEL_ALPHA

        val listener = object : SensorEventListener {
            private var initialized = false
            private var gx = 0.0
            private var gy = 0.0
            private var gz = 0.0
            private var activeCardinalDeg: Double? = null
            private var lastStableRoll = 0.0
            private var lastEmittedRoll: Double? = null
            private var lastEmittedPitch: Double? = null
            private var lastEmitTimeMs = 0L

            override fun onSensorChanged(event: SensorEvent) {
                if (levelListener !== this) return
                if (event.values.size < 3) return

                val vx = event.values[0].toDouble()
                val vy = event.values[1].toDouble()
                val vz = event.values[2].toDouble()
                if (!vx.isFinite() || !vy.isFinite() || !vz.isFinite()) return

                if (!initialized) {
                    gx = vx
                    gy = vy
                    gz = vz
                    initialized = true
                } else {
                    gx += alpha * (vx - gx)
                    gy += alpha * (vy - gy)
                    gz += alpha * (vz - gz)
                }

                val xyNorm = hypot(gx, gy)
                val rawDeviationRoll = if (xyNorm >= LEVEL_FLAT_XY_THRESHOLD) {
                    // atan2(gx, gy) is 0 deg upright, +/-90 deg landscape, +/-180 deg inverted.
                    // Track the active 90 deg cardinal with +/-7 deg hysteresis (switch only > 52 deg)
                    // so hand jitter at 45 deg never flips roll between +45 deg and -45 deg.
                    val rawRollDeg = Math.toDegrees(atan2(gx, gy))
                    var cardinal = activeCardinalDeg
                    if (cardinal == null) {
                        cardinal = round(rawRollDeg / 90.0) * 90.0
                        activeCardinalDeg = cardinal
                    }
                    var dev = normalizeSignedAngle180(rawRollDeg - cardinal)
                    if (abs(dev) > LEVEL_CARDINAL_SWITCH_DEG) {
                        cardinal = round(rawRollDeg / 90.0) * 90.0
                        activeCardinalDeg = cardinal
                        dev = normalizeSignedAngle180(rawRollDeg - cardinal)
                    }
                    dev.coerceIn(-45.0, 45.0).also { lastStableRoll = it }
                } else {
                    lastStableRoll
                }
                val rollDeg = if (abs(rawDeviationRoll) < 1e-9) 0.0 else rawDeviationRoll

                // Camera elevation/pitch in [-90.0, +90.0]: 0 deg at horizon, +90 up, -90 down.
                val rawPitchDeg = Math.toDegrees(atan2(-gz, xyNorm)).coerceIn(-90.0, 90.0)
                val pitchDeg = if (abs(rawPitchDeg) < 1e-9) 0.0 else rawPitchDeg

                if (!rollDeg.isFinite() || !pitchDeg.isFinite()) return

                val nowMs = SystemClock.elapsedRealtime()
                val prevRoll = lastEmittedRoll
                val prevPitch = lastEmittedPitch
                val shouldEmit = prevRoll == null || prevPitch == null ||
                    (nowMs - lastEmitTimeMs >= LEVEL_MIN_EMIT_INTERVAL_MS &&
                        (abs(rollDeg - prevRoll) >= LEVEL_MIN_EMIT_DELTA_DEG ||
                            abs(pitchDeg - prevPitch) >= LEVEL_MIN_EMIT_DELTA_DEG))

                if (shouldEmit) {
                    lastEmittedRoll = rollDeg
                    lastEmittedPitch = pitchDeg
                    lastEmitTimeMs = nowMs
                    val payload = mapOf(
                        "roll" to rollDeg,
                        "pitch" to pitchDeg
                    )
                    mainHandler.post {
                        if (levelListener === this && levelSink === targetSink) {
                            targetSink.success(payload)
                        }
                    }
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
                // No-op
            }
        }

        levelListener = listener
        try {
            sm.registerListener(listener, activeSensor, SensorManager.SENSOR_DELAY_UI)
        } catch (_: Exception) {
            levelListener = null
        }
    }

    private fun normalizeSignedAngle180(deg: Double): Double {
        var d = ((deg % 360.0) + 360.0) % 360.0
        if (d > 180.0) d -= 360.0
        return d
    }

    private fun pauseLevelListener() {
        val listener = levelListener
        levelListener = null
        if (listener != null) {
            try {
                sensorManager?.unregisterListener(listener)
            } catch (_: Exception) {
                // Ignore teardown exceptions
            }
        }
    }

    private fun stopLevelListener() {
        pauseLevelListener()
        levelSink = null
    }

    // =========================================================================
    // 6. Real Hardware Barometer & Ambient Temperature Stream (~0.5 Hz)
    // =========================================================================

    private fun buildEnvironmentPayload(): HashMap<String, Any?> {
        val ambient = latestEnvAmbientTempC
        val pressure = latestEnvPressureHpa
        return HashMap<String, Any?>(7).apply {
            put("pressureHpa", pressure)
            put("pressureSource", if (pressure != null) "hardware_barometer" else null)
            put("ambientTemperatureC", ambient)
            put("temperatureC", ambient)
            put("temperatureSource", if (ambient != null) "hardware_ambient" else null)
            put("hasBarometer", envHasBarometer)
            put("hasAmbientTemp", envHasAmbientTemp)
        }
    }

    private fun handleGetEnvironmentNow(result: MethodChannel.Result) {
        val sm = getOrCreateSensorManager()
        if (sm != null) {
            envHasBarometer = sm.getDefaultSensor(Sensor.TYPE_PRESSURE) != null
            envHasAmbientTemp = sm.getDefaultSensor(Sensor.TYPE_AMBIENT_TEMPERATURE) != null
        }
        if (envSink != null && !envActive) {
            startEnvListener()
        }
        result.success(buildEnvironmentPayload())
    }

    private fun startEnvListener() {
        val targetSink = envSink ?: return
        val sm = getOrCreateSensorManager()
        val pressureSensor = sm?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        val ambientTempSensor = sm?.getDefaultSensor(Sensor.TYPE_AMBIENT_TEMPERATURE)

        envHasBarometer = pressureSensor != null
        envHasAmbientTemp = ambientTempSensor != null
        envActive = true

        if (sm != null && (pressureSensor != null || ambientTempSensor != null)) {
            val listener = object : SensorEventListener {
                private var lastEmitTimeMs = 0L

                override fun onSensorChanged(event: SensorEvent) {
                    if (!envActive || envListener !== this) return
                    if (event.values.isEmpty()) return

                    var newlyPopulated = false
                    when (event.sensor.type) {
                        Sensor.TYPE_PRESSURE -> {
                            val value = event.values[0].toDouble()
                            if (!value.isFinite() || value !in 300.0..1200.0) return
                            if (latestEnvPressureHpa == null) newlyPopulated = true
                            latestEnvPressureHpa = value
                        }
                        Sensor.TYPE_AMBIENT_TEMPERATURE -> {
                            val value = event.values[0].toDouble()
                            if (!value.isFinite() || value !in -60.0..100.0) return
                            if (latestEnvAmbientTempC == null) newlyPopulated = true
                            latestEnvAmbientTempC = value
                        }
                        else -> return
                    }

                    val nowMs = SystemClock.elapsedRealtime()
                    val shouldEmit = lastEmitTimeMs == 0L ||
                        newlyPopulated ||
                        (nowMs - lastEmitTimeMs >= ENV_MIN_EMIT_INTERVAL_MS)

                    if (shouldEmit) {
                        lastEmitTimeMs = nowMs
                        val payload = buildEnvironmentPayload()
                        mainHandler.post {
                            if (envActive && envListener === this && envSink === targetSink) {
                                targetSink.success(payload)
                            }
                        }
                    }
                }

                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
                    // No-op
                }
            }

            envListener = listener
            try {
                if (pressureSensor != null) {
                    sm.registerListener(listener, pressureSensor, SensorManager.SENSOR_DELAY_NORMAL)
                }
                if (ambientTempSensor != null) {
                    sm.registerListener(listener, ambientTempSensor, SensorManager.SENSOR_DELAY_NORMAL)
                }
            } catch (_: Exception) {
                envListener = null
                try {
                    sm.unregisterListener(listener)
                } catch (_: Exception) {
                    // Ignore teardown exceptions
                }
            }
        }

        // Emit immediate hardware capability & cached sensor status (never fake temperature/pressure).
        val initialPayload = buildEnvironmentPayload()
        mainHandler.post {
            if (envActive && envSink === targetSink) {
                targetSink.success(initialPayload)
            }
        }
    }

    private fun pauseEnvListener() {
        envActive = false
        val listener = envListener
        envListener = null
        if (listener != null) {
            try {
                sensorManager?.unregisterListener(listener)
            } catch (_: Exception) {
                // Ignore teardown exceptions
            }
        }
    }

    private fun stopEnvListener() {
        pauseEnvListener()
        foldableWindowBridge?.onStop(isChangingConfigurations)
        envSink = null
        latestEnvPressureHpa = null
        latestEnvAmbientTempC = null
    }

    // =========================================================================
    // 7. Crisp Native Shutter & Vernier Dial Micro-Tick Audio
    // =========================================================================

    private fun getOrCreateMediaActionSound(): MediaActionSound? {
        mediaActionSound?.let { return it }
        return try {
            MediaActionSound().also { sound ->
                sound.load(MediaActionSound.SHUTTER_CLICK)
                mediaActionSound = sound
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun getOrCreateAudioManager(): AudioManager? {
        audioManager?.let { return it }
        return try {
            (applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager)
                .also { audioManager = it }
        } catch (_: Exception) {
            null
        }
    }

    private fun handlePlayShutter(result: MethodChannel.Result) {
        try {
            getOrCreateMediaActionSound()?.play(MediaActionSound.SHUTTER_CLICK)
        } catch (_: Exception) {
            // Silently ignore if audio subsystem is unavailable
        }
        result.success(null)
    }

    private fun handlePlayTick(result: MethodChannel.Result) {
        try {
            val nowMs = SystemClock.elapsedRealtime()
            if (nowMs - lastTickTimeMs >= AUDIO_TICK_MIN_INTERVAL_MS) {
                lastTickTimeMs = nowMs
                val am = getOrCreateAudioManager()
                if (am != null && am.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
                    am.playSoundEffect(SoundEffectConstants.CLICK, AUDIO_TICK_VOLUME)
                }
            }
        } catch (_: Exception) {
            // Silently ignore; never block UI
        }
        result.success(null)
    }

    private fun releaseAudioResources() {
        val sound = mediaActionSound
        mediaActionSound = null
        if (sound != null) {
            try {
                sound.release()
            } catch (_: Exception) {
                // Ignore release errors
            }
        }
        audioManager = null
    }

    // =========================================================================
    // 8. Native RGBA -> JPEG Encoder (libjpeg-turbo via Android Bitmap)
    // =========================================================================

    private fun handleCompositePhotoWithOverlay(
        call: MethodCall,
        result: MethodChannel.Result
    ) {
        val photoBytes = call.argument<ByteArray>("photoBytes")
        val overlayBytes = call.argument<ByteArray>("overlayBytes")
        val overlayLayers = call.argument<List<Map<String, Any?>>>("overlayLayers")
        val quarterTurns = call.argument<Int>("quarterTurns") ?: 0
        val mirror = call.argument<Boolean>("mirror") ?: false
        val targetRatio = call.argument<Double>("targetRatio")
        val exactOutputAspectRatio = call.argument<Double>("exactOutputAspectRatio")
            ?.takeIf { it.isFinite() && it in 0.25..4.0 }
        val colorMatrixList = call.argument<List<Double>>("colorMatrix")
        val quality = (call.argument<Int>("quality") ?: 92).coerceIn(50, 100)
        val gpsLat = call.argument<Double>("gpsLatitude")
        val gpsLng = call.argument<Double>("gpsLongitude")
        val gpsAlt = call.argument<Double>("gpsAltitude")
        val gpsDir = call.argument<Double>("gpsDirection")
        val hasExplicitGps = gpsLat != null && gpsLng != null &&
            gpsLat.isFinite() && gpsLng.isFinite() &&
            gpsLat in -90.0..90.0 && gpsLng in -180.0..180.0 &&
            !(gpsLat == 0.0 && gpsLng == 0.0)

        if (photoBytes == null || photoBytes.isEmpty()) {
            result.success(null)
            return
        }

        try {
            imageEncodeExecutor.execute {
                if (isActivityDestroyed) {
                    mainHandler.post {
                        if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                            try {
                                result.success(null)
                            } catch (_: Exception) {}
                        }
                    }
                    return@execute
                }
                var outBytes: ByteArray? = null
            var oomMessage: String? = null
            var srcBitmap: Bitmap? = null
            var orientedBitmap: Bitmap? = null
            var outBitmap: Bitmap? = null
            var overlayBitmap: Bitmap? = null
            try {
                var exifRotateDeg = 0
                var exifFlipX = false
                var srcExif: android.media.ExifInterface? = null
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    try {
                        val exif = android.media.ExifInterface(
                            java.io.ByteArrayInputStream(photoBytes)
                        )
                        srcExif = exif
                        val ori = exif.getAttributeInt(
                            android.media.ExifInterface.TAG_ORIENTATION,
                            android.media.ExifInterface.ORIENTATION_NORMAL
                        )
                        when (ori) {
                            android.media.ExifInterface.ORIENTATION_ROTATE_90 -> exifRotateDeg = 90
                            android.media.ExifInterface.ORIENTATION_ROTATE_180 -> exifRotateDeg = 180
                            android.media.ExifInterface.ORIENTATION_ROTATE_270 -> exifRotateDeg = 270
                            android.media.ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> exifFlipX = true
                            android.media.ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                                exifRotateDeg = 180
                                exifFlipX = true
                            }
                            android.media.ExifInterface.ORIENTATION_TRANSPOSE -> {
                                exifRotateDeg = 270
                                exifFlipX = true
                            }
                            android.media.ExifInterface.ORIENTATION_TRANSVERSE -> {
                                exifRotateDeg = 90
                                exifFlipX = true
                            }
                        }
                    } catch (_: Exception) {}
                }

                val boundsOpts = BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                }
                BitmapFactory.decodeByteArray(photoBytes, 0, photoBytes.size, boundsOpts)
                var sampleSize = 1
                val maxSrcDim = kotlin.math.max(boundsOpts.outWidth, boundsOpts.outHeight)
                while (maxSrcDim / sampleSize > 4096) {
                    sampleSize *= 2
                }
                val decodeOpts = BitmapFactory.Options().apply {
                    inSampleSize = sampleSize
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }
                srcBitmap = BitmapFactory.decodeByteArray(photoBytes, 0, photoBytes.size, decodeOpts)
                if (srcBitmap == null) {
                    mainHandler.post {
                        if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                            try {
                                result.success(null)
                            } catch (_: Exception) {}
                        }
                    }
                    return@execute
                }

                val extraRotDeg = ((-quarterTurns % 4) * 90)
                val totalRot = ((exifRotateDeg + extraRotDeg) % 360 + 360) % 360
                if (totalRot != 0 || exifFlipX || mirror) {
                    val m = Matrix()
                    if (exifFlipX) m.postScale(-1f, 1f)
                    if (totalRot != 0) m.postRotate(totalRot.toFloat())
                    if (mirror) m.postScale(-1f, 1f)
                    orientedBitmap = Bitmap.createBitmap(
                        srcBitmap, 0, 0, srcBitmap.width, srcBitmap.height, m, true
                    )
                    if (orientedBitmap != srcBitmap) {
                        srcBitmap.recycle()
                        srcBitmap = null
                    }
                } else {
                    orientedBitmap = srcBitmap
                    srcBitmap = null
                }

                val base = orientedBitmap
                val bw = base.width
                val bh = base.height
                var cropLeft = 0
                var cropTop = 0
                var cropW = bw
                var cropH = bh

                val effectiveRatio: Double? = when {
                    exactOutputAspectRatio != null -> exactOutputAspectRatio
                    targetRatio != null && targetRatio > 0.0 -> {
                        val isLandscapePhoto = bw > bh
                        if (isLandscapePhoto) 1.0 / targetRatio else targetRatio
                    }
                    else -> null
                }
                if (effectiveRatio != null && effectiveRatio > 0.0) {
                    val curRatio = bw.toDouble() / bh.toDouble()
                    if (kotlin.math.abs(curRatio - effectiveRatio) > 0.01) {
                        if (curRatio > effectiveRatio) {
                            cropW = (bh * effectiveRatio).toInt().coerceIn(1, bw)
                            cropLeft = ((bw - cropW) / 2).coerceAtLeast(0)
                        } else {
                            cropH = (bw / effectiveRatio).toInt().coerceAtLeast(1).coerceAtMost(bh)
                            cropTop = ((bh - cropH) / 2).coerceAtLeast(0)
                        }
                    }
                }

                outBitmap = Bitmap.createBitmap(cropW, cropH, Bitmap.Config.ARGB_8888)
                val canvas = android.graphics.Canvas(outBitmap)
                val paint = android.graphics.Paint(
                    android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG
                )
                if (colorMatrixList != null && colorMatrixList.size == 20) {
                    val floats = FloatArray(20) { idx -> colorMatrixList[idx].toFloat() }
                    paint.colorFilter = android.graphics.ColorMatrixColorFilter(floats)
                }
                canvas.drawBitmap(
                    base,
                    android.graphics.Rect(cropLeft, cropTop, cropLeft + cropW, cropTop + cropH),
                    android.graphics.RectF(0f, 0f, cropW.toFloat(), cropH.toFloat()),
                    paint
                )
                if (orientedBitmap !== outBitmap && !orientedBitmap.isRecycled) {
                    orientedBitmap.recycle()
                }
                orientedBitmap = null

                if (!overlayLayers.isNullOrEmpty()) {
                    val ovPaint = android.graphics.Paint(
                        android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG
                    )
                    for (layer in overlayLayers) {
                        val rgba = layer["rgba"] as? ByteArray ?: continue
                        val lw = (layer["width"] as? Number)?.toInt() ?: 0
                        val lh = (layer["height"] as? Number)?.toInt() ?: 0
                        if (lw <= 0 || lh <= 0 || rgba.size < lw * lh * 4) continue
                        val lFrac = (layer["left"] as? Number)?.toFloat() ?: 0f
                        val tFrac = (layer["top"] as? Number)?.toFloat() ?: 0f
                        val rFrac = (layer["right"] as? Number)?.toFloat() ?: 1f
                        val bFrac = (layer["bottom"] as? Number)?.toFloat() ?: 1f
                        var layerBmp: Bitmap? = null
                        try {
                            layerBmp = Bitmap.createBitmap(lw, lh, Bitmap.Config.ARGB_8888).apply {
                                setHasAlpha(true)
                                copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
                            }
                            val dstRect = android.graphics.RectF(
                                lFrac * cropW.toFloat(),
                                tFrac * cropH.toFloat(),
                                rFrac * cropW.toFloat(),
                                bFrac * cropH.toFloat()
                            )
                            canvas.drawBitmap(
                                layerBmp,
                                android.graphics.Rect(0, 0, lw, lh),
                                dstRect,
                                ovPaint
                            )
                        } finally {
                            if (layerBmp != null && !layerBmp.isRecycled) {
                                layerBmp.recycle()
                            }
                        }
                    }
                } else if (overlayBytes != null && overlayBytes.isNotEmpty()) {
                    overlayBitmap = BitmapFactory.decodeByteArray(
                        overlayBytes, 0, overlayBytes.size
                    )
                    if (overlayBitmap != null) {
                        val ovPaint = android.graphics.Paint(
                            android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG
                        )
                        val ovRatio = overlayBitmap.width.toDouble() / kotlin.math.max(1, overlayBitmap.height)
                        val cropRatio = cropW.toDouble() / kotlin.math.max(1, cropH)
                        val dstRect = if (kotlin.math.abs(ovRatio - cropRatio) > 0.03) {
                            val scale = kotlin.math.min(
                                cropW.toFloat() / kotlin.math.max(1, overlayBitmap.width),
                                cropH.toFloat() / kotlin.math.max(1, overlayBitmap.height)
                            )
                            val drawW = overlayBitmap.width * scale
                            val drawH = overlayBitmap.height * scale
                            val left = (cropW - drawW) / 2f
                            val top = (cropH - drawH) / 2f
                            android.graphics.RectF(left, top, left + drawW, top + drawH)
                        } else {
                            android.graphics.RectF(0f, 0f, cropW.toFloat(), cropH.toFloat())
                        }
                        canvas.drawBitmap(
                            overlayBitmap,
                            android.graphics.Rect(0, 0, overlayBitmap.width, overlayBitmap.height),
                            dstRect,
                            ovPaint
                        )
                    }
                }

                val outStream = java.io.ByteArrayOutputStream()
                outBitmap.compress(Bitmap.CompressFormat.JPEG, quality, outStream)
                val rawJpeg = outStream.toByteArray()
                outBytes = if ((srcExif != null || hasExplicitGps) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    var exifTempFile: File? = null
                    try {
                        exifTempFile = File.createTempFile("fulook_exif_", ".jpg", cacheDir)
                        exifTempFile.writeBytes(rawJpeg)
                        val dstExif = android.media.ExifInterface(exifTempFile.absolutePath)
                        var copied = false
                        if (srcExif != null) {
                            val tags = arrayOf(
                                android.media.ExifInterface.TAG_MAKE,
                                android.media.ExifInterface.TAG_MODEL,
                                "ISOSpeedRatings",
                                android.media.ExifInterface.TAG_EXPOSURE_TIME,
                                android.media.ExifInterface.TAG_FOCAL_LENGTH,
                                android.media.ExifInterface.TAG_F_NUMBER,
                                android.media.ExifInterface.TAG_DATETIME_ORIGINAL,
                                android.media.ExifInterface.TAG_GPS_LATITUDE,
                                android.media.ExifInterface.TAG_GPS_LATITUDE_REF,
                                android.media.ExifInterface.TAG_GPS_LONGITUDE,
                                android.media.ExifInterface.TAG_GPS_LONGITUDE_REF,
                                android.media.ExifInterface.TAG_GPS_ALTITUDE,
                                android.media.ExifInterface.TAG_GPS_ALTITUDE_REF,
                                android.media.ExifInterface.TAG_GPS_TIMESTAMP,
                                android.media.ExifInterface.TAG_GPS_DATESTAMP,
                                android.media.ExifInterface.TAG_GPS_IMG_DIRECTION,
                                android.media.ExifInterface.TAG_GPS_IMG_DIRECTION_REF
                            )
                            for (tag in tags) {
                                val v = srcExif.getAttribute(tag)
                                if (!v.isNullOrBlank()) {
                                    dstExif.setAttribute(tag, v)
                                    copied = true
                                }
                            }
                        }
                        if (hasExplicitGps) {
                            fun toExifDms(degAbs: Double): String {
                                val d = degAbs.toInt()
                                val mFull = (degAbs - d) * 60.0
                                val m = mFull.toInt()
                                val sScaled = Math.round((mFull - m) * 60.0 * 10000.0)
                                return "$d/1,$m/1,$sScaled/10000"
                            }
                            dstExif.setAttribute(
                                android.media.ExifInterface.TAG_GPS_LATITUDE,
                                toExifDms(kotlin.math.abs(gpsLat!!))
                            )
                            dstExif.setAttribute(
                                android.media.ExifInterface.TAG_GPS_LATITUDE_REF,
                                if (gpsLat >= 0.0) "N" else "S"
                            )
                            dstExif.setAttribute(
                                android.media.ExifInterface.TAG_GPS_LONGITUDE,
                                toExifDms(kotlin.math.abs(gpsLng!!))
                            )
                            dstExif.setAttribute(
                                android.media.ExifInterface.TAG_GPS_LONGITUDE_REF,
                                if (gpsLng >= 0.0) "E" else "W"
                            )
                            if (gpsAlt != null && gpsAlt.isFinite()) {
                                val altScaled = Math.round(kotlin.math.abs(gpsAlt) * 100.0)
                                dstExif.setAttribute(
                                    android.media.ExifInterface.TAG_GPS_ALTITUDE,
                                    "$altScaled/100"
                                )
                                dstExif.setAttribute(
                                    android.media.ExifInterface.TAG_GPS_ALTITUDE_REF,
                                    if (gpsAlt < 0.0) "1" else "0"
                                )
                            }
                            if (gpsDir != null && gpsDir.isFinite()) {
                                val normDir = ((gpsDir % 360.0) + 360.0) % 360.0
                                val dirScaled = Math.round(normDir * 100.0)
                                dstExif.setAttribute(
                                    android.media.ExifInterface.TAG_GPS_IMG_DIRECTION,
                                    "$dirScaled/100"
                                )
                                dstExif.setAttribute(
                                    android.media.ExifInterface.TAG_GPS_IMG_DIRECTION_REF,
                                    "T"
                                )
                            }
                            copied = true
                        }
                        if (copied) {
                            dstExif.setAttribute(
                                android.media.ExifInterface.TAG_ORIENTATION,
                                android.media.ExifInterface.ORIENTATION_NORMAL.toString()
                            )
                            dstExif.saveAttributes()
                            exifTempFile.readBytes()
                        } else {
                            rawJpeg
                        }
                    } catch (_: Exception) {
                        rawJpeg
                    } finally {
                        try {
                            exifTempFile?.delete()
                        } catch (_: Exception) {}
                    }
                } else {
                    rawJpeg
                }
            } catch (oom: OutOfMemoryError) {
                outBytes = null
                oomMessage = oom.message ?: "Out of memory during photo compositing."
            } catch (_: Throwable) {
                outBytes = null
            } finally {
                try { srcBitmap?.recycle() } catch (_: Exception) {}
                try { orientedBitmap?.recycle() } catch (_: Exception) {}
                try { outBitmap?.recycle() } catch (_: Exception) {}
                try { overlayBitmap?.recycle() } catch (_: Exception) {}
            }
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        if (oomMessage != null) {
                            result.error("OOM", oomMessage, null)
                        } else {
                            result.success(outBytes)
                        }
                    } catch (_: Exception) {}
                }
            }
            }
        } catch (_: Exception) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(null)
                    } catch (_: Exception) {}
                }
            }
        }
    }

    private fun handleEncodeRgbaToJpeg(call: MethodCall, result: MethodChannel.Result) {
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            result.error("CANCELLED", "Activity destroyed before JPEG encode started.", null)
            return
        }

        val rgbaBytes = call.argument<ByteArray>("rgbaBytes")
        val width = call.argument<Number>("width")?.toInt() ?: 0
        val height = call.argument<Number>("height")?.toInt() ?: 0
        val quality = (call.argument<Number>("quality")?.toInt() ?: 92).coerceIn(50, 100)
        val outputPath = call.argument<String>("outputPath")
        val mirrorHorizontal = call.argument<Boolean>("mirrorHorizontal") ?: false

        if (rgbaBytes == null || width <= 0 || height <= 0) {
            result.error(
                "INVALID_ARGS",
                "rgbaBytes, positive width, and positive height are required.",
                null
            )
            return
        }
        if (outputPath != null && outputPath.isBlank()) {
            result.error("INVALID_ARGS", "outputPath must not be blank when provided.", null)
            return
        }

        val expectedBytesLong = width.toLong() * height.toLong() * 4L
        if (expectedBytesLong > Int.MAX_VALUE.toLong() || rgbaBytes.size.toLong() != expectedBytesLong) {
            result.error(
                "INVALID_BYTE_COUNT",
                "Expected $expectedBytesLong RGBA bytes for ${width}x${height}, got ${rgbaBytes.size}.",
                null
            )
            return
        }

        val replied = AtomicBoolean(false)
        fun replySuccessOnMain(value: Any) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    result.success(value)
                }
            }
        }

        fun replyErrorOnMain(code: String, message: String, details: Any? = null) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    result.error(code, message, details)
                }
            }
        }

        try {
            imageEncodeExecutor.execute {
                if (isActivityDestroyed) {
                    replyErrorOnMain("CANCELLED", "Activity destroyed before JPEG encode executed.")
                    return@execute
                }

                var bitmap: Bitmap? = null
                var tempFile: File? = null
                try {
                    val rawBitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply {
                        copyPixelsFromBuffer(ByteBuffer.wrap(rgbaBytes))
                        setHasAlpha(false)
                    }
                    val targetBitmap = if (mirrorHorizontal) {
                        val matrix = Matrix().apply {
                            postScale(-1f, 1f, width / 2f, height / 2f)
                        }
                        try {
                            Bitmap.createBitmap(rawBitmap, 0, 0, width, height, matrix, false).also { mirrored ->
                                mirrored.setHasAlpha(false)
                                if (mirrored !== rawBitmap && !rawBitmap.isRecycled) {
                                    rawBitmap.recycle()
                                }
                            }
                        } catch (t: Throwable) {
                            if (!rawBitmap.isRecycled) {
                                rawBitmap.recycle()
                            }
                            throw t
                        }
                    } else {
                        rawBitmap
                    }
                    bitmap = targetBitmap

                    if (outputPath != null) {
                        val finalFile = File(outputPath).absoluteFile
                        finalFile.parentFile?.mkdirs()
                        val workTempFile = File(
                            finalFile.parentFile,
                            ".${finalFile.name}.${System.nanoTime()}.tmp"
                        )
                        tempFile = workTempFile

                        BufferedOutputStream(FileOutputStream(workTempFile), 65536).use { out ->
                            if (!targetBitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)) {
                                throw IllegalStateException("Bitmap.compress returned false for JPEG encoding.")
                            }
                            out.flush()
                        }

                        if (!workTempFile.renameTo(finalFile)) {
                            workTempFile.copyTo(finalFile, overwrite = true)
                            workTempFile.delete()
                        }
                        tempFile = null

                        if (!finalFile.exists() || finalFile.length() == 0L) {
                            throw IllegalStateException("Encoded JPEG output file is missing or empty.")
                        }
                        replySuccessOnMain(outputPath)
                    } else {
                        val estimatedCapacity = (width.toLong() * height.toLong() / 6L)
                            .coerceIn(65536L, 2L * 1024L * 1024L)
                            .toInt()
                        val outStream = ByteArrayOutputStream(estimatedCapacity)
                        if (!targetBitmap.compress(Bitmap.CompressFormat.JPEG, quality, outStream)) {
                            throw IllegalStateException("Bitmap.compress returned false for JPEG encoding.")
                        }
                        replySuccessOnMain(outStream.toByteArray())
                    }
                } catch (oom: OutOfMemoryError) {
                    replyErrorOnMain("ENCODE_OOM", oom.message ?: "Out of memory during JPEG encoding.")
                } catch (e: Exception) {
                    replyErrorOnMain("ENCODE_ERROR", e.message ?: "Failed to encode RGBA to JPEG.")
                } finally {
                    if (tempFile != null && tempFile.exists()) {
                        try {
                            tempFile.delete()
                        } catch (_: Exception) {
                            // Ignore temp cleanup failure
                        }
                    }
                    if (bitmap != null && !bitmap.isRecycled) {
                        bitmap.recycle()
                    }
                }
            }
        } catch (_: Exception) {
            replyErrorOnMain("ENCODE_INIT_ERROR", "Unable to schedule JPEG encode task.")
        }
    }

    // =========================================================================
    // 9. Fast <1ms Native Online Connectivity Check
    // =========================================================================

    private fun getOrCreateConnectivityManager(): ConnectivityManager? {
        connectivityManager?.let { return it }
        return try {
            (applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)
                .also { connectivityManager = it }
        } catch (_: Exception) {
            null
        }
    }

    private fun isDeviceOnline(): Boolean {
        return try {
            val cm = getOrCreateConnectivityManager()
            if (cm == null) {
                false
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val network = cm.activeNetwork
                val caps = if (network != null) cm.getNetworkCapabilities(network) else null
                caps != null &&
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            } else {
                @Suppress("DEPRECATION")
                val info = cm.activeNetworkInfo
                @Suppress("DEPRECATION")
                info != null && info.isConnected
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun handleIsOnline(result: MethodChannel.Result) {
        result.success(isDeviceOnline())
    }

    // =========================================================================
    // 10. Native Android Geocoder & Fast Last-Known Location
    // =========================================================================

    private fun handleReverseGeocode(call: MethodCall, result: MethodChannel.Result) {
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            result.success(null)
            return
        }

        val lat = call.argument<Number>("latitude")?.toDouble()
        val lng = call.argument<Number>("longitude")?.toDouble()
        if (lat == null || lng == null || !lat.isFinite() || !lng.isFinite() ||
            lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0
        ) {
            result.error("INVALID_ARGS", "Valid latitude and longitude are required.", null)
            return
        }

        // Never attempt blocking network Geocoder IPC when offline or Geocoder is absent
        if (!isDeviceOnline() || !Geocoder.isPresent()) {
            result.success(null)
            return
        }

        val replied = AtomicBoolean(false)
        lateinit var timeoutRunnable: Runnable
        fun replySuccessOnMain(value: Any?) {
            mainHandler.post {
                mainHandler.removeCallbacks(timeoutRunnable)
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    result.success(value)
                }
            }
        }
        timeoutRunnable = Runnable {
            if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                replied.compareAndSet(false, true)
            ) {
                result.success(null)
            }
        }

        try {
            mainHandler.postDelayed(timeoutRunnable, GEOCODER_API33_TIMEOUT_MS)
            geocoderExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) {
                    replySuccessOnMain(null)
                    return@execute
                }
                try {
                    val locale = Locale.Builder().setLanguage("vi").setRegion("VN").build()
                    val geocoder = Geocoder(applicationContext, locale)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        reverseGeocodeApi33(geocoder, lat, lng) { payload ->
                            replySuccessOnMain(payload)
                        }
                    } else {
                        @Suppress("DEPRECATION")
                        val addresses = geocoder.getFromLocation(lat, lng, 3)
                        replySuccessOnMain(buildBestGeocoderPayload(addresses))
                    }
                } catch (_: Exception) {
                    replySuccessOnMain(null)
                }
            }
        } catch (_: Exception) {
            replySuccessOnMain(null)
        }
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun reverseGeocodeApi33(
        geocoder: Geocoder,
        lat: Double,
        lng: Double,
        callback: (Map<String, Any?>?) -> Unit
    ) {
        try {
            geocoder.getFromLocation(
                lat,
                lng,
                3,
                object : Geocoder.GeocodeListener {
                    override fun onGeocode(addresses: MutableList<Address>) {
                        callback(buildBestGeocoderPayload(addresses))
                    }

                    override fun onError(errorMessage: String?) {
                        callback(null)
                    }
                }
            )
        } catch (_: Exception) {
            callback(null)
        }
    }

    private fun buildBestGeocoderPayload(addresses: List<Address>?): Map<String, Any?>? {
        if (addresses.isNullOrEmpty()) return null

        val best = addresses.firstOrNull { addr ->
            !cleanGeoToken(addr.subThoroughfare).isNullOrEmpty() &&
                !cleanGeoToken(addr.thoroughfare).isNullOrEmpty()
        } ?: addresses.firstOrNull { addr ->
            !cleanGeoToken(addr.thoroughfare).isNullOrEmpty()
        } ?: addresses.first()

        var houseNumber = cleanGeoToken(best.subThoroughfare)
        val road = cleanGeoToken(best.thoroughfare)
        var subLocality = cleanGeoToken(best.subLocality)
        val locality = cleanGeoToken(best.locality)
        val subAdminArea = cleanGeoToken(best.subAdminArea)
        val adminArea = cleanGeoToken(best.adminArea)
        val featureName = cleanGeoToken(best.featureName)

        // Extract house number from featureName if Android omitted subThoroughfare
        val postalCode = cleanGeoToken(best.postalCode)
        if (houseNumber == null && featureName != null &&
            !featureName.equals(road, ignoreCase = true) &&
            !featureName.equals(subLocality, ignoreCase = true) &&
            !featureName.equals(locality, ignoreCase = true) &&
            !featureName.equals(subAdminArea, ignoreCase = true) &&
            !featureName.equals(adminArea, ignoreCase = true) &&
            !featureName.equals(postalCode, ignoreCase = true)
        ) {
            val match = LEADING_HOUSE_NUMBER_REGEX.find(featureName)
            if (match != null && featureName.length <= 24) {
                houseNumber = match.groupValues[1]
            }
        }

        val line0Segments: List<String> = if (best.maxAddressLineIndex >= 0) {
            cleanGeoToken(best.getAddressLine(0))
                ?.split(',')
                ?.map { it.trim() }
                ?.filter { seg ->
                    if (seg.isEmpty()) return@filter false
                    val lower = seg.lowercase(Locale.ROOT)
                    lower != "việt nam" && lower != "viet nam" && lower != "vietnam" &&
                        lower != "unnamed road" && lower != "đường không tên"
                }
                ?: emptyList()
        } else {
            emptyList()
        }

        // If houseNumber is still null, check if addressLine(0) starts with "<houseNumber> <road>"
        if (houseNumber == null && road != null && line0Segments.isNotEmpty()) {
            val firstSeg = line0Segments.first()
            if (firstSeg.contains(road, ignoreCase = true)) {
                val match = LEADING_HOUSE_NUMBER_REGEX.find(firstSeg)
                if (match != null) {
                    houseNumber = match.groupValues[1]
                }
            }
        }

        // Fill missing subLocality from addressLine(0) when Google formatted line has Ward
        if (subLocality == null && line0Segments.size >= 4) {
            val candidate = line0Segments[1]
            if (!candidate.equals(locality, ignoreCase = true) &&
                !candidate.equals(subAdminArea, ignoreCase = true) &&
                !candidate.equals(adminArea, ignoreCase = true)
            ) {
                subLocality = candidate
            }
        }

        val parts = ArrayList<String>(6)
        fun addUniquePart(raw: String?) {
            val cleaned = cleanGeoToken(raw) ?: return
            for (segment in cleaned.split(',')) {
                val token = segment.trim()
                if (token.isEmpty()) continue
                val lower = token.lowercase(Locale.ROOT)
                if (lower == "unnamed road" || lower == "đường không tên") continue
                val dup = parts.any { existing ->
                    val exLower = existing.lowercase(Locale.ROOT)
                    exLower == lower ||
                        (lower.length >= 3 && exLower.contains(lower)) ||
                        (exLower.length >= 3 && lower.contains(exLower))
                }
                if (!dup) parts.add(token)
            }
        }

        val streetPart = when {
            houseNumber != null && road != null -> {
                if (road.lowercase(Locale.ROOT).contains(houseNumber.lowercase(Locale.ROOT))) {
                    road
                } else {
                    "$houseNumber $road"
                }
            }
            road != null -> road
            houseNumber != null -> houseNumber
            else -> null
        }
        addUniquePart(streetPart)
        addUniquePart(subLocality)
        addUniquePart(locality)
        addUniquePart(subAdminArea)
        addUniquePart(adminArea)

        val hasDistrictOrCity = subLocality != null ||
            locality != null ||
            subAdminArea != null ||
            adminArea != null

        if (streetPart == null && line0Segments.isNotEmpty()) {
            for (seg in line0Segments) {
                addUniquePart(seg)
            }
        }

        if (parts.isEmpty() && featureName != null) {
            addUniquePart(featureName)
        }

        val filteredParts = if (hasDistrictOrCity || parts.size >= 2) {
            parts.filterNot {
                val l = it.lowercase(Locale.ROOT)
                l == "việt nam" || l == "viet nam" || l == "vietnam"
            }
        } else {
            parts
        }

        val formatted = if (filteredParts.isNotEmpty()) {
            filteredParts.joinToString(", ")
        } else {
            cleanGeoToken(best.countryName)
        }

        if (formatted.isNullOrEmpty() &&
            houseNumber == null &&
            road == null &&
            subLocality == null &&
            locality == null &&
            subAdminArea == null &&
            adminArea == null
        ) {
            return null
        }

        return hashMapOf<String, Any?>(
            "houseNumber" to houseNumber,
            "road" to road,
            "subLocality" to subLocality,
            "locality" to locality,
            "subAdminArea" to subAdminArea,
            "adminArea" to adminArea,
            "featureName" to featureName,
            "formatted" to formatted
        )
    }

    private fun cleanGeoToken(raw: String?): String? {
        if (raw == null) return null
        val cleanedSegments = raw.split(',')
            .map { seg ->
                seg.trim()
                    .replace(PLUS_CODE_TOKEN_REGEX, "")
                    .replace(WHITESPACE_REGEX, " ")
                    .trim()
            }
            .filter { it.isNotEmpty() }
        if (cleanedSegments.isEmpty()) return null
        return cleanedSegments.joinToString(", ")
    }

    @SuppressLint("MissingPermission")
    private fun handleFastLastKnownLocation(result: MethodChannel.Result) {
        runOffMainThread(result, null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val hasFine = applicationContext.checkSelfPermission(
                    Manifest.permission.ACCESS_FINE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
                val hasCoarse = applicationContext.checkSelfPermission(
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
                if (!hasFine && !hasCoarse) {
                    return@runOffMainThread null
                }
            }

            val lm = (locationManager
                ?: applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager)
                .also { locationManager = it }
            if (lm == null) {
                return@runOffMainThread null
            }

            val nowMs = System.currentTimeMillis()
            val maxAgeMs = 24L * 60L * 60L * 1000L
            val providers = arrayOf(
                LocationManager.GPS_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.PASSIVE_PROVIDER
            )

            var best: Location? = null
            for (provider in providers) {
                val loc = try {
                    lm.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    null
                } catch (_: Exception) {
                    null
                } ?: continue

                if (IntegrityBridge.isLocationMocked(loc)) continue
                if (!loc.latitude.isFinite() || !loc.longitude.isFinite()) continue
                if (loc.latitude == 0.0 && loc.longitude == 0.0) continue
                if (loc.time <= 0L) continue
                val ageMs = nowMs - loc.time
                if (ageMs < -60_000L || ageMs > maxAgeMs) continue

                val currentBest = best
                if (currentBest == null ||
                    loc.time > currentBest.time ||
                    (loc.time == currentBest.time &&
                        loc.hasAccuracy() &&
                        (!currentBest.hasAccuracy() || loc.accuracy < currentBest.accuracy))
                ) {
                    best = loc
                }
            }

            val chosen = best ?: return@runOffMainThread null

            hashMapOf<String, Any?>(
                "latitude" to chosen.latitude,
                "longitude" to chosen.longitude,
                "accuracy" to if (chosen.hasAccuracy()) chosen.accuracy.toDouble() else 0.0,
                "altitude" to if (chosen.hasAltitude()) chosen.altitude else 0.0,
                "altitudeAccuracy" to if (LocationCompat.hasVerticalAccuracy(chosen)) {
                    LocationCompat.getVerticalAccuracyMeters(chosen).toDouble()
                } else {
                    0.0
                },
                "mslAltitude" to if (LocationCompat.hasMslAltitude(chosen)) {
                    LocationCompat.getMslAltitudeMeters(chosen)
                } else {
                    null
                },
                "mslAltitudeAccuracy" to if (LocationCompat.hasMslAltitudeAccuracy(chosen)) {
                    LocationCompat.getMslAltitudeAccuracyMeters(chosen).toDouble()
                } else {
                    null
                },
                "timeMs" to chosen.time
            )
        }
    }

    private fun <T> runOffMainThread(
        result: MethodChannel.Result,
        fallback: T,
        block: () -> T
    ) {
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            return
        }
        val replied = AtomicBoolean(false)
        fun reply(value: T) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    try {
                        result.success(value)
                    } catch (_: Exception) {}
                }
            }
        }
        try {
            cameraProbeExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) return@execute
                val out = try {
                    block()
                } catch (_: Exception) {
                    fallback
                }
                reply(out)
            }
        } catch (_: Exception) {
            reply(fallback)
        }
    }

    private fun handleConvertToMslAltitude(call: MethodCall, result: MethodChannel.Result) {
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            return
        }
        val lat = call.argument<Number>("latitude")?.toDouble()
        val lng = call.argument<Number>("longitude")?.toDouble()
        val alt = call.argument<Number>("altitude")?.toDouble()
        val altAcc = call.argument<Number>("altitudeAccuracy")?.toDouble()
        if (lat == null || lng == null || alt == null ||
            !lat.isFinite() || !lng.isFinite() || !alt.isFinite()
        ) {
            result.success(null)
            return
        }

        val loc = Location(LocationManager.GPS_PROVIDER).apply {
            latitude = lat
            longitude = lng
            altitude = alt
            if (altAcc != null && altAcc.isFinite() && altAcc > 0.0) {
                LocationCompat.setVerticalAccuracyMeters(this, altAcc.toFloat())
            }
        }

        if (LocationCompat.hasMslAltitude(loc)) {
            result.success(
                hashMapOf<String, Any?>(
                    "mslAltitudeMeters" to LocationCompat.getMslAltitudeMeters(loc),
                    "mslAltitudeAccuracyMeters" to if (LocationCompat.hasMslAltitudeAccuracy(loc)) {
                        LocationCompat.getMslAltitudeAccuracyMeters(loc).toDouble()
                    } else {
                        altAcc
                    }
                )
            )
            return
        }

        val replied = AtomicBoolean(false)
        fun replyOnMain(value: Any?) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                    replied.compareAndSet(false, true)
                ) {
                    try {
                        result.success(value)
                    } catch (_: Exception) {
                        // Ignore if engine already detached
                    }
                }
            }
        }

        try {
            mslExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) {
                    return@execute
                }
                val converted = try {
                    AltitudeConverterCompat.addMslAltitudeToLocation(applicationContext, loc)
                    if (LocationCompat.hasMslAltitude(loc)) {
                        hashMapOf<String, Any?>(
                            "mslAltitudeMeters" to LocationCompat.getMslAltitudeMeters(loc),
                            "mslAltitudeAccuracyMeters" to if (LocationCompat.hasMslAltitudeAccuracy(loc)) {
                                LocationCompat.getMslAltitudeAccuracyMeters(loc).toDouble()
                            } else {
                                altAcc
                            }
                        )
                    } else {
                        null
                    }
                } catch (_: Exception) {
                    null
                }
                replyOnMain(converted)
            }
        } catch (_: Exception) {
            if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                replied.compareAndSet(false, true)
            ) {
                try {
                    result.success(null)
                } catch (_: Exception) {
                    // Ignore if engine already detached
                }
            }
        }
    }

    private data class BackCameraSpec(
        val id: String,
        val eq35mm: Double,
        val hasFlash: Boolean,
        val rawFocal: Float,
        val hasPhysicalSensor: Boolean,
        val sensorOrientation: Int,
        val minZoomRatio: Float,
        val maxPixels: Long,
        val minFocusDiopters: Float,
        val horizontalFovDeg: Double,
        val isLikelyMacro: Boolean,
        val isBindableByCameraX: Boolean,
    )

    @OptIn(ExperimentalCamera2Interop::class)
    private fun queryCameraXBindableIds(): Set<String> {
        return try {
            val provider = ProcessCameraProvider.getInstance(applicationContext)
                .get(1500L, TimeUnit.MILLISECONDS)
            val ids = LinkedHashSet<String>()
            for (info in provider.availableCameraInfos) {
                try {
                    val cid = Camera2CameraInfo.from(info).cameraId
                    if (cid.isNotEmpty()) ids.add(cid)
                } catch (_: Exception) {}
            }
            ids
        } catch (_: Exception) {
            emptySet()
        }
    }

    private fun isUsableBackPhotoLens(
        chars: CameraCharacteristics,
        requireMinResolution: Boolean = true
    ): Boolean {
        val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
        if (caps != null) {
            if (!caps.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE)) {
                return false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                caps.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_MONOCHROME)
            ) {
                return false
            }
        }
        if (requireMinResolution) {
            val streamMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val jpegSizes = streamMap?.getOutputSizes(android.graphics.ImageFormat.JPEG)
            val maxPhoto = jpegSizes?.maxByOrNull { it.width.toLong() * it.height.toLong() }
            if (maxPhoto != null) {
                val maxDim = maxOf(maxPhoto.width, maxPhoto.height)
                val pixels = maxPhoto.width.toLong() * maxPhoto.height.toLong()
                // Filter out 2MP (1600x1200 = 1.92MP) macro/depth/aux sensors; keep 3MP/5MP/8MP+ ultrawides.
                if (maxDim < 1800 && pixels < 3_000_000L) {
                    return false
                }
            }
        }
        return true
    }

    private fun buildBackCameraSpec(
        id: String,
        chars: CameraCharacteristics,
        bindableIds: Set<String>,
        requireMinResolution: Boolean,
    ): BackCameraSpec? {
        val facing = chars.get(CameraCharacteristics.LENS_FACING)
        if (facing != CameraCharacteristics.LENS_FACING_BACK) return null
        if (!isUsableBackPhotoLens(chars, requireMinResolution = requireMinResolution)) return null
        val focals = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
        val sensor = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
        val sensorWidth = sensor?.width ?: 0f
        val hasPhysSensor = sensorWidth > 0f
        val validFocals = focals?.filter { it > 0f } ?: emptyList()
        if (validFocals.isEmpty()) return null
        fun toEq35mm(focal: Float): Double =
            if (hasPhysSensor) {
                (36.0 * focal) / sensorWidth
            } else {
                focal * 6.0
            }
        // Logical multi-cameras list all sub-lens focals; prefer standard wide
        // (20..35mm eq) closest to 25mm when multiple exist so primary camera isn't tagged ultrawide.
        var chosenFocal = validFocals.first()
        val eq35mm = if (validFocals.size > 1) {
            val paired = validFocals
                .map { f -> f to toEq35mm(f) }
                .filter { it.second.isFinite() && it.second > 0.0 }
            val best = paired
                .filter { it.second in 20.0..35.0 }
                .minByOrNull { kotlin.math.abs(it.second - 25.0) }
                ?: paired.minByOrNull { it.second }
                ?: return null
            chosenFocal = best.first
            best.second
        } else {
            toEq35mm(validFocals.first())
        }
        if (!eq35mm.isFinite() || eq35mm <= 0.0) return null
        val hasFlash = try {
            chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
        } catch (_: Exception) {
            false
        }
        val orientation = try {
            chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        } catch (_: Exception) {
            90
        }
        val minZoom = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)?.lower ?: 1.0f
            } catch (_: Exception) {
                1.0f
            }
        } else {
            1.0f
        }
        val streamMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val jpegSizes = streamMap?.getOutputSizes(android.graphics.ImageFormat.JPEG)
        val maxPhoto = jpegSizes?.maxByOrNull { it.width.toLong() * it.height.toLong() }
        val maxPixels = if (maxPhoto != null) {
            maxPhoto.width.toLong() * maxPhoto.height.toLong()
        } else {
            0L
        }
        val minFocusDiopters = try {
            chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        } catch (_: Exception) {
            0f
        }
        val horizontalFovDeg = if (hasPhysSensor && chosenFocal > 0f) {
            Math.toDegrees(2.0 * atan((sensorWidth / (2.0 * chosenFocal)).toDouble()))
        } else {
            0.0
        }
        // Dedicated macro lenses (e.g. Samsung A52-A55 / Redmi Note 5MP macro) focus
        // strictly at 3-7cm (>= 14 diopters) with narrower FOV (< 85°), whereas real
        // ultrawides focus to infinity (0..12 diopters) with FOV >= 90°.
        val isLikelyMacro = minFocusDiopters >= 14.0f &&
            (horizontalFovDeg <= 0.0 || horizontalFovDeg < 85.0)
        val isBindable = bindableIds.isEmpty() || bindableIds.contains(id)
        return BackCameraSpec(
            id = id,
            eq35mm = eq35mm,
            hasFlash = hasFlash,
            rawFocal = chosenFocal,
            hasPhysicalSensor = hasPhysSensor,
            sensorOrientation = orientation,
            minZoomRatio = minZoom,
            maxPixels = maxPixels,
            minFocusDiopters = minFocusDiopters,
            horizontalFovDeg = horizontalFovDeg,
            isLikelyMacro = isLikelyMacro,
            isBindableByCameraX = isBindable,
        )
    }

    private fun handleGetBackCameraFocalSpecs(result: MethodChannel.Result) {
        runOffMainThread(result, emptyMap<String, Any>()) {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                ?: return@runOffMainThread emptyMap<String, Any>()
            val cameraIds = try {
                manager.cameraIdList
            } catch (_: Exception) {
                emptyArray<String>()
            }
            val bindableIds = queryCameraXBindableIds()
            val specs = ArrayList<BackCameraSpec>()
            for (id in cameraIds) {
                try {
                    val chars = manager.getCameraCharacteristics(id)
                    buildBackCameraSpec(
                        id = id,
                        chars = chars,
                        bindableIds = bindableIds,
                        requireMinResolution = true,
                    )?.let { specs.add(it) }
                } catch (_: Exception) {
                }
            }
            // Fallback for ultra-low-end legacy devices where all back cameras are < 1800px.
            if (specs.isEmpty()) {
                for (id in cameraIds) {
                    try {
                        val chars = manager.getCameraCharacteristics(id)
                        buildBackCameraSpec(
                            id = id,
                            chars = chars,
                            bindableIds = bindableIds,
                            requireMinResolution = false,
                        )?.let { specs.add(it) }
                    } catch (_: Exception) {}
                }
            }
            if (specs.isEmpty()) {
                return@runOffMainThread emptyMap<String, Any>()
            }
            // Prefer CameraX-bindable back cameras with flash & logical zoom-out when selecting primary lens (~25mm).
            val bindableSpecs = specs.filter { it.isBindableByCameraX }
            val candidateBase = if (bindableSpecs.isNotEmpty()) bindableSpecs else specs
            val nonMacroBase = candidateBase.filter { !it.isLikelyMacro }
            val safeBase = if (nonMacroBase.isNotEmpty()) nonMacroBase else candidateBase
            val flashSpecs = safeBase.filter { it.hasFlash }
            val mainPool = if (flashSpecs.isNotEmpty()) flashSpecs else safeBase
            val logicalZoomMainPool = mainPool.filter { it.minZoomRatio > 0.1f && it.minZoomRatio < 0.95f }
            val preferredMainPool = if (logicalZoomMainPool.isNotEmpty()) logicalZoomMainPool else mainPool
            val mainSpec = preferredMainPool
                .filter { it.eq35mm in 20.0..35.0 }
                .minByOrNull { kotlin.math.abs(it.eq35mm - 25.0) }
                ?: preferredMainPool.minByOrNull { kotlin.math.abs(it.eq35mm - 25.0) }
            val mainId = mainSpec?.id
            val map = LinkedHashMap<String, Any>()
            val backOrientations = LinkedHashMap<String, Int>()
            if (mainSpec != null) {
                map[mainSpec.id] = mainSpec.eq35mm
                map["__recommendedMainId"] = mainSpec.id
                backOrientations[mainSpec.id] = mainSpec.sensorOrientation
            }
            data class UwCandidate(
                val id: String,
                val effectiveEq: Double,
                val isBindable: Boolean,
                val maxPixels: Long,
                val horizontalFovDeg: Double,
                val orientation: Int,
            )
            val uwCandidates = ArrayList<UwCandidate>()
            for (spec in specs) {
                if (spec.id == mainId) continue
                if (spec.isLikelyMacro) continue
                // When SENSOR_INFO_PHYSICAL_SIZE is missing/zero or misreported on an OEM aux lens,
                // compute eq35mm via raw focal-length ratio relative to the main lens.
                val rawFocalRatio = if (mainSpec != null && mainSpec.rawFocal > 0f && spec.rawFocal > 0f) {
                    (spec.rawFocal / mainSpec.rawFocal).toDouble()
                } else {
                    1.0
                }
                val isWiderByRawFocal = mainSpec != null && rawFocalRatio > 0.15 && rawFocalRatio < 0.78
                val isWiderByFov = spec.horizontalFovDeg >= 88.0 &&
                    (mainSpec == null || mainSpec.horizontalFovDeg <= 0.0 ||
                        spec.horizontalFovDeg > mainSpec.horizontalFovDeg + 12.0)
                var effectiveEq = if (!spec.hasPhysicalSensor && mainSpec != null && mainSpec.rawFocal > 0f) {
                    mainSpec.eq35mm * rawFocalRatio
                } else {
                    spec.eq35mm
                }
                if (mainSpec != null && (isWiderByRawFocal || isWiderByFov) &&
                    effectiveEq >= mainSpec.eq35mm * 0.85
                ) {
                    val ratioToUse = if (isWiderByRawFocal) rawFocalRatio else 0.55
                    effectiveEq = (mainSpec.eq35mm * ratioToUse).coerceIn(8.0, mainSpec.eq35mm * 0.80)
                }
                if (!effectiveEq.isFinite() || effectiveEq <= 0.0) continue
                val isUltrawideCandidate = mainSpec != null &&
                    ((effectiveEq >= 4.0 && effectiveEq < mainSpec.eq35mm * 0.88) ||
                        isWiderByRawFocal ||
                        isWiderByFov)
                if (isUltrawideCandidate) {
                    uwCandidates.add(
                        UwCandidate(
                            id = spec.id,
                            effectiveEq = effectiveEq,
                            isBindable = spec.isBindableByCameraX,
                            maxPixels = spec.maxPixels,
                            horizontalFovDeg = spec.horizontalFovDeg,
                            orientation = spec.sensorOrientation,
                        )
                    )
                }
                if (flashSpecs.isEmpty() || spec.hasFlash || isUltrawideCandidate) {
                    // Keep flash-capable lenses and verified ultrawide lenses; omit non-flash
                    // macro/depth/virtual lenses so they are never picked as main.
                    map[spec.id] = effectiveEq
                    backOrientations[spec.id] = spec.sensorOrientation
                }
            }
            if (backOrientations.isNotEmpty()) {
                map["__backOrientations"] = backOrientations
            }
            if (bindableIds.isNotEmpty()) {
                map["__cameraXBindableIds"] = bindableIds.toList()
            }
            map["__buildFingerprint"] = Build.FINGERPRINT

            var hasLogicalZoomOut = false
            var hiddenUltrawideDetected = false
            if (mainSpec != null) {
                try {
                    val mainChars = manager.getCameraCharacteristics(mainSpec.id)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        val zoomRange = mainChars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                        if (zoomRange != null && zoomRange.lower > 0.1f && zoomRange.lower < 0.95f) {
                            map["__nativeMinZoom"] = zoomRange.lower.toDouble()
                            hasLogicalZoomOut = true
                        }
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        val caps = mainChars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
                        val isLogical = caps?.contains(
                            CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_LOGICAL_MULTI_CAMERA
                        ) == true
                        val physIds = mainChars.physicalCameraIds
                        if (isLogical || physIds.isNotEmpty()) {
                            var minPhysEq = Double.MAX_VALUE
                            var minPhysId: String? = null
                            for (physId in physIds) {
                                try {
                                    val pChars = manager.getCameraCharacteristics(physId)
                                    val pSpec = buildBackCameraSpec(
                                        id = physId,
                                        chars = pChars,
                                        bindableIds = bindableIds,
                                        requireMinResolution = true,
                                    ) ?: continue
                                    if (pSpec.isLikelyMacro) continue
                                    val pEq = if (pSpec.hasPhysicalSensor) {
                                        pSpec.eq35mm
                                    } else if (mainSpec.rawFocal > 0f) {
                                        mainSpec.eq35mm * (pSpec.rawFocal / mainSpec.rawFocal)
                                    } else {
                                        pSpec.eq35mm
                                    }
                                    if (pEq.isFinite() && pEq >= 4.0 && pEq < minPhysEq) {
                                        minPhysEq = pEq
                                        minPhysId = physId
                                    }
                                } catch (_: Exception) {
                                }
                            }
                            if (minPhysEq < mainSpec.eq35mm * 0.88) {
                                map["__logicalUltrawideRatio"] =
                                    (minPhysEq / mainSpec.eq35mm).coerceIn(0.4, 0.7)
                                val physBindable = minPhysId != null &&
                                    cameraIds.contains(minPhysId) &&
                                    (bindableIds.isEmpty() || bindableIds.contains(minPhysId))
                                if (physBindable && minPhysId != null && minPhysEq < mainSpec.eq35mm * 0.85) {
                                    map["__physicalUltrawideId"] = minPhysId
                                    if (!map.containsKey(minPhysId)) {
                                        map[minPhysId] = minPhysEq
                                        val pOrient = try {
                                            manager.getCameraCharacteristics(minPhysId)
                                                .get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
                                        } catch (_: Exception) {
                                            90
                                        }
                                        backOrientations[minPhysId] = pOrient
                                        map["__backOrientations"] = backOrientations
                                    }
                                    if (uwCandidates.none { it.id == minPhysId }) {
                                        uwCandidates.add(
                                            UwCandidate(
                                                id = minPhysId,
                                                effectiveEq = minPhysEq,
                                                isBindable = true,
                                                maxPixels = 8_000_000L,
                                                horizontalFovDeg = 110.0,
                                                orientation = backOrientations[minPhysId] ?: 90,
                                            )
                                        )
                                    }
                                } else if (!hasLogicalZoomOut) {
                                    hiddenUltrawideDetected = true
                                }
                            }
                        }
                    }
                } catch (_: Exception) {
                }

                // Also probe common hidden OEM auxiliary camera IDs (Xiaomi/OPPO/Vivo)
                // purely to distinguish OEM firmware locks from hardware absence.
                if (!hasLogicalZoomOut && uwCandidates.none { it.isBindable }) {
                    val probeIds = listOf("2", "3", "4", "5", "6", "20", "21", "22")
                    for (hid in probeIds) {
                        if (cameraIds.contains(hid)) continue
                        try {
                            val hChars = manager.getCameraCharacteristics(hid)
                            val hSpec = buildBackCameraSpec(
                                id = hid,
                                chars = hChars,
                                bindableIds = bindableIds,
                                requireMinResolution = true,
                            ) ?: continue
                            if (!hSpec.isLikelyMacro && hSpec.eq35mm < mainSpec.eq35mm * 0.82) {
                                hiddenUltrawideDetected = true
                                break
                            }
                        } catch (_: Exception) {
                        }
                    }
                }
            }

            // Rank dedicated ultrawide candidates: CameraX-bindable first, then real high-res
            // ultrawide (>= 7MP) over smaller aux sensors, then closest to ~13-16mm wide FOV.
            val bestUw = uwCandidates
                .sortedWith(
                    compareByDescending<UwCandidate> { it.isBindable }
                        .thenByDescending { it.maxPixels >= 7_000_000L }
                        .thenByDescending { it.horizontalFovDeg >= 95.0 }
                        .thenBy { kotlin.math.abs(it.effectiveEq - 14.0) }
                )
                .firstOrNull()
            if (bestUw != null && bestUw.isBindable) {
                map["__recommendedUltrawideId"] = bestUw.id
            }
            val uwStatus = when {
                hasLogicalZoomOut -> "logical_zoom"
                bestUw != null && bestUw.isBindable -> "dedicated_lens"
                hiddenUltrawideDetected -> "oem_locked"
                else -> "none"
            }
            map["__ultrawideStatus"] = uwStatus
            map
        }
    }

    private fun handleGetFlashCapabilities(result: MethodChannel.Result) {
        runOffMainThread(result, emptyMap<String, Boolean>()) {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                ?: return@runOffMainThread emptyMap<String, Boolean>()
            val map = LinkedHashMap<String, Boolean>()
            val cameraIds = try {
                manager.cameraIdList
            } catch (_: Exception) {
                emptyArray<String>()
            }
            for (id in cameraIds) {
                val available = try {
                    val chars = manager.getCameraCharacteristics(id)
                    chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                } catch (_: Exception) {
                    false
                }
                map[id] = available
            }
            map
        }
    }

    private fun hasCamcorderQuality(
        cameraId: String,
        idInt: Int?,
        quality: Int,
        minLong: Int,
        minShort: Int
    ): Boolean? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val profiles = CamcorderProfile.getAll(cameraId, quality) ?: return false
                profiles.videoProfiles.any { vp ->
                    maxOf(vp.width, vp.height) >= minLong &&
                        minOf(vp.width, vp.height) >= minShort
                }
            } else if (idInt != null) {
                @Suppress("DEPRECATION")
                CamcorderProfile.hasProfile(idInt, quality)
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun handleGetVideoQualityCapabilities(result: MethodChannel.Result) {
        runOffMainThread(result, emptyMap<String, List<String>>()) {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                ?: return@runOffMainThread emptyMap<String, List<String>>()
            val map = HashMap<String, List<String>>()
            for (id in manager.cameraIdList) {
                try {
                    val chars = manager.getCameraCharacteristics(id)
                    val streamMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                    val recorderSizes = streamMap?.getOutputSizes(MediaRecorder::class.java)

                    fun supportsSize(minLong: Int, minShort: Int): Boolean {
                        val list = recorderSizes ?: return false
                        return list.any { size ->
                            maxOf(size.width, size.height) >= minLong &&
                                minOf(size.width, size.height) >= minShort
                        }
                    }

                    val idInt = id.toIntOrNull()
                    val profile720 = hasCamcorderQuality(id, idInt, CamcorderProfile.QUALITY_720P, 1280, 720)
                    val profile1080 = hasCamcorderQuality(id, idInt, CamcorderProfile.QUALITY_1080P, 1920, 1080)
                    val profile4k = hasCamcorderQuality(id, idInt, CamcorderProfile.QUALITY_2160P, 3840, 2160)
                    val hasProfiles = profile720 == true || profile1080 == true || profile4k == true

                    val has4k = if (hasProfiles) {
                        profile4k == true && (recorderSizes == null || supportsSize(3840, 2160))
                    } else if (recorderSizes != null) {
                        supportsSize(3840, 2160)
                    } else {
                        false
                    }

                    val has1080 = if (hasProfiles) {
                        (profile1080 == true || has4k) && (recorderSizes == null || supportsSize(1920, 1080))
                    } else if (recorderSizes != null) {
                        supportsSize(1920, 1080)
                    } else {
                        false
                    }

                    val has720 = if (hasProfiles) {
                        (profile720 == true || has1080 || has4k) && (recorderSizes == null || supportsSize(1280, 720))
                    } else if (recorderSizes != null) {
                        supportsSize(1280, 720)
                    } else {
                        true
                    }

                    val caps = mutableListOf<String>()
                    if (has720) caps.add("hd720")
                    if (has1080) caps.add("fhd1080")
                    if (has4k) caps.add("uhd4k")
                    if (caps.isEmpty()) caps.add("hd720")
                    map[id] = caps
                } catch (_: Exception) {
                }
            }
            map
        }
    }

    private fun handleGetCameraHardwareSpecs(result: MethodChannel.Result) {
        runOffMainThread(result, emptyList<Map<String, Any>>()) {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                ?: return@runOffMainThread emptyList<Map<String, Any>>()
            val list = mutableListOf<Map<String, Any>>()
            for (id in manager.cameraIdList) {
                try {
                    val chars = manager.getCameraCharacteristics(id)
                    val facingInt = chars.get(CameraCharacteristics.LENS_FACING)
                    val facing = when (facingInt) {
                        CameraCharacteristics.LENS_FACING_FRONT -> "front"
                        CameraCharacteristics.LENS_FACING_EXTERNAL -> "external"
                        else -> "back"
                    }
                    val streamMap = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                    val jpegSizes = streamMap?.getOutputSizes(android.graphics.ImageFormat.JPEG)
                    val maxPhoto = jpegSizes?.maxByOrNull { it.width.toLong() * it.height.toLong() }
                    val maxW = maxPhoto?.width ?: 0
                    val maxH = maxPhoto?.height ?: 0
                    val photoMp = if (maxW > 0 && maxH > 0) (maxW * maxH) / 1_000_000.0 else 0.0

                    var minZ = 1.0
                    var maxZ = (chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1.0f).toDouble()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        val range = chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                        if (range != null) {
                            minZ = range.lower.toDouble()
                            maxZ = range.upper.toDouble()
                        }
                    }

                    val hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                    val hwInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL)
                    val hwLevel = when (hwInt) {
                        CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3 -> "LEVEL_3"
                        CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "FULL"
                        CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "LIMITED"
                        else -> "LEGACY"
                    }

                    val recorderSizes = streamMap?.getOutputSizes(MediaRecorder::class.java)
                    fun supportsVid(w: Int, h: Int): Boolean {
                        val arr = recorderSizes ?: return false
                        return arr.any { maxOf(it.width, it.height) >= w && minOf(it.width, it.height) >= h }
                    }
                    val vidQualities = mutableListOf<String>()
                    if (supportsVid(1280, 720)) vidQualities.add("720p")
                    if (supportsVid(1920, 1080)) vidQualities.add("1080p")
                    if (supportsVid(3840, 2160)) vidQualities.add("4K")
                    if (vidQualities.isEmpty()) vidQualities.add("720p")

                    val fpsRanges = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
                    var maxFps = 30
                    if (fpsRanges != null) {
                        for (r in fpsRanges) {
                            if (r.upper > maxFps) maxFps = r.upper
                        }
                    }
                    val eisModes = chars.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES)
                    val supportsEis = eisModes?.any {
                        it == android.hardware.camera2.CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON
                    } == true

                    val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
                    val isBackwardCompatible = caps == null ||
                        caps.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE)

                    list.add(
                        mapOf(
                            "id" to id,
                            "facing" to facing,
                            "maxPhotoWidth" to maxW,
                            "maxPhotoHeight" to maxH,
                            "photoMp" to photoMp,
                            "minZoom" to minZ,
                            "maxZoom" to maxZ,
                            "hasFlash" to hasFlash,
                            "hardwareLevel" to hwLevel,
                            "videoQualities" to vidQualities,
                            "maxFps" to maxFps,
                            "supportsEis" to supportsEis,
                            "isBackwardCompatible" to isBackwardCompatible
                        )
                    )
                } catch (_: Exception) {
                }
            }
            list
        }
    }

    private fun handleSaveToDcimAlbum(
        path: String?,
        album: String,
        isVideo: Boolean,
        result: MethodChannel.Result
    ) {
        if (path.isNullOrBlank()) {
            result.success(false)
            return
        }
        val safeAlbum = album.trim().ifEmpty { "Fulook" }
        try {
            mediaIoExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) return@execute
                var ok = false
            try {
                val srcFile = File(path)
                if (srcFile.exists() && srcFile.length() > 0L) {
                    val fileName = srcFile.name
                    val ext = srcFile.extension.lowercase(Locale.US)
                    val mimeType = when {
                        isVideo -> "video/mp4"
                        ext == "png" -> "image/png"
                        ext == "webp" -> "image/webp"
                        else -> "image/jpeg"
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val resolver = applicationContext.contentResolver
                        val collection = if (isVideo) {
                            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                        } else {
                            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                        }
                        val nowMs = System.currentTimeMillis()
                        val values = ContentValues().apply {
                            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                            put(
                                MediaStore.MediaColumns.RELATIVE_PATH,
                                "${Environment.DIRECTORY_DCIM}/$safeAlbum"
                            )
                            put(MediaStore.MediaColumns.DATE_ADDED, nowMs / 1000L)
                            put(MediaStore.MediaColumns.DATE_MODIFIED, nowMs / 1000L)
                            if (isVideo) {
                                put(MediaStore.Video.Media.DATE_TAKEN, nowMs)
                            } else {
                                put(MediaStore.Images.Media.DATE_TAKEN, nowMs)
                            }
                            put(MediaStore.MediaColumns.IS_PENDING, 1)
                        }
                        val uri = resolver.insert(collection, values)
                        if (uri != null) {
                            try {
                                val out = resolver.openOutputStream(uri)
                                    ?: throw java.io.IOException("Failed to open MediaStore OutputStream")
                                out.use { stream ->
                                    srcFile.inputStream().use { input ->
                                        input.copyTo(stream, 16384)
                                    }
                                }
                                val doneValues = ContentValues().apply {
                                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                                }
                                resolver.update(uri, doneValues, null, null)
                                ok = true
                            } catch (_: Exception) {
                                try {
                                    resolver.delete(uri, null, null)
                                } catch (_: Exception) {}
                            }
                        }
                    } else if (ContextCompat.checkSelfPermission(
                            applicationContext,
                            Manifest.permission.WRITE_EXTERNAL_STORAGE
                        ) == PackageManager.PERMISSION_GRANTED
                    ) {
                        @Suppress("DEPRECATION")
                        val dcimRoot = Environment.getExternalStoragePublicDirectory(
                            Environment.DIRECTORY_DCIM
                        )
                        val albumDir = File(dcimRoot, safeAlbum)
                        if (!albumDir.exists()) albumDir.mkdirs()
                        var destFile = File(albumDir, fileName)
                        if (destFile.exists()) {
                            val base = srcFile.nameWithoutExtension
                            destFile = File(albumDir, "${base}_${System.currentTimeMillis()}.$ext")
                        }
                        srcFile.inputStream().use { input ->
                            destFile.outputStream().use { out ->
                                input.copyTo(out, 16384)
                            }
                        }
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            arrayOf(destFile.absolutePath),
                            arrayOf(mimeType),
                            null
                        )
                        ok = true
                    }
                }
            } catch (_: Exception) {
                ok = false
            }
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(ok)
                    } catch (_: Exception) {}
                }
            }
            }
        } catch (_: Exception) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(false)
                    } catch (_: Exception) {}
                }
            }
        }
    }

    private fun handleDeleteFromDcimAlbum(
        fileNames: List<String>,
        album: String,
        result: MethodChannel.Result
    ) {
        if (fileNames.isEmpty()) {
            result.success(0)
            return
        }
        val safeAlbum = album.trim().ifEmpty { "Fulook" }
        val targetNames = fileNames.map { it.trim() }.filter { it.isNotEmpty() }.toSet()
        if (targetNames.isEmpty()) {
            result.success(0)
            return
        }
        try {
            mediaIoExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) return@execute
                var deletedCount = 0
            val pendingSystemUris = ArrayList<Uri>()
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val resolver = applicationContext.contentResolver
                    val collections = listOf(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                    )
                    val projection = arrayOf(
                        MediaStore.MediaColumns._ID,
                        MediaStore.MediaColumns.DISPLAY_NAME
                    )
                    val selection = "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
                    val selectionArgs = arrayOf("${Environment.DIRECTORY_DCIM}/$safeAlbum%")
                    for (collection in collections) {
                        try {
                            resolver.query(collection, projection, selection, selectionArgs, null)
                                ?.use { cursor ->
                                    val idCol = cursor.getColumnIndex(MediaStore.MediaColumns._ID)
                                    val nameCol = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                                    while (cursor.moveToNext()) {
                                        if (idCol < 0 || nameCol < 0) continue
                                        val name = cursor.getString(nameCol) ?: continue
                                        if (!targetNames.contains(name)) continue
                                        val id = cursor.getLong(idCol)
                                        val uri = Uri.withAppendedPath(collection, id.toString())
                                        try {
                                            val rows = resolver.delete(uri, null, null)
                                            if (rows > 0) deletedCount += rows
                                        } catch (_: SecurityException) {
                                            pendingSystemUris.add(uri)
                                        }
                                    }
                                }
                        } catch (_: Exception) {
                        }
                    }
                } else if (ContextCompat.checkSelfPermission(
                        applicationContext,
                        Manifest.permission.WRITE_EXTERNAL_STORAGE
                    ) == PackageManager.PERMISSION_GRANTED
                ) {
                    @Suppress("DEPRECATION")
                    val dcimRoot = Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_DCIM
                    )
                    val albumDir = File(dcimRoot, safeAlbum)
                    if (albumDir.exists()) {
                        val removedPaths = ArrayList<String>()
                        for (name in targetNames) {
                            val target = File(albumDir, name)
                            if (target.exists() && target.delete()) {
                                deletedCount++
                                removedPaths.add(target.absolutePath)
                            }
                        }
                        if (removedPaths.isNotEmpty()) {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                removedPaths.toTypedArray(),
                                null,
                                null
                            )
                        }
                    }
                }
            } catch (_: Exception) {
            }
            mainHandler.post {
                if (pendingSystemUris.isNotEmpty() &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    !isActivityDestroyed &&
                    !isDestroyed &&
                    !isFinishing
                ) {
                    if (pendingDeleteDcimResult == null) {
                        launchDcimDeletePrompt(pendingSystemUris, deletedCount, result)
                    } else {
                        queuedDcimDeletes.addLast(
                            QueuedDcimDelete(pendingSystemUris, deletedCount, result)
                        )
                    }
                    return@post
                }
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(deletedCount)
                    } catch (_: Exception) {}
                }
            }
            }
        } catch (_: Exception) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(0)
                    } catch (_: Exception) {}
                }
            }
        }
    }

    private fun launchDcimDeletePrompt(
        uris: List<Uri>,
        alreadyDeletedCount: Int,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
            isActivityDestroyed ||
            isDestroyed ||
            isFinishing
        ) {
            try {
                result.success(alreadyDeletedCount)
            } catch (_: Exception) {}
            return
        }
        try {
            val pi = MediaStore.createDeleteRequest(
                applicationContext.contentResolver,
                uris
            )
            pendingDeleteDcimResult = result
            pendingDeleteDcimCount = alreadyDeletedCount + uris.size
            startIntentSenderForResult(
                pi.intentSender,
                REQ_DELETE_DCIM_MEDIA,
                null,
                0,
                0,
                0
            )
        } catch (_: Exception) {
            pendingDeleteDcimResult = null
            pendingDeleteDcimCount = 0
            try {
                result.success(alreadyDeletedCount)
            } catch (_: Exception) {}
            drainQueuedDcimDelete()
        }
    }

    private fun drainQueuedDcimDelete() {
        if (pendingDeleteDcimResult != null || queuedDcimDeletes.isEmpty()) return
        if (isActivityDestroyed || isDestroyed || isFinishing) {
            queuedDcimDeletes.clear()
            return
        }
        val next = queuedDcimDeletes.removeFirst()
        launchDcimDeletePrompt(next.uris, next.alreadyDeletedCount, next.result)
    }

    private fun handleExtractVideoFrame(
        videoPath: String?,
        positionMs: Long,
        maxWidth: Int?,
        result: MethodChannel.Result
    ) {
        if (videoPath.isNullOrBlank()) {
            result.success(null)
            return
        }
        try {
            mediaIoExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) return@execute
                var bytes: ByteArray? = null
                val retriever = MediaMetadataRetriever()
                var frame: Bitmap? = null
                var scaled: Bitmap? = null
                try {
                    retriever.setDataSource(videoPath)
                    val timeUs = (positionMs.coerceAtLeast(0L)) * 1000L
                    val reqMax = maxWidth?.coerceIn(64, 2048)
                    frame = if (reqMax != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            timeUs,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            reqMax,
                            reqMax
                        ) ?: retriever.getScaledFrameAtTime(
                            -1L,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            reqMax,
                            reqMax
                        )
                    } else {
                        retriever.getFrameAtTime(
                            timeUs,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                        ) ?: retriever.getFrameAtTime(-1L)
                    }
                    if (frame != null) {
                        var toCompress = frame
                        if (reqMax != null && (frame.width > reqMax || frame.height > reqMax)) {
                            val ratio = reqMax.toFloat() / kotlin.math.max(frame.width, frame.height).toFloat()
                            val tw = (frame.width * ratio).toInt().coerceAtLeast(1)
                            val th = (frame.height * ratio).toInt().coerceAtLeast(1)
                            val scaledBmp = Bitmap.createScaledBitmap(frame, tw, th, true)
                            scaled = scaledBmp
                            toCompress = scaledBmp
                        }
                        val out = java.io.ByteArrayOutputStream()
                        val quality = if (reqMax != null) 78 else 94
                        toCompress.compress(Bitmap.CompressFormat.JPEG, quality, out)
                        bytes = out.toByteArray()
                    }
                } catch (_: Exception) {
                    bytes = null
                } finally {
                    if (scaled != null && scaled !== frame && !scaled.isRecycled) {
                        scaled.recycle()
                    }
                    if (frame != null && !frame.isRecycled) {
                        frame.recycle()
                    }
                    try {
                        retriever.release()
                    } catch (_: Exception) {
                    }
                }
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(bytes)
                    } catch (_: Exception) {}
                }
            }
            }
        } catch (_: Exception) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(null)
                    } catch (_: Exception) {}
                }
            }
        }
    }

    private fun handleListDcimAlbumPaths(album: String, result: MethodChannel.Result) {
        val safeAlbum = album.trim().ifEmpty { "Fulook" }
        try {
            mediaIoExecutor.execute {
                if (isActivityDestroyed || isDestroyed || isFinishing) return@execute
                val paths = ArrayList<String>()
            try {
                val resolver = applicationContext.contentResolver
                val isQPlus = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                val projection = if (isQPlus) {
                    arrayOf(
                        MediaStore.MediaColumns._ID,
                        MediaStore.MediaColumns.RELATIVE_PATH,
                        MediaStore.MediaColumns.DISPLAY_NAME
                    )
                } else {
                    @Suppress("DEPRECATION")
                    arrayOf(MediaStore.MediaColumns.DATA)
                }
                val selection = if (isQPlus) {
                    "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
                } else {
                    @Suppress("DEPRECATION")
                    "${MediaStore.MediaColumns.DATA} LIKE ?"
                }
                val selectionArgs = arrayOf(
                    if (isQPlus) "${Environment.DIRECTORY_DCIM}/$safeAlbum/%" else "%/$safeAlbum/%"
                )
                val queryUris = arrayOf(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                )
                for (uri in queryUris) {
                    try {
                        resolver.query(
                            uri,
                            projection,
                            selection,
                            selectionArgs,
                            "${MediaStore.MediaColumns.DATE_ADDED} DESC"
                        )?.use { cursor ->
                            if (isQPlus) {
                                val idCol = cursor.getColumnIndex(MediaStore.MediaColumns._ID)
                                val relCol = cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
                                val nameCol = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                                val extRoot = Environment.getExternalStorageDirectory().absolutePath
                                while (cursor.moveToNext()) {
                                    val rel = if (relCol >= 0 && !cursor.isNull(relCol)) cursor.getString(relCol) else null
                                    val name = if (nameCol >= 0 && !cursor.isNull(nameCol)) cursor.getString(nameCol) else null
                                    if (!rel.isNullOrBlank() && !name.isNullOrBlank()) {
                                        val cleanRel = rel.trimEnd('/')
                                        paths.add("$extRoot/$cleanRel/$name")
                                    } else if (idCol >= 0 && !cursor.isNull(idCol)) {
                                        val id = cursor.getLong(idCol)
                                        paths.add(Uri.withAppendedPath(uri, id.toString()).toString())
                                    }
                                }
                            } else {
                                @Suppress("DEPRECATION")
                                val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                                if (idx >= 0) {
                                    while (cursor.moveToNext()) {
                                        val p = cursor.getString(idx)
                                        if (!p.isNullOrBlank()) paths.add(p)
                                    }
                                }
                            }
                        }
                    } catch (_: Exception) {}
                }
            } catch (_: Exception) {}
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(paths)
                    } catch (_: Exception) {}
                }
            }
            }
        } catch (_: Exception) {
            mainHandler.post {
                if (!isActivityDestroyed && !isDestroyed && !isFinishing) {
                    try {
                        result.success(emptyList<String>())
                    } catch (_: Exception) {}
                }
            }
        }
    }

    private data class Quad(val a: Float, val b: Float, val c: Float, val d: Float)

    private data class PendingBurnJob(
        val inputFile: File,
        val finalOutputFile: File,
        val workOutputFile: File,
        val needsTempSwap: Boolean,
        val bitmap: Bitmap?,
        val overlaySettings: StaticOverlaySettings?,
        val secondaryBitmap: Bitmap?,
        val secondaryOverlaySettings: StaticOverlaySettings?,
        val tertiaryBitmap: Bitmap?,
        val tertiaryOverlaySettings: StaticOverlaySettings?,
        val cropEffect: Crop?,
        val presentationEffect: Presentation?,
        val result: MethodChannel.Result,
        val replied: AtomicBoolean
    )

    private data class ActiveBurnJob(
        val transformer: Transformer,
        val bitmap: Bitmap?,
        val secondaryBitmap: Bitmap?,
        val tertiaryBitmap: Bitmap?,
        val workOutputFile: File,
        val result: MethodChannel.Result,
        val replied: AtomicBoolean
    )
}
