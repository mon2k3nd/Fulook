package com.movelook.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.movelook.core.model.*
import com.movelook.ui.components.*
import com.movelook.ui.theme.CssText
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics
import com.movelook.ui.theme.v31TextStyle
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Shared Work / Progress screen covering:
 * - scan (Receiver indexing: "Đang tìm dữ liệu")
 * - transfer / sending / paused ("Đang nhận", "Đang gửi", "Đã tạm dừng")
 * - verify ("Đang kiểm tra")
 */
@Composable
fun WorkProgressScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onHelpClick: () -> Unit,
    onPauseResumeClick: () -> Unit,
    onCancelClick: () -> Unit,
    onOpenQueueClick: () -> Unit,
) {
    val isScan = state.phase == SessionPhase.Scan
    val isVerify = state.phase == SessionPhase.Verify
    val hasReadyPill = !isScan && state.hasReadyStagedPill

    val title = when {
        state.paused -> "Đã tạm dừng"
        isScan -> "Đang tìm dữ liệu"
        isVerify -> "Đang kiểm tra"
        state.role == DeviceRole.Receiver -> "Đang nhận"
        else -> "Đang gửi"
    }

    val pctValue = if (isScan) state.scanPercent else state.transferPercent
    val showPercentage = !isScan || state.scanKnownTotal
    val subtitle = when {
        isScan -> if (state.paused) "Tiến độ đã được giữ" else state.scanSubtitle
        else -> state.transferEtaText
    }

    val groupLabel = if (isScan) state.scanCurrentCategoryName else state.activeGroupTitle
    val groupRightCount = if (isScan) {
        if (state.scanKnownTotal && state.scanCategoryTotal > 0) {
            "${ViFormatters.formatCount(state.scanCategoryFound)} / ${ViFormatters.formatCount(state.scanCategoryTotal)}"
        } else {
            ViFormatters.formatCount(state.scanCategoryFound)
        }
    } else {
        state.activeGroupProgressText
    }
    val barFraction = if (isScan) {
        if (state.scanKnownTotal && state.scanCategoryTotal > 0) {
            state.scanCategoryFound.toFloat() / state.scanCategoryTotal.toFloat()
        } else {
            0.35f
        }
    } else {
        state.activeGroupFraction
    }
    val bottomSmallText = if (isScan) {
        if (state.scanKnownTotal && state.scanOverallTotal > 0) {
            "${ViFormatters.formatCount(state.scanOverallFound)} / ${ViFormatters.formatCount(state.scanOverallTotal)} mục"
        } else {
            "Đã tìm thấy ${ViFormatters.formatCount(state.scanOverallFound)} mục"
        }
    } else {
        state.bytesProgressText
    }

    val numFont = metrics.workNumberFont(hasReadyPill)
    val fieldTop = metrics.workFieldTop(hasReadyPill)
    val fieldHeight = metrics.workFieldHeight(hasReadyPill)
    val measureBottom = metrics.workMeasureBottom(hasReadyPill)
    val measureGap = metrics.workMeasureGap(hasReadyPill)

    Box(modifier = Modifier.fillMaxSize()) {
        // Stream Bezier field spanning full width W
        TransferField(
            isHome = false,
            paused = state.paused,
            modifier = Modifier
                .offset(y = fieldTop.dp)
                .fillMaxWidth()
                .height(fieldHeight.dp)
                .v31Measured("field-1"),
        )

        // Top bar, title, large percentage, ETA, and footer inside page padding
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(
                    top = metrics.padTopNormal.dp,
                    bottom = metrics.padBottomNormal.dp,
                    start = metrics.padHNormal.dp,
                    end = metrics.padHNormal.dp,
                ),
        ) {
            DeviceLabelTopBar(
                peerName = state.peerDeviceName.ifBlank { state.localDeviceName },
                metrics = metrics,
                onHelpClick = onHelpClick,
            )

            Spacer(modifier = Modifier.height(metrics.workTitleMarginTop(hasReadyPill).dp))
            CssText(
                text = title,
                modifier = Modifier
                    .v31Measured("h1-1")
                    .fillMaxWidth(),
                style = v31TextStyle(
                    fontSizeSp = metrics.workTitleFont.sp,
                    weight = FontWeight.Bold,
                    lineHeightSp = metrics.workTitleLineHeight.sp,
                    letterSpacingSp = metrics.workTitleTracking.sp,
                ),
            )
            Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

            Spacer(modifier = Modifier.height(metrics.workNumberMarginTop(hasReadyPill).dp))
            if (showPercentage) {
                val numberAnnotated = remember(pctValue, hasReadyPill, numFont) {
                    buildAnnotatedString {
                        append(pctValue.toString())
                        if (!hasReadyPill) {
                            withStyle(
                                SpanStyle(
                                    fontSize = (numFont * 0.5f).sp,
                                    color = MoveLookColors.PercentSymbol,
                                    letterSpacing = (-0.05f * numFont * 0.5f).sp,
                                )
                            ) {
                                append("%")
                            }
                        } else {
                            append("%")
                        }
                    }
                }
                CssText(
                    text = numberAnnotated,
                    modifier = Modifier
                        .v31Measured("number-1")
                        .fillMaxWidth(),
                    style = v31TextStyle(
                        fontSizeSp = numFont.sp,
                        weight = FontWeight.Bold,
                        lineHeightSp = (numFont * 1.15f).sp,
                        letterSpacingSp = (-0.06f * numFont).sp,
                        tabularNums = true,
                    ),
                )
            } else {
                CssText(
                    text = ViFormatters.formatCount(state.scanOverallFound),
                    modifier = Modifier
                        .v31Measured("number-1")
                        .fillMaxWidth(),
                    style = v31TextStyle(
                        fontSizeSp = numFont.sp,
                        weight = FontWeight.Bold,
                        lineHeightSp = (numFont * 1.15f).sp,
                        letterSpacingSp = (-0.06f * numFont).sp,
                        tabularNums = true,
                    ),
                )
            }

            CssText(
                text = subtitle,
                style = v31TextStyle(
                    fontSizeSp = metrics.baseFont.sp,
                    lineHeightSp = metrics.bodyLineHeight.sp,
                    letterSpacingSp = metrics.baseTracking.sp,
                    color = MoveLookColors.TextSecondary,
                ),
            )

            Spacer(modifier = Modifier.weight(1f))

            PageFooter(
                metrics = metrics,
                forceZeroGap = hasReadyPill && metrics.isShort587,
            ) {
                if (isVerify) {
                    SecondaryAction(
                        label = "Xem tiến độ",
                        metrics = metrics,
                        onClick = onOpenQueueClick,
                    )
                } else {
                    SecondaryAction(
                        label = if (state.paused) "Tiếp tục" else "Tạm dừng",
                        iconName = if (state.paused) "play" else "pause",
                        metrics = metrics,
                        onClick = onPauseResumeClick,
                    )
                    PlainAction(
                        label = "Hủy",
                        metrics = metrics,
                        isDanger = true,
                        onClick = onCancelClick,
                    )
                }
            }
        }

        // Bottom-anchored .measure block (group title, x/y, 5dp progress line, byte count)
        Box(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(
                    start = metrics.padHNormal.dp,
                    end = metrics.padHNormal.dp,
                    bottom = measureBottom.dp,
                )
                .v31Measured("measure-1")
                .fillMaxWidth(),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(measureGap.dp),
            ) {
                Row(
                    modifier = Modifier
                        .v31Measured("row-1")
                        .fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = groupLabel,
                        style = v31TextStyle(
                            fontSizeSp = (metrics.baseFont * 1.18f).sp,
                            weight = FontWeight.Bold,
                            letterSpacingSp = (-0.025f * metrics.baseFont * 1.18f).sp,
                        ),
                    )
                    Text(
                        text = groupRightCount,
                        textAlign = TextAlign.End,
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            tabularNums = true,
                        ),
                    )
                }
                ProgressLine(
                    fraction = barFraction,
                    measureKey = "track-1",
                )
                CssText(
                    text = bottomSmallText,
                    modifier = Modifier.padding(top = 3.dp),
                    style = v31TextStyle(
                        fontSizeSp = metrics.smallFont.sp,
                        lineHeightSp = (metrics.smallFont * 1.55f).sp,
                        color = MoveLookColors.TextSecondary,
                        tabularNums = true,
                    ),
                )
            }
        }

        // .ready26 staged items pill when active
        if (hasReadyPill && state.readyStagedText.isNotBlank()) {
            val pillPadV = when {
                metrics.isShort587 -> 4.dp
                metrics.isShort667 -> 7.dp
                else -> 10.dp
            }
            val pillPadH = when {
                metrics.isShort587 -> 9.dp
                metrics.isShort667 -> 12.dp
                else -> 14.dp
            }
            Row(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(
                        start = metrics.padHNormal.dp,
                        end = metrics.padHNormal.dp,
                        bottom = metrics.readyPillBottom.dp,
                    )
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(17.dp))
                    .background(MoveLookColors.ReadyPillBg)
                    .v31Clickable(onClick = onOpenQueueClick)
                    .padding(horizontal = pillPadH, vertical = pillPadV),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = state.readyStagedText,
                    style = v31TextStyle(
                        fontSizeSp = (metrics.baseFont * 0.92f).sp,
                        weight = FontWeight.Bold,
                        color = MoveLookColors.ReadyPillText,
                    ),
                )
                MoveLookIcon(name = "next", size = 18.dp)
            }
        }
    }
}

