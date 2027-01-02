package com.movelook.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.movelook.core.model.ReportCategoryRow
import com.movelook.core.model.ReportStorageSegment
import com.movelook.core.model.ViFormatters
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics
import com.movelook.ui.theme.v31TextStyle

/**
 * V31 button press scale (.965 in 160ms) with zero Material ripple background tinting.
 */
fun Modifier.v31Clickable(
    enabled: Boolean = true,
    role: Role = Role.Button,
    contentDescriptionText: String? = null,
    onClick: () -> Unit,
): Modifier = composed {
    val interactionSource = remember { MutableInteractionSource() }
    val isPressed by interactionSource.collectIsPressedAsState()
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val scale by animateFloatAsState(
        targetValue = if (isPressed && enabled && !reduceMotion) 0.965f else 1f,
        animationSpec = tween(durationMillis = 160),
        label = "v31PressScale",
    )
    this
        .graphicsLayer {
            scaleX = scale
            scaleY = scale
        }
        .then(
            if (contentDescriptionText != null) {
                Modifier.semantics { contentDescription = contentDescriptionText }
            } else {
                Modifier
            }
        )
        .clickable(
            interactionSource = interactionSource,
            indication = null,
            enabled = enabled,
            role = role,
            onClick = onClick,
        )
}

@Composable
fun TransparentCircleIconButton(
    iconName: String,
    contentDesc: String,
    measureKey: String? = null,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .then(if (measureKey != null) Modifier.v31Measured(measureKey) else Modifier)
            .size(44.dp)
            .v31Clickable(contentDescriptionText = contentDesc, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        MoveLookIcon(name = iconName, size = 22.dp)
    }
}

@Composable
fun HomeTopBar(
    metrics: MoveLookMetrics,
    onHelpClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .v31Measured("top-1")
            .fillMaxWidth()
            .height(metrics.topBarHeight.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier.v31Measured("brand-1"),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            MoveLookMark(
                size = 32.dp,
                modifier = Modifier.v31Measured("mark-1"),
            )
            val brandFont = metrics.baseFont * 1.35f
            Text(
                text = "MoveLook",
                style = v31TextStyle(
                    fontSizeSp = brandFont.sp,
                    weight = FontWeight.Bold,
                    letterSpacingSp = (-0.055f * brandFont).sp,
                ),
            )
        }
        TransparentCircleIconButton(
            iconName = "help",
            contentDesc = "Trợ giúp",
            measureKey = "circle-1",
            onClick = onHelpClick,
        )
    }
}

@Composable
fun NavTopBar(
    title: String,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .v31Measured("top-1")
            .fillMaxWidth()
            .height(metrics.topBarHeight.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TransparentCircleIconButton(
            iconName = "back",
            contentDesc = "Quay lại",
            measureKey = "circle-1",
            onClick = onBackClick,
        )
        Text(
            text = title,
            style = v31TextStyle(
                fontSizeSp = (metrics.baseFont * 0.94f).sp,
                weight = FontWeight.Bold,
                letterSpacingSp = metrics.baseTracking.sp,
                color = MoveLookColors.TextSecondary,
            ),
        )
        TransparentCircleIconButton(
            iconName = "help",
            contentDesc = "Trợ giúp",
            measureKey = "circle-2",
            onClick = onHelpClick,
        )
    }
}

@Composable
fun DeviceLabelTopBar(
    peerName: String,
    metrics: MoveLookMetrics,
    onHelpClick: (() -> Unit)? = null,
    trailingBlueLabel: String? = null,
    onTrailingBlueClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .v31Measured("top-1")
            .fillMaxWidth()
            .height(metrics.topBarHeight.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .background(MoveLookColors.PillDot, CircleShape),
            )
            Text(
                text = peerName,
                style = v31TextStyle(
                    fontSizeSp = (metrics.baseFont * 0.93f).sp,
                    weight = FontWeight.Bold,
                    color = MoveLookColors.PillText,
                ),
            )
        }
        if (trailingBlueLabel != null && onTrailingBlueClick != null) {
            Box(
                modifier = Modifier
                    .v31Measured("blue-1")
                    .height(44.dp)
                    .v31Clickable(onClick = onTrailingBlueClick),
                contentAlignment = Alignment.CenterEnd,
            ) {
                Text(
                    text = trailingBlueLabel,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        weight = FontWeight.Bold,
                        color = MoveLookColors.BlueLink,
                    ),
                )
            }
        } else if (onHelpClick != null) {
            TransparentCircleIconButton(
                iconName = "help",
                contentDesc = "Trợ giúp",
                measureKey = "circle-1",
                onClick = onHelpClick,
            )
        }
    }
}

