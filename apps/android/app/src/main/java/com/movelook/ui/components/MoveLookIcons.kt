package com.movelook.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Exact 31 transparent two-stroke glyphs from MoveLook V31 assets/icons/ SVG set.
 * Zero background, zero halo, exact 24x24 viewBox, stroke-linecap="round", stroke-linejoin="round".
 */
object MoveLookGlyphs {
    data class DualStrokeSpec(
        val firstPath: String,
        val secondPath: String,
        val strokeWidth: Float = 1.9f,
        val isAlert: Boolean = false,
        val isChevron: Boolean = false,
    )

    val All: Map<String, DualStrokeSpec> = mapOf(
        "check" to DualStrokeSpec(
            "M3.4 12.2 8.65 17.45",
            "M10.75 17.05 20.6 6.35",
            strokeWidth = 3.5f,
        ),
        "up" to DualStrokeSpec(
            "M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3",
            "M12 15V3.5m-5 5 5-5 5 5",
        ),
        "down" to DualStrokeSpec(
            "M3.5 14.5v3A3 3 0 0 0 6.5 20.5h11a3 3 0 0 0 3-3v-3",
            "M12 3.5V15m-5-5 5 5 5-5",
        ),
        "back" to DualStrokeSpec(
            "M14.7 4.8 8 12",
            "M8 12l6.7 7.2",
            isChevron = true,
        ),
        "next" to DualStrokeSpec(
            "M9.3 19.2 16 12",
            "M16 12 9.3 4.8",
            isChevron = true,
        ),
        "x" to DualStrokeSpec(
            "M5 5l14 14",
            "M19 5 5 19",
        ),
        "help" to DualStrokeSpec(
            "M4.9 6.4A9 9 0 1 1 3 12",
            "M9.3 9a2.9 2.9 0 1 1 4.6 2.35Q12 12.6 12 14m0 3.1v.2",
        ),
        "redo" to DualStrokeSpec(
            "M4 9a8.4 8.4 0 1 1 .6 7.4",
            "M3.5 3.7V10h6.2",
        ),
        "menu" to DualStrokeSpec(
            "M3.5 5h.8m-.8 7h.8m-.8 7h.8",
            "M9 5h11M9 12h11M9 19h11",
        ),
        "swap" to DualStrokeSpec(
            "M3.5 8h16l-4-4",
            "M20.5 16h-16l4 4",
        ),
        "pause" to DualStrokeSpec(
            "M8 4.5v15",
            "M16 4.5v15",
        ),
        "play" to DualStrokeSpec(
            "M6.5 5v14",
            "M9 4.2 19.2 11q1.3 1 0 2L9 19.8",
        ),
        "phone" to DualStrokeSpec(
            "M8 21.3h-.5A3 3 0 0 1 4.5 18V6A3.3 3.3 0 0 1 8 2.7h8A3.3 3.3 0 0 1 19.5 6v12a3.3 3.3 0 0 1-3.5 3.3h-4",
            "M10 17.8h4",
        ),
        "wifi" to DualStrokeSpec(
            "M2.4 8.4a14.8 14.8 0 0 1 19.2 0M5.6 12a9.8 9.8 0 0 1 12.8 0",
            "M8.7 15.6a5.1 5.1 0 0 1 6.6 0M12 19.4v.1",
        ),
        "photo" to DualStrokeSpec(
            "M7 21H6a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3h12a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3h-7",
            "M3.5 16.5 8.4 11.6q.8-.8 1.6 0l4.1 4.1 2.1-2q.8-.8 1.6 0l3 3M15.8 8.1v.3",
        ),
        "video" to DualStrokeSpec(
            "M9 19H5a2.5 2.5 0 0 1-2.5-2.5v-9A2.5 2.5 0 0 1 5 5h8a2.5 2.5 0 0 1 2.5 2.5v9A2.5 2.5 0 0 1 13 19",
            "M16 10l5.5-3.5v11L16 14",
        ),
        "user" to DualStrokeSpec(
            "M3.7 20.5c.6-4.5 4-7 8.3-7s7.7 2.5 8.3 7",
            "M16.2 7A4.2 4.2 0 1 1 7.8 7a4.2 4.2 0 0 1 8.4 0Z",
        ),
        "file" to DualStrokeSpec(
            "M8 21H7A2.5 2.5 0 0 1 4.5 18.5v-13A2.5 2.5 0 0 1 7 3h6.6l5.9 5.9v9.6A2.5 2.5 0 0 1 17 21h-5",
            "M13 3v5a1.5 1.5 0 0 0 1.5 1.5h5M9 13.6h6M9 17h3",
        ),
        "usb" to DualStrokeSpec(
            "M6 9h12v3a6 6 0 0 1-12 0zM12 18v3.5",
            "M8.5 8.5V3m7 5.5V3",
        ),
        "music" to DualStrokeSpec(
            "M9.5 17V5.5l10-2v11",
            "M9.5 17.5a3.3 2.8 0 1 1-6.6 0 3.3 2.8 0 0 1 6.6 0ZM19.5 15.4a3.3 2.8 0 1 1-6.6 0 3.3 2.8 0 0 1 6.6 0Z",
        ),
        "apps" to DualStrokeSpec(
            "M3 6Q3 3 6 3h4v7H3ZM14 14h7v4q0 3-3 3h-4Z",
            "M14 3h4q3 0 3 3v4h-7ZM3 14h7v7H6q-3 0-3-3Z",
        ),
        "calendar" to DualStrokeSpec(
            "M4 10H20M8 21H6q-3 0-3-3V8q0-3 3-3h12q3 0 3 3v10q0 3-3 3h-6",
            "M8 3v4m8-4v4M8 14h2m4 0h2M8 17h2",
        ),
        "record" to DualStrokeSpec(
            "M3.8 10.5v3M8 6v12M12 3v18",
            "M16 7v10m4-6.5v3",
        ),
        "notes" to DualStrokeSpec(
            "M11 21H6a3 3 0 0 1-3-3V6q0-3 3-3h12q3 0 3 3v8l-7 7",
            "M14 21v-5q0-2 2-2h5M8 8h8M8 12h3",
        ),
        "wallpaper" to DualStrokeSpec(
            "M8 21q-3 0-3-3V6q0-3 3-3h8q3 0 3 3v12q0 3-3 3h-4",
            "M5 16l4.5-4.6 4.2 4.2 2.3-2.3 3 3M14.2 8v.2",
        ),
        "alert" to DualStrokeSpec(
            "M12 4v10",
            "M12 19v.25",
            strokeWidth = 3f,
            isAlert = true,
        ),
        "minus" to DualStrokeSpec(
            "M5 12h6",
            "M11 12h8",
        ),
        "qr" to DualStrokeSpec(
            "M3 3h6v6H3zM3 15h6v6H3zM15 3h6v6h-6Z",
            "M14 14h3v3h4v4m-7-2v2",
        ),
        "folder" to DualStrokeSpec(
            "M8 20H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h5l3 3h6q2 0 2 2v9q0 2-2 2h-7",
            "M3 11h18",
        ),
        "lock" to DualStrokeSpec(
            "M6 10h12q2 0 2 2v7q0 2-2 2H6q-2 0-2-2v-7q0-2 2-2Z",
            "M8 10V7a4 4 0 1 1 8 0v3m-4 4v3",
        ),
        "bell" to DualStrokeSpec(
            "M4 17l1.5-3V10a6.5 6.5 0 0 1 13 0v4l1.5 3H4Z",
            "M10 20a2.5 2.5 0 0 0 4 0M12 2v1.5",
        ),
    )