@Composable
fun OrganizeSortScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onPrimaryResolveClick: () -> Unit,
    onOpenDetailsClick: () -> Unit,
    onMinimizeClick: () -> Unit,
) {
    val scrollState = rememberScrollState()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        DeviceLabelTopBar(
            peerName = state.localDeviceName.ifBlank { state.peerDeviceName },
            metrics = metrics,
            trailingBlueLabel = if (state.showSimulationBadgeInTest) "Mô phỏng ×8" else null,
            onTrailingBlueClick = if (state.showSimulationBadgeInTest) ({}) else null,
        )

        Spacer(modifier = Modifier.height(metrics.pageTitleMarginTop.dp))
        CssText(
            text = state.organizeHeadline,
            modifier = Modifier
                .v31Measured("h1-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.pageTitleFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.pageTitleLineHeight.sp,
                letterSpacingSp = metrics.pageTitleTracking.sp,
            ),
        )
        Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

        CssText(
            text = "Có thể ngắt kết nối máy gửi.",
            style = v31TextStyle(
                fontSizeSp = metrics.baseFont.sp,
                lineHeightSp = metrics.bodyLineHeight.sp,
                letterSpacingSp = metrics.baseTracking.sp,
                color = MoveLookColors.TextSecondary,
            ),
        )

        Column(
            modifier = Modifier
                .v31Measured("scroll-1")
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(scrollState)
                .padding(bottom = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (!metrics.isShort667) {
                val linkMarginV = max(8f, min(48f, 0.04f * (metrics.h + 53f)))
                Spacer(modifier = Modifier.height(linkMarginV.dp))
                Box(
                    modifier = Modifier
                        .v31Measured("linking-1")
                        .size(84.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookMark(
                        size = 84.dp,
                        animateWaitingLoop = true,
                        modifier = Modifier.v31Measured("mark-1"),
                    )
                }
                Spacer(modifier = Modifier.height(linkMarginV.dp))
            }

            state.organizeTasks.forEachIndexed { idx, task ->
                Column(
                    modifier = Modifier
                        .padding(bottom = 22.dp)
                        .v31Measured("task27-${idx + 1}")
                        .fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = task.title,
                            style = v31TextStyle(
                                fontSizeSp = 16.sp,
                                weight = FontWeight.Bold,
                            ),
                        )
                        if (task.countText.isNotBlank()) {
                            Text(
                                text = task.countText,
                                style = v31TextStyle(
                                    fontSizeSp = 16.sp,
                                    weight = FontWeight.Bold,
                                    color = Color(0xFF2365C9),
                                    tabularNums = true,
                                ),
                            )
                        }
                    }
                    Spacer(modifier = Modifier.height(10.dp))
                    ProgressLine(
                        fraction = task.progressFraction,
                        measureKey = "track-${idx + 1}",
                    )
                    Spacer(modifier = Modifier.height(6.dp))
                    CssText(
                        text = task.subtitle,
                        style = v31TextStyle(
                            fontSizeSp = 14.sp,
                            lineHeightSp = (14f * 1.55f).sp,
                            color = Color(0xFF526883),
                        ),
                    )
                }
            }
        }

        PageFooter(metrics = metrics, hasScrollDivider = true) {
            if (!state.organizePrimaryActionLabel.isNullOrBlank()) {
                PrimaryAction(
                    label = state.organizePrimaryActionLabel,
                    metrics = metrics,
                    onClick = onPrimaryResolveClick,
                )
            }
            SecondaryAction(
                label = "Xem chi tiết",
                metrics = metrics,
                onClick = onOpenDetailsClick,
            )
            PlainAction(
                label = "Thu gọn",
                metrics = metrics,
                onClick = onMinimizeClick,
            )
        }
    }
}