@Composable
fun ReportTopBar(
    metrics: MoveLookMetrics,
    onDetailsClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .v31Measured("top-1")
            .fillMaxWidth()
            .height(metrics.reportTopBarHeight.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = "Báo cáo",
            style = v31TextStyle(
                fontSizeSp = 16.sp,
                weight = FontWeight.Bold,
                letterSpacingSp = (-0.56f).sp,
                color = MoveLookColors.ReportTopText,
            ),
        )
        Box(
            modifier = Modifier
                .v31Measured("blue-1")
                .widthIn(min = 58.dp)
                .height(44.dp)
                .v31Clickable(onClick = onDetailsClick),
            contentAlignment = Alignment.CenterEnd,
        ) {
            Text(
                text = "Chi tiết",
                style = v31TextStyle(
                    fontSizeSp = 14.sp,
                    weight = FontWeight.Bold,
                    color = MoveLookColors.ReportBlue,
                ),
            )
        }
    }
}

@Composable
fun RoleButton(
    isReceive: Boolean,
    metrics: MoveLookMetrics,
    measureIndex: Int,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val label = if (isReceive) "Nhận" else "Gửi"
    val iconName = if (isReceive) "down" else "up"
    val textColor = if (isReceive) MoveLookColors.ReceiveText else MoveLookColors.GiveText
    val iconTone = if (isReceive) IconTone.MonochromeWhite else IconTone.Default

    Column(
        modifier = modifier
            .v31Measured("hit-$measureIndex")
            .size(width = metrics.roleHitWidth.dp, height = metrics.roleHitHeight.dp)
            .v31Clickable(contentDescriptionText = label, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        MoveLookIcon(
            name = iconName,
            size = metrics.roleIconSize.dp,
            tone = iconTone,
            modifier = Modifier.v31Measured("ml31-$measureIndex"),
        )
        Spacer(modifier = Modifier.height(metrics.roleContentGap.dp))
        Text(
            text = label,
            style = v31TextStyle(
                fontSizeSp = metrics.roleLabelFont.sp,
                weight = FontWeight.Bold,
                letterSpacingSp = metrics.roleLabelTracking.sp,
                color = textColor,
            ),
        )
    }
}

@Composable
fun PrimaryAction(
    label: String,
    metrics: MoveLookMetrics,
    measureKey: String = "cta-1",
    iconName: String? = null,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(metrics.ctaRadius.dp)
    Row(
        modifier = modifier
            .v31Measured(measureKey)
            .fillMaxWidth()
            .height(metrics.ctaHeight.dp)
            .shadow(
                elevation = 4.dp,
                shape = shape,
                ambientColor = Color(0x331853DF),
                spotColor = Color(0x551853DF),
            )
            .clip(shape)
            .background(MoveLookColors.ActionPrimary.copy(alpha = if (enabled) 1f else 0.42f))
            .v31Clickable(enabled = enabled, onClick = onClick),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (iconName != null) {
            MoveLookIcon(name = iconName, size = 22.dp, tone = IconTone.MonochromeWhite)
            Spacer(modifier = Modifier.width(10.dp))
        }
        Text(
            text = label,
            style = v31TextStyle(
                fontSizeSp = metrics.ctaFont.sp,
                weight = FontWeight.Bold,
                color = Color.White,
            ),
        )
    }
}

@Composable
fun SecondaryAction(
    label: String,
    metrics: MoveLookMetrics,
    measureKey: String = "alt-1",
    iconName: String? = null,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(metrics.ctaRadius.dp)
    Row(
        modifier = modifier
            .v31Measured(measureKey)
            .fillMaxWidth()
            .height(metrics.ctaHeight.dp)
            .clip(shape)
            .background(MoveLookColors.ActionSoftBg)
            .v31Clickable(onClick = onClick),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (iconName != null) {
            MoveLookIcon(name = iconName, size = 22.dp)
            Spacer(modifier = Modifier.width(10.dp))
        }
        Text(
            text = label,
            style = v31TextStyle(
                fontSizeSp = metrics.ctaFont.sp,
                weight = FontWeight.Bold,
                color = MoveLookColors.ActionSoftText,
            ),
        )
    }
}

@Composable
fun PlainAction(
    label: String,
    metrics: MoveLookMetrics,
    measureKey: String = "plain-1",
    isDanger: Boolean = false,
    heightDp: Dp = 44.dp,
    fontSizeSp: Float = metrics.ctaFont,
    alignStart: Boolean = false,
    customColor: Color? = null,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val color = customColor ?: if (isDanger) MoveLookColors.DangerText else MoveLookColors.PlainText
    Row(
        modifier = modifier
            .v31Measured(measureKey)
            .fillMaxWidth()
            .height(heightDp)
            .v31Clickable(onClick = onClick),
        horizontalArrangement = if (alignStart) Arrangement.Start else Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            style = v31TextStyle(
                fontSizeSp = fontSizeSp.sp,
                weight = FontWeight.Bold,
                color = color,
            ),
        )
    }
}

