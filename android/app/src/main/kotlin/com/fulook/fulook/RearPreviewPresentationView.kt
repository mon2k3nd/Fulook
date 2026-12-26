package com.fulook.fulook

import android.content.Context
import android.graphics.Color
import android.graphics.Outline
import android.graphics.SurfaceTexture
import android.graphics.Typeface
import android.util.TypedValue
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Pure, distraction-free outer cover screen presentation view for
 * `WindowAreaCapability.Operation.OPERATION_PRESENT_ON_AREA` (Dual Screen Preview).
 *
 * Uses [TextureView] (not [android.view.SurfaceView]) with explicit
 * `SurfaceTexture.setDefaultBufferSize(w, h)` so secondary-display HWUI
 * compositing ALWAYS renders at exact 1:1 square pixels matching the true
 * signed capture aspect ratio (Portrait vs Landscape vs 1:1) with ZERO
 * SurfaceFlinger stretch, ZERO distortion, and crisp rounded corners.
 *
 * Strict privacy & UX contract (Fulook Fold V2 Section G.1 & I):
 * - Dark background (`#111312`), letterboxed live camera preview matching exact capture ratio.
 * - Top subtle label (`FULOOK • XEM TRƯỚC • NGANG/DỌC`) and bottom prompt (`Nhìn vào ống kính`).
 * - Large countdown number ONLY when countdown > 0.
 * - ZERO GPS coordinates, ZERO address, ZERO gallery, ZERO pin, ZERO ghost, ZERO touch controls.
 * - Synchronous opaque dark privacy curtain when leaving camera, locking, or opening gallery.
 */