/**
 * Sender completion screen (R01):
 * Transparent two-tone check.svg (no background, no halo), "Đã gửi xong",
 * "{size} đến {receiver}\nCó thể ngắt kết nối.", primary blue "Xong" button.
 */
@Composable
fun SenderDoneScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onDoneClick: () -> Unit,
) {
    val sentMb = state.report?.sentTotalSizeMb ?: state.selectedTotalSizeMb
    val peer = state.report?.receiverName?.takeIf { it.isNotBlank() } ?: state.peerDeviceName
    val detailText = if (sentMb > 0.0 && peer.isNotBlank()) {
        "${ViFormatters.formatMb(sentMb)} đến $peer\nCó thể ngắt kết nối."
    } else {
        "Có thể ngắt kết nối."
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Spacer(modifier = Modifier.height(10.dp))
            AnimatedCheckGlyph(
                size = metrics.doneCheckSize.dp,
                modifier = Modifier.v31Measured("done-1"),
            )
            Spacer(modifier = Modifier.height((if (metrics.isShort637) 30f + 0.02f * metrics.h else 30f).dp))

            CssText(
                text = "Đã gửi xong",
                modifier = Modifier.v31Measured("h1-1"),
                textAlign = TextAlign.Center,
                style = v31TextStyle(
                    fontSizeSp = metrics.pageTitleFont.sp,
                    weight = FontWeight.Bold,
                    lineHeightSp = metrics.pageTitleLineHeight.sp,
                    letterSpacingSp = metrics.pageTitleTracking.sp,
                ),
            )
            Spacer(modifier = Modifier.height(14.dp))
            CssText(
                text = detailText,
                modifier = Modifier.v31Measured("p-1"),
                textAlign = TextAlign.Center,
                style = v31TextStyle(
                    fontSizeSp = metrics.baseFont.sp,
                    lineHeightSp = metrics.bodyLineHeight.sp,
                    letterSpacingSp = metrics.baseTracking.sp,
                    color = MoveLookColors.TextSecondary,
                ),
            )
        }

        PageFooter(metrics = metrics) {
            PrimaryAction(
                label = "Xong",
                metrics = metrics,
                onClick = onDoneClick,
            )
        }
    }
}