@Composable
fun PageFooter(
    metrics: MoveLookMetrics,
    hasScrollDivider: Boolean = false,
    isReportFooter: Boolean = false,
    forceZeroGap: Boolean = false,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val topPad = when {
        isReportFooter -> 0.dp
        hasScrollDivider -> metrics.scrollFootPaddingTop.dp
        else -> metrics.footPaddingTop.dp
    }
    val gap = when {
        forceZeroGap -> 0.dp
        isReportFooter -> metrics.reportFootGap.dp
        else -> metrics.footGap.dp
    }
    Column(
        modifier = modifier
            .v31Measured("foot-1")
            .fillMaxWidth(),
    ) {
        if (isReportFooter) {
            SectionRule(color = MoveLookColors.ReportFootRule)
        } else if (hasScrollDivider) {
            SectionRule(color = MoveLookColors.ScrollFootDivider)
        }
        if (topPad > 0.dp) {
            Spacer(modifier = Modifier.height(topPad))
        }
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(gap),
            content = content,
        )
    }
}

@Composable
fun SectionRule(
    color: Color = MoveLookColors.RowDivider,
    modifier: Modifier = Modifier,
) {
    HorizontalDivider(
        modifier = modifier.fillMaxWidth(),
        thickness = 1.dp,
        color = color,
    )
}