class RearPreviewPresentationView(
    context: Context,
    private val onSurfaceReady: (Surface, Int, Int, Int) -> Unit,
    private val onSurfaceDestroyed: () -> Unit
) : FrameLayout(context) {

    private val density = resources.displayMetrics.density
    private var targetAspectRatio: Float = 4f / 3f
    private val headerText: TextView
    private val promptText: TextView
    private val countdownText: TextView
    private val surfaceFrame: FrameLayout
    private val textureView: TextureView
    private val privacyCurtain: View
    private var activeSurface: Surface? = null
    private var lastAppliedW: Int = -1
    private var lastAppliedH: Int = -1

    init {
        setBackgroundColor(Color.parseColor("#111312"))
        isClickable = false
        isFocusable = false

        val container = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            layoutParams = LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.MATCH_PARENT
            )
            val padH = dp(18)
            val padV = dp(24)
            setPadding(padH, padV, padH, padV)
        }

        headerText = TextView(context).apply {
            text = "FULOOK • XEM TRƯỚC"
            setTextColor(Color.parseColor("#E6F4F4F5"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            letterSpacing = 0.08f
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(14)
            }
        }

        textureView = TextureView(context).apply {
            isClickable = false
            isFocusable = false
            isOpaque = true
            layoutParams = LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.MATCH_PARENT
            )
            surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                override fun onSurfaceTextureAvailable(
                    st: SurfaceTexture,
                    width: Int,
                    height: Int
                ) {
                    val safeW = max(1, width)
                    val safeH = max(1, height)
                    st.setDefaultBufferSize(safeW, safeH)
                    releaseActiveSurface()
                    val surface = Surface(st)
                    activeSurface = surface
                    onSurfaceReady(
                        surface,
                        safeW,
                        safeH,
                        currentDisplayRotationDegrees()
                    )
                }

                override fun onSurfaceTextureSizeChanged(
                    st: SurfaceTexture,
                    width: Int,
                    height: Int
                ) {
                    val safeW = max(1, width)
                    val safeH = max(1, height)
                    st.setDefaultBufferSize(safeW, safeH)
                    val existing = activeSurface
                    if (existing != null && existing.isValid) {
                        FulookNativeCameraView.updateActiveDualPreviewOptions(
                            width = safeW,
                            height = safeH,
                            displayRotationDegrees = currentDisplayRotationDegrees()
                        )
                    } else {
                        val surface = Surface(st)
                        activeSurface = surface
                        onSurfaceReady(
                            surface,
                            safeW,
                            safeH,
                            currentDisplayRotationDegrees()
                        )
                    }
                }

                override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
                    onSurfaceDestroyed()
                    releaseActiveSurface()
                    return true
                }

                override fun onSurfaceTextureUpdated(st: SurfaceTexture) {
                    // No-op: frames pushed directly from DualPreviewGlSurfaceProcessor
                }
            }
        }

        countdownText = TextView(context).apply {
            text = ""
            visibility = View.GONE
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 76f)
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
            gravity = Gravity.CENTER
            setShadowLayer(12f, 0f, 3f, Color.parseColor("#88000000"))
            layoutParams = LayoutParams(
                LayoutParams.WRAP_CONTENT,
                LayoutParams.WRAP_CONTENT,
                Gravity.CENTER
            )
        }

        val cornerRadiusPx = dp(20).toFloat()
        surfaceFrame = FrameLayout(context).apply {
            setBackgroundColor(Color.BLACK)
            clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() {
                override fun getOutline(view: View, outline: Outline) {
                    outline.setRoundRect(0, 0, view.width, view.height, cornerRadiusPx)
                }
            }
            addView(textureView)
            addView(countdownText)
        }

        val previewSlot = FrameLayout(context).apply {
            layoutParams = LinearLayout.LayoutParams(
                LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            addView(
                surfaceFrame,
                LayoutParams(
                    LayoutParams.MATCH_PARENT,
                    LayoutParams.MATCH_PARENT,
                    Gravity.CENTER
                )
            )
        }

        promptText = TextView(context).apply {
            text = "Nhìn vào ống kính"
            setTextColor(Color.parseColor("#D4D4D8"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(16)
            }
        }

        container.addView(headerText)
        container.addView(previewSlot)
        container.addView(promptText)
        addView(container)

        privacyCurtain = View(context).apply {
            setBackgroundColor(Color.parseColor("#111312"))
            visibility = View.GONE
            layoutParams = LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.MATCH_PARENT
            )
        }
        addView(privacyCurtain)

        previewSlot.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
            val slotW = v.width
            val slotH = v.height
            if (slotW > 0 && slotH > 0) {
                // Post layoutParams update so Android never drops requestLayout()
                // emitted synchronously inside an active layout pass.
                surfaceFrame.post {
                    updateLetterboxedPreviewBounds(slotW, slotH)
                }
            }
            FulookNativeCameraView.updateActiveDualPreviewOptions(
                displayRotationDegrees = currentDisplayRotationDegrees()
            )
        }
    }

    private fun releaseActiveSurface() {
        val old = activeSurface
        activeSurface = null
        try {
            old?.release()
        } catch (_: Exception) {}
    }

    private fun currentDisplayRotationDegrees(): Int = when (display?.rotation) {
        Surface.ROTATION_90 -> 90
        Surface.ROTATION_180 -> 180
        Surface.ROTATION_270 -> 270
        else -> 0
    }

    fun applyState(
        headerLabel: String,
        promptLabel: String,
        countdownSeconds: Int,
        aspectRatio: Float,
        privacyBlanked: Boolean
    ) {
        headerText.text = headerLabel
        promptText.text = promptLabel
        if (countdownSeconds > 0) {
            countdownText.text = countdownSeconds.toString()
            countdownText.visibility = View.VISIBLE
        } else {
            countdownText.text = ""
            countdownText.visibility = View.GONE
        }
        if (aspectRatio.isFinite() && aspectRatio > 0.25f && aspectRatio < 4.0f) {
            targetAspectRatio = aspectRatio
            val parent = surfaceFrame.parent as? View
            if (parent != null && parent.width > 0 && parent.height > 0) {
                val pw = parent.width
                val ph = parent.height
                surfaceFrame.post {
                    updateLetterboxedPreviewBounds(pw, ph)
                }
            }
        }
        setPrivacyBlanked(privacyBlanked)
    }

    fun setPrivacyBlanked(blanked: Boolean) {
        privacyCurtain.visibility = if (blanked) View.VISIBLE else View.GONE
        if (blanked) {
            countdownText.visibility = View.GONE
        }
    }

    /**
     * Letterboxes [surfaceFrame] inside [previewSlot] to the EXACT signed
     * capture aspect ratio (`width / height`, e.g., `4/3 = 1.333` for Landscape,
     * `3/4 = 0.75` for Portrait, `1.0` for 1:1) without flipping or stretching.
     */
    private fun updateLetterboxedPreviewBounds(slotW: Int, slotH: Int) {
        if (slotW <= 0 || slotH <= 0) return
        val desiredRatio = targetAspectRatio.coerceIn(0.35f, 2.8f)
        val slotRatio = slotW.toFloat() / slotH.toFloat()
        val targetW: Int
        val targetH: Int
        if (slotRatio > desiredRatio) {
            targetH = slotH
            targetW = (slotH * desiredRatio).roundToInt().coerceIn(1, slotW)
        } else {
            targetW = slotW
            targetH = (slotW / desiredRatio).roundToInt().coerceIn(1, slotH)
        }
        if (targetW == lastAppliedW && targetH == lastAppliedH) return
        val lp = surfaceFrame.layoutParams as? LayoutParams ?: return
        lastAppliedW = targetW
        lastAppliedH = targetH
        lp.width = targetW
        lp.height = targetH
        lp.gravity = Gravity.CENTER
        surfaceFrame.layoutParams = lp
        textureView.surfaceTexture?.setDefaultBufferSize(targetW, targetH)
        FulookNativeCameraView.updateActiveDualPreviewOptions(
            width = targetW,
            height = targetH,
            displayRotationDegrees = currentDisplayRotationDegrees()
        )
    }

    private fun dp(value: Int): Int = (value * density).roundToInt()
}
