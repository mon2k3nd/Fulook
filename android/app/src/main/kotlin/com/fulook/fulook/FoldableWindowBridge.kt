package com.fulook.fulook

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.window.area.WindowAreaCapability
import androidx.window.area.WindowAreaController
import androidx.window.area.WindowAreaInfo
import androidx.window.area.WindowAreaPresentationSessionCallback
import androidx.window.area.WindowAreaSession
import androidx.window.area.WindowAreaSessionCallback
import androidx.window.area.WindowAreaSessionPresenter
import androidx.window.core.ExperimentalWindowApi
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.lang.ref.WeakReference

/**
 * Genuine Jetpack WindowManager bridge for Fulook Fold V2.
 *
 * Exposes:
 * - `EventChannel("com.fulook.fulook/foldable_window")`: live [FoldingFeature]
 *   bounds, orientation, state, separation, and occlusion in window pixels + density.
 * - `EventChannel("com.fulook.fulook/window_area_events")`: live capability changes
 *   for `OPERATION_PRESENT_ON_AREA` and `OPERATION_TRANSFER_ACTIVITY_TO_AREA`
 *   plus session lifecycle events.
 * - `MethodChannel("com.fulook.fulook/window_area")`: real `WindowAreaController`
 *   calls for Dual Screen Preview and Rear Camera Selfie with zero fake fallbacks.
 */
