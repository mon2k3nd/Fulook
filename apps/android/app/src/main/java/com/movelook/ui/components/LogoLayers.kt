package com.movelook.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.Dp
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.tan

/**
 * Exact MoveLook V31 two-tile logo & intro/waiting motion engine from assets/brand/geometry.json.
 * - Tile shape: 166x190 quadratic-rounded rect, skewX -8.53 deg.
 * - Negative-space arrow gap produced strictly by boolean PathOperation.Difference mask (never painted white).
 * - Single shared monotonic timeline E(z) = v^3 * (10 - 15v + 6v^2).
 */
object MoveLookLogoMath {
    const val SHAPE_PATH = "M-51 -95H51Q83 -95 83 -63V63Q83 95 51 95H-51Q-83 95 -83 63V-63Q-83 -95 -51 -95Z"
    const val CUT_0_PATH = "M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63H260V-63Z"
    const val CUT_1_PATH = "M-4 -63 Q-14 -63 -20 -54 Q-24 -48 -18 -42 L13.04 -4.68 Q17.225 0 13.04 4.68 L-33 63 L-2 63 Q8 63 16 54 L53.95 6.3 Q59.8 0 53.95 -6.3 L12 -55 Q5 -63 -4 -63Z"
    const val GLINT_PATH = "M-80 -49Q-4 -18 82 -65V-61Q82 -94 50 -94H-50Q-82 -94 -80 -49"
    val SKEW_TAN: Float = tan(-8.53 * PI / 180.0).toFloat()

    fun clamp01(z: Float): Float = max(0f, min(1f, z))

    fun quinticEase(z: Float): Float {
        val v = clamp01(z)
        return v * v * v * (10f - 15f * v + 6f * v * v)
    }

    data class IntroTileSample(
        val x: Float,
        val y: Float,
        val rotationDeg: Float,
        val pivotShiftX: Float,
        val pivotShiftY: Float,
        val maskTranslateX: Float,
        val labelAlpha: Float,
        val labelOffsetY: Float,
    )

    fun sampleIntroTile(tMs: Float, k: Int): IntroTileSample {
        val d = if (k == 1) 1f else -1f
        val a = quinticEase((tMs - 48f * k) / 510f)
        val u = quinticEase((tMs - 705f - 35f * k) / 785f)
        val b = sin(PI * u).toFloat()
        val x = 195f + d * (41f + (1f - a) * 215f + 51f * u + 14f * b)
        val y = 371f + d * (32f - 4f * u + 52f * (1f - a)) + 236f * u - 24f * b
        val rot = d * (1f - a) * 16f
        val maskTx = -d * (1f - a + u) * 180f
        val lblAlpha = quinticEase((tMs - 1210f - 45f * k) / 315f)
        val lblOffsetY = 10f * (1f - lblAlpha)
        return IntroTileSample(
            x = x,
            y = y,
            rotationDeg = rot,
            pivotShiftX = -41f * d,
            pivotShiftY = -32f * d,
            maskTranslateX = maskTx,
            labelAlpha = lblAlpha,
            labelOffsetY = lblOffsetY,
        )
    }

    fun sampleChromeReveal(tMs: Float, index: Int): Pair<Float, Float> {
        // j = 0 (top bar), 1 (h1), 2 (field)
        val f = quinticEase((tMs - 870f - 70f * index) / 520f)
        return f to (14f * (1f - f))
    }

    fun sampleWaitFactor(tMs: Float): Float {
        val s = sin((tMs * PI) / 1650.0)
        return s.pow(4.0).toFloat()
    }
}

private class CachedLogoGeometry {
    private val rawShape: Path = PathParser().parsePathString(MoveLookLogoMath.SHAPE_PATH).toPath()
    private val rawGlint: Path = PathParser().parsePathString(MoveLookLogoMath.GLINT_PATH).toPath()
    val rawCut0: Path = PathParser().parsePathString(MoveLookLogoMath.CUT_0_PATH).toPath()
    val rawCut1: Path = PathParser().parsePathString(MoveLookLogoMath.CUT_1_PATH).toPath()

    // Pre-transformed tile paths in <g data-tile="k"> local space: translate(cx, cy) * skewX(-8.53)
    val tileShape0: Path = buildSkewedTranslated(rawShape, -41f, -32f)
    val tileShape1: Path = buildSkewedTranslated(rawShape, 41f, 32f)
    val tileGlint0: Path = buildSkewedTranslated(rawGlint, -41f, -32f)
    val tileGlint1: Path = buildSkewedTranslated(rawGlint, 41f, 32f)

    val brush0: Brush = buildTileBrush(
        cx = -41f,
        cy = -32f,
        start = MoveLookColors.GiveGradStart,
        end = MoveLookColors.GiveGradEnd,
    )
    val brush1: Brush = buildTileBrush(
        cx = 41f,
        cy = 32f,
        start = MoveLookColors.ReceiveGradStart,
        end = MoveLookColors.ReceiveGradEnd,
    )

    private fun buildSkewedTranslated(src: Path, cx: Float, cy: Float): Path {
        val copy = Path().apply { addPath(src) }
        val m = Matrix()
        // Matrix applies in row-vector convention in Compose: first skewX, then translate
        m.values[Matrix.SkewX] = MoveLookLogoMath.SKEW_TAN
        copy.transform(m)
        copy.translate(Offset(cx, cy))
        return copy
    }

