package com.fulook.fulook

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.OrientationEventListener
import androidx.annotation.OptIn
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
import java.io.File
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

class MainActivity : FlutterActivity() {

    companion object {
        private const val ORIENTATION_CHANNEL = "com.fulook.fulook/orientation"
        private const val COMPASS_CHANNEL = "com.fulook.fulook/compass"
        private const val VIDEO_WATERMARK_CHANNEL = "com.fulook.fulook/video_watermark"

        // Orientation hysteresis: switch only when within <= 30 deg of the new cardinal angle
        // (deadband +/- 15 deg around 45 / 135 / 225 / 315 deg).
        private const val ORIENTATION_SWITCH_THRESHOLD_DEG = 30

        // Compass circular low-pass smoothing & UI throttle (~10 Hz / >= 1 deg delta).
        private const val COMPASS_SMOOTHING_ALPHA = 0.22
        private const val COMPASS_MIN_EMIT_INTERVAL_MS = 100L
        private const val COMPASS_MIN_EMIT_DELTA_DEG = 1.0
        private const val ACCEL_MAG_LOW_PASS_ALPHA = 0.18f
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    // Active orientation listener state
    private var orientationEventListener: OrientationEventListener? = null
    private var orientationSink: EventChannel.EventSink? = null
    private var lastQuarterTurns: Int? = null

    // Active compass listener state
    private var sensorManager: SensorManager? = null
    private var compassListener: SensorEventListener? = null
    private var compassSink: EventChannel.EventSink? = null

    // Active Media3 Transformer jobs (for clean cancellation on Activity destroy)
    private val activeTransformers = CopyOnWriteArraySet<Transformer>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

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
    }

    override fun onDestroy() {
        stopOrientationListener()
        stopCompassListener()
        cancelAllTransformers()
        super.onDestroy()
    }

    // =========================================================================
    // 1. Hardware Orientation Sensor (Hysteresis, Auto-Rotate Independent)
    // =========================================================================

    private fun startOrientationListener() {
        val listener = object : OrientationEventListener(applicationContext, SensorManager.SENSOR_DELAY_UI) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == ORIENTATION_UNKNOWN) return

                val normalized = ((orientation % 360) + 360) % 360
                val current = lastQuarterTurns
                val next = computeQuarterTurnsWithHysteresis(normalized, current)

