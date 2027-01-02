package com.movelook.ui.theme

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextMotion
import androidx.compose.ui.text.style.TextOverflow
import com.movelook.app.R
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

object MoveLookColors {
    val TextPrimary = Color(0xFF112545)
    val TextSecondary = Color(0xFF506684)
    val ActionPrimary = Color(0xFF155FE8)
    val ActionSoftBg = Color(0xFFEDF5FF)
    val ActionSoftText = Color(0xFF1E54AB)
    val PlainText = Color(0xFF365575)
    val DangerText = Color(0xFFAD3838)
    val BlueLink = Color(0xFF195FEE)
    val ReportBlue = Color(0xFF1B5FCF)
    val ReportTopText = Color(0xFF142E51)
    val ReportSubText = Color(0xFF586C87)
    val ReportLegendText = Color(0xFF445D7C)
    val ReportSmallText = Color(0xFF566E88)
    val ReportLineSmallText = Color(0xFF526884)
    val ReportMoreText = Color(0xFF344E6E)
    val ReportMoreCount = Color(0xFF2157B6)
    val ReportPartialCount = Color(0xFF99621A)
    val DotBlue = Color(0xFF2885F5)

    // Home role buttons
    val GiveText = Color(0xFF082E60)
    val ReceiveText = Color(0xFFFFFFFF)
    val GiveGradStart = Color(0xFFA6E3FF)
    val GiveGradEnd = Color(0xFF51B5FC)
    val ReceiveGradStart = Color(0xFF397DFB)
    val ReceiveGradEnd = Color(0xFF104FCE)

    // V31 Transparent two-tone icons
    val IconLight = Color(0xFF278AD8)
    val IconDark = Color(0xFF1957C3)
    val IconAlertLight = Color(0xFFC02F3C)
    val IconAlertDark = Color(0xFFAE263C)
    val IconChevron = Color(0xFF657F9E)
    val IconDisabled = Color(0xFF778DA8)
    val TopCircleText = Color(0xFF184788)

    // Controls & Borders
    val TickEmptyBorder = Color(0xFF90A7C2)
    val ChoiceBorder = Color(0xFFE4EDF7)
    val ChoiceActiveBorder = Color(0xFF529DFB)
    val ChoiceActiveBg = Color(0xFFEFF7FF)
    val TabsBg = Color(0xFFEDF3FB)
    val TabsText = Color(0xFF526682)
    val TabsOnText = Color(0xFF155BD5)
    val TrackBg = Color(0xFFD7E6F6)
    val TrackFill = Color(0xFF2374EE)
    val PercentSymbol = Color(0xFF337EF0)
    val PillText = Color(0xFF31638D)
    val PillDot = Color(0xFF299F86)
    val ReadyPillBg = Color(0xFFE2F0FF)
    val ReadyPillText = Color(0xFF1B57AE)
    val PlanCardBg = Color(0xFFEAF5FF)
    val ReviewCardBg = Color(0xFFF0F6FE)
    val ReviewActionText = Color(0xFF195BC9)
    val ReaderOutline = Color(0xFF4C9BFF)
    val ReaderSweep = Color(0xFF2E94FF)
    val ModalScrim = Color(0x44102447)

    // Dividers
    val RowDivider = Color(0xFFE6EFF7)
    val ScrollFootDivider = Color(0xFFD6E4F2)
    val ReportSectionRule = Color(0xFFCFDEED)
    val ReportRowRule = Color(0xFFE3ECF6)
    val ReportFootRule = Color(0xFFC8DAEB)
    val ReportColRule = Color(0xFFD6E6F7)
    val PanelTopRule = Color(0xFFE1EAF4)

    // V31 Storage composition chart palette (tint30 & pieces30)
    val ChartPalette30 = listOf(
        Color(0xFF438DF7), // 0: Ảnh
        Color(0xFF2356C9), // 1: Video
        Color(0xFF158977), // 2: Danh bạ
        Color(0xFF7C72DA), // 3: Tài liệu
        Color(0xFF2972AF), // 4: Ứng dụng
        Color(0xFF7567BB), // 5: Nhạc
        Color(0xFF138F98), // 6: Ghi âm
        Color(0xFF5178AC), // 7: Ghi chú
        Color(0xFF4489AC), // 8: Hình nền
        Color(0xFF21879A), // 9: Lịch
    )
    val ChartOther = Color(0xFFA7C8E9)

