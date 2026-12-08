package com.fulook.fulook

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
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
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import android.view.OrientationEventListener
import android.view.SoundEffectConstants
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.core.location.LocationCompat
import androidx.core.location.altitude.AltitudeConverterCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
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
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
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
        private const val MEDIA_PICKER_CHANNEL = "com.fulook.fulook/media_picker"
        private const val REQ_PICK_LOGO_IMAGE = 7401
        private const val MAX_LOGO_PICKER_BYTES = 12 * 1024 * 1024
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

    // Cached native audio resources
    private var mediaActionSound: MediaActionSound? = null
    private var lastTickTimeMs = 0L

    // Background decoder & sequential Media3 Transformer queue (prevents hardware codec exhaustion)
    private val videoBurnExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Dedicated background executor for fast native RGBA -> JPEG compression
    private val imageEncodeExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    // Dedicated background executor for off-main-thread Android Geocoder reverse geocoding
    private val geocoderExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val burnJobQueue = ArrayDeque<PendingBurnJob>()
    private var activeBurnJob: ActiveBurnJob? = null
    @Volatile
    private var isActivityDestroyed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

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
                else -> result.notImplemented()
            }
        }

        // 11. Back Camera Physical Focal Length Specs, Flash & Video Resolution Capabilities
        MethodChannel(messenger, CAMERA_LENS_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getBackCameraFocalSpecs" -> handleGetBackCameraFocalSpecs(result)
                "getVideoQualityCapabilities" -> handleGetVideoQualityCapabilities(result)
                "getFlashCapabilities" -> handleGetFlashCapabilities(result)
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
        IntegrityBridge(this).register(messenger)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PICK_LOGO_IMAGE) {
            val pending = pendingLogoPickerResult
            pendingLogoPickerResult = null
            if (pending != null) {
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null || isActivityDestroyed || isDestroyed || isFinishing) {
                    pending.success(null)
                    return
                }
                val replied = AtomicBoolean(false)
                fun replyOnMain(bytes: ByteArray?) {
                    mainHandler.post {
                        if (!isActivityDestroyed && !isDestroyed && !isFinishing &&
                            replied.compareAndSet(false, true)
                        ) {
                            pending.success(bytes)
                        }
                    }
                }
                try {
                    imageEncodeExecutor.execute {
                        if (isActivityDestroyed) {
                            replyOnMain(null)
                            return@execute
                        }
                        val valid = try {
                            readBoundedUriBytes(uri, MAX_LOGO_PICKER_BYTES)
                        } catch (_: Throwable) {
                            null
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
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun readBoundedUriBytes(uri: Uri, maxBytes: Int): ByteArray? {
        return contentResolver.openInputStream(uri)?.use { stream ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16384)
            var total = 0
            while (true) {
                if (isActivityDestroyed) return@use null
                val read = stream.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) return@use null
                out.write(buffer, 0, read)
            }
            if (total == 0) null else out.toByteArray()
        }
    }

    override fun onStart() {
        super.onStart()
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
    }

    override fun onResume() {
        super.onResume()
        isActivityInForeground = true
        // If Flutter subscribed to GNSS before location permission was granted, automatically
        // attach the callback as soon as the user dismisses the permission dialog.
        if (gnssSink != null && gnssCallback == null) {
            startGnssListener()
        }
    }

    override fun onPause() {
        isActivityInForeground = false
        super.onPause()
    }

    override fun onStop() {
        // Pause all native hardware listeners while invisible/screen-off to avoid battery drain,
        // preserving EventSinks so onStart() seamlessly re-attaches active Flutter subscriptions.
        pauseOrientationListener()
        pauseCompassListener()
        pauseGnssListener()
        pauseLevelListener()
        pauseEnvListener()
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
        stopOrientationListener()
        stopCompassListener()
        stopGnssListener()
        stopLevelListener()
        stopEnvListener()
        releaseAudioResources()
        cancelAllTransformers()
        videoBurnExecutor.shutdownNow()
        imageEncodeExecutor.shutdownNow()
        geocoderExecutor.shutdownNow()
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
                mainHandler.post {
                    if (compassActive && compassListener === this && compassSink === targetSink) {
                        targetSink.success(
                            hashMapOf<String, Any?>(
                                "heading" to null,
                                "accuracy" to accuracy,
                                "hasHardware" to true,
                                "isTrueNorth" to hasDeclination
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

                val magneticDeg = ((Math.toDegrees(atan2(smoothSin, smoothCos)) % 360.0) + 360.0) % 360.0
                val filteredDeg = ((magneticDeg + declinationDeg) % 360.0 + 360.0) % 360.0
                if (filteredDeg.isNaN() || filteredDeg.isInfinite()) return

                val nowMs = SystemClock.elapsedRealtime()
                val prev = lastEmittedDeg
                val accuracyChanged = lastEmittedAccuracy != currentAccuracy
                val shouldEmit = prev == null ||
                    accuracyChanged ||
                    (nowMs - lastEmitTimeMs >= COMPASS_MIN_EMIT_INTERVAL_MS &&
                        angularDistanceDouble(filteredDeg, prev) >= COMPASS_MIN_EMIT_DELTA_DEG)

                if (shouldEmit) {
                    lastEmittedDeg = filteredDeg
                    lastEmittedAccuracy = currentAccuracy
                    lastEmitTimeMs = nowMs
                    val acc = currentAccuracy
                    mainHandler.post {
                        if (compassActive && compassListener === this && compassSink === targetSink) {
                            targetSink.success(
                                hashMapOf<String, Any?>(
                                    "heading" to filteredDeg,
                                    "accuracy" to acc,
                                    "hasHardware" to true,
                                    "isTrueNorth" to hasDeclination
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
        val marginFraction = (call.argument<Number>("marginFraction")?.toDouble() ?: 0.04)
            .coerceIn(0.0, 0.25)
        val referenceWidth = (call.argument<Number>("referenceWidth")?.toDouble() ?: 720.0)
            .coerceIn(240.0, 3840.0)

        if (inputPath.isEmpty() || outputPath.isEmpty() || watermarkPngPath.isEmpty()) {
            result.error("INVALID_ARGS", "inputPath, outputPath, and watermarkPngPath are required.", null)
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
                try {
                    if (isActivityDestroyed) {
                        replyErrorOnMain("CANCELLED", "Activity destroyed before watermark burn-in started.")
                        return@execute
                    }

                    val inputFile = File(inputPath)
                    val watermarkFile = File(watermarkPngPath)
                    val finalOutputFile = File(outputPath).absoluteFile

                    if (!inputFile.exists() || inputFile.length() == 0L) {
                        replyErrorOnMain("INPUT_NOT_FOUND", "Input video not found: $inputPath")
                        return@execute
                    }
                    if (!watermarkFile.exists() || watermarkFile.length() == 0L) {
                        replyErrorOnMain("WATERMARK_NOT_FOUND", "Watermark PNG not found: $watermarkPngPath")
                        return@execute
                    }

                    // Decode watermark PNG off the UI thread, guarding invalid/corrupted bitmaps
                    val bitmapOptions = BitmapFactory.Options().apply {
                        inPreferredConfig = Bitmap.Config.ARGB_8888
                    }
                    val decodedBitmap: Bitmap = try {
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

                    // Inspect video display dimensions (accounting for rotation metadata!)
                    val (displayW, displayH) = readVideoDisplaySize(inputFile)

                    // Compute uniform aspect-preserving scale factor matching WatermarkService (minDim / referenceWidth).
                    // Media3's OverlayMatrixProvider already scales by (bmpW / displayW, bmpH / displayH), so
                    // uniform scale (s, s) preserves exact bitmap aspect ratio on both portrait & landscape videos.
                    val minDim = min(displayW, displayH).toFloat()
                    val maxMargin = minDim * 0.25f
                    val minMargin = min(8f, maxMargin)
                    val marginPx = (minDim * marginFraction.toFloat()).coerceIn(minMargin, maxMargin)
                    val targetScale = (minDim / referenceWidth.toFloat()).coerceIn(0.6f, 6.0f)

                    val maxAvailWidth = (displayW.toFloat() - 2f * marginPx).coerceAtLeast(displayW * 0.5f)
                    val maxAvailHeight = displayH.toFloat() * 0.45f
                    val maxScaleX = maxAvailWidth / decodedBitmap.width.toFloat()
                    val maxScaleY = maxAvailHeight / decodedBitmap.height.toFloat()
                    val finalScale = minOf(targetScale, maxScaleX, maxScaleY).coerceAtLeast(0.05f)

                    // Media3 StaticOverlaySettings uses OpenGL NDC [-1, 1]:
                    //   x: -1 = left, +1 = right
                    //   y: -1 = bottom, +1 = top
                    // Pixel margin converted to NDC spans: 2 * marginPx / displayDim
                    val marginNdcX = ((marginPx / displayW.toFloat()) * 2f).coerceIn(0f, 0.5f)
                    val marginNdcY = ((marginPx / displayH.toFloat()) * 2f).coerceIn(0f, 0.5f)

                    val (bgAnchorX, bgAnchorY, ovAnchorX, ovAnchorY) = when (position) {
                        "bottomRight" -> Quad(1f - marginNdcX, -1f + marginNdcY, 1f, -1f)
                        "topLeft" -> Quad(-1f + marginNdcX, 1f - marginNdcY, -1f, 1f)
                        "topRight" -> Quad(1f - marginNdcX, 1f - marginNdcY, 1f, 1f)
                        else -> Quad(-1f + marginNdcX, -1f + marginNdcY, -1f, -1f) // bottomLeft (default)
                    }

                    val overlaySettings = StaticOverlaySettings.Builder()
                        .setBackgroundFrameAnchor(bgAnchorX, bgAnchorY)
                        .setOverlayFrameAnchor(ovAnchorX, ovAnchorY)
                        .setScale(finalScale, finalScale)
                        .setAlphaScale(1.0f)
                        .build()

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
                        result = result,
                        replied = replied
                    )
                    // Ownership transferred to PendingBurnJob / main-thread queue
                    watermarkBitmap = null

                    mainHandler.post {
                        if (isActivityDestroyed || isDestroyed || isFinishing) {
                            if (!decodedBitmap.isRecycled) {
                                decodedBitmap.recycle()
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

            val bitmapOverlay = BitmapOverlay.createStaticBitmapOverlay(job.bitmap, job.overlaySettings)
            val overlayEffect = OverlayEffect(listOf<TextureOverlay>(bitmapOverlay))
            val effects = Effects(
                /* audioProcessors = */ emptyList(),
                /* videoEffects = */ listOf(overlayEffect)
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
                        if (!job.bitmap.isRecycled) {
                            job.bitmap.recycle()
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

                        if (job.replied.compareAndSet(false, true)) {
                            if (finalSuccess && job.finalOutputFile.exists() && job.finalOutputFile.length() > 0L) {
                                job.result.success(job.finalOutputFile.absolutePath)
                            } else {
                                job.result.error(
                                    "EXPORT_EMPTY",
                                    swapError ?: "Exported video file is missing or empty.",
                                    null
                                )
                            }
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
                        if (!job.bitmap.isRecycled) {
                            job.bitmap.recycle()
                        }
                        if (job.workOutputFile.exists()) {
                            job.workOutputFile.delete()
                        }
                        if (job.replied.compareAndSet(false, true)) {
                            job.result.error(
                                "TRANSFORMER_ERROR",
                                exportException.message ?: "Video watermark export failed",
                                exportException.errorCodeName
                            )
                        }
                        startNextBurnJobIfIdle()
                    }
                })
                .build()

            transformerRef = transformer
            activeBurnJob = ActiveBurnJob(
                transformer = transformer,
                bitmap = job.bitmap,
                workOutputFile = job.workOutputFile,
                result = job.result,
                replied = job.replied
            )
            transformer.start(editedMediaItem, job.workOutputFile.absolutePath)
        } catch (t: Throwable) {
            if (activeBurnJob?.transformer === transformerRef) {
                activeBurnJob = null
            }
            if (!job.bitmap.isRecycled) {
                job.bitmap.recycle()
            }
            if (job.workOutputFile.exists()) {
                job.workOutputFile.delete()
            }
            if (job.replied.compareAndSet(false, true)) {
                job.result.error("BURN_INIT_ERROR", t.message ?: "Failed to start video watermark burn-in", null)
            }
            startNextBurnJobIfIdle()
        }
    }

    @OptIn(UnstableApi::class)
    private fun cancelAllTransformers() {
        while (burnJobQueue.isNotEmpty()) {
            val pending = burnJobQueue.removeFirst()
            if (!pending.bitmap.isRecycled) {
                pending.bitmap.recycle()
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
                current.result.error("CANCELLED", "Video watermark export cancelled on teardown.", null)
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
                    // Active GNSS wake pulse; position updates flow via Geolocator.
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

                val avgCn0DbHz = if (cn0Count > 0) cn0Sum / cn0Count else null
                val statusTag = when {
                    usedCount > 0 -> "locked"
                    totalCount > 0 -> "tracking"
                    !isGpsEnabled -> "provider_disabled"
                    else -> "acquiring"
                }

                val payload = hashMapOf<String, Any?>(
                    "usedCount" to usedCount,
                    "totalCount" to totalCount,
                    "satellites" to satellites,
                    "isProviderActive" to gpsWakeActive,
                    "permissionGranted" to true,
                    "gpsProviderEnabled" to isGpsEnabled,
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
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val hasFine = applicationContext.checkSelfPermission(
                    Manifest.permission.ACCESS_FINE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
                val hasCoarse = applicationContext.checkSelfPermission(
                    Manifest.permission.ACCESS_COARSE_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
                if (!hasFine && !hasCoarse) {
                    result.success(null)
                    return
                }
            }

            val lm = (locationManager
                ?: applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager)
                .also { locationManager = it }
            if (lm == null) {
                result.success(null)
                return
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

            val chosen = best
            if (chosen == null) {
                result.success(null)
                return
            }

            result.success(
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
            )
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun handleConvertToMslAltitude(call: MethodCall, result: MethodChannel.Result) {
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

        try {
            geocoderExecutor.execute {
                if (isActivityDestroyed) {
                    mainHandler.post { result.success(null) }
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
                mainHandler.post {
                    if (!isActivityDestroyed) {
                        result.success(converted)
                    }
                }
            }
        } catch (_: Exception) {
            result.success(null)
        }
    }

    private fun handleGetBackCameraFocalSpecs(result: MethodChannel.Result) {
        try {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            if (manager == null) {
                result.success(emptyMap<String, Double>())
                return
            }
            val map = HashMap<String, Double>()
            for (id in manager.cameraIdList) {
                try {
                    val chars = manager.getCameraCharacteristics(id)
                    val facing = chars.get(CameraCharacteristics.LENS_FACING)
                    if (facing != CameraCharacteristics.LENS_FACING_BACK) continue
                    val focals = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                    val sensor = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                    val validFocals = focals?.filter { it > 0f } ?: emptyList()
                    if (validFocals.isEmpty()) continue
                    fun toEq35mm(focal: Float): Double =
                        if (sensor != null && sensor.width > 0f) {
                            (36.0 * focal) / sensor.width
                        } else {
                            focal * 6.0
                        }
                    // Logical multi-cameras list all sub-lens focals; prefer standard wide
                    // (20..35mm eq) when multiple exist so primary camera "0" isn't tagged ultrawide.
                    val eq35mm = if (validFocals.size > 1) {
                        val eqList = validFocals.map { toEq35mm(it) }.filter { it.isFinite() && it > 0.0 }
                        eqList.firstOrNull { it in 20.0..35.0 } ?: eqList.minOrNull() ?: continue
                    } else {
                        toEq35mm(validFocals.first())
                    }
                    if (eq35mm.isFinite() && eq35mm > 0.0) {
                        map[id] = eq35mm
                    }
                } catch (_: Exception) {
                }
            }
            result.success(map)
        } catch (_: Exception) {
            result.success(emptyMap<String, Double>())
        }
    }

    private fun handleGetFlashCapabilities(result: MethodChannel.Result) {
        try {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            if (manager == null) {
                result.success(emptyMap<String, Boolean>())
                return
            }
            val map = HashMap<String, Boolean>()
            for (id in manager.cameraIdList) {
                try {
                    val chars = manager.getCameraCharacteristics(id)
                    val available = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                    map[id] = available
                } catch (_: Exception) {
                }
            }
            result.success(map)
        } catch (_: Exception) {
            result.success(emptyMap<String, Boolean>())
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
        try {
            val manager = applicationContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            if (manager == null) {
                result.success(emptyMap<String, List<String>>())
                return
            }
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
            result.success(map)
        } catch (_: Exception) {
            result.success(emptyMap<String, List<String>>())
        }
    }

    private data class Quad(val a: Float, val b: Float, val c: Float, val d: Float)

    private data class PendingBurnJob(
        val inputFile: File,
        val finalOutputFile: File,
        val workOutputFile: File,
        val needsTempSwap: Boolean,
        val bitmap: Bitmap,
        val overlaySettings: StaticOverlaySettings,
        val result: MethodChannel.Result,
        val replied: AtomicBoolean
    )

    private data class ActiveBurnJob(
        val transformer: Transformer,
        val bitmap: Bitmap,
        val workOutputFile: File,
        val result: MethodChannel.Result,
        val replied: AtomicBoolean
    )
}