@Composable
fun ProgressLine(
    fraction: Float,
    measureKey: String = "track-1",
    modifier: Modifier = Modifier,
) {
    val clamped = fraction.coerceIn(0f, 1f)
    Box(
        modifier = modifier
            .v31Measured(measureKey)
            .fillMaxWidth()
            .height(5.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(MoveLookColors.TrackBg),
    ) {
        if (clamped > 0f) {
            Box(
                modifier = Modifier
                    .fillMaxHeight()
                    .fillMaxWidth(clamped)
                    .background(MoveLookColors.TrackFill),
            )
        }
    }
}

/**
 * V31 Tri-state selection indicator:
 * - On: 24dp transparent slot with check.svg (22dp)
 * - Indeterminate: 24dp transparent slot with minus.svg (21dp)
 * - Off: 21x21dp rounded-7dp empty frame (#90A7C2, 1.7dp stroke) inside 24dp footprint (1.5dp margin)
 */
@Composable
fun TriStateTick(
    state: ToggleableState,
    measureKey: String? = null,
    checkIconSize: Dp = 22.dp,
) {
    when (state) {
        ToggleableState.On -> {
            Box(
                modifier = Modifier
                    .then(if (measureKey != null) Modifier.v31Measured(measureKey) else Modifier)
                    .size(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                MoveLookIcon(name = "check", size = checkIconSize)
            }
        }
        ToggleableState.Indeterminate -> {
            Box(
                modifier = Modifier
                    .then(if (measureKey != null) Modifier.v31Measured(measureKey) else Modifier)
                    .size(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                MoveLookIcon(name = "minus", size = 21.dp)
            }
        }
        ToggleableState.Off -> {
            Box(
                modifier = Modifier.size(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .then(if (measureKey != null) Modifier.v31Measured(measureKey) else Modifier)
                        .size(21.dp)
                        .border(
                            width = 1.7.dp,
                            color = MoveLookColors.TickEmptyBorder,
                            shape = RoundedCornerShape(7.dp),
                        ),
                )
            }
        }
    }
}

@Composable
fun ChoiceCard(
    title: String,
    subtitle: String,
    selected: Boolean,
    isNavigationCard: Boolean,
    metrics: MoveLookMetrics,
    choiceMeasureKey: String,
    tickMeasureKey: String? = null,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(metrics.choiceRadius.dp)
    val bg = if (selected) MoveLookColors.ChoiceActiveBg else Color.White
    val borderColor = if (selected) MoveLookColors.ChoiceActiveBorder else MoveLookColors.ChoiceBorder

    Row(
        modifier = Modifier
            .padding(vertical = metrics.choiceMarginV.dp)
            .v31Measured(choiceMeasureKey)
            .fillMaxWidth()
            .heightIn(min = metrics.choiceMinHeight.dp)
            .clip(shape)
            .background(bg)
            .border(BorderStroke(1.5.dp, borderColor), shape)
            .v31Clickable(onClick = onClick)
            .padding(
                horizontal = (metrics.choicePadH + 1.5f).dp,
                vertical = (metrics.choicePadV + 0.78f).dp,
            ),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                style = v31TextStyle(
                    fontSizeSp = metrics.ctaFont.sp,
                    weight = FontWeight.Bold,
                ),
            )
            Spacer(modifier = Modifier.height(3.dp))
            com.movelook.ui.theme.CssText(
                text = subtitle,
                style = v31TextStyle(
                    fontSizeSp = (metrics.ctaFont * 0.80f).sp,
                    weight = FontWeight.Normal,
                    lineHeightSp = (metrics.ctaFont * 0.80f * 1.55f).sp,
                    color = MoveLookColors.TextSecondary,
                ),
            )
        }
        Spacer(modifier = Modifier.width(10.dp))
        if (isNavigationCard) {
            MoveLookIcon(name = "next", size = 22.dp)
        } else {
            TriStateTick(
                state = if (selected) ToggleableState.On else ToggleableState.Off,
                measureKey = tickMeasureKey,
            )
        }
    }
}

/**
 * V31 Report 3-column quantitative proof summary (no card background, two thin vertical dividers).
 */
@Composable
fun ReportSummaryStats(
    newSizeText: String,
    newCountText: String,
    existingCountText: String,
    isAppsOnly: Boolean,
    appsInstalledText: String,
    metrics: MoveLookMetrics,
    modifier: Modifier = Modifier,
) {
    if (isAppsOnly) {
        Column(
            modifier = modifier
                .v31Measured("stats29-1")
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            com.movelook.ui.theme.CssText(
                text = appsInstalledText,
                modifier = Modifier.v31Measured("strong-1"),
                style = v31TextStyle(
                    fontSizeSp = metrics.reportStatValueFont.sp,
                    weight = FontWeight.Bold,
                    lineHeightSp = (metrics.reportStatValueFont * 1.25f).sp,
                    letterSpacingSp = (-0.045f * metrics.reportStatValueFont).sp,
                    tabularNums = true,
                ),
            )
            Spacer(modifier = Modifier.height(2.dp))
            com.movelook.ui.theme.CssText(
                text = "Ứng dụng đã cài",
                style = v31TextStyle(
                    fontSizeSp = metrics.reportStatLabelFont.sp,
                    lineHeightSp = (metrics.reportStatLabelFont * 1.55f).sp,
                    color = MoveLookColors.ReportSmallText,
                ),
            )
        }
        return
    }

    val columns = listOf(
        Triple(newSizeText, "Đã lưu mới", 1.25f),
        Triple(newCountText, "Mục mới", 1.0f),
        Triple(existingCountText, "Đã có sẵn", 1.0f),
    )

    Row(
        modifier = modifier
            .v31Measured("stats29-1")
            .fillMaxWidth()
            .height(IntrinsicSize.Min),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        columns.forEachIndexed { idx, (value, label, weight) ->
            if (idx > 0) {
                Box(
                    modifier = Modifier
                        .width(1.dp)
                        .fillMaxHeight()
                        .background(MoveLookColors.ReportColRule),
                )
            }
            Column(
                modifier = Modifier
                    .weight(weight)
                    .padding(horizontal = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                com.movelook.ui.theme.CssText(
                    text = value,
                    modifier = Modifier
                        .v31Measured("strong-${idx + 1}")
                        .fillMaxWidth(),
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    style = v31TextStyle(
                        fontSizeSp = metrics.reportStatValueFont.sp,
                        weight = FontWeight.Bold,
                        lineHeightSp = (metrics.reportStatValueFont * 1.25f).sp,
                        letterSpacingSp = (-0.045f * metrics.reportStatValueFont).sp,
                        tabularNums = true,
                    ),
                )
                Spacer(modifier = Modifier.height(2.dp))
                com.movelook.ui.theme.CssText(
                    text = label,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    style = v31TextStyle(
                        fontSizeSp = metrics.reportStatLabelFont.sp,
                        lineHeightSp = (metrics.reportStatLabelFont * 1.55f).sp,
                        color = MoveLookColors.ReportSmallText,
                    ),
                )
            }
        }
    }
}

/**
 * V31 10dp storage composition bar (2dp gap, rounded outer ends, max 3 groups + Khác) + legend.
 */
@Composable
fun StorageDistributionBar(
    segments: List<ReportStorageSegment>,
    metrics: MoveLookMetrics,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (segments.isEmpty()) return
    val barHeight = if (metrics.isShort560) 8.dp else 10.dp
    val bottomPad = if (metrics.isShort660) 3.dp else 8.dp
    val legendMarginTop = if (metrics.isShort560) 6.dp else 10.dp

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = if (metrics.isShort560) 40.dp else 44.dp)
            .v31Clickable(
                contentDescriptionText = "Xem dung lượng đã lưu theo nhóm",
                onClick = onClick,
            )
            .padding(top = 3.dp, bottom = bottomPad),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Row(
            modifier = Modifier
                .v31Measured("bar30-1")
                .fillMaxWidth()
                .height(barHeight)
                .clip(RoundedCornerShape(8.dp)),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            segments.forEach { seg ->
                val color = if (seg.isOther) {
                    MoveLookColors.ChartOther
                } else {
                    MoveLookColors.ChartPalette30.getOrElse(seg.categoryIndex) { MoveLookColors.ChartOther }
                }
                Box(
                    modifier = Modifier
                        .weight(seg.sizeMb.toFloat().coerceAtLeast(0.01f))
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(2.dp))
                        .background(color),
                )
            }
        }
        Spacer(modifier = Modifier.height(legendMarginTop))
        Row(
            modifier = Modifier
                .v31Measured("legend30-1")
                .fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(
                space = (0.04f * metrics.w).dp,
                alignment = Alignment.CenterHorizontally,
            ),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            segments.forEach { seg ->
                val color = if (seg.isOther) {
                    MoveLookColors.ChartOther
                } else {
                    MoveLookColors.ChartPalette30.getOrElse(seg.categoryIndex) { MoveLookColors.ChartOther }
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(8.dp)
                            .background(color, CircleShape),
                    )
                    Text(
                        text = seg.label,
                        style = v31TextStyle(
                            fontSizeSp = metrics.reportLegendFont.sp,
                            weight = FontWeight.Bold,
                            color = MoveLookColors.ReportLegendText,
                        ),
                    )
                }
            }
        }
    }
}