                if (next != null && next != current) {
                    lastQuarterTurns = next
                    mainHandler.post {
                        orientationSink?.success(next)
                    }
                }
            }
        }

        if (listener.canDetectOrientation()) {
            orientationEventListener = listener
            listener.enable()
            // Emit known initial orientation immediately if already stabilized
            lastQuarterTurns?.let { initial ->
                mainHandler.post { orientationSink?.success(initial) }
            }
        } else {
            // Fallback for devices/emulators without accelerometer orientation support
            lastQuarterTurns = 0
            mainHandler.post { orientationSink?.success(0) }
        }
    }

    private fun stopOrientationListener() {
        orientationEventListener?.disable()
        orientationEventListener = null
        orientationSink = null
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
    // 2. Real Magnetometer / Rotation-Vector Compass (Gimbal-Lock-Free)
    // =========================================================================

    private fun startCompassListener() {
        val sm = (sensorManager ?: getSystemService(Context.SENSOR_SERVICE) as? SensorManager)
            .also { sensorManager = it } ?: return

        val rotationVectorSensor = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        val accelSensor = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val magSensor = sm.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)

        if (rotationVectorSensor == null && (accelSensor == null || magSensor == null)) {
            // Device has no compass hardware — emit nothing so Flutter hides heading instead of faking 0 deg
            return
        }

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
            private var lastEmitTimeMs = 0L

            // Hysteresis for switching between upright camera bearing (-Z) and flat table bearing (+Y)
            private var isFlatMode = false

            override fun onSensorChanged(event: SensorEvent) {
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

                // Columns of rotationMatrix express device axes in World (East, North, Up):
                // - Device +Y (top of phone):     (R[1], R[4], R[7])
                // - Device -Z (rear camera lens): (-R[2], -R[5], -R[8])
                // When held upright in portrait OR landscape (|R[8]| < 0.85), use rear camera -Z
                // to avoid gimbal lock and stay invariant across portrait/landscape rotation.
                // When laid nearly flat (|R[8]| > 0.90), use top-of-phone +Y.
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

                // Circular low-pass filter on unit vector (eliminates 359 deg <-> 0 deg wrap jumps)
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

                val filteredDeg = ((Math.toDegrees(atan2(smoothSin, smoothCos)) % 360.0) + 360.0) % 360.0
                if (filteredDeg.isNaN() || filteredDeg.isInfinite()) return

                val nowMs = System.currentTimeMillis()
                val prev = lastEmittedDeg
                val shouldEmit = prev == null ||
                    (nowMs - lastEmitTimeMs >= COMPASS_MIN_EMIT_INTERVAL_MS &&
                        angularDistanceDouble(filteredDeg, prev) >= COMPASS_MIN_EMIT_DELTA_DEG)

                if (shouldEmit) {
                    lastEmittedDeg = filteredDeg
                    lastEmitTimeMs = nowMs
                    mainHandler.post {
                        compassSink?.success(filteredDeg)
                    }
                }
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
                // No-op
            }
        }

        compassListener = listener
        if (rotationVectorSensor != null) {
            sm.registerListener(listener, rotationVectorSensor, SensorManager.SENSOR_DELAY_UI)
        } else {
            sm.registerListener(listener, accelSensor, SensorManager.SENSOR_DELAY_UI)
            sm.registerListener(listener, magSensor, SensorManager.SENSOR_DELAY_UI)
        }
    }

    private fun stopCompassListener() {
        compassListener?.let { listener ->
            sensorManager?.unregisterListener(listener)
        }
        compassListener = null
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

        val inputFile = File(inputPath)
        val watermarkFile = File(watermarkPngPath)
        val finalOutputFile = File(outputPath)

        if (!inputFile.exists() || inputFile.length() == 0L) {
            result.error("INPUT_NOT_FOUND", "Input video not found: $inputPath", null)
            return
        }
        if (!watermarkFile.exists() || watermarkFile.length() == 0L) {
            result.error("WATERMARK_NOT_FOUND", "Watermark PNG not found: $watermarkPngPath", null)
            return
        }

        // Decode watermark PNG off-guarding invalid/corrupted bitmaps
        val bitmapOptions = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val watermarkBitmap: Bitmap = BitmapFactory.decodeFile(watermarkFile.absolutePath, bitmapOptions)
            ?: run {
                result.error("DECODE_ERROR", "Failed to decode watermark PNG: $watermarkPngPath", null)
                return
            }

        if (watermarkBitmap.width <= 0 || watermarkBitmap.height <= 0) {
            watermarkBitmap.recycle()
            result.error("DECODE_ERROR", "Decoded watermark bitmap has invalid dimensions.", null)
            return
        }

        // Inspect video display dimensions (accounting for rotation metadata!)
        val (displayW, displayH) = readVideoDisplaySize(inputFile)

        // Compute uniform aspect-preserving scale factor matching WatermarkService (minDim / referenceWidth)
        // Media3's OverlayMatrixProvider already scales by (bmpW / displayW, bmpH / displayH), so
        // uniform scale (s, s) preserves 100% exact bitmap aspect ratio on both portrait & landscape videos!
        val minDim = min(displayW, displayH).toFloat()
        val marginPx = (minDim * marginFraction.toFloat()).coerceIn(8f, minDim * 0.25f)
        val targetScale = (minDim / referenceWidth.toFloat()).coerceIn(0.6f, 4.0f)

        val maxAvailWidth = (displayW.toFloat() - 2f * marginPx).coerceAtLeast(displayW * 0.5f)
        val maxAvailHeight = displayH.toFloat() * 0.45f
        val maxScaleX = maxAvailWidth / watermarkBitmap.width.toFloat()
        val maxScaleY = maxAvailHeight / watermarkBitmap.height.toFloat()
        val finalScale = minOf(targetScale, maxScaleX, maxScaleY).coerceAtLeast(0.15f)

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
        finalOutputFile.parentFile?.mkdirs()
        val needsTempSwap = try {
            inputFile.canonicalPath == finalOutputFile.canonicalPath
        } catch (_: Exception) {
            inputFile.absolutePath == finalOutputFile.absolutePath
        }
        val workOutputFile = if (needsTempSwap) {
            File(finalOutputFile.parentFile, "${finalOutputFile.nameWithoutExtension}_wm_tmp_${System.nanoTime()}.mp4")
        } else {
            finalOutputFile
        }
        if (workOutputFile.exists()) {
            workOutputFile.delete()
        }

        val replied = AtomicBoolean(false)

        mainHandler.post {
            var transformerRef: Transformer? = null
            try {
                val bitmapOverlay = BitmapOverlay.createStaticBitmapOverlay(watermarkBitmap, overlaySettings)
                val overlayEffect = OverlayEffect(listOf<TextureOverlay>(bitmapOverlay))
                val effects = Effects(
                    /* audioProcessors = */ emptyList(),
                    /* videoEffects = */ listOf(overlayEffect)
                )
                val editedMediaItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(inputFile)))
                    .setEffects(effects)
                    .build()

                val transformer = Transformer.Builder(applicationContext)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            transformerRef?.let { activeTransformers.remove(it) }
                            if (!watermarkBitmap.isRecycled) {
                                watermarkBitmap.recycle()
                            }

                            var finalSuccess = true
                            var swapError: String? = null
                            if (needsTempSwap) {
                                try {
                                    if (finalOutputFile.exists()) finalOutputFile.delete()
                                    if (!workOutputFile.renameTo(finalOutputFile)) {
                                        workOutputFile.copyTo(finalOutputFile, overwrite = true)
                                        workOutputFile.delete()
                                    }
                                } catch (e: Exception) {
                                    finalSuccess = false
                                    swapError = e.message ?: "Failed to finalize output video"
                                    workOutputFile.delete()
                                }
                            }

                            if (replied.compareAndSet(false, true)) {
                                if (finalSuccess && finalOutputFile.exists() && finalOutputFile.length() > 0L) {
                                    result.success(finalOutputFile.absolutePath)
                                } else {
                                    result.error(
                                        "EXPORT_EMPTY",
                                        swapError ?: "Exported video file is missing or empty.",
                                        null
                                    )
                                }
                            }
                        }

                        override fun onError(
                            composition: Composition,
                            exportResult: ExportResult,
                            exportException: ExportException
                        ) {
                            transformerRef?.let { activeTransformers.remove(it) }
                            if (!watermarkBitmap.isRecycled) {
                                watermarkBitmap.recycle()
                            }
                            if (workOutputFile.exists()) {
                                workOutputFile.delete()
                            }
                            if (replied.compareAndSet(false, true)) {
                                result.error(
                                    "TRANSFORMER_ERROR",
                                    exportException.message ?: "Video watermark export failed",
                                    exportException.errorCodeName
                                )
                            }
                        }
                    })
                    .build()

                transformerRef = transformer
                activeTransformers.add(transformer)
                transformer.start(editedMediaItem, workOutputFile.absolutePath)
            } catch (e: Exception) {
                transformerRef?.let { activeTransformers.remove(it) }
                if (!watermarkBitmap.isRecycled) {
                    watermarkBitmap.recycle()
                }
                if (workOutputFile.exists()) {
                    workOutputFile.delete()
                }
                if (replied.compareAndSet(false, true)) {
                    result.error("BURN_INIT_ERROR", e.message ?: "Failed to start video watermark burn-in", null)
                }
            }
        }
    }

    @OptIn(UnstableApi::class)
    private fun cancelAllTransformers() {
        val snapshot = activeTransformers.toList()
        activeTransformers.clear()
        for (transformer in snapshot) {
            try {
                transformer.cancel()
            } catch (_: Exception) {
                // Ignore cancellation exceptions during teardown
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
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0

            val safeW = if (rawW > 0) rawW else 1080
            val safeH = if (rawH > 0) rawH else 1920
            if (rotation == 90 || rotation == 270) {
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

    private data class Quad(val a: Float, val b: Float, val c: Float, val d: Float)
}