    fun spec(name: String): DualStrokeSpec = All[name] ?: All.getValue("file")
}

enum class IconTone {
    Default,
    MonochromeWhite,
    Disabled,
}

@Composable
fun MoveLookIcon(
    name: String,
    modifier: Modifier = Modifier,
    size: Dp = 22.dp,
    tone: IconTone = IconTone.Default,
) {
    val spec = remember(name) { MoveLookGlyphs.spec(name) }
    val pathA = remember(spec.firstPath) { PathParser().parsePathString(spec.firstPath).toPath() }
    val pathB = remember(spec.secondPath) { PathParser().parsePathString(spec.secondPath).toPath() }

    val colorA: Color
    val colorB: Color
    when (tone) {
        IconTone.MonochromeWhite -> {
            colorA = Color.White
            colorB = Color.White
        }
        IconTone.Disabled -> {
            colorA = MoveLookColors.IconDisabled
            colorB = MoveLookColors.IconDisabled
        }
        IconTone.Default -> {
            when {
                spec.isAlert -> {
                    colorA = MoveLookColors.IconAlertLight
                    colorB = MoveLookColors.IconAlertDark
                }
                spec.isChevron -> {
                    colorA = MoveLookColors.IconChevron
                    colorB = MoveLookColors.IconChevron
                }
                else -> {
                    colorA = MoveLookColors.IconLight
                    colorB = MoveLookColors.IconDark
                }
            }
        }
    }

    Canvas(modifier = modifier.size(size)) {
        val sx = this.size.width / 24f
        val sy = this.size.height / 24f
        val stroke = Stroke(
            width = spec.strokeWidth,
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        scale(scaleX = sx, scaleY = sy, pivot = androidx.compose.ui.geometry.Offset.Zero) {
            drawPath(path = pathA, color = colorA, style = stroke)
            drawPath(path = pathB, color = colorB, style = stroke)
        }
    }
}

private val Trace31Easing = CubicBezierEasing(0.22f, 0.70f, 0.34f, 1.0f)

/**
 * V31 single check.svg confirmation glyph.
 * Stroke width 3.5, transparent background, zero halo.
 * Stroke 1 animates 0..320ms, Stroke 2 delays 180ms and animates 180..500ms (total 500ms).
 * Under Reduce Motion, renders complete immediately.
 */
@Composable
fun AnimatedCheckGlyph(
    size: Dp,
    modifier: Modifier = Modifier,
    animate: Boolean = true,
) {
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val spec = remember { MoveLookGlyphs.spec("check") }
    val fullA = remember { PathParser().parsePathString(spec.firstPath).toPath() }
    val fullB = remember { PathParser().parsePathString(spec.secondPath).toPath() }

    val progA = remember { Animatable(if (!animate || reduceMotion) 1f else 0f) }
    val progB = remember { Animatable(if (!animate || reduceMotion) 1f else 0f) }

    LaunchedEffect(animate, reduceMotion) {
        if (!animate || reduceMotion) {
            progA.snapTo(1f)
            progB.snapTo(1f)
        } else {
            progA.snapTo(0f)
            progB.snapTo(0f)
            launch {
                progA.animateTo(1f, animationSpec = tween(durationMillis = 320, easing = Trace31Easing))
            }
            launch {
                delay(180)
                progB.animateTo(1f, animationSpec = tween(durationMillis = 320, easing = Trace31Easing))
            }
        }
    }

    Canvas(modifier = modifier.size(size)) {
        val sx = this.size.width / 24f
        val sy = this.size.height / 24f
        val stroke = Stroke(
            width = 3.5f,
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        scale(scaleX = sx, scaleY = sy, pivot = androidx.compose.ui.geometry.Offset.Zero) {
            val fA = progA.value
            if (fA >= 0.999f) {
                drawPath(fullA, MoveLookColors.IconLight, style = stroke)
            } else if (fA > 0f) {
                val pm = PathMeasure()
                pm.setPath(fullA, false)
                val seg = Path()
                pm.getSegment(0f, pm.length * fA, seg, true)
                drawPath(seg, MoveLookColors.IconLight, style = stroke)
            }

            val fB = progB.value
            if (fB >= 0.999f) {
                drawPath(fullB, MoveLookColors.IconDark, style = stroke)
            } else if (fB > 0f) {
                val pm = PathMeasure()
                pm.setPath(fullB, false)
                val seg = Path()
                pm.getSegment(0f, pm.length * fB, seg, true)
                drawPath(seg, MoveLookColors.IconDark, style = stroke)
            }
        }
    }
}