@Composable
fun ReportDataRow(
    row: ReportCategoryRow,
    measureIndex: Int,
    minHeightDp: Dp,
    showTopBorder: Boolean,
    metrics: MoveLookMetrics,
    onClick: () -> Unit,
) {
    val gap = if (metrics.isNarrow355) 6.dp else 9.dp
    Box(
        modifier = Modifier
            .v31Measured("line29-$measureIndex")
            .fillMaxWidth()
            .heightIn(min = minHeightDp)
            .v31Clickable(onClick = onClick),
        contentAlignment = Alignment.CenterStart,
    ) {
        if (showTopBorder) {
            SectionRule(
                color = MoveLookColors.ReportRowRule,
                modifier = Modifier.align(Alignment.TopCenter),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = if (showTopBorder) 6.dp else 5.dp, bottom = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(gap),
        ) {
            Box(
                modifier = Modifier.width(27.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                MoveLookIcon(name = row.category.iconName, size = 24.dp)
            }
            Text(
                text = row.category.reportTitleVi,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = v31TextStyle(
                    fontSizeSp = metrics.reportRowFont.sp,
                    weight = FontWeight.Bold,
                ),
            )
            Text(
                text = row.detailText,
                maxLines = 1,
                style = v31TextStyle(
                    fontSizeSp = metrics.reportRowSmallFont.sp,
                    letterSpacingSp = (-0.01f * metrics.reportRowSmallFont).sp,
                    color = MoveLookColors.ReportLineSmallText,
                ),
            )
            val countText = if (row.isComplete) {
                ViFormatters.formatCount(row.okCount)
            } else {
                "${ViFormatters.formatCount(row.okCount)} / ${ViFormatters.formatCount(row.totalCount)}"
            }
            Text(
                text = countText,
                modifier = Modifier.widthIn(min = (0.12f * metrics.w).dp),
                textAlign = TextAlign.End,
                maxLines = 1,
                style = v31TextStyle(
                    fontSizeSp = metrics.reportRowFont.sp,
                    weight = FontWeight.Bold,
                    color = if (row.isComplete) MoveLookColors.TextPrimary else MoveLookColors.ReportPartialCount,
                    tabularNums = true,
                ),
            )
            MoveLookIcon(name = "next", size = 15.dp)
        }
    }
}