/**
 * Mandatory MoveLook V31 Receiver Report screen (R05 / R04):
 * - Top bar: "Báo cáo" left, "Chi tiết" right (no extra badge or logo).
 * - Centered transparent check.svg (or alert.svg when partial), zero circle/halo.
 * - 3-column summary (Đã lưu mới, Mục mới, Đã có sẵn) with 2 thin vertical lines, no card background.
 * - 10dp proportional storage distribution bar + legend (tint30 / pieces30).
 * - #CFDEED rule + "{n} mục đã kiểm tra" + "Tất cả ({count})" / "Thu gọn".
 * - Dynamic whole-row fitting (resize30) so zero rows are ever half-cut!
 * - Fixed #C8DAEB footer with "Việc cần làm" + count (or "Thông tin thêm") and primary "Xong" CTA.
 */
@Composable
fun ReceiverReportV31Screen(
    report: ReportUiModel,
    expandedAllRows: Boolean,
    metrics: MoveLookMetrics,
    onDetailsClick: () -> Unit,
    onStorageBarClick: () -> Unit,
    onToggleExpandAll: () -> Unit,
    onCategoryRowClick: (DataCategory) -> Unit,
    onFollowUpClick: () -> Unit,
    onContinueProcessingClick: () -> Unit,
    onDoneClick: () -> Unit,
) {
    val density = LocalDensity.current.density
    val scrollState = rememberScrollState()
    var topOverviewHeightDp by remember { mutableFloatStateOf(0f) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopReport.dp,
                bottom = metrics.padBottomReport.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        ReportTopBar(
            metrics = metrics,
            onDetailsClick = onDetailsClick,
        )

        BoxWithConstraints(
            modifier = Modifier
                .v31Measured("scroll-1")
                .weight(1f)
                .fillMaxWidth(),
        ) {
            val availableMainHeightDp = maxHeight.value
            val baseRowMinH = metrics.reportRowMinHeight
            val totalRows = report.categoryRows.size

            // Dynamic whole-row calculation matching resize30() in prototype/app.js
            val remainingForRowsDp = if (topOverviewHeightDp > 0f) {
                (availableMainHeightDp - topOverviewHeightDp - 2f).coerceAtLeast(baseRowMinH)
            } else {
                // First-pass analytical estimate before first onSizeChanged callback
                val markBlock = if (metrics.isShort560) 36f else (10f + metrics.doneCheckSize + 16f)
                val titleBlock = metrics.reportTitleFont * 1.19f + 4f + metrics.reportSubFont * 1.55f
                val statsBlock = metrics.reportStatsMarginTop + 45.7f + metrics.reportStatsMarginBottom
                val barBlock = if (report.storageSegments.isNotEmpty()) 48f else 0f
                val sectionHeaderBlock = (if (metrics.isShort660) 4f else 15f) + 1f + 44f
                (availableMainHeightDp - (markBlock + titleBlock + statsBlock + barBlock + sectionHeaderBlock) - 2f)
                    .coerceAtLeast(baseRowMinH)
            }

            val fittedCount = if (expandedAllRows || totalRows <= 1) {
                totalRows
            } else {
                val fit = floor(remainingForRowsDp / baseRowMinH).toInt().coerceIn(1, totalRows)
                fit
            }

            val adjustedRowMinHeightDp = if (!expandedAllRows && fittedCount in 1 until totalRows) {
                val usedByFitted = fittedCount * baseRowMinH
                val extra = max(0f, remainingForRowsDp - usedByFitted - 6f)
                baseRowMinH + min(12f, extra / fittedCount.toFloat())
            } else {
                baseRowMinH
            }

            val visibleRows = if (expandedAllRows) {
                report.categoryRows
            } else {
                report.categoryRows.take(fittedCount)
            }

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .then(if (expandedAllRows) Modifier.verticalScroll(scrollState) else Modifier),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .onSizeChanged { sz ->
                            topOverviewHeightDp = sz.height / density
                        },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    // 1. Mark (check.svg or alert.svg, completely transparent, zero background/halo)
                    val markTopMargin = if (metrics.isShort560) 0.dp else 10.dp
                    val markBottomMargin = if (metrics.isShort560) 4.dp else 16.dp
                    Spacer(modifier = Modifier.height(markTopMargin))
                    if (report.isComplete) {
                        AnimatedCheckGlyph(
                            size = metrics.doneCheckSize.dp,
                            modifier = Modifier.v31Measured("mark29-1"),
                        )
                    } else {
                        MoveLookIcon(
                            name = "alert",
                            size = metrics.doneCheckSize.dp,
                            modifier = Modifier.v31Measured("mark29-1"),
                        )
                    }
                    Spacer(modifier = Modifier.height(markBottomMargin))

                    // 2. Title & Sender/Duration subtitle
                    CssText(
                        text = report.headline,
                        modifier = Modifier
                            .v31Measured("h1-1")
                            .fillMaxWidth(),
                        textAlign = TextAlign.Center,
                        style = v31TextStyle(
                            fontSizeSp = metrics.reportTitleFont.sp,
                            weight = FontWeight.Bold,
                            lineHeightSp = (metrics.reportTitleFont * 1.19f).sp,
                            letterSpacingSp = (-0.045f * metrics.reportTitleFont).sp,
                        ),
                    )
                    Spacer(modifier = Modifier.height(4.dp))
                    CssText(
                        text = "Từ ${report.senderName} · ${report.durationText}",
                        modifier = Modifier
                            .v31Measured("p-1")
                            .fillMaxWidth(),
                        textAlign = TextAlign.Center,
                        style = v31TextStyle(
                            fontSizeSp = metrics.reportSubFont.sp,
                            lineHeightSp = (metrics.reportSubFont * 1.55f).sp,
                            letterSpacingSp = metrics.baseTracking.sp,
                            color = MoveLookColors.ReportSubText,
                        ),
                    )

                    // 3. Three-column quantitative proof summary
                    Spacer(modifier = Modifier.height(metrics.reportStatsMarginTop.dp))
                    ReportSummaryStats(
                        newSizeText = ViFormatters.formatReportAmountMb(report.newSavedSizeMb),
                        newCountText = ViFormatters.formatCount(report.newSavedCount),
                        existingCountText = ViFormatters.formatCount(report.existingCount),
                        isAppsOnly = report.isAppsOnly,
                        appsInstalledText = "${report.installedAppsCount} / ${report.plannedAppsCount}",
                        metrics = metrics,
                    )
                    Spacer(modifier = Modifier.height(metrics.reportStatsMarginBottom.dp))

                    // 4. 10dp Storage distribution bar + legend
                    if (!report.isAppsOnly && report.storageSegments.isNotEmpty()) {
                        StorageDistributionBar(
                            segments = report.storageSegments,
                            metrics = metrics,
                            onClick = onStorageBarClick,
                        )
                    }

                    // 5. #CFDEED horizontal rule + "{n} mục đã kiểm tra" + "Tất cả ({count})"
                    val itemsTopMargin = if (metrics.isShort660) 4.dp else 10.dp
                    val itemsTopPad = if (metrics.isShort660) 0.dp else 5.dp
                    Spacer(modifier = Modifier.height(itemsTopMargin))
                    SectionRule(color = MoveLookColors.ReportSectionRule)
                    if (itemsTopPad > 0.dp) {
                        Spacer(modifier = Modifier.height(itemsTopPad))
                    }

                    val checkedHeading = if (report.isAppsOnly) {
                        "Ứng dụng"
                    } else if (report.totalCheckedCount != report.totalPlannedCount) {
                        "${ViFormatters.formatCount(report.totalCheckedCount)} / ${ViFormatters.formatCount(report.totalPlannedCount)} mục đã kiểm tra"
                    } else {
                        "${ViFormatters.formatCount(report.totalCheckedCount)} mục đã kiểm tra"
                    }
                    val groupHeaderHeight = if (metrics.isShort560) 40.dp else 44.dp
                    Row(
                        modifier = Modifier
                            .v31Measured("group30-1")
                            .fillMaxWidth()
                            .height(groupHeaderHeight)
                            .background(Color.White),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = checkedHeading,
                            style = v31TextStyle(
                                fontSizeSp = metrics.reportSectionHeadingFont.sp,
                                weight = FontWeight.Bold,
                            ),
                        )
                        if (expandedAllRows || fittedCount < totalRows) {
                            Box(
                                modifier = Modifier
                                    .widthIn(min = 58.dp)
                                    .height(groupHeaderHeight)
                                    .v31Clickable(onClick = onToggleExpandAll),
                                contentAlignment = Alignment.CenterEnd,
                            ) {
                                Text(
                                    text = if (expandedAllRows) "Thu gọn" else "Tất cả ($totalRows)",
                                    style = v31TextStyle(
                                        fontSizeSp = 14.sp,
                                        weight = FontWeight.Bold,
                                        color = MoveLookColors.ReportBlue,
                                    ),
                                )
                            }
                        }
                    }
                }

                // Category rows (only complete, uncut rows when collapsed; full list when expanded)
                visibleRows.forEachIndexed { idx, row ->
                    ReportDataRow(
                        row = row,
                        measureIndex = idx + 1,
                        minHeightDp = adjustedRowMinHeightDp.dp,
                        showTopBorder = idx > 0,
                        metrics = metrics,
                        onClick = { onCategoryRowClick(row.category) },
                    )
                }
            }
        }

        // 6. Fixed #C8DAEB footer with "Việc cần làm" / "Thông tin thêm" + "Xong"
        PageFooter(metrics = metrics, isReportFooter = true) {
            val pendingCount = report.pendingFollowUpCount
            Row(
                modifier = Modifier
                    .v31Measured("more29-1")
                    .fillMaxWidth()
                    .height(metrics.reportMoreMinHeight.dp)
                    .v31Clickable(onClick = onFollowUpClick),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Text(
                    text = if (pendingCount > 0) "Việc cần làm" else "Thông tin thêm",
                    modifier = Modifier.weight(1f),
                    style = v31TextStyle(
                        fontSizeSp = 14.sp,
                        weight = FontWeight.Bold,
                        color = MoveLookColors.ReportMoreText,
                    ),
                )
                if (pendingCount > 0) {
                    Box(
                        modifier = Modifier.widthIn(min = 18.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = pendingCount.toString(),
                            style = v31TextStyle(
                                fontSizeSp = 14.sp,
                                weight = FontWeight.Bold,
                                color = MoveLookColors.ReportMoreCount,
                                tabularNums = true,
                            ),
                        )
                    }
                }
                MoveLookIcon(name = "next", size = 16.dp)
            }

            if (report.hasRecoverableBlock) {
                PrimaryAction(
                    label = "Tiếp tục xử lý",
                    metrics = metrics,
                    onClick = onContinueProcessingClick,
                )
                PlainAction(
                    label = "Đóng báo cáo",
                    metrics = metrics,
                    onClick = onDoneClick,
                )
            } else {
                PrimaryAction(
                    label = "Xong",
                    metrics = metrics,
                    onClick = onDoneClick,
                )
            }
        }
    }
}
