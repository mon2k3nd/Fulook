package com.fulook.fulook

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.SensorManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Range
import android.util.Size
import android.view.Choreographer
import android.view.OrientationEventListener
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.Camera
import androidx.camera.core.CameraEffect
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalZeroShutterLag
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.MeteringPointFactory
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.ZoomState
import androidx.core.util.Consumer
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.pow

class FulookNativeCameraFactory(
    private val activity: MainActivity,
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return FulookNativeCameraView(activity, context, messenger)
    }
}

class FulookNativeCameraView(
    private val activity: MainActivity,
    private val context: Context,
    messenger: BinaryMessenger
) : PlatformView, MethodChannel.MethodCallHandler {

    companion object {
        // Pace Camera2 setRepeatingRequest zoom dispatches to <=60Hz (12ms min interval) so
        // 120Hz displays (8.33ms VSync) pace cleanly to 60Hz (16.67ms) without saturating Camera2
        // HAL Binder queues, while 60Hz displays (16.67ms VSync) never skip Frame 1 after a
        // mid-frame leading-edge touch dispatch.
        private const val MIN_ZOOM_DISPATCH_INTERVAL_NS = 12_000_000L
        private const val ZOOM_IDENTICAL_EPSILON = 0.00005f
        private const val ZOOM_DEDUPE_EPSILON = 0.0005f
        private const val NATIVE_ZOOM_EMIT_EPSILON = 0.005f
        private const val DEFAULT_ANIMATE_ZOOM_DURATION_MS = 220L
        private const val MIN_ANIMATE_ZOOM_DURATION_MS = 60L
        private const val MAX_ANIMATE_ZOOM_DURATION_MS = 600L

        @Volatile
        private var activeChannelOwner: FulookNativeCameraView? = null

        fun attachActiveDualPreviewSurface(
            surface: Surface,
            width: Int,
            height: Int,
            displayRotationDegrees: Int,
            mirrored: Boolean,
            privacyBlanked: Boolean,
            onError: (String) -> Unit
        ): Boolean {
            val owner = activeChannelOwner ?: return false
            return owner.attachDualPreviewSurface(
                surface = surface,
                width = width,
                height = height,
                displayRotationDegrees = displayRotationDegrees,
                mirrored = mirrored,
                privacyBlanked = privacyBlanked,
                onError = onError
            )
        }

        fun updateActiveDualPreviewOptions(
            mirrored: Boolean? = null,
            privacyBlanked: Boolean? = null,
            width: Int? = null,
            height: Int? = null,
            displayRotationDegrees: Int? = null
        ) {
            activeChannelOwner?.updateDualPreviewOptions(
                mirrored = mirrored,
                privacyBlanked = privacyBlanked,
                width = width,
                height = height,
                displayRotationDegrees = displayRotationDegrees
            )
        }

        fun detachActiveDualPreviewSurface() {
            activeChannelOwner?.detachDualPreviewSurface()
        }
    }

    private class DualPreviewCameraEffect(
        processor: DualPreviewGlSurfaceProcessor,
        onError: (Throwable) -> Unit
    ) : CameraEffect(
        PREVIEW,
        processor.glExecutor,
        processor,
        Consumer { err -> onError(err) }
    )

    private var lastBoundSelector: CameraSelector? = null
    private var lastSensorOrientationDeg: Int = 90
    private var lastIsFrontCamera: Boolean = false
    private var dualPreviewProcessor: DualPreviewGlSurfaceProcessor? = null
    private var dualPreviewErrorCallback: ((String) -> Unit)? = null
    private var isDualPreviewEffectBound: Boolean = false

    private val mainHandler = Handler(Looper.getMainLooper())
    private val choreographer: Choreographer by lazy { Choreographer.getInstance() }
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "com.fulook.fulook/native_camera")

    // COMPATIBLE (TextureView) + FILL_CENTER is required inside Flutter AndroidView (TLHC)
    // so live ColorFiltered preview, aspect-ratio resize animations, and RepaintBoundary freeze
    // work with zero black bars and zero SurfaceView z-order tearing.
    private val previewView: PreviewView = PreviewView(context).apply {
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        scaleType = PreviewView.ScaleType.FILL_CENTER
        layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT
        )
    }

    private val freezeOverlayView: ImageView = ImageView(context).apply {
        scaleType = ImageView.ScaleType.CENTER_CROP
        visibility = View.GONE
        layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT
        )
    }

    private val rootContainer: FrameLayout = FrameLayout(context).apply {
        layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT
        )
        addView(previewView)
        addView(freezeOverlayView)
    }

    private var waitingForStreamAfterFreeze: Boolean = false
    @Volatile private var sawFirstFrameAfterBind: Boolean = false
    @Volatile private var sawIdleAfterFreeze: Boolean = false
    private val freezeFallbackRunnable = Runnable { clearFreezeOverlay(immediate = true) }
    private val characteristicsCache = HashMap<String, CameraCharacteristics>()
    private val streamStateObserver = Observer<PreviewView.StreamState> { state ->
        if (waitingForStreamAfterFreeze) {
            if (state == PreviewView.StreamState.IDLE) {
                sawIdleAfterFreeze = true
            } else if (state == PreviewView.StreamState.STREAMING && sawIdleAfterFreeze) {
                clearFreezeOverlay(immediate = false)
            }
        }
    }

    private var cameraProvider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var previewUseCase: Preview? = null
    private var imageCapture: ImageCapture? = null
    private var videoCapture: VideoCapture<Recorder>? = null
    private var activeRecording: Recording? = null
    private var pendingStopResult: MethodChannel.Result? = null
    private var pendingTakePictureResult: MethodChannel.Result? = null
    private var activeRecordingPath: String? = null
    @Volatile private var physicalSurfaceRotation: Int? = null
    private var orientationEventListener: OrientationEventListener? = null
    private var displayManager: DisplayManager? = null
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {
            updateUseCaseTargetRotations()
        }
    }

    private var observedZoomLiveData: LiveData<ZoomState>? = null
    private var zoomStateObserver: Observer<ZoomState>? = null

    private var bindGeneration: Int = 0
    private var currentCameraId: String = "0"
    private var currentZoomRatio: Float = 1.0f
    private var minZoomRatio: Float = 1.0f
    private var maxZoomRatio: Float = 1.0f
    @Volatile private var flashModeStr: String = "auto"
    private var isVideoMode: Boolean = false
    private var isDisposed: Boolean = false
    @Volatile private var latestIso: Int = 100
    @Volatile private var latestExposureNs: Long = 0L
    @Volatile private var latestAeState: Int = -1

    // Unified Choreographer zoom state: handles both leading-edge VSync-coalesced
    // setZoomRatio dispatches and native log-space animateZoomTo transitions.
    private val zoomEaseInterpolator = PathInterpolator(0.22f, 1.0f, 0.36f, 1.0f)
    private var pendingZoomRatio: Float? = null
    private var lastDispatchedZoomRatio: Float = Float.NaN
    private var lastZoomDispatchNanos: Long = 0L
    private var vsyncCallbackScheduled: Boolean = false

    private var isZoomAnimating: Boolean = false
    private var animStartZoom: Float = 1.0f
    private var animTargetZoom: Float = 1.0f
    private var animStartNanos: Long = 0L
    private var animDurationNanos: Long = 0L
    private var lastEmittedNativeZoom: Float = Float.NaN

    // Reusable per-frame AE telemetry callback (zero allocations on CameraX executor thread).
    private val captureTelemetryCallback = object : CameraCaptureSession.CaptureCallback() {
        override fun onCaptureCompleted(
            session: CameraCaptureSession,
            request: CaptureRequest,
            result: TotalCaptureResult
        ) {
            if (waitingForStreamAfterFreeze && !sawFirstFrameAfterBind) {
                sawFirstFrameAfterBind = true
                mainHandler.post {
                    if (!isDisposed && waitingForStreamAfterFreeze) {
                        clearFreezeOverlay(immediate = false)
                    }
                }
            }
            if (flashModeStr == "auto") {
                result.get(CaptureResult.SENSOR_SENSITIVITY)?.let { latestIso = it }
                result.get(CaptureResult.SENSOR_EXPOSURE_TIME)?.let { latestExposureNs = it }
                result.get(CaptureResult.CONTROL_AE_STATE)?.let { latestAeState = it }
            }
        }
    }

    private val zoomFrameCallback = Choreographer.FrameCallback { _ ->
        vsyncCallbackScheduled = false
        if (isDisposed) {
            isZoomAnimating = false
            pendingZoomRatio = null
            return@FrameCallback
        }
        val now = System.nanoTime()
        if (isZoomAnimating) {
            val elapsed = (now - animStartNanos).coerceAtLeast(0L)
            val rawT = if (animDurationNanos > 0L) {
                (elapsed.toDouble() / animDurationNanos.toDouble()).coerceIn(0.0, 1.0)
            } else {
                1.0
            }
            val done = rawT >= 1.0
            val eased = if (done) {
                1.0
            } else {
                zoomEaseInterpolator.getInterpolation(rawT.toFloat()).toDouble()
            }
            // Perceptually uniform exponential (log-space) zoom curve across 0.5x..maxZoom.
            val next = if (done) {
                animTargetZoom
            } else {
                (animStartZoom.toDouble() *
                    (animTargetZoom.toDouble() / animStartZoom.toDouble()).pow(eased))
                    .toFloat()
                    .coerceIn(minZoomRatio, maxZoomRatio)
            }
            currentZoomRatio = next
            if (done) {
                isZoomAnimating = false
                dispatchZoomToCamera(next, now, force = true)
                emitNativeZoomToFlutter(next, force = true)
            } else {
                if (lastZoomDispatchNanos == 0L ||
                    now - lastZoomDispatchNanos >= MIN_ZOOM_DISPATCH_INTERVAL_NS
                ) {
                    dispatchZoomToCamera(next, now, force = false)
                }
                emitNativeZoomToFlutter(next, force = false)
                scheduleZoomFrameCallback()
            }
            return@FrameCallback
        }

        val pending = pendingZoomRatio ?: return@FrameCallback
        if (lastZoomDispatchNanos == 0L ||
            now - lastZoomDispatchNanos >= MIN_ZOOM_DISPATCH_INTERVAL_NS
        ) {
            pendingZoomRatio = null
            dispatchZoomToCamera(pending, now, force = isZoomBoundary(pending))
        } else {
            // Hold pending value until the next VSync tick so final target is never dropped.
            scheduleZoomFrameCallback()
        }
    }

    init {
        activeChannelOwner = this
        channel.setMethodCallHandler(this)
        try {
            previewView.previewStreamState.observe(activity as LifecycleOwner, streamStateObserver)
        } catch (_: Exception) {}
        try {
            displayManager = (context.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)?.also {
                it.registerDisplayListener(displayListener, mainHandler)
            }
        } catch (_: Exception) {}
        startPhysicalOrientationListener()
        rootContainer.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            val rot = previewView.display?.rotation ?: Surface.ROTATION_0
            if (rot != lastLayoutDisplayRotation) {
                lastLayoutDisplayRotation = rot
                updateUseCaseTargetRotations()
            }
        }
    }

    private fun startPhysicalOrientationListener() {
        try {
            val listener = object : OrientationEventListener(context, SensorManager.SENSOR_DELAY_UI) {
                override fun onOrientationChanged(orientation: Int) {
                    if (isDisposed || orientation == ORIENTATION_UNKNOWN) return
                    val normalized = ((orientation % 360) + 360) % 360
                    val nextRot = computeSurfaceRotationWithHysteresis(normalized, physicalSurfaceRotation)
                    if (nextRot != physicalSurfaceRotation) {
                        physicalSurfaceRotation = nextRot
                        updateUseCaseTargetRotations()
                    }
                }
            }
            if (listener.canDetectOrientation()) {
                orientationEventListener = listener
                listener.enable()
            }
        } catch (_: Exception) {}
    }

    private fun computeSurfaceRotationWithHysteresis(angleDeg: Int, currentRot: Int?): Int {
        val candidates = arrayOf(
            Surface.ROTATION_0 to 0,
            Surface.ROTATION_270 to 90,
            Surface.ROTATION_180 to 180,
            Surface.ROTATION_90 to 270
        )
        if (currentRot == null) {
            var bestRot = Surface.ROTATION_0
            var bestDist = 360
            for ((rot, center) in candidates) {
                val dist = angularDistanceDeg(angleDeg, center)
                if (dist < bestDist) {
                    bestDist = dist
                    bestRot = rot
                }
            }
            return bestRot
        }
        for ((rot, center) in candidates) {
            if (rot == currentRot) continue
            if (angularDistanceDeg(angleDeg, center) <= 30) {
                return rot
            }
        }
        return currentRot
    }

    private fun angularDistanceDeg(a: Int, b: Int): Int {
        val diff = abs(a - b) % 360
        return if (diff > 180) 360 - diff else diff
    }

    private fun surfaceRotationToQuarterTurns(rot: Int): Int = when (rot) {
        Surface.ROTATION_0 -> 0
        Surface.ROTATION_90 -> 1
        Surface.ROTATION_180 -> 2
        Surface.ROTATION_270 -> 3
        else -> 0
    }

    private fun isWideUnlockedDisplay(): Boolean {
        return try {
            val dm = activity.resources.displayMetrics
            val d = if (dm.density > 0f) dm.density else 1f
            val shortestDp = kotlin.math.min(dm.widthPixels, dm.heightPixels) / d
            shortestDp >= 580f
        } catch (_: Exception) {
            false
        }
    }

    private fun effectiveCaptureRotation(): Int {
        // On unfolded Fold / Tablet displays where Activity orientation rotates
        // freely with the user, trust display.rotation so saved photos ALWAYS
        // stay upright with the visible viewfinder (never flipped sideways by a
        // tilted/tabletop accelerometer). On portrait-locked phones, use physical
        // sensor rotation so sideways captures rotate properly.
        if (isWideUnlockedDisplay()) {
            return previewView.display?.rotation ?: physicalSurfaceRotation ?: Surface.ROTATION_0
        }
        return physicalSurfaceRotation ?: previewView.display?.rotation ?: Surface.ROTATION_0
    }

    private fun updateUseCaseTargetRotations() {
        if (isDisposed) return
        val displayRot = previewView.display?.rotation ?: Surface.ROTATION_0
        val captureRot = effectiveCaptureRotation()
        try {
            previewUseCase?.targetRotation = displayRot
            imageCapture?.targetRotation = captureRot
            if (activeRecording == null) {
                videoCapture?.targetRotation = captureRot
            }
        } catch (_: Exception) {}
    }

    override fun getView(): View = rootContainer

    private var freezeBitmap: android.graphics.Bitmap? = null
    private var lastLayoutDisplayRotation: Int = -1

    private fun releaseFreezeBitmap() {
        freezeOverlayView.setImageBitmap(null)
        val old = freezeBitmap
        freezeBitmap = null
        if (old != null && !old.isRecycled) {
            old.recycle()
        }
    }

    private fun showFreezeOverlayFromPreview() {
        mainHandler.removeCallbacks(freezeFallbackRunnable)
        val bmp = try {
            if (previewView.width > 0 && previewView.height > 0) previewView.bitmap else null
        } catch (_: Exception) {
            null
        }
        if (bmp != null) {
            freezeOverlayView.animate().cancel()
            releaseFreezeBitmap()
            freezeBitmap = bmp
            freezeOverlayView.setImageBitmap(bmp)
            freezeOverlayView.alpha = 1.0f
            freezeOverlayView.visibility = View.VISIBLE
            sawIdleAfterFreeze = false
            waitingForStreamAfterFreeze = true
            mainHandler.postDelayed(freezeFallbackRunnable, 850L)
        }
    }

    private fun clearFreezeOverlay(immediate: Boolean) {
        waitingForStreamAfterFreeze = false
        mainHandler.removeCallbacks(freezeFallbackRunnable)
        if (freezeOverlayView.visibility != View.VISIBLE) {
            releaseFreezeBitmap()
            return
        }
        if (immediate || isDisposed) {
            freezeOverlayView.animate().cancel()
            freezeOverlayView.visibility = View.GONE
            releaseFreezeBitmap()
        } else {
            freezeOverlayView.animate()
                .alpha(0.0f)
                .setDuration(90L)
                .withEndAction {
                    freezeOverlayView.visibility = View.GONE
                    releaseFreezeBitmap()
                }
                .start()
        }
    }

    override fun dispose() {
        isDisposed = true
        bindGeneration++
        stopAllZoomScheduling()
        detachZoomStateObserver()
        try {
            previewView.previewStreamState.removeObserver(streamStateObserver)
        } catch (_: Exception) {}
        try {
            displayManager?.unregisterDisplayListener(displayListener)
        } catch (_: Exception) {}
        displayManager = null
        try {
            orientationEventListener?.disable()
        } catch (_: Exception) {}
        orientationEventListener = null
        clearFreezeOverlay(immediate = true)
        if (activeChannelOwner === this) {
            channel.setMethodCallHandler(null)
            activeChannelOwner = null
        }
        mainHandler.removeCallbacksAndMessages(null)
        try {
            activeRecording?.stop()
        } catch (_: Exception) {}
        activeRecording = null
        pendingStopResult?.let { cb ->
            pendingStopResult = null
            try {
                cb.error("DISPOSED", "Camera view disposed before video finalization", null)
            } catch (_: Exception) {}
        }
        activeRecordingPath = null
        pendingTakePictureResult?.let { cb ->
            pendingTakePictureResult = null
            try {
                cb.error("DISPOSED", "Camera view disposed", null)
            } catch (_: Exception) {}
        }
        try {
            ioExecutor.shutdownNow()
        } catch (_: Exception) {}
        try {
            dualPreviewProcessor?.release()
        } catch (_: Exception) {}
        dualPreviewProcessor = null
        isDualPreviewEffectBound = false
        try {
            cameraProvider?.unbindAll()
        } catch (_: Exception) {}
        camera = null
        previewUseCase = null
        imageCapture = null
        videoCapture = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "bindCamera" -> {
                val cameraId = call.argument<String>("cameraId") ?: "0"
                val videoMode = call.argument<Boolean>("isVideoMode") ?: false
                val quality = call.argument<String>("quality") ?: "fhd1080"
                val photoQuality = call.argument<String>("photoQuality") ?: "balanced"
                val videoFps = (call.argument<Number>("videoFps") ?: 30).toInt()
                val videoStabilization = call.argument<Boolean>("videoStabilization") ?: true
                val initialZoom = (call.argument<Number>("initialZoom") ?: 1.0).toFloat()
                bindCamera(
                    cameraId,
                    videoMode,
                    quality,
                    photoQuality,
                    videoFps,
                    videoStabilization,
                    initialZoom,
                    result
                )
            }
            "setZoomRatio" -> {
                val z = (call.argument<Number>("zoom") ?: 1.0).toFloat()
                handleSetZoomRatio(z)
                result.success(null)
            }
            "animateZoomTo" -> {
                val z = (call.argument<Number>("zoom") ?: 1.0).toFloat()
                val durationMs = (call.argument<Number>("durationMs")
                    ?: DEFAULT_ANIMATE_ZOOM_DURATION_MS).toLong()
                handleAnimateZoomTo(z, durationMs)
                result.success(null)
            }
            "cancelZoomAnimation" -> {
                cancelNativeZoomAnimation()
                result.success(null)
            }
            "setFlashMode" -> {
                val mode = call.argument<String>("mode") ?: "auto"
                applyFlashMode(mode)
                result.success(null)
            }
            "setFocusPoint" -> {
                val nx = (call.argument<Number>("nx") ?: 0.5).toFloat().coerceIn(0f, 1f)
                val ny = (call.argument<Number>("ny") ?: 0.5).toFloat().coerceIn(0f, 1f)
                val lock = call.argument<Boolean>("lock") ?: false
                applyFocusAndExposure(nx, ny, lock)
                result.success(null)
            }
            "clearFocusPoint" -> {
                try {
                    camera?.cameraControl?.cancelFocusAndMetering()
                } catch (_: Exception) {}
                result.success(null)
            }
            "setExposureOffset" -> {
                val rawIdx = (call.argument<Number>("index") ?: 0).toInt()
                try {
                    val cam = camera
                    val expState = cam?.cameraInfo?.exposureState
                    if (cam != null &&
                        expState != null &&
                        expState.isExposureCompensationSupported
                    ) {
                        val range = expState.exposureCompensationRange
                        val clamped = rawIdx.coerceIn(range.lower, range.upper)
                        cam.cameraControl.setExposureCompensationIndex(clamped)
                    }
                } catch (_: Exception) {}
                result.success(null)
            }
            "takePicture" -> {
                takePicture(result)
            }
            "startVideoRecording" -> {
                val enableAudio = call.argument<Boolean>("enableAudio") ?: true
                startVideoRecording(enableAudio, result)
            }
            "pauseVideoRecording" -> {
                try {
                    activeRecording?.pause()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("PAUSE_ERR", e.message, null)
                }
            }
            "resumeVideoRecording" -> {
                try {
                    activeRecording?.resume()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("RESUME_ERR", e.message, null)
                }
            }
            "stopVideoRecording" -> {
                stopVideoRecording(result)
            }
            "unbindAll" -> {
                bindGeneration++
                stopAllZoomScheduling()
                detachZoomStateObserver()
                try {
                    orientationEventListener?.disable()
                } catch (_: Exception) {}
                lastDispatchedZoomRatio = Float.NaN
                lastZoomDispatchNanos = 0L
                pendingTakePictureResult?.let { cb ->
                    pendingTakePictureResult = null
                    try {
                        cb.error("UNBOUND", "Camera unbound before capture completed", null)
                    } catch (_: Exception) {}
                }
                try {
                    activeRecording?.stop()
                } catch (_: Exception) {}
                activeRecording = null
                pendingStopResult?.let { cb ->
                    pendingStopResult = null
                    try {
                        cb.error("UNBOUND", "Camera unbound before video finalization", null)
                    } catch (_: Exception) {}
                }
                activeRecordingPath = null
                try {
                    cameraProvider?.unbindAll()
                    camera = null
                    previewUseCase = null
                    imageCapture = null
                    videoCapture = null
                } catch (_: Exception) {}
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun scheduleZoomFrameCallback() {
        if (isDisposed || vsyncCallbackScheduled) return
        vsyncCallbackScheduled = true
        try {
            choreographer.postFrameCallback(zoomFrameCallback)
        } catch (_: Exception) {
            vsyncCallbackScheduled = false
        }
    }

    private fun cancelNativeZoomAnimation() {
        isZoomAnimating = false
        lastEmittedNativeZoom = Float.NaN
        if (pendingZoomRatio == null && vsyncCallbackScheduled) {
            vsyncCallbackScheduled = false
            try {
                choreographer.removeFrameCallback(zoomFrameCallback)
            } catch (_: Exception) {}
        }
    }

    private fun stopAllZoomScheduling() {
        isZoomAnimating = false
        pendingZoomRatio = null
        lastEmittedNativeZoom = Float.NaN
        if (vsyncCallbackScheduled) {
            vsyncCallbackScheduled = false
            try {
                choreographer.removeFrameCallback(zoomFrameCallback)
            } catch (_: Exception) {}
        }
    }

    private fun isZoomBoundary(z: Float): Boolean {
        return abs(z - minZoomRatio) < 0.001f || abs(z - maxZoomRatio) < 0.001f
    }

    private fun handleSetZoomRatio(rawZoom: Float) {
        if (isDisposed || !rawZoom.isFinite()) return
        cancelNativeZoomAnimation()
        val clamped = rawZoom.coerceIn(minZoomRatio, maxZoomRatio)
        currentZoomRatio = clamped
        val now = System.nanoTime()
        if (!vsyncCallbackScheduled &&
            (lastZoomDispatchNanos == 0L ||
                now - lastZoomDispatchNanos >= MIN_ZOOM_DISPATCH_INTERVAL_NS)
        ) {
            // Leading-edge 0ms dispatch for immediate pinch/dial response.
            pendingZoomRatio = null
            dispatchZoomToCamera(clamped, now, force = isZoomBoundary(clamped))
        } else {
            // Latest-value coalescing for next VSync tick (zero queue buildup).
            pendingZoomRatio = clamped
            scheduleZoomFrameCallback()
        }
    }

    private fun handleAnimateZoomTo(rawTarget: Float, durationMs: Long) {
        if (isDisposed || !rawTarget.isFinite()) return
        val target = rawTarget.coerceIn(minZoomRatio, maxZoomRatio)
        val start = currentZoomRatio.coerceIn(minZoomRatio, maxZoomRatio)
        val clampedDurationMs = durationMs.coerceIn(
            MIN_ANIMATE_ZOOM_DURATION_MS,
            MAX_ANIMATE_ZOOM_DURATION_MS
        )
        if (abs(target - start) < 0.002f) {
            cancelNativeZoomAnimation()
            currentZoomRatio = target
            pendingZoomRatio = null
            dispatchZoomToCamera(target, System.nanoTime(), force = true)
            emitNativeZoomToFlutter(target, force = true)
            return
        }
        pendingZoomRatio = null
        isZoomAnimating = true
        animStartZoom = start.coerceAtLeast(0.05f)
        animTargetZoom = target.coerceAtLeast(0.05f)
        animStartNanos = System.nanoTime()
        animDurationNanos = clampedDurationMs * 1_000_000L
        lastEmittedNativeZoom = Float.NaN
        scheduleZoomFrameCallback()
    }

    private fun dispatchZoomToCamera(target: Float, nowNanos: Long, force: Boolean = false) {
        val cam = camera ?: return
        val clamped = target.coerceIn(minZoomRatio, maxZoomRatio)
        if (lastDispatchedZoomRatio.isFinite()) {
            val delta = abs(clamped - lastDispatchedZoomRatio)
            if (delta < ZOOM_IDENTICAL_EPSILON) return
            if (!force && delta < ZOOM_DEDUPE_EPSILON) return
        }
        lastDispatchedZoomRatio = clamped
        lastZoomDispatchNanos = nowNanos
        try {
            // Non-blocking fire-and-forget: never await CameraX's ListenableFuture, which
            // waits 2-4 frames for TotalCaptureResult and stalls live zoom to ~10fps.
            cam.cameraControl.setZoomRatio(clamped)
        } catch (_: Exception) {}
    }

    private fun emitNativeZoomToFlutter(zoom: Float, force: Boolean) {
        if (isDisposed) return
        if (!force &&
            lastEmittedNativeZoom.isFinite() &&
            abs(zoom - lastEmittedNativeZoom) < NATIVE_ZOOM_EMIT_EPSILON
        ) {
            return
        }
        lastEmittedNativeZoom = zoom
        try {
            channel.invokeMethod("onNativeZoomChanged", zoom.toDouble())
        } catch (_: Exception) {}
    }

    private fun detachZoomStateObserver() {
        val liveData = observedZoomLiveData
        val obs = zoomStateObserver
        observedZoomLiveData = null
        zoomStateObserver = null
        if (liveData != null && obs != null) {
            try {
                liveData.removeObserver(obs)
            } catch (_: Exception) {}
        }
    }

    private fun attachZoomStateObserver(boundCamera: Camera) {
        detachZoomStateObserver()
        val liveData = boundCamera.cameraInfo.zoomState
        val obs = Observer<ZoomState> { state ->
            if (isDisposed || camera !== boundCamera) return@Observer
            val prevMin = minZoomRatio
            val prevMax = maxZoomRatio
            val minZ = state.minZoomRatio
            val maxZ = state.maxZoomRatio
            if (minZ.isFinite() && minZ > 0f) {
                minZoomRatio = minZ
            }
            if (maxZ.isFinite() && maxZ >= minZoomRatio) {
                maxZoomRatio = maxZ
            }
            if (abs(minZoomRatio - prevMin) > 0.01f || abs(maxZoomRatio - prevMax) > 0.05f) {
                val reportedMin = minZoomRatio.toDouble()
                val reportedMax = maxZoomRatio.toDouble()
                mainHandler.post {
                    if (!isDisposed) {
                        try {
                            channel.invokeMethod(
                                "onZoomRangeChanged",
                                mapOf("minZoom" to reportedMin, "maxZoom" to reportedMax)
                            )
                        } catch (_: Exception) {}
                    }
                }
            }
            // Intentionally do NOT echo state.zoomRatio to Flutter via onNativeZoomChanged:
            // Flutter owns live pinch/dial state, and animateZoomTo emits VSync-paced updates.
            // Echoing delayed Camera2 capture-result zoom causes backward rubber-banding.
        }
        observedZoomLiveData = liveData
        zoomStateObserver = obs
        try {
            liveData.observe(activity as LifecycleOwner, obs)
        } catch (_: Exception) {}
    }

    private fun selectOptimalAeFpsRange(
        chars: CameraCharacteristics?,
        videoMode: Boolean,
        videoFps: Int
    ): Range<Int>? {
        val ranges = chars?.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
        if (ranges.isNullOrEmpty()) return null
        if (videoMode && videoFps >= 60) {
            return ranges
                .filter { it.upper >= 60 }
                .maxByOrNull { it.lower * 100 + it.upper }
        }
        if (videoMode) {
            return ranges.firstOrNull { it.lower == 30 && it.upper == 30 }
                ?: ranges.filter { it.upper == 30 }.maxByOrNull { it.lower }
        }
        // Photo / Compare / Scan mode:
        // Prefer fixed [30, 30] first so indoor shutter exposure never drags slower than 1/30s
        // (dramatically reducing handheld shake blur while keeping a rock-solid 30fps viewfinder),
        // then gracefully fall back to [24, 30] -> [20..30, 30].
        return ranges.firstOrNull { it.lower == 30 && it.upper == 30 }
            ?: ranges.firstOrNull { it.lower == 24 && it.upper == 30 }
            ?: ranges.filter { it.upper == 30 && it.lower in 20..30 }.maxByOrNull { it.lower }
            ?: ranges.filter { it.upper == 30 }.maxByOrNull { it.lower }
    }

    private fun supportsOpticalStabilization(chars: CameraCharacteristics?): Boolean {
        val modes = chars?.get(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION)
        return modes?.any { it == CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON } == true
    }

    private fun supportsContinuousPictureAf(chars: CameraCharacteristics?): Boolean {
        val modes = chars?.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
        return modes?.any { it == CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE } == true
    }

    private fun supportsHardwareZsl(chars: CameraCharacteristics?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || chars == null) return false
        val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: return false
        return caps.any {
            it == CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_PRIVATE_REPROCESSING ||
                it == CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_YUV_REPROCESSING
        }
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun applyPhotoAntiBlurCamera2Options(
        ext: Camera2Interop.Extender<*>,
        chars: CameraCharacteristics?
    ) {
        try {
            if (supportsOpticalStabilization(chars)) {
                ext.setCaptureRequestOption(
                    CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE,
                    CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON
                )
            }
            if (supportsContinuousPictureAf(chars)) {
                ext.setCaptureRequestOption(
                    CaptureRequest.CONTROL_AF_MODE,
                    CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                )
            }
        } catch (_: Exception) {}
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun buildImageCaptureUseCase(
        captureMode: Int,
        jpegQuality: Int,
        chars: CameraCharacteristics?,
        resolutionSelector: ResolutionSelector?
    ): ImageCapture {
        val builder = ImageCapture.Builder()
            .setCaptureMode(captureMode)
            .setJpegQuality(jpegQuality)
        if (resolutionSelector != null) {
            builder.setResolutionSelector(resolutionSelector)
        }
        val ext = Camera2Interop.Extender(builder)
        applyPhotoAntiBlurCamera2Options(ext, chars)
        return builder.build()
    }

    @OptIn(ExperimentalCamera2Interop::class, ExperimentalZeroShutterLag::class)
    private fun bindCamera(
        cameraId: String,
        videoMode: Boolean,
        quality: String,
        photoQuality: String,
        videoFps: Int,
        videoStabilization: Boolean,
        initialZoom: Float,
        result: MethodChannel.Result
    ) {
        val myGeneration = ++bindGeneration
        stopAllZoomScheduling()
        sawFirstFrameAfterBind = false
        currentCameraId = cameraId
        isVideoMode = videoMode
        val providerFuture = ProcessCameraProvider.getInstance(context)
        providerFuture.addListener({
            if (isDisposed) {
                result.error("DISPOSED", "View disposed", null)
                return@addListener
            }
            if (myGeneration != bindGeneration) {
                result.error("SUPERSEDED", "Camera bind superseded", null)
                return@addListener
            }
            try {
                val provider = providerFuture.get()
                cameraProvider = provider
                if (camera != null) {
                    showFreezeOverlayFromPreview()
                }
                detachZoomStateObserver()
                pendingTakePictureResult?.let { cb ->
                    pendingTakePictureResult = null
                    try {
                        cb.error("REBOUND", "Camera rebound before capture completed", null)
                    } catch (_: Exception) {}
                }
                try {
                    orientationEventListener?.enable()
                } catch (_: Exception) {}
                provider.unbindAll()

                val selector = CameraSelector.Builder()
                    .addCameraFilter { infos ->
                        val exact = infos.filter { info ->
                            try {
                                Camera2CameraInfo.from(info).cameraId == cameraId
                            } catch (_: Exception) {
                                false
                            }
                        }
                        if (exact.isNotEmpty()) {
                            exact
                        } else if (cameraId == "0" || cameraId == "1") {
                            infos
                        } else {
                            emptyList()
                        }
                    }
                    .build()
                lastBoundSelector = selector
                isDualPreviewEffectBound = false

                val chars = characteristicsCache[cameraId] ?: try {
                    val mgr = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
                    mgr?.getCameraCharacteristics(cameraId)?.also {
                        characteristicsCache[cameraId] = it
                    }
                } catch (_: Exception) {
                    null
                }
                lastSensorOrientationDeg =
                    chars?.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
                lastIsFrontCamera =
                    chars?.get(CameraCharacteristics.LENS_FACING) ==
                        CameraCharacteristics.LENS_FACING_FRONT
                val optimalFpsRange = selectOptimalAeFpsRange(chars, videoMode, videoFps)

                val previewAspectStrategy = if (videoMode) {
                    AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY
                } else {
                    AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY
                }
                val previewTargetSize = if (videoMode) {
                    if (quality == "hd720") Size(1280, 720) else Size(1920, 1080)
                } else {
                    Size(1440, 1080)
                }
                val previewSelector = ResolutionSelector.Builder()
                    .setAspectRatioStrategy(previewAspectStrategy)
                    .setResolutionStrategy(
                        ResolutionStrategy(
                            previewTargetSize,
                            ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER
                        )
                    )
                    .build()

                val previewBuilder = Preview.Builder()
                    .setResolutionSelector(previewSelector)
                val previewExt = Camera2Interop.Extender(previewBuilder)
                previewExt.setSessionCaptureCallback(captureTelemetryCallback)
                if (optimalFpsRange != null) {
                    previewExt.setCaptureRequestOption(
                        CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE,
                        optimalFpsRange
                    )
                }
                if (!videoMode) {
                    // Keep physical OIS floating lens and continuous phase-detect AF locked
                    // continuously during preview so snapping requires zero lens settle time.
                    applyPhotoAntiBlurCamera2Options(previewExt, chars)
                } else if (videoStabilization && supportsOpticalStabilization(chars)) {
                    try {
                        previewExt.setCaptureRequestOption(
                            CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE,
                            CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON
                        )
                    } catch (_: Exception) {}
                }
                val preview = previewBuilder
                    .build().apply {
                        surfaceProvider = previewView.surfaceProvider
                    }
                previewUseCase = preview

                val declaredMinZoom = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    chars?.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)?.lower ?: 1.0f
                } else {
                    1.0f
                }
                val hasLogicalZoomOut =
                    declaredMinZoom.isFinite() && declaredMinZoom > 0.1f && declaredMinZoom < 0.95f
                // ZSL (PRIVATE_REPROCESSING) disables sub-1.0x logical multi-camera zoom-out on
                // many Android 11+ OEM HALs (Samsung, Xiaomi, OPPO, Pixel), silently clamping
                // zoomState.minZoomRatio back to 1.0x. Prefer MINIMIZE_LATENCY whenever the lens
                // supports logical zoom-out so 0.5x/0.6x remains active.
                val canUseZsl = !videoMode && !hasLogicalZoomOut && supportsHardwareZsl(chars)
                val preferredCaptureMode = if (canUseZsl) {
                    ImageCapture.CAPTURE_MODE_ZERO_SHUTTER_LAG
                } else {
                    ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY
                }
                val jpegQuality = if (photoQuality == "high") 98 else 96
                // Target ~12MP pixel-binned 4:3 (4032x3024) on balanced/fast so 48MP/50MP/108MP
                // phones stay on their 4-in-1 binned fast-readout ZSL stream (4x better low-light
                // shutter speed & minimal rolling-shutter blur instead of sluggish remosaic stalls).
                val imageResStrategy = if (photoQuality == "high") {
                    ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY
                } else {
                    ResolutionStrategy(
                        Size(4032, 3024),
                        ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER
                    )
                }
                val imageResolutionSelector = ResolutionSelector.Builder()
                    .setResolutionStrategy(imageResStrategy)
                    .setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                    .build()
                val imgCap = buildImageCaptureUseCase(
                    captureMode = preferredCaptureMode,
                    jpegQuality = jpegQuality,
                    chars = chars,
                    resolutionSelector = imageResolutionSelector
                )
                imageCapture = imgCap

                val boundCamera: Camera
                if (videoMode) {
                    val targetQ = when (quality) {
                        "uhd4k" -> Quality.UHD
                        "hd720" -> Quality.HD
                        else -> Quality.FHD
                    }
                    val recorder = Recorder.Builder()
                        .setQualitySelector(
                            QualitySelector.from(
                                targetQ,
                                FallbackStrategy.lowerQualityOrHigherThan(Quality.HD)
                            )
                        )
                        .build()
                    val vidBuilder = VideoCapture.Builder(recorder)
                    val vidExt = Camera2Interop.Extender(vidBuilder)
                    try {
                        val eisModes = chars?.get(
                            CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES
                        )
                        val hasEis = eisModes?.any {
                            it == CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON
                        } == true
                        if (hasEis) {
                            vidExt.setCaptureRequestOption(
                                CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE,
                                if (videoStabilization) {
                                    CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON
                                } else {
                                    CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_OFF
                                }
                            )
                        }
                        if (supportsOpticalStabilization(chars)) {
                            vidExt.setCaptureRequestOption(
                                CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE,
                                if (videoStabilization) {
                                    CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON
                                } else {
                                    CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_OFF
                                }
                            )
                        }
                        if (optimalFpsRange != null) {
                            vidExt.setCaptureRequestOption(
                                CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE,
                                optimalFpsRange
                            )
                        }
                    } catch (_: Exception) {}
                    val vidCap = vidBuilder.build()
                    videoCapture = vidCap
                    var videoBound = try {
                        provider.bindToLifecycle(
                            activity as LifecycleOwner,
                            selector,
                            preview,
                            imgCap,
                            vidCap
                        )
                    } catch (_: IllegalArgumentException) {
                        // Some 4K/60fps HALs cannot bind 3 simultaneous surfaces; try Preview + Video.
                        imageCapture = null
                        try {
                            provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                preview,
                                vidCap
                            )
                        } catch (_: IllegalArgumentException) {
                            // Mid-range OEMs may reject UHD or 60fps AE range; fall back to FHD default FPS.
                            provider.unbindAll()
                            val fallbackPreviewBuilder = Preview.Builder()
                                .setResolutionSelector(previewSelector)
                            Camera2Interop.Extender(fallbackPreviewBuilder)
                                .setSessionCaptureCallback(captureTelemetryCallback)
                            val fallbackPreview = fallbackPreviewBuilder
                                .build().apply {
                                    surfaceProvider = previewView.surfaceProvider
                                }
                            previewUseCase = fallbackPreview
                            val fallbackRecorder = Recorder.Builder()
                                .setQualitySelector(
                                    QualitySelector.from(
                                        Quality.FHD,
                                        FallbackStrategy.lowerQualityOrHigherThan(Quality.HD)
                                    )
                                )
                                .build()
                            val fallbackVidCap = VideoCapture.Builder(fallbackRecorder).build()
                            videoCapture = fallbackVidCap
                            provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                fallbackPreview,
                                fallbackVidCap
                            )
                        }
                    }
                    // On many Samsung/Xiaomi/OPPO logical multi-cameras, enabling Video EIS or
                    // 60fps/4K clamps logical zoom-out (0.5x/0.6x) to 1.0x. If the user explicitly
                    // requested sub-1.0x zoom in Video mode, retry cleanly without EIS/FPS overrides
                    // so 0.5x/0.6x logical ultrawide stays unlocked.
                    val vidZoomState = videoBound.cameraInfo.zoomState.value
                    if (hasLogicalZoomOut &&
                        initialZoom < 0.95f &&
                        vidZoomState != null &&
                        vidZoomState.minZoomRatio >= 0.99f
                    ) {
                        val prevPreview = previewUseCase
                        val prevVidCap = videoCapture
                        try {
                            provider.unbindAll()
                            val cleanPreviewBuilder = Preview.Builder()
                            Camera2Interop.Extender(cleanPreviewBuilder)
                                .setSessionCaptureCallback(captureTelemetryCallback)
                            val cleanPreview = cleanPreviewBuilder.build().apply {
                                surfaceProvider = previewView.surfaceProvider
                            }
                            val cleanRecorder = Recorder.Builder()
                                .setQualitySelector(
                                    QualitySelector.from(
                                        Quality.FHD,
                                        FallbackStrategy.lowerQualityOrHigherThan(Quality.HD)
                                    )
                                )
                                .build()
                            val cleanVidCap = VideoCapture.Builder(cleanRecorder).build()
                            val retryVid = provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                cleanPreview,
                                cleanVidCap
                            )
                            previewUseCase = cleanPreview
                            videoCapture = cleanVidCap
                            imageCapture = null
                            videoBound = retryVid
                        } catch (_: Exception) {
                            // Restore previous use cases since unbindAll() cleared the prior binding.
                            if (prevPreview != null && prevVidCap != null) {
                                videoBound = provider.bindToLifecycle(
                                    activity as LifecycleOwner,
                                    selector,
                                    prevPreview,
                                    prevVidCap
                                )
                                previewUseCase = prevPreview
                                videoCapture = prevVidCap
                            }
                        }
                    }
                    boundCamera = videoBound
                } else {
                    videoCapture = null
                    var photoBound = try {
                        provider.bindToLifecycle(
                            activity as LifecycleOwner,
                            selector,
                            preview,
                            imgCap
                        )
                    } catch (_: IllegalArgumentException) {
                        // Fall back cleanly from ZSL -> MINIMIZE_LATENCY (with 4:3 full-res, then default).
                        val fastCap = buildImageCaptureUseCase(
                            captureMode = ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY,
                            jpegQuality = jpegQuality,
                            chars = chars,
                            resolutionSelector = imageResolutionSelector
                        )
                        imageCapture = fastCap
                        try {
                            provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                preview,
                                fastCap
                            )
                        } catch (_: IllegalArgumentException) {
                            val fallbackCap = buildImageCaptureUseCase(
                                captureMode = ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY,
                                jpegQuality = jpegQuality,
                                chars = chars,
                                resolutionSelector = null
                            )
                            imageCapture = fallbackCap
                            provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                preview,
                                fallbackCap
                            )
                        }
                    }
                    // If the logical multi-camera advertises sub-1.0x zoom-out but the bound session
                    // explicitly clamped minZoomRatio to >= 0.99f (e.g. due to custom resolution selector
                    // or Camera2Interop AE/OIS hints), rebind with clean default Preview + ImageCapture
                    // so 0.5x/0.6x logical ultrawide stays unlocked.
                    val boundZoomState = photoBound.cameraInfo.zoomState.value
                    if (hasLogicalZoomOut &&
                        boundZoomState != null &&
                        boundZoomState.minZoomRatio >= 0.99f
                    ) {
                        val prevPreview = previewUseCase
                        val prevImgCap = imageCapture
                        try {
                            provider.unbindAll()
                            val cleanPreviewBuilder = Preview.Builder()
                            Camera2Interop.Extender(cleanPreviewBuilder)
                                .setSessionCaptureCallback(captureTelemetryCallback)
                            val cleanPreview = cleanPreviewBuilder.build().apply {
                                surfaceProvider = previewView.surfaceProvider
                            }
                            val cleanCap = ImageCapture.Builder()
                                .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                                .setJpegQuality(jpegQuality)
                                .build()
                            val retryBound = provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                cleanPreview,
                                cleanCap
                            )
                            previewUseCase = cleanPreview
                            imageCapture = cleanCap
                            photoBound = retryBound
                        } catch (_: Exception) {
                            // Restore previous use cases since unbindAll() cleared the prior binding.
                            if (prevPreview != null && prevImgCap != null) {
                                photoBound = provider.bindToLifecycle(
                                    activity as LifecycleOwner,
                                    selector,
                                    prevPreview,
                                    prevImgCap
                                )
                                previewUseCase = prevPreview
                                imageCapture = prevImgCap
                            }
                        }
                    }
                    boundCamera = photoBound
                }
                // Preserve live Dual Screen Preview across lens switches (0.5x/1x/front)
                // and Photo/Video mode changes without freezing the outer cover display.
                var effectiveBoundCamera = boundCamera
                val activeDualProc = dualPreviewProcessor
                if (activeDualProc != null && activeDualProc.hasSecondarySurface()) {
                    activeDualProc.updateCameraMetadata(
                        sensorOrientationDegrees = lastSensorOrientationDeg,
                        frontCamera = lastIsFrontCamera
                    )
                    val curPreview = previewUseCase
                    if (curPreview != null) {
                        val curImg = imageCapture
                        val curVid = videoCapture
                        try {
                            val effect = DualPreviewCameraEffect(activeDualProc) { err ->
                                mainHandler.post {
                                    dualPreviewErrorCallback?.invoke(
                                        err.message ?: "CameraEffect rebind error"
                                    )
                                }
                            }
                            val gb = UseCaseGroup.Builder()
                                .addUseCase(curPreview)
                                .addEffect(effect)
                            if (curImg != null) gb.addUseCase(curImg)
                            if (curVid != null) gb.addUseCase(curVid)
                            provider.unbindAll()
                            effectiveBoundCamera = provider.bindToLifecycle(
                                activity as LifecycleOwner,
                                selector,
                                gb.build()
                            )
                            isDualPreviewEffectBound = true
                        } catch (e: Exception) {
                            isDualPreviewEffectBound = false
                            // Restore primary camera cleanly and inform outer preview bridge.
                            try {
                                provider.unbindAll()
                                effectiveBoundCamera = when {
                                    curVid != null && curImg != null -> provider.bindToLifecycle(
                                        activity as LifecycleOwner, selector, curPreview, curImg, curVid
                                    )
                                    curVid != null -> provider.bindToLifecycle(
                                        activity as LifecycleOwner, selector, curPreview, curVid
                                    )
                                    curImg != null -> provider.bindToLifecycle(
                                        activity as LifecycleOwner, selector, curPreview, curImg
                                    )
                                    else -> provider.bindToLifecycle(
                                        activity as LifecycleOwner, selector, curPreview
                                    )
                                }
                            } catch (_: Exception) {}
                            mainHandler.post {
                                dualPreviewErrorCallback?.invoke(
                                    e.message ?: "Dual preview unsupported on selected lens/mode"
                                )
                            }
                        }
                    }
                }
                camera = effectiveBoundCamera
                updateUseCaseTargetRotations()

                val zoomState = effectiveBoundCamera.cameraInfo.zoomState.value
                var resolvedMin = zoomState?.minZoomRatio ?: 1.0f
                var resolvedMax = zoomState?.maxZoomRatio ?: 1.0f
                // Only fall back to static CameraCharacteristics when CameraX zoomState is not yet
                // populated; if zoomState explicitly reports 1.0f (e.g. Video mode with EIS),
                // report the honest 1.0f so Flutter switches to the dedicated ultrawide lens ID.
                if (zoomState == null && chars != null) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)?.let { range ->
                            resolvedMin = range.lower
                            resolvedMax = range.upper
                        }
                    } else {
                        resolvedMax = chars.get(
                            CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM
                        ) ?: 1.0f
                    }
                }
                minZoomRatio = if (resolvedMin.isFinite() && resolvedMin > 0f) resolvedMin else 1.0f
                maxZoomRatio = if (resolvedMax.isFinite() && resolvedMax >= minZoomRatio) {
                    resolvedMax
                } else {
                    minZoomRatio
                }
                currentZoomRatio = initialZoom.coerceIn(minZoomRatio, maxZoomRatio)
                lastDispatchedZoomRatio = Float.NaN
                lastZoomDispatchNanos = 0L
                dispatchZoomToCamera(currentZoomRatio, System.nanoTime(), force = true)
                attachZoomStateObserver(effectiveBoundCamera)
                applyFlashMode(flashModeStr)

                val expState = effectiveBoundCamera.cameraInfo.exposureState
                val expRange = expState.exposureCompensationRange
                val expStep = expState.exposureCompensationStep.toDouble()
                val activePreview = previewUseCase ?: preview
                val resInfo = activePreview.resolutionInfo?.resolution
                val pw = resInfo?.width ?: previewTargetSize.width
                val ph = resInfo?.height ?: previewTargetSize.height
                val hasFlash = effectiveBoundCamera.cameraInfo.hasFlashUnit()

                result.success(
                    mapOf(
                        "minZoom" to minZoomRatio.toDouble(),
                        "maxZoom" to maxZoomRatio.toDouble(),
                        "appliedZoom" to currentZoomRatio.toDouble(),
                        "minEvIndex" to expRange.lower,
                        "maxEvIndex" to expRange.upper,
                        "evStep" to expStep,
                        "previewWidth" to pw,
                        "previewHeight" to ph,
                        "hasFlash" to hasFlash
                    )
                )
            } catch (e: Exception) {
                result.error("BIND_ERR", e.message ?: "Camera bind failed", null)
            }
        }, ContextCompat.getMainExecutor(context))
    }

    private fun applyFlashMode(mode: String) {
        flashModeStr = mode
        val cam = camera
        val cap = imageCapture
        val hasFlash = try {
            cam?.cameraInfo?.hasFlashUnit() == true
        } catch (_: Exception) {
            false
        }
        try {
            if (!hasFlash) {
                cap?.flashMode = ImageCapture.FLASH_MODE_OFF
                return
            }
            when (mode) {
                "torch" -> {
                    cam?.cameraControl?.enableTorch(true)
                    cap?.flashMode = ImageCapture.FLASH_MODE_OFF
                }
                "always" -> {
                    cam?.cameraControl?.enableTorch(false)
                    cap?.flashMode = ImageCapture.FLASH_MODE_ON
                }
                "auto" -> {
                    cam?.cameraControl?.enableTorch(false)
                    cap?.flashMode = ImageCapture.FLASH_MODE_AUTO
                }
                else -> {
                    cam?.cameraControl?.enableTorch(false)
                    cap?.flashMode = ImageCapture.FLASH_MODE_OFF
                }
            }
        } catch (_: Exception) {}
    }

    private fun applyFocusAndExposure(nx: Float, ny: Float, lock: Boolean) {
        val cam = camera ?: return
        if (previewView.width <= 0 || previewView.height <= 0) return
        val w = previewView.width.toFloat()
        val h = previewView.height.toFloat()
        val factory: MeteringPointFactory = previewView.meteringPointFactory
        val point = factory.createPoint(nx * w, ny * h)
        val builder = FocusMeteringAction.Builder(
            point,
            FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE
        )
        if (lock) {
            builder.disableAutoCancel()
        } else {
            builder.setAutoCancelDuration(3, TimeUnit.SECONDS)
        }
        val action = builder.build()
        try {
            if (cam.cameraInfo.isFocusMeteringSupported(action)) {
                cam.cameraControl.startFocusAndMetering(action)
            }
        } catch (_: Exception) {}
    }

    private fun takePicture(result: MethodChannel.Result) {
        if (isDisposed) {
            result.error("DISPOSED", "Camera view disposed", null)
            return
        }
        if (pendingTakePictureResult != null) {
            result.error("CAPTURE_IN_PROGRESS", "A capture is already in progress", null)
            return
        }
        val cap = imageCapture
        if (cap == null) {
            result.error("NO_CAPTURE", "ImageCapture not ready", null)
            return
        }
        val hasFlash = try {
            camera?.cameraInfo?.hasFlashUnit() == true
        } catch (_: Exception) {
            false
        }
        var temporarilyForcedFlash = false
        when (flashModeStr) {
            "always" -> cap.flashMode = ImageCapture.FLASH_MODE_ON
            "auto" -> {
                // Only force flash when the hardware AE genuinely requires flash or in
                // very dark scenes; forcing FLASH_MODE_ON in normal indoor light disables
                // ZSL and injects a 600–900ms pre-flash lag that causes frame shift & blur.
                val needsForcedFlash = hasFlash && (
                    latestAeState == CaptureResult.CONTROL_AE_STATE_FLASH_REQUIRED ||
                        (latestIso >= 2800 && latestExposureNs >= 45_000_000L)
                    )
                if (needsForcedFlash) {
                    cap.flashMode = ImageCapture.FLASH_MODE_ON
                    temporarilyForcedFlash = true
                } else {
                    cap.flashMode = ImageCapture.FLASH_MODE_AUTO
                }
            }
            else -> cap.flashMode = ImageCapture.FLASH_MODE_OFF
        }
        val outFile = File(context.cacheDir, "fulook_cap_${System.nanoTime()}.jpg")
        try {
            cap.targetRotation = effectiveCaptureRotation()
        } catch (_: Exception) {}
        val opts = ImageCapture.OutputFileOptions.Builder(outFile).build()
        pendingTakePictureResult = result
        var notifiedExposed = false
        fun emitShutterExposedOnce() {
            if (notifiedExposed || isDisposed) return
            notifiedExposed = true
            try {
                channel.invokeMethod("onShutterExposed", null)
            } catch (_: Exception) {}
        }
        try {
            cap.takePicture(
                opts,
                ioExecutor,
                object : ImageCapture.OnImageSavedCallback {
                    override fun onCaptureStarted() {
                        mainHandler.post { emitShutterExposedOnce() }
                    }

                    override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                        mainHandler.post {
                            emitShutterExposedOnce()
                            if (temporarilyForcedFlash && flashModeStr == "auto") {
                                cap.flashMode = ImageCapture.FLASH_MODE_AUTO
                            }
                            if (pendingTakePictureResult === result) {
                                pendingTakePictureResult = null
                                result.success(outFile.absolutePath)
                            }
                        }
                    }

                    override fun onError(exception: ImageCaptureException) {
                        try {
                            if (outFile.exists()) outFile.delete()
                        } catch (_: Exception) {}
                        mainHandler.post {
                            if (temporarilyForcedFlash && flashModeStr == "auto") {
                                cap.flashMode = ImageCapture.FLASH_MODE_AUTO
                            }
                            if (pendingTakePictureResult === result) {
                                pendingTakePictureResult = null
                                result.error("CAPTURE_ERR", exception.message ?: "Take picture failed", null)
                            }
                        }
                    }
                }
            )
        } catch (e: Exception) {
            try {
                if (outFile.exists()) outFile.delete()
            } catch (_: Exception) {}
            if (temporarilyForcedFlash && flashModeStr == "auto") {
                try {
                    cap.flashMode = ImageCapture.FLASH_MODE_AUTO
                } catch (_: Exception) {}
            }
            if (pendingTakePictureResult === result) {
                pendingTakePictureResult = null
                result.error("CAPTURE_ERR", e.message ?: "Take picture rejected", null)
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startVideoRecording(enableAudio: Boolean, result: MethodChannel.Result) {
        if (activeRecording != null || pendingStopResult != null) {
            result.error("VIDEO_BUSY", "Video recording already active or finalizing", null)
            return
        }
        val vidCap = videoCapture
        if (vidCap == null) {
            result.error("NO_VIDEO", "VideoCapture not bound", null)
            return
        }
        val outFile = File(context.cacheDir, "fulook_vid_${System.nanoTime()}.mp4")
        activeRecordingPath = outFile.absolutePath
        try {
            val lockedRot = effectiveCaptureRotation()
            vidCap.targetRotation = lockedRot
            val pending = vidCap.output.prepareRecording(
                context,
                FileOutputOptions.Builder(outFile).build()
            )
            if (enableAudio) {
                pending.withAudioEnabled()
            }
            activeRecording = pending.start(ContextCompat.getMainExecutor(context)) { event ->
                if (event is VideoRecordEvent.Finalize) {
                    val stopCb = pendingStopResult
                    pendingStopResult = null
                    activeRecording = null
                    val path = activeRecordingPath
                    activeRecordingPath = null
                    val outFileObj = if (path != null) File(path) else null
                    val hasUsableFile = outFileObj != null &&
                        outFileObj.exists() &&
                        outFileObj.length() >= 1024L
                    val fatalVideoError = event.hasError() && (
                        !hasUsableFile ||
                            event.error == VideoRecordEvent.Finalize.ERROR_NO_VALID_DATA ||
                            event.error == VideoRecordEvent.Finalize.ERROR_ENCODING_FAILED ||
                            event.error == VideoRecordEvent.Finalize.ERROR_RECORDER_ERROR ||
                            event.error == VideoRecordEvent.Finalize.ERROR_INVALID_OUTPUT_OPTIONS ||
                            event.error == VideoRecordEvent.Finalize.ERROR_SOURCE_INACTIVE
                    )
                    if (fatalVideoError) {
                        try {
                            outFileObj?.delete()
                        } catch (_: Exception) {}
                    }
                    if (stopCb != null) {
                        if (fatalVideoError) {
                            stopCb.error("VIDEO_ERR", "Video error code ${event.error}", null)
                        } else {
                            stopCb.success(path)
                        }
                    } else if (event.hasError() && !isDisposed) {
                        try {
                            channel.invokeMethod(
                                "onVideoRecordingError",
                                mapOf("error" to "Video error code ${event.error}")
                            )
                        } catch (_: Exception) {}
                    }
                }
            }
            result.success(
                mapOf(
                    "started" to true,
                    "quarterTurns" to surfaceRotationToQuarterTurns(lockedRot)
                )
            )
        } catch (e: Exception) {
            activeRecording = null
            activeRecordingPath = null
            result.error("VIDEO_START_ERR", e.message, null)
        }
    }

    private fun stopVideoRecording(result: MethodChannel.Result) {
        if (pendingStopResult != null) {
            result.error("STOP_IN_PROGRESS", "Video recording is already stopping", null)
            return
        }
        val rec = activeRecording
        if (rec == null) {
            result.success(activeRecordingPath)
            return
        }
        pendingStopResult = result
        try {
            rec.stop()
        } catch (e: Exception) {
            pendingStopResult = null
            result.error("VIDEO_STOP_ERR", e.message, null)
        }
    }

    /**
     * Attaches the outer cover display [Surface] (from Jetpack `WindowAreaSessionPresenter`)
     * to the single existing CameraX session via a zero-copy GPU [DualPreviewGlSurfaceProcessor].
     *
     * Never opens a second camera session and never interrupts an active video recording.
     */
    private fun attachDualPreviewSurface(
        surface: Surface,
        width: Int,
        height: Int,
        displayRotationDegrees: Int,
        mirrored: Boolean,
        privacyBlanked: Boolean,
        onError: (String) -> Unit
    ): Boolean {
        if (isDisposed || !surface.isValid) return false
        dualPreviewErrorCallback = onError
        val existing = dualPreviewProcessor
        if (isDualPreviewEffectBound && existing != null) {
            existing.updateCameraMetadata(
                sensorOrientationDegrees = lastSensorOrientationDeg,
                frontCamera = lastIsFrontCamera
            )
            existing.setSecondarySurface(
                surface = surface,
                width = width,
                height = height,
                displayRotationDegrees = displayRotationDegrees,
                mirrored = mirrored,
                privacyBlanked = privacyBlanked
            )
            return true
        }
        // Never interrupt an active video recording to attach a new effect.
        if (activeRecording != null) {
            return false
        }
        val provider = cameraProvider ?: return false
        val selector = lastBoundSelector ?: return false
        val preview = previewUseCase ?: return false
        val imgCap = imageCapture
        val vidCap = videoCapture
        return try {
            val processor = DualPreviewGlSurfaceProcessor { err ->
                mainHandler.post { onError(err) }
            }
            processor.updateCameraMetadata(
                sensorOrientationDegrees = lastSensorOrientationDeg,
                frontCamera = lastIsFrontCamera
            )
            processor.setSecondarySurface(
                surface = surface,
                width = width,
                height = height,
                displayRotationDegrees = displayRotationDegrees,
                mirrored = mirrored,
                privacyBlanked = privacyBlanked
            )
            val effect = DualPreviewCameraEffect(processor) { err ->
                mainHandler.post { onError(err.message ?: "CameraEffect error") }
            }
            val groupBuilder = UseCaseGroup.Builder()
                .addUseCase(preview)
                .addEffect(effect)
            if (imgCap != null) groupBuilder.addUseCase(imgCap)
            if (vidCap != null) groupBuilder.addUseCase(vidCap)

            showFreezeOverlayFromPreview()
            detachZoomStateObserver()
            provider.unbindAll()
            val rebound = provider.bindToLifecycle(
                activity as LifecycleOwner,
                selector,
                groupBuilder.build()
            )
            dualPreviewProcessor?.release()
            dualPreviewProcessor = processor
            isDualPreviewEffectBound = true
            camera = rebound
            updateUseCaseTargetRotations()
            attachZoomStateObserver(rebound)
            lastDispatchedZoomRatio = Float.NaN
            dispatchZoomToCamera(currentZoomRatio, System.nanoTime(), force = true)
            applyFlashMode(flashModeStr)
            true
        } catch (e: Exception) {
            isDualPreviewEffectBound = false
            try {
                dualPreviewProcessor?.release()
            } catch (_: Exception) {}
            dualPreviewProcessor = null
            // Restore clean single-screen primary preview so inner camera stays 100% functional.
            try {
                provider.unbindAll()
                val restored = when {
                    vidCap != null && imgCap != null -> provider.bindToLifecycle(
                        activity as LifecycleOwner, selector, preview, imgCap, vidCap
                    )
                    vidCap != null -> provider.bindToLifecycle(
                        activity as LifecycleOwner, selector, preview, vidCap
                    )
                    imgCap != null -> provider.bindToLifecycle(
                        activity as LifecycleOwner, selector, preview, imgCap
                    )
                    else -> provider.bindToLifecycle(
                        activity as LifecycleOwner, selector, preview
                    )
                }
                camera = restored
                updateUseCaseTargetRotations()
                attachZoomStateObserver(restored)
                dispatchZoomToCamera(currentZoomRatio, System.nanoTime(), force = true)
                applyFlashMode(flashModeStr)
            } catch (_: Exception) {}
            onError(e.message ?: "Dual preview surface setup failed")
            false
        }
    }

    private fun updateDualPreviewOptions(
        mirrored: Boolean? = null,
        privacyBlanked: Boolean? = null,
        width: Int? = null,
        height: Int? = null,
        displayRotationDegrees: Int? = null
    ) {
        dualPreviewProcessor?.updateSecondaryOptions(
            mirrored = mirrored,
            privacyBlanked = privacyBlanked,
            width = width,
            height = height,
            displayRotationDegrees = displayRotationDegrees
        )
    }

    private fun detachDualPreviewSurface() {
        dualPreviewErrorCallback = null
        dualPreviewProcessor?.detachSecondarySurface()
        if (isDisposed || !isDualPreviewEffectBound || activeRecording != null) {
            return
        }
        val provider = cameraProvider ?: return
        val selector = lastBoundSelector ?: return
        val preview = previewUseCase ?: return
        val imgCap = imageCapture
        val vidCap = videoCapture
        try {
            showFreezeOverlayFromPreview()
            detachZoomStateObserver()
            provider.unbindAll()
            dualPreviewProcessor?.release()
            dualPreviewProcessor = null
            isDualPreviewEffectBound = false
            val restored = when {
                vidCap != null && imgCap != null -> provider.bindToLifecycle(
                    activity as LifecycleOwner, selector, preview, imgCap, vidCap
                )
                vidCap != null -> provider.bindToLifecycle(
                    activity as LifecycleOwner, selector, preview, vidCap
                )
                imgCap != null -> provider.bindToLifecycle(
                    activity as LifecycleOwner, selector, preview, imgCap
                )
                else -> provider.bindToLifecycle(
                    activity as LifecycleOwner, selector, preview
                )
            }
            camera = restored
            updateUseCaseTargetRotations()
            attachZoomStateObserver(restored)
            lastDispatchedZoomRatio = Float.NaN
            dispatchZoomToCamera(currentZoomRatio, System.nanoTime(), force = true)
            applyFlashMode(flashModeStr)
        } catch (_: Exception) {}
    }
}