    fun cssLinearGradient(angleDeg: Float, widthPx: Float, heightPx: Float, vararg stops: Pair<Float, Color>): Brush {
        if (widthPx <= 0f || heightPx <= 0f) {
            return Brush.verticalGradient(colorStops = stops)
        }
        // CSS angle: 0deg = bottom->top, 90deg = left->right, 180deg = top->bottom
        val rad = (angleDeg * PI / 180.0)
        val dx = sin(rad).toFloat()
        val dy = -cos(rad).toFloat()
        val cx = widthPx / 2f
        val cy = heightPx / 2f
        val halfLen = (kotlin.math.abs(widthPx * dx) + kotlin.math.abs(heightPx * dy)) / 2f
        val start = Offset(cx - dx * halfLen, cy - dy * halfLen)
        val end = Offset(cx + dx * halfLen, cy + dy * halfLen)
        return Brush.linearGradient(colorStops = stops, start = start, end = end)
    }
}

val ManropeFontFamily = FontFamily(
    Font(resId = R.font.manrope_regular, weight = FontWeight.Normal),
    Font(resId = R.font.manrope_bold, weight = FontWeight.Bold),
)

val CssLineHeightStyle = LineHeightStyle(
    alignment = LineHeightStyle.Alignment.Proportional,
    trim = LineHeightStyle.Trim.None,
)

val CssPlatformTextStyle = PlatformTextStyle(includeFontPadding = false)

fun v31TextStyle(
    fontSizeSp: androidx.compose.ui.unit.TextUnit,
    weight: FontWeight = FontWeight.Normal,
    lineHeightSp: androidx.compose.ui.unit.TextUnit = androidx.compose.ui.unit.TextUnit.Unspecified,
    letterSpacingSp: androidx.compose.ui.unit.TextUnit = androidx.compose.ui.unit.TextUnit.Unspecified,
    color: Color = MoveLookColors.TextPrimary,
    tabularNums: Boolean = false,
): TextStyle {
    val resolvedTracking = if (letterSpacingSp != androidx.compose.ui.unit.TextUnit.Unspecified) {
        letterSpacingSp
    } else {
        androidx.compose.ui.unit.TextUnit(-0.015f * fontSizeSp.value, androidx.compose.ui.unit.TextUnitType.Sp)
    }
    return TextStyle(
        fontFamily = ManropeFontFamily,
        fontWeight = weight,
        fontSize = fontSizeSp,
        lineHeight = lineHeightSp,
        letterSpacing = resolvedTracking,
        color = color,
        fontFeatureSettings = if (tabularNums) "tnum" else null,
        platformStyle = CssPlatformTextStyle,
        lineHeightStyle = CssLineHeightStyle,
        textMotion = TextMotion.Animated,
    )
}

private fun Modifier.cssExactLineBox(
    lineHeight: androidx.compose.ui.unit.TextUnit,
    lineCount: Int,
): Modifier = if (!lineHeight.isSp) {
    this
} else {
    this.layout { measurable, constraints ->
        val placeable = measurable.measure(constraints.copy(minHeight = 0))
        val targetH = (lineCount.coerceAtLeast(1) * lineHeight.toPx()).roundToInt()
        val yOffset = ((targetH - placeable.height) / 2f).roundToInt()
        layout(placeable.width, targetH) {
            placeable.placeRelative(0, yOffset)
        }
    }
}

@Composable
fun CssText(
    text: String,
    modifier: Modifier = Modifier,
    style: TextStyle,
    textAlign: TextAlign? = null,
    maxLines: Int = Int.MAX_VALUE,
    overflow: TextOverflow = TextOverflow.Clip,
) {
    var lineCount by remember(text) { mutableIntStateOf(1) }
    Text(
        text = text,
        modifier = modifier.cssExactLineBox(style.lineHeight, lineCount),
        style = style,
        textAlign = textAlign,
        maxLines = maxLines,
        overflow = overflow,
        onTextLayout = { res ->
            val n = res.lineCount.coerceAtLeast(1)
            if (n != lineCount) lineCount = n
        },
    )
}

@Composable
fun CssText(
    text: AnnotatedString,
    modifier: Modifier = Modifier,
    style: TextStyle,
    textAlign: TextAlign? = null,
    maxLines: Int = Int.MAX_VALUE,
    overflow: TextOverflow = TextOverflow.Clip,
) {
    var lineCount by remember(text) { mutableIntStateOf(1) }
    Text(
        text = text,
        modifier = modifier.cssExactLineBox(style.lineHeight, lineCount),
        style = style,
        textAlign = textAlign,
        maxLines = maxLines,
        overflow = overflow,
        onTextLayout = { res ->
            val n = res.lineCount.coerceAtLeast(1)
            if (n != lineCount) lineCount = n
        },
    )
}

@Immutable
data class MoveLookMotionConfig(
    val reduceMotion: Boolean = false,
)

val LocalMoveLookMotion = staticCompositionLocalOf { MoveLookMotionConfig() }

@Composable
fun MoveLookTheme(
    reduceMotion: Boolean = false,
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(
        LocalMoveLookMotion provides MoveLookMotionConfig(reduceMotion = reduceMotion),
    ) {
        content()
    }
}