@OptIn(ExperimentalWindowApi::class)
class FoldableWindowBridge(activity: Activity) :
    MethodChannel.MethodCallHandler {

    companion object {
        private const val FOLD_EVENT_CHANNEL = "com.fulook.fulook/foldable_window"
        private const val AREA_EVENT_CHANNEL = "com.fulook.fulook/window_area_events"
        private const val AREA_METHOD_CHANNEL = "com.fulook.fulook/window_area"
    }

    private val presentationCallback = object : WindowAreaPresentationSessionCallback {
        override fun onSessionStarted(session: WindowAreaSessionPresenter) {
            handlePresentationStarted(session)
        }

        override fun onSessionEnded(t: Throwable?) {
            handlePresentationEnded(t)
        }

        override fun onContainerVisibilityChanged(isVisible: Boolean) {
            handlePresentationVisibilityChanged(isVisible)
        }
    }

    private val transferCallback = object : WindowAreaSessionCallback {
        override fun onSessionStarted(session: WindowAreaSession) {
            handleTransferStarted(session)
        }

        override fun onSessionEnded(t: Throwable?) {
            handleTransferEnded(t)
        }
    }

    private val activityRef = WeakReference(activity)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var methodChannel: MethodChannel? = null
    private var foldEventSink: EventChannel.EventSink? = null
    private var areaEventSink: EventChannel.EventSink? = null

    private var layoutCollectJob: Job? = null
    private var areaCollectJob: Job? = null

    private var windowAreaController: WindowAreaController? = null
    private var rearDisplayInfo: WindowAreaInfo? = null
    private var presentationInfo: WindowAreaInfo? = null

    private var presentStatus: WindowAreaCapability.Status =
        WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
    private var transferStatus: WindowAreaCapability.Status =
        WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED

    private var activePresentationSession: WindowAreaSessionPresenter? = null
    private var activePresentationView: RearPreviewPresentationView? = null
    private var activeTransferSession: WindowAreaSession? = null

    private val presentTimeoutRunnable = Runnable {
        if (pendingPresentResult != null && activePresentationSession == null) {
            resolvePendingPresent(false)
            emitSessionEvent("present_failed")
        }
    }

    private val transferTimeoutRunnable = Runnable {
        if (pendingTransferResult != null && activeTransferSession == null) {
            resolvePendingTransfer(false)
            emitSessionEvent("transfer_failed")
        }
    }

    private var pendingPresentResult: MethodChannel.Result? = null
    private var pendingTransferResult: MethodChannel.Result? = null

    // Latest requested presentation state (pure non-sensitive preview metadata)
    private var mirrored: Boolean = true
    private var countdownSeconds: Int = 0
    private var aspectRatio: Float = 4f / 3f
    private var privacyBlanked: Boolean = false
    private var headerLabel: String = "FULOOK • XEM TRƯỚC"
    private var promptLabel: String = "Nhìn vào ống kính"
    private var latestFoldingFeaturesPayload: Map<String, Any>? = null

    @Volatile
    private var isDisposed = false

    fun register(messenger: BinaryMessenger) {
        methodChannel = MethodChannel(messenger, AREA_METHOD_CHANNEL).apply {
            setMethodCallHandler(this@FoldableWindowBridge)
        }
        EventChannel(messenger, FOLD_EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    foldEventSink = events
                    latestFoldingFeaturesPayload?.let { payload ->
                        mainHandler.post {
                            try {
                                foldEventSink?.success(payload)
                            } catch (_: Exception) {}
                        }
                    }
                    ensureObserving()
                }

                override fun onCancel(arguments: Any?) {
                    foldEventSink = null
                }
            }
        )
        EventChannel(messenger, AREA_EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    areaEventSink = events
                    emitCapabilitiesSnapshot()
                    ensureObserving()
                }

                override fun onCancel(arguments: Any?) {
                    areaEventSink = null
                }
            }
        )
        ensureObserving()
    }

    fun onStart() {
        if (!isDisposed) {
            ensureObserving()
        }
    }

    fun onStop(isChangingConfigurations: Boolean) {
        // Never leave a live preview or stale camera frame on the outer screen
        // when the app goes to background or screen locks.
        if (!isChangingConfigurations) {
            stopDualPreviewInternal(blankImmediately = true)
        }
    }

    fun dispose() {
        isDisposed = true
        stopDualPreviewInternal(blankImmediately = true)
        stopTransferInternal()
        layoutCollectJob?.cancel()
        layoutCollectJob = null
        areaCollectJob?.cancel()
        areaCollectJob = null
        resolvePendingPresent(false)
        resolvePendingTransfer(false)
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        foldEventSink = null
        areaEventSink = null
        mainHandler.removeCallbacksAndMessages(null)
    }

    private fun ensureObserving() {
        val act = activityRef.get() ?: return
        val owner = act as? LifecycleOwner ?: return

        if (layoutCollectJob == null || layoutCollectJob?.isActive != true) {
            layoutCollectJob = owner.lifecycleScope.launch(Dispatchers.Main) {
                try {
                    WindowInfoTracker.getOrCreate(act)
                        .windowLayoutInfo(act)
                        .collect { info ->
                            if (isDisposed) return@collect
                            val density = act.resources.displayMetrics.density.toDouble()
                            val features = info.displayFeatures
                                .filterIsInstance<FoldingFeature>()
                                .map { f ->
                                    mapOf(
                                        "left" to f.bounds.left,
                                        "top" to f.bounds.top,
                                        "right" to f.bounds.right,
                                        "bottom" to f.bounds.bottom,
                                        "orientation" to when (f.orientation) {
                                            FoldingFeature.Orientation.HORIZONTAL -> "horizontal"
                                            else -> "vertical"
                                        },
                                        "state" to when (f.state) {
                                            FoldingFeature.State.HALF_OPENED -> "half_opened"
                                            else -> "flat"
                                        },
                                        "occlusionType" to when (f.occlusionType) {
                                            FoldingFeature.OcclusionType.FULL -> "full"
                                            else -> "none"
                                        },
                                        "isSeparating" to f.isSeparating
                                    )
                                }
                            val payload = mapOf(
                                "density" to density,
                                "features" to features
                            )
                            latestFoldingFeaturesPayload = payload
                            try {
                                foldEventSink?.success(payload)
                            } catch (_: Exception) {}
                        }
                } catch (_: Throwable) {}
            }
        }

        if (areaCollectJob == null || areaCollectJob?.isActive != true) {
            areaCollectJob = owner.lifecycleScope.launch(Dispatchers.Main) {
                try {
                    val controller = windowAreaController
                        ?: WindowAreaController.getOrCreate().also { windowAreaController = it }
                    controller.windowAreaInfos.collect { infos ->
                        if (isDisposed) return@collect
                        val rear = infos.firstOrNull {
                            it.type == WindowAreaInfo.Type.TYPE_REAR_FACING
                        }
                        rearDisplayInfo = rear
                        // Prefer TYPE_REAR_FACING for presentation as well; fallback to any
                        // area that supports OPERATION_PRESENT_ON_AREA.
                        presentationInfo = rear?.takeIf {
                            it.getCapability(
                                WindowAreaCapability.Operation.OPERATION_PRESENT_ON_AREA
                            ).status != WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                        } ?: infos.firstOrNull {
                            it.getCapability(
                                WindowAreaCapability.Operation.OPERATION_PRESENT_ON_AREA
                            ).status != WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                        } ?: rear

                        presentStatus = presentationInfo
                            ?.getCapability(
                                WindowAreaCapability.Operation.OPERATION_PRESENT_ON_AREA
                            )?.status
                            ?: WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                        transferStatus = rearDisplayInfo
                            ?.getCapability(
                                WindowAreaCapability.Operation.OPERATION_TRANSFER_ACTIVITY_TO_AREA
                            )?.status
                            ?: WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                        emitCapabilitiesSnapshot()
                    }
                } catch (_: Throwable) {
                    presentStatus = WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                    transferStatus = WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNSUPPORTED
                    emitCapabilitiesSnapshot()
                }
            }
        }
    }

    private fun statusToWire(status: WindowAreaCapability.Status): String = when (status) {
        WindowAreaCapability.Status.WINDOW_AREA_STATUS_AVAILABLE -> "available"
        WindowAreaCapability.Status.WINDOW_AREA_STATUS_ACTIVE -> "active"
        WindowAreaCapability.Status.WINDOW_AREA_STATUS_UNAVAILABLE -> "unavailable"
        else -> "unsupported"
    }

    private fun buildCapabilitiesMap(): Map<String, Any> {
        val metricsBounds = rearDisplayInfo?.metrics?.bounds
        return mapOf(
            "type" to "capabilities",
            "presentStatus" to statusToWire(presentStatus),
            "transferStatus" to statusToWire(transferStatus),
            "rearWidthPx" to (metricsBounds?.width() ?: 0),
            "rearHeightPx" to (metricsBounds?.height() ?: 0),
            "hasRearDisplayArea" to (rearDisplayInfo != null)
        )
    }

    private fun emitCapabilitiesSnapshot() {
        if (isDisposed) return
        val payload = buildCapabilitiesMap()
        mainHandler.post {
            if (!isDisposed) {
                try {
                    areaEventSink?.success(payload)
                } catch (_: Exception) {}
            }
        }
    }

    private fun emitSessionEvent(event: String) {
        if (isDisposed) return
        mainHandler.post {
            if (!isDisposed) {
                try {
                    areaEventSink?.success(
                        mapOf(
                            "type" to "session_event",
                            "event" to event
                        )
                    )
                } catch (_: Exception) {}
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getCapabilities" -> {
                result.success(buildCapabilitiesMap())
            }
            "startDualPreview" -> {
                applyPresentationArgs(call)
                startDualPreview(result)
            }
            "updateDualPreview" -> {
                applyPresentationArgs(call)
                activePresentationView?.applyState(
                    headerLabel = headerLabel,
                    promptLabel = promptLabel,
                    countdownSeconds = countdownSeconds,
                    aspectRatio = aspectRatio,
                    privacyBlanked = privacyBlanked
                )
                FulookNativeCameraView.updateActiveDualPreviewOptions(
                    mirrored = mirrored,
                    privacyBlanked = privacyBlanked
                )
                result.success(null)
            }
            "stopDualPreview" -> {
                val blank = call.argument<Boolean>("blankImmediately") ?: true
                stopDualPreviewInternal(blankImmediately = blank)
                result.success(null)
            }
            "startRearSelfieTransfer" -> {
                startRearSelfieTransfer(result)
            }
            "stopRearSelfieTransfer" -> {
                stopTransferInternal()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyPresentationArgs(call: MethodCall) {
        mirrored = call.argument<Boolean>("mirrored") ?: mirrored
        countdownSeconds = (call.argument<Number>("countdownSeconds") ?: countdownSeconds).toInt()
        aspectRatio = (call.argument<Number>("aspectRatio") ?: aspectRatio).toFloat()
        privacyBlanked = call.argument<Boolean>("privacyBlanked") ?: privacyBlanked
        call.argument<String>("headerLabel")?.let { headerLabel = it }
        call.argument<String>("promptLabel")?.let { promptLabel = it }
    }

    private fun startDualPreview(result: MethodChannel.Result) {
        val act = activityRef.get()
        val controller = windowAreaController
        val info = presentationInfo
        if (act == null || act.isFinishing || act.isDestroyed || controller == null || info == null) {
            result.success(false)
            return
        }
        if (activePresentationSession != null) {
            result.success(true)
            return
        }
        if (presentStatus != WindowAreaCapability.Status.WINDOW_AREA_STATUS_AVAILABLE) {
            result.success(false)
            return
        }
        // Mutual exclusion: never hold both transfer and presentation simultaneously.
        if (activeTransferSession != null) {
            stopTransferInternal()
        }
        resolvePendingPresent(false)
        pendingPresentResult = result
        mainHandler.removeCallbacks(presentTimeoutRunnable)
        mainHandler.postDelayed(presentTimeoutRunnable, 12_000L)
        try {
            controller.presentContentOnWindowArea(
                token = info.token,
                activity = act,
                executor = ContextCompat.getMainExecutor(act),
                windowAreaPresentationSessionCallback = presentationCallback
            )
        } catch (_: Throwable) {
            resolvePendingPresent(false)
            emitSessionEvent("present_failed")
        }
    }

    private fun stopDualPreviewInternal(blankImmediately: Boolean) {
        if (blankImmediately) {
            privacyBlanked = true
            activePresentationView?.setPrivacyBlanked(true)
        }
        FulookNativeCameraView.detachActiveDualPreviewSurface()
        val session = activePresentationSession
        activePresentationSession = null
        activePresentationView = null
        try {
            session?.close()
        } catch (_: Exception) {}
        resolvePendingPresent(false)
    }

    private fun startRearSelfieTransfer(result: MethodChannel.Result) {
        val act = activityRef.get()
        val controller = windowAreaController
        val info = rearDisplayInfo
        if (act == null || act.isFinishing || act.isDestroyed || controller == null || info == null) {
            result.success(false)
            return
        }
        if (activeTransferSession != null) {
            result.success(true)
            return
        }
        if (transferStatus != WindowAreaCapability.Status.WINDOW_AREA_STATUS_AVAILABLE) {
            result.success(false)
            return
        }
        // Always close active dual preview presentation BEFORE transferring activity.
        if (activePresentationSession != null) {
            stopDualPreviewInternal(blankImmediately = true)
        }
        resolvePendingTransfer(false)
        pendingTransferResult = result
        mainHandler.removeCallbacks(transferTimeoutRunnable)
        mainHandler.postDelayed(transferTimeoutRunnable, 12_000L)
        try {
            controller.transferActivityToWindowArea(
                token = info.token,
                activity = act,
                executor = ContextCompat.getMainExecutor(act),
                windowAreaSessionCallback = transferCallback
            )
        } catch (_: Throwable) {
            resolvePendingTransfer(false)
            emitSessionEvent("transfer_failed")
        }
    }

    private fun stopTransferInternal() {
        val session = activeTransferSession
        activeTransferSession = null
        try {
            session?.close()
        } catch (_: Exception) {}
        resolvePendingTransfer(false)
    }

    // ---- WindowAreaPresentationSessionCallback handlers ----

    private fun handlePresentationStarted(session: WindowAreaSessionPresenter) {
        if (isDisposed) {
            try {
                session.close()
            } catch (_: Exception) {}
            return
        }
        activePresentationSession = session
        try {
            val view = RearPreviewPresentationView(
                context = session.context,
                onSurfaceReady = { surface: Surface, w: Int, h: Int, displayRotDeg: Int ->
                    val ok = FulookNativeCameraView.attachActiveDualPreviewSurface(
                        surface = surface,
                        width = w,
                        height = h,
                        displayRotationDegrees = displayRotDeg,
                        mirrored = mirrored,
                        privacyBlanked = privacyBlanked,
                        onError = {
                            mainHandler.post {
                                stopDualPreviewInternal(blankImmediately = true)
                                emitSessionEvent("present_failed")
                            }
                        }
                    )
                    if (!ok) {
                        mainHandler.post {
                            stopDualPreviewInternal(blankImmediately = true)
                            emitSessionEvent("present_failed")
                        }
                    }
                },
                onSurfaceDestroyed = {
                    FulookNativeCameraView.detachActiveDualPreviewSurface()
                }
            )
            view.applyState(
                headerLabel = headerLabel,
                promptLabel = promptLabel,
                countdownSeconds = countdownSeconds,
                aspectRatio = aspectRatio,
                privacyBlanked = privacyBlanked
            )
            activePresentationView = view
            session.setContentView(view)
            resolvePendingPresent(true)
            emitSessionEvent("present_started")
        } catch (_: Throwable) {
            stopDualPreviewInternal(blankImmediately = true)
            emitSessionEvent("present_failed")
        }
    }

    private fun handlePresentationEnded(t: Throwable?) {
        FulookNativeCameraView.detachActiveDualPreviewSurface()
        activePresentationSession = null
        activePresentationView = null
        resolvePendingPresent(false)
        emitSessionEvent(if (t != null) "present_failed" else "present_ended")
    }

    private fun handlePresentationVisibilityChanged(isVisible: Boolean) {
        if (!isVisible) {
            activePresentationView?.setPrivacyBlanked(true)
            FulookNativeCameraView.updateActiveDualPreviewOptions(privacyBlanked = true)
        } else if (!privacyBlanked) {
            activePresentationView?.setPrivacyBlanked(false)
            FulookNativeCameraView.updateActiveDualPreviewOptions(privacyBlanked = false)
        }
    }

    // ---- WindowAreaSessionCallback handlers ----

    private fun handleTransferStarted(session: WindowAreaSession) {
        if (isDisposed) {
            try {
                session.close()
            } catch (_: Exception) {}
            return
        }
        activeTransferSession = session
        resolvePendingTransfer(true)
        emitSessionEvent("transfer_started")
    }

    private fun handleTransferEnded(t: Throwable?) {
        activeTransferSession = null
        resolvePendingTransfer(false)
        emitSessionEvent(if (t != null) "transfer_failed" else "transfer_ended")
    }

    private fun resolvePendingPresent(value: Boolean) {
        mainHandler.removeCallbacks(presentTimeoutRunnable)
        val cb = pendingPresentResult ?: return
        pendingPresentResult = null
        mainHandler.post {
            try {
                cb.success(value)
            } catch (_: Exception) {}
        }
    }

    private fun resolvePendingTransfer(value: Boolean) {
        mainHandler.removeCallbacks(transferTimeoutRunnable)
        val cb = pendingTransferResult ?: return
        pendingTransferResult = null
        mainHandler.post {
            try {
                cb.success(value)
            } catch (_: Exception) {}
        }
    }
}
