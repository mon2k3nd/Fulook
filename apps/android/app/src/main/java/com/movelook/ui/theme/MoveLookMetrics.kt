package com.movelook.ui.theme

import androidx.compose.runtime.Immutable
import kotlin.math.max
import kotlin.math.min

/**
 * Exact responsive viewport metrics derived from MoveLook V31 lock specification
 * (MoveLook-Native-UI-V31.md, contracts/tokens.json, prototype/ui.css).
 * W and H are logical units (dp) of the usable content viewport after safe area is applied once.
 */
@Immutable
data class MoveLookMetrics(
    val w: Float,
    val h: Float,
) {
    private fun clamp(lo: Float, v: Float, hi: Float): Float = max(lo, min(hi, v))

    // Compact height flags matching V31 responsive rules
    val isShort587: Boolean get() = h <= 587f
    val isShort637: Boolean get() = h <= 637f
    val isShort660: Boolean get() = h <= 660f
    val isShort667: Boolean get() = h <= 667f
    val isShort560: Boolean get() = h <= 560f
    val isNarrow355: Boolean get() = w <= 355f

    // Base typography (in dp/sp at fontScale = 1)
    val baseFont: Float get() = clamp(13f, 0.038f * w, 16f)
    val baseTracking: Float get() = -0.015f * baseFont
    val bodyLineHeight: Float get() = 1.55f * baseFont
    val smallFont: Float get() = 0.86f * baseFont

    // Paddings
    val padHHome: Float get() = 0.076f * w
    val padHNormal: Float get() = 0.064f * w
    val padTopNormal: Float get() = 0.025f * h
    val padBottomNormal: Float get() = 0.035f * h
    val padTopReport: Float get() = 0.015f * h
    val padBottomReport: Float get() = 0.025f * h

    val contentWidthHome: Float get() = w - 2f * padHHome
    val contentWidthNormal: Float get() = w - 2f * padHNormal

    // Top bar
    val topBarHeight: Float get() = 46f
    val reportTopBarHeight: Float get() = 44f
    val circleButtonSize: Float get() = 44f

    // Headings
    val homeTitleFont: Float get() = min(0.131f * w, 0.0665f * h)
    val homeTitleLineHeight: Float get() = 1.105f * homeTitleFont
    val homeTitleTracking: Float get() = -0.045f * homeTitleFont
    val homeTitleMarginTop: Float
        get() = when {
            isShort587 -> 0.015f * h
            isShort637 -> 0.030f * h
            else -> 0.065f * h
        }

    val pageTitleFont: Float get() = clamp(26f, 0.08f * w, 36f)
    val pageTitleLineHeight: Float get() = 1.19f * pageTitleFont
    val pageTitleTracking: Float get() = -0.048f * pageTitleFont
    val pageTitleMarginTop: Float get() = if (isShort637) 0.02f * h else 0.04f * h
    val pageTitleMarginBottom: Float get() = 0.012f * h
    val customTitleMarginTop: Float get() = 0.013f * h

    // Home field & role buttons
    val homeFieldTop: Float get() = if (isShort587) 0.30f * h else 0.28f * h
    val homeFieldHeight: Float get() = if (isShort587) 0.28f * h else 0.31f * h
    val roleHitWidth: Float get() = 0.41f * w
    val roleHitHeight: Float get() = 0.23f * h
    val roleGiveX: Float get() = 0.06f * w
    val roleGiveY: Float get() = 0.60f * h
    val roleReceiveX: Float get() = 0.53f * w
    val roleReceiveY: Float get() = 0.67f * h
    val roleLabelFont: Float get() = min(0.065f * w, 0.036f * h)
    val roleLabelTracking: Float get() = -0.045f * roleLabelFont
    val roleIconSize: Float get() = 0.10f * w
    val roleContentGap: Float get() = 0.014f * h

    // Buttons & Footer
    val ctaHeight: Float get() = clamp(48f, 0.07f * h, 62f)
    val ctaRadius: Float get() = 22f
    val ctaFont: Float get() = 1.07f * baseFont
    val plainHeight: Float get() = 44f
    val footPaddingTop: Float get() = if (isShort637) 6f else 14f
    val footGap: Float get() = if (isShort637) 2f else 7f
    val scrollFootPaddingTop: Float get() = 10f

    // QR & Linking
    val qrBoxSize: Float get() = min(0.67f * w, 0.32f * h)
    val qrBoxPadding: Float get() = 0.04f * w
    val linkingSize: Float get() = min(0.28f * w, 0.15f * h)
    val linkingMarginBottom: Float get() = 0.02f * h

    // Pick screen
    val totalFont: Float get() = min(0.115f * w, 0.06f * h)
    val totalLineHeight: Float get() = 1.28f * totalFont
    val totalTracking: Float get() = -0.06f * totalFont
    val totalMarginTop: Float get() = if (isShort637) 0.02f * h else 0.04f * h
    val choiceRadius: Float get() = 23f
    val choicePadV: Float get() = if (isShort637) 10f else 0.022f * h
    val choicePadH: Float get() = if (isShort637) 13f else 0.042f * w
    val choiceMarginV: Float get() = if (isShort637) 7f else 0.0135f * h
    val choiceMinHeight: Float get() = if (isShort637) 54f else 68f

    // Work / Progress screens
    val workTitleFont: Float get() = min(0.084f * w, 0.046f * h)
    val workTitleLineHeight: Float get() = 1.19f * workTitleFont
    val workTitleTracking: Float get() = -0.048f * workTitleFont

    fun workTitleMarginTop(hasReadyPill: Boolean): Float = when {
        hasReadyPill -> if (isShort667) 0.01f * h else 0.026f * h
        isShort637 -> 0.02f * h
        else -> 0.05f * h
    }

    fun workNumberFont(hasReadyPill: Boolean): Float =
        if (hasReadyPill) min(0.19f * w, 0.09f * h) else min(0.22f * w, 0.11f * h)

    fun workNumberMarginTop(hasReadyPill: Boolean): Float = when {
        hasReadyPill -> if (isShort667) 0.01f * h else 0.026f * h
        isShort637 -> 0.02f * h
        else -> 0.04f * h
    }

    fun workFieldTop(hasReadyPill: Boolean): Float = when {
        hasReadyPill -> when {
            isShort587 -> 0.32f * h
            isShort667 -> 0.33f * h
            else -> 0.32f * h
        }
        isShort587 -> 0.32f * h
        isShort637 -> 0.34f * h
        else -> 0.36f * h
    }

    fun workFieldHeight(hasReadyPill: Boolean): Float = when {
        hasReadyPill -> when {
            isShort587 -> 0.21f * h
            isShort667 -> 0.22f * h
            else -> 0.27f * h
        }
        isShort587 -> 0.26f * h
        else -> 0.30f * h
    }

    fun workMeasureBottom(hasReadyPill: Boolean): Float = when {
        hasReadyPill -> when {
            isShort587 -> 0.33f * h
            isShort667 -> 0.30f * h
            else -> 0.27f * h
        }
        isShort637 -> 0.25f * h
        else -> 0.24f * h
    }

    fun workMeasureGap(hasReadyPill: Boolean): Float = when {
        !hasReadyPill -> 10f
        isShort587 -> 3f
        else -> 6f
    }

    val readyPillBottom: Float
        get() = when {
            isShort587 -> 0.24f * h
            isShort667 -> 0.21f * h
            else -> 0.19f * h
        }

    // Done & Report V31
    val doneCheckSize: Float get() = if (isShort560) 32f else clamp(48f, 0.074f * h, 70f)
    val reportTitleFont: Float get() = clamp(21f, 0.068f * w, 31f)
    val reportSubFont: Float get() = clamp(12f, 0.035f * w, 15f)
    val reportStatsMarginTop: Float
        get() = when {
            isShort560 -> 8f
            isShort660 -> 12f
            else -> clamp(14f, 0.029f * h, 26f)
        }
    val reportStatsMarginBottom: Float
        get() = when {
            isShort560 -> 8f
            isShort660 -> 9f
            else -> 15f
        }
    val reportStatValueFont: Float get() = if (isNarrow355) 15f else clamp(15f, 0.05f * w, 22f)
    val reportStatLabelFont: Float get() = clamp(12f, 0.032f * w, 14f)
    val reportLegendFont: Float get() = clamp(11f, 0.031f * w, 14f)
    val reportSectionHeadingFont: Float get() = clamp(14f, 0.04f * w, 17f)
    val reportRowMinHeight: Float
        get() = when {
            isShort560 -> 44f
            isShort660 -> 46f
            else -> clamp(48f, 0.069f * h, 62f)
        }
    val reportRowFont: Float get() = if (isNarrow355) 13f else clamp(14f, 0.039f * w, 16f)
    val reportRowSmallFont: Float get() = if (isNarrow355) 12f else clamp(12f, 0.033f * w, 14f)
    val reportFootGap: Float get() = if (isShort660) 2f else 5f
    val reportMoreMinHeight: Float get() = if (isShort660) 44f else 46f
}
