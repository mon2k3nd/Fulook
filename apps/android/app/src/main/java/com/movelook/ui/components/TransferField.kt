package com.movelook.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.PathParser
import com.movelook.ui.theme.LocalMoveLookMotion
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * Exact MoveLook V31 stream illustration field (32 Bezier flow curves + 3 parcels: Contact, Photo, Document)
 * copied faithfully from field() and paint() in prototype/app.js (viewBox 0 0 390 250).
 * Home cycle: 6800ms (mostly calm, drifts smoothly in 2500ms window).
 * Progress/Work cycle: 5100ms continuous transfer flow.
 */
@Composable
fun TransferField(
    isHome: Boolean,
    modifier: Modifier = Modifier,
    paused: Boolean = false,
) {
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val curves = remember { buildFieldCurves() }
    val parcelPaths = remember { CachedParcelPaths() }

    var elapsedMs by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(isHome, paused, reduceMotion) {
        if (reduceMotion || paused) return@LaunchedEffect
        var startNanos = -1L
        val baseOffset = elapsedMs
        while (true) {
            withFrameNanos { nanos ->
                if (startNanos < 0L) startNanos = nanos
                elapsedMs = baseOffset + ((nanos - startNanos) / 1_000_000L).toFloat()
            }
        }
    }

    val time = if (reduceMotion) 0f else elapsedMs

    Canvas(modifier = modifier) {
        val sx = size.width / 390f
        val sy = size.height / 250f

        val streamBrush = Brush.linearGradient(
            colorStops = arrayOf(
                0.0f to Color(0xFF56CAFF),
                0.45f to Color(0xFF428BFA),
                1.0f to Color(0xFF75D7FF),
            ),
            start = Offset(0f, 0f),
            end = Offset(390f, 50f),
        )

        withTransform({
            scale(scaleX = sx, scaleY = sy, pivot = Offset.Zero)
        }) {
            curves.forEachIndexed { idx, path ->
                val u = idx / 31f
                val alpha = 0.11f + 0.28f * u.pow(3f)
                val sw = if (idx == 31) 1.8f else 0.9f
                drawPath(
                    path = path,
                    brush = streamBrush,
                    alpha = alpha,
                    style = Stroke(width = sw),
                )
            }

            // 3 floating parcels (0: Contact, 1: Photo, 2: Document)
            val homeScales = floatArrayOf(0.72f, 1.11f, 0.79f)
            for (k in 0..2) {
                val phase = if (isHome) {
                    MoveLookLogoMath.clamp01(((time + 500f) % 6800f - 3900f) / 2500f)
                } else {
                    0f
                }
                val u = when {
                    reduceMotion -> k / 3f + 0.155f
                    isHome -> ((k / 3f + 0.16f + MoveLookLogoMath.quinticEase(phase)) % 1f)
                    else -> ((k / 3f + 0.16f + time / 5100f) % 1f)
                }
                val x = if (isHome) u * 319f + 37f else u * 510f - 60f
                val y = 127f -
                    43f * sin((u - 0.45f) * 3.7f) +
                    10f * sin(u * 7f) +
                    5f * sin(time / 780f + 2f * k)
                val baseScale = if (isHome) {
                    homeScales[k]
                } else {
                    0.7f + 0.21f * sin((u * PI).toFloat())
                }
                val edgeFade = MoveLookLogoMath.clamp01(min(u, 1f - u) * 8f)
                val s = baseScale * edgeFade
                val rot = (u - 0.5f) * 36f

                if (s > 0.01f) {
                    withTransform({
                        translate(left = x, top = y)
                        rotate(degrees = rot, pivot = Offset.Zero)
                        // Uniform parcel scaling even when field aspect differs slightly
                        val aspectCompensation = if (sy > 0f) sx / sy else 1f
                        scale(scaleX = s, scaleY = s * aspectCompensation, pivot = Offset.Zero)
                    }) {
                        drawParcel(k, parcelPaths)
                    }
                }
            }
        }
    }
}

private fun buildFieldCurves(): List<Path> = List(32) { i ->
    val u = i / 31f
    Path().apply {
        moveTo(-20f, 50f + 127f * u)
        cubicTo(
            105f, 20f + 170f * u,
            206f, 290f - 161f * u,
            410f, 115f - 86f * u,
        )
    }
}

private class CachedParcelPaths {
    val contactShoulders = PathParser().parsePathString("M-13 14Q-13 -5 0 2Q13 -5 13 14").toPath()
    val photoHillLeft = PathParser().parsePathString("M-25 6L-13 -6Q-10 -9 -7 -6L22 21Q20 25 13 25H-14Q-25 25 -25 14").toPath()
    val photoHillRight = PathParser().parsePathString("M-16 25L9 2Q12 -1 15 2L25 11V14Q25 25 14 25").toPath()
    val docBody = PathParser().parsePathString("M-17 -16Q-17 -22 -11 -22H6L18 -10V16Q18 22 12 22H-11Q-17 22 -17 16").toPath()
    val docFold = PathParser().parsePathString("M6 -22V-10H18").toPath()
}

private fun DrawScope.drawParcel(kind: Int, paths: CachedParcelPaths) {
    // Drop shadow card
    drawRoundRect(
        color = Color(0xFF236CDC).copy(alpha = 0.09f),
        topLeft = Offset(-32f, -25f),
        size = Size(64f, 64f),
        cornerRadius = CornerRadius(18f, 18f),
    )
    // White card + #DCEAFA border
    drawRoundRect(
        color = Color.White,
        topLeft = Offset(-32f, -32f),
        size = Size(64f, 64f),
        cornerRadius = CornerRadius(18f, 18f),
    )
    drawRoundRect(
        color = Color(0xFFDCEAFA),
        topLeft = Offset(-32f, -32f),
        size = Size(64f, 64f),
        cornerRadius = CornerRadius(18f, 18f),
        style = Stroke(width = 1f),
    )

    when (kind) {
        0 -> {
            // Contact card
            drawRoundRect(
                color = Color(0xFFDEEDFF),
                topLeft = Offset(-20f, -20f),
                size = Size(40f, 40f),
                cornerRadius = CornerRadius(10f, 10f),
            )
            drawCircle(
                color = Color(0xFF569BFA),
                radius = 7f,
                center = Offset(0f, -6f),
            )
            drawPath(path = paths.contactShoulders, color = Color(0xFF3176EF))
        }
        1 -> {
            // Photo card
            drawRoundRect(
                color = Color(0xFFCCEFFF),
                topLeft = Offset(-25f, -25f),
                size = Size(50f, 50f),
                cornerRadius = CornerRadius(11f, 11f),
            )
            drawCircle(
                color = Color(0xFFFFB960),
                radius = 5.6f,
                center = Offset(10f, -12f),
            )
            drawPath(path = paths.photoHillLeft, color = Color(0xFF4FAEFF))
            drawPath(path = paths.photoHillRight, color = Color(0xFF235EDA))
        }
        else -> {
            // Document card
            drawPath(path = paths.docBody, color = Color(0xFF458CFF))
            drawPath(path = paths.docFold, color = Color(0xFFA9DAFF))
            drawLine(
                color = Color.White,
                start = Offset(-8f, 0f),
                end = Offset(9f, 0f),
                strokeWidth = 3f,
                cap = StrokeCap.Round,
            )
            drawLine(
                color = Color.White,
                start = Offset(-8f, 8f),
                end = Offset(4f, 8f),
                strokeWidth = 3f,
                cap = StrokeCap.Round,
            )
        }
    }
}