    private fun buildTileBrush(cx: Float, cy: Float, start: Color, end: Color): Brush {
        // SVG objectBoundingBox x1=0,y1=0 -> (-83,-95), x2=0.6,y2=1.0 -> (16.6,95)
        val x0 = -83f + (-95f) * MoveLookLogoMath.SKEW_TAN + cx
        val y0 = -95f + cy
        val x1 = 16.6f + 95f * MoveLookLogoMath.SKEW_TAN + cx
        val y1 = 95f + cy
        return Brush.linearGradient(
            colors = listOf(start, end),
            start = Offset(x0, y0),
            end = Offset(x1, y1),
        )
    }

    fun maskedTilePath(k: Int, maskTranslateX: Float): Path {
        val base = if (k == 1) tileShape1 else tileShape0
        val cutSrc = if (k == 1) rawCut1 else rawCut0
        val shiftedCut = Path().apply {
            addPath(cutSrc, Offset(maskTranslateX, 0f))
        }
        return Path().apply {
            op(base, shiftedCut, PathOperation.Difference)
        }
    }

    fun maskedGlintPath(k: Int, maskTranslateX: Float): Path {
        val base = if (k == 1) tileGlint1 else tileGlint0
        val cutSrc = if (k == 1) rawCut1 else rawCut0
        val shiftedCut = Path().apply {
            addPath(cutSrc, Offset(maskTranslateX, 0f))
        }
        return Path().apply {
            op(base, shiftedCut, PathOperation.Difference)
        }
    }
}

/**
 * Small static or waiting-loop MoveLook two-tile mark (viewBox="-145 -145 290 290").
 * When [animateWaitingLoop] is true (and Reduce Motion is off, and not paused),
 * loops smoothly on the 1650ms sin^4(pi*t/1650) curve.
 */
@Composable
fun MoveLookMark(
    size: Dp,
    modifier: Modifier = Modifier,
    animateWaitingLoop: Boolean = false,
    paused: Boolean = false,
) {
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val geom = remember { CachedLogoGeometry() }
    var elapsedMs by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(animateWaitingLoop, paused, reduceMotion) {
        if (!animateWaitingLoop || paused || reduceMotion) {
            elapsedMs = 0f
            return@LaunchedEffect
        }
        var startNanos = -1L
        while (true) {
            withFrameNanos { frameNanos ->
                if (startNanos < 0L) startNanos = frameNanos
                elapsedMs = ((frameNanos - startNanos) / 1_000_000L).toFloat()
            }
        }
    }

    val waitA = if (animateWaitingLoop && !paused && !reduceMotion) {
        MoveLookLogoMath.sampleWaitFactor(elapsedMs)
    } else {
        0f
    }

    Canvas(modifier = modifier.size(size)) {
        val scaleFactor = min(this.size.width, this.size.height) / 290f
        // Draw k = 1 (Nhận dark tile behind) then k = 0 (Gửi light tile on top)
        for (k in intArrayOf(1, 0)) {
            val d = if (k == 1) 1f else -1f
            val tileTx = d * waitA * 44f
            val tileTy = d * waitA * 15f
            val maskTx = -d * waitA * 160f
            val masked = geom.maskedTilePath(k, maskTx)
            val brush = if (k == 1) geom.brush1 else geom.brush0

            withTransform({
                scale(scaleFactor, scaleFactor, pivot = Offset.Zero)
                translate(left = 145f + tileTx, top = 145f + tileTy)
            }) {
                drawPath(path = masked, brush = brush)
            }
        }
    }
}

/**
 * Full-page 390x810 coordinate board rendering the two animated/settled Home role tiles
 * (with top white glint at 0.09 alpha and true negative-space mask cutouts).
 */
@Composable
fun HomeLogoBoard(
    introTimeMs: Float,
    modifier: Modifier = Modifier,
) {
    val geom = remember { CachedLogoGeometry() }
    Canvas(modifier = modifier.fillMaxSize()) {
        drawHomeBoardTiles(geom = geom, introTimeMs = introTimeMs)
    }
}

private fun DrawScope.drawHomeBoardTiles(
    geom: CachedLogoGeometry,
    introTimeMs: Float,
) {
    val sx = size.width / 390f
    val sy = size.height / 810f

    // Draw k = 1 (Nhận dark tile behind) then k = 0 (Gửi light tile on top)
    for (k in intArrayOf(1, 0)) {
        val sample = MoveLookLogoMath.sampleIntroTile(introTimeMs, k)
        val maskedTile = geom.maskedTilePath(k, sample.maskTranslateX)
        val maskedGlint = geom.maskedGlintPath(k, sample.maskTranslateX)
        val brush = if (k == 1) geom.brush1 else geom.brush0

        // SVG: viewBox="0 0 390 810" preserveAspectRatio="none"
        // transform="translate(x, y) rotate(rot) translate(-41*d, -32*d)"
        withTransform({
            scale(scaleX = sx, scaleY = sy, pivot = Offset.Zero)
            translate(left = sample.x, top = sample.y)
            rotate(degrees = sample.rotationDeg, pivot = Offset.Zero)
            translate(left = sample.pivotShiftX, top = sample.pivotShiftY)
        }) {
            drawPath(path = maskedTile, brush = brush)
            drawPath(path = maskedGlint, color = Color.White.copy(alpha = 0.09f))
        }
    }
}
