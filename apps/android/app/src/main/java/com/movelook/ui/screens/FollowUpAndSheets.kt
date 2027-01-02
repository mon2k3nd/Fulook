package com.movelook.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.movelook.core.model.*
import com.movelook.ui.components.*
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics
import com.movelook.ui.theme.v31TextStyle
import java.text.Normalizer

/**
 * Native V31 Modal / Sheet container matching .modal & .panel in prototype/ui.css:
 * - Translucent #10244744 backdrop, 30dp rounded white card, 22dp padding, sticky header + close "x".
 * - Covers FollowUpSheet, ReceiptDetails, StorageBreakdown, CategoryFiles, ManualGuides,
 *   Help, Settings, Privacy, History, CancelConfirm.
 */
@Composable
fun MoveLookModalOverlay(
    overlay: SheetOverlay,
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onDismiss: () -> Unit,
    onOpenSheet: (SheetOverlay) -> Unit,
    onToggleFollowUpNote: (Int) -> Unit,
    onRetryFailedItems: () -> Unit,
    onOpenReceivedUri: (String, String?) -> Unit,
    onConfirmCancelSession: () -> Unit,
    onOpenSystemSettings: () -> Unit,
    onPickAdditionalFiles: () -> Unit = {},
    onReopenPreviousReport: (HistorySummaryEntry?) -> Unit,
    onClearHistory: () -> Unit,
    onCleanStaging: () -> Unit,
) {
    val limitations = remember(state.senderPlatform, state.receiverPlatform) {
        LimitationsCatalog.buildForPair(state.senderPlatform, state.receiverPlatform)
    }

    val title = when (overlay) {
        SheetOverlay.Help -> "Trợ giúp"
        SheetOverlay.Settings -> "Cài đặt"
        SheetOverlay.Privacy -> "Dữ liệu của bạn"
        SheetOverlay.History -> "Phiên gần đây"
        SheetOverlay.Diagnostics -> "Chẩn đoán kết nối"
        SheetOverlay.ManualLibrary -> "Hướng dẫn chuyển thủ công"
        is SheetOverlay.ManualDetail -> limitations.getOrNull(overlay.index)?.title ?: "Hướng dẫn"
        is SheetOverlay.LimitationWhy -> limitations.getOrNull(overlay.index)?.title ?: "Mục cần lưu ý"
        SheetOverlay.UnavailableItems -> "Mục cần lưu ý"
        SheetOverlay.LiveQueue -> "Tiến độ lưu"
        SheetOverlay.ReportReceipts -> "Chi tiết đã nhận"
        SheetOverlay.ReportStorageSizes -> "Dung lượng đã lưu"
        is SheetOverlay.ReportCategory -> DataCategory.fromIndex(overlay.categoryIndex).titleVi
        is SheetOverlay.ReportFolderSearch -> {
            val f = state.report?.folderReceipts?.getOrNull(overlay.folderIndex)
            f?.category?.titleVi ?: "Chi tiết tệp"
        }
        SheetOverlay.FollowUps -> {
            val pending = state.report?.pendingFollowUpCount ?: 0
            if (pending > 0) "Việc cần làm" else "Thông tin thêm"
        }
        is SheetOverlay.FollowUpRead -> {
            state.report?.followUpTasks?.getOrNull(overlay.taskIndex)?.title ?: "Việc cần làm"
        }
        SheetOverlay.CancelSession -> "Hủy phiên này?"
        SheetOverlay.ClearHistory -> "Xóa lịch sử trên máy này?"
        SheetOverlay.CleanStaging -> "Dọn tệp tạm?"
        is SheetOverlay.PickSourceOptions -> "Nguồn dữ liệu"
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MoveLookColors.ModalScrim)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onDismiss,
            )
            .padding(12.dp),
        contentAlignment = Alignment.BottomCenter,
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 460.dp)
                .fillMaxWidth()
                .shadow(24.dp, RoundedCornerShape(30.dp), ambientColor = Color(0x29113362))
                .clip(RoundedCornerShape(30.dp))
                .background(Color.White)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = {},
                )
                .padding(22.dp),
        ) {
            // Sticky panel top header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = title,
                    modifier = Modifier.weight(1f),
                    style = v31TextStyle(
                        fontSizeSp = 21.sp,
                        weight = FontWeight.Bold,
                        letterSpacingSp = (-0.84f).sp,
                    ),
                )
                TransparentCircleIconButton(
                    iconName = "x",
                    contentDesc = "Đóng",
                    onClick = onDismiss,
                )
            }
            SectionRule(color = MoveLookColors.PanelTopRule)
            Spacer(modifier = Modifier.height(6.dp))

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = (metrics.h * 0.62f).dp)
                    .verticalScroll(rememberScrollState()),
            ) {
                when (overlay) {
                    SheetOverlay.Help -> {
                        PanelSubtitle("Chọn vấn đề bạn đang gặp.", metrics)
                        if (state.role == DeviceRole.Sender && state.phase in setOf(SessionPhase.Pair, SessionPhase.Cable)) {
                            PanelNavRow("Thêm tệp hoặc tài liệu để gửi", "Chọn thêm PDF, ZIP, tệp từ bộ nhớ máy", metrics) {
                                onDismiss()
                                onPickAdditionalFiles()
                            }
                        }
                        PanelNavRow("Hướng dẫn chuyển thủ công", "14 giới hạn hệ điều hành", metrics) {
                            onOpenSheet(SheetOverlay.ManualLibrary)
                        }
                        PanelNavRow("Chẩn đoán kết nối", "Kiểm tra mạng cục bộ và quyền", metrics) {
                            onOpenSheet(SheetOverlay.Diagnostics)
                        }
                        PanelNavRow("Cài đặt và quyền riêng tư", "Lịch sử, tệp tạm và quyền", metrics) {
                            onOpenSheet(SheetOverlay.Settings)
                        }
                    }

                    SheetOverlay.Settings -> {
                        PanelSubtitle("Quyền và thông báo do hệ điều hành quản lý.", metrics)
                        PanelNavRow("Quyền của MoveLook", "Mở Cài đặt hệ thống", metrics, onClick = onOpenSystemSettings)
                        PanelNavRow("Quyền riêng tư & tệp tạm", "Quản lý dữ liệu tạm trên máy", metrics) {
                            onOpenSheet(SheetOverlay.Privacy)
                        }
                        PanelNavRow("Phiên gần đây", "${state.historyEntries.size} báo cáo đã lưu", metrics) {
                            onOpenSheet(SheetOverlay.History)
                        }
                    }

                    SheetOverlay.Privacy -> {
                        PanelSubtitle(
                            "Bản gốc được giữ nguyên. Mã ghép chỉ dùng cho một phiên. Bạn có thể thu hồi quyền trong Cài đặt.",
                            metrics,
                        )
                        PanelNavRow("Quản lý quyền hệ thống", null, metrics, onClick = onOpenSystemSettings)
                        val cleanText = ViFormatters.formatBytes(state.cleanableStagingBytes)
                        PanelNavRow("Dữ liệu tạm có thể dọn", cleanText, metrics) {
                            if (state.cleanableStagingBytes > 0L) {
                                onOpenSheet(SheetOverlay.CleanStaging)
                            }
                        }
                        Spacer(modifier = Modifier.height(10.dp))
                        SecondaryAction("Quay lại", metrics, onClick = { onOpenSheet(SheetOverlay.Settings) })
                    }

                    SheetOverlay.CleanStaging -> {
                        PanelSubtitle(
                            "Chỉ dọn phần dư (${ViFormatters.formatBytes(state.cleanableStagingBytes)}) của các phiên đã đóng. Các phiên đang chuyển được giữ nguyên.",
                            metrics,
                        )
                        Spacer(modifier = Modifier.height(12.dp))
                        PrimaryAction("Dọn tệp tạm", metrics, onClick = onCleanStaging)
                        Spacer(modifier = Modifier.height(6.dp))
                        PlainAction("Quay lại", metrics, onClick = { onOpenSheet(SheetOverlay.Privacy) })
                    }

                    SheetOverlay.History -> {
                        if (state.historyEntries.isEmpty()) {
                            PanelSubtitle("Chưa có lịch sử. Báo cáo mới sẽ xuất hiện tại đây.", metrics)
                        } else {
                            state.historyEntries.forEach { h ->
                                PanelNavRow(
                                    title = "${h.headline} · ${h.peerName}",
                                    subtitle = "${h.dateLabel} · ${h.sizeText}",
                                    metrics = metrics,
                                    onClick = { onReopenPreviousReport(h) },
                                )
                            }
                            Spacer(modifier = Modifier.height(10.dp))
                            PlainAction(
                                label = "Xóa lịch sử trên máy này",
                                metrics = metrics,
                                isDanger = true,
                                onClick = { onOpenSheet(SheetOverlay.ClearHistory) },
                            )
                        }
                    }

                    SheetOverlay.ClearHistory -> {
                        PanelSubtitle("Chỉ xóa báo cáo tóm tắt. Tệp đã nhận trong thư viện và tệp tin vẫn còn.", metrics)
                        Spacer(modifier = Modifier.height(12.dp))
                        PrimaryAction("Xóa lịch sử", metrics, onClick = onClearHistory)
                        Spacer(modifier = Modifier.height(6.dp))
                        PlainAction("Giữ lại", metrics, onClick = { onOpenSheet(SheetOverlay.History) })
                    }

                    SheetOverlay.Diagnostics -> {
                        PanelSubtitle(
                            "Kết nối hai điện thoại vào cùng mạng Wi-Fi nội bộ (không dùng mạng khách có cách ly thiết bị). Mỗi mã QR có hiệu lực một lần trong 120 giây qua kênh TLS 1.3 đã ghim chứng chỉ.",
                            metrics,
                        )
                        Spacer(modifier = Modifier.height(10.dp))
                        SecondaryAction("Quay lại", metrics, onClick = { onOpenSheet(SheetOverlay.Help) })
                    }

                    SheetOverlay.ManualLibrary -> {
                        PanelSubtitle("Tra cứu theo nhu cầu. Các mục này không được tính là lỗi của phiên.", metrics)
                        limitations.forEach { lim ->
                            PanelNavRow(lim.title, lim.shortWhy, metrics) {
                                onOpenSheet(SheetOverlay.ManualDetail(lim.index))
                            }
                        }
                    }

                    is SheetOverlay.ManualDetail -> {
                        val lim = limitations.getOrNull(overlay.index)
                        if (lim != null) {
                            PanelSubtitle(lim.detailedReason, metrics)
                            lim.manualSteps.forEachIndexed { i, step ->
                                NumberedStepLine(index = i + 1, text = step, metrics = metrics)
                            }
                            Spacer(modifier = Modifier.height(12.dp))
                            SecondaryAction("Xem hướng dẫn khác", metrics) {
                                onOpenSheet(SheetOverlay.ManualLibrary)
                            }
                        }
                    }

                    is SheetOverlay.LimitationWhy -> {
                        val lim = limitations.getOrNull(overlay.index)
                        if (lim != null) {
                            Column(
                                modifier = Modifier
                                    .padding(vertical = 8.dp)
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(17.dp))
                                    .background(MoveLookColors.ReviewCardBg)
                                    .padding(horizontal = 16.dp, vertical = 12.dp),
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    MoveLookIcon(name = "alert", size = 18.dp)
                                    Text(
                                        text = lim.shortWhy,
                                        style = v31TextStyle(
                                            fontSizeSp = metrics.baseFont.sp,
                                            weight = FontWeight.Bold,
                                        ),
                                    )
                                }
                                Spacer(modifier = Modifier.height(6.dp))
                                Text(
                                    text = lim.detailedReason,
                                    style = v31TextStyle(
                                        fontSizeSp = metrics.smallFont.sp,
                                        lineHeightSp = (metrics.smallFont * 1.55f).sp,
                                        color = MoveLookColors.TextSecondary,
                                    ),
                                )
                            }
                            PanelSubtitle(lim.actionGuidance, metrics)
                            Spacer(modifier = Modifier.height(10.dp))
                            PrimaryAction("Đã hiểu", metrics, onClick = onDismiss)
                        }
                    }

                    SheetOverlay.UnavailableItems -> {
                        PanelSubtitle(
                            "${state.senderPlatform.displayName} → ${state.receiverPlatform.displayName} · Chỉ tính dữ liệu đã xác minh.",
                            metrics,
                        )
                        val sections = listOf(
                            "Cần thiết lập trên máy nhận" to listOf(0, 1, 2, 8, 9, 10),
                            "Cần công cụ hoặc quyền riêng" to listOf(3, 4, 5, 6, 7, 11),
                            "Không có bản tương thích" to listOf(12, 13),
                        )
                        sections.forEach { (heading, indices) ->
                            Spacer(modifier = Modifier.height(12.dp))
                            Text(
                                text = heading,
                                style = v31TextStyle(
                                    fontSizeSp = metrics.baseFont.sp,
                                    weight = FontWeight.Bold,
                                    color = Color(0xFF25558C),
                                ),
                            )
                            indices.mapNotNull { limitations.getOrNull(it) }.forEach { lim ->
                                LockedLimitationRow(
                                    limitation = lim,
                                    metrics = metrics,
                                    iconBoxSize = 38.dp,
                                    rowMeasureKey = "modal-lim-${lim.index}",
                                    kindMeasureKey = "modal-kind-${lim.index}",
                                    onExplainClick = { onOpenSheet(SheetOverlay.LimitationWhy(lim.index)) },
                                )
                            }
                        }
                        Spacer(modifier = Modifier.height(8.dp))
                        PlainAction("Đóng", metrics, onClick = onDismiss)
                    }

                    SheetOverlay.LiveQueue -> {
                        PanelSubtitle(state.readyStagedText.ifBlank { "Đang xử lý hàng đợi" }, metrics)
                        state.categories.filter { it.selectedCount > 0 }.forEach { grp ->
                            PanelValueRow(
                                title = grp.category.titleVi,
                                subtitle = grp.category.destinationLabel(state.receiverPlatform),
                                rightValue = ViFormatters.formatCount(grp.selectedCount),
                                metrics = metrics,
                            )
                        }
                        Spacer(modifier = Modifier.height(10.dp))
                        SecondaryAction("Đóng", metrics, onClick = onDismiss)
                    }

                    SheetOverlay.ReportReceipts -> {
                        val rep = state.report
                        if (rep != null) {
                            rep.folderReceipts.forEachIndexed { idx, f ->
                                val label = if (f.category.titleVi == f.sourcePath) {
                                    f.category.titleVi
                                } else {
                                    "${f.category.titleVi} · ${f.sourcePath}"
                                }
                                val sub = buildString {
                                    if (f.errorReason != null) {
                                        append(f.errorReason)
                                    } else if (f.sourcePath == f.targetPath) {
                                        append("Đúng vị trí")
                                    } else {
                                        append("→ ${f.targetPath}")
                                    }
                                    if (f.duplicateCount > 0) append(" · ${f.duplicateCount} bản trùng")
                                }
                                PanelNavRow(
                                    title = label,
                                    subtitle = sub,
                                    metrics = metrics,
                                    rightValue = "${ViFormatters.formatCount(f.verifiedCount)} / ${ViFormatters.formatCount(f.totalCount)}",
                                ) {
                                    onOpenSheet(SheetOverlay.ReportFolderSearch(idx, fromCategory = false))
                                }
                            }
                            rep.appReceipts.forEach { app ->
                                PanelValueRow(
                                    title = app.name,
                                    subtitle = app.statusText,
                                    rightValue = if (app.verifiedInstalled) "Đã cài" else "",
                                    metrics = metrics,
                                )
                            }
                        }
                    }

                    SheetOverlay.ReportStorageSizes -> {
                        val rep = state.report
                        if (rep != null) {
                            PanelSubtitle(
                                "${ViFormatters.formatReportAmountMb(rep.newSavedSizeMb)} mới · Không tính mục đã có và ứng dụng tải từ cửa hàng.",
                                metrics,
                            )
                            rep.categoryRows
                                .filter { it.category != DataCategory.Apps && it.savedNewSizeMb > 0.0 }
                                .sortedByDescending { it.savedNewSizeMb }
                                .forEach { row ->
                                    PanelNavRow(
                                        title = row.category.titleVi,
                                        subtitle = "${ViFormatters.formatCount(row.savedNewCount)} mục mới",
                                        rightValue = ViFormatters.formatReportAmountMb(row.savedNewSizeMb),
                                        metrics = metrics,
                                    ) {
                                        onOpenSheet(SheetOverlay.ReportCategory(row.category.index))
                                    }
                                }
                            Spacer(modifier = Modifier.height(10.dp))
                            SecondaryAction("Về báo cáo", metrics, onClick = onDismiss)
                        }
                    }

                    is SheetOverlay.ReportCategory -> {
                        val rep = state.report
                        val cat = DataCategory.fromIndex(overlay.categoryIndex)
                        if (rep != null) {
                            if (cat == DataCategory.Apps) {
                                rep.appReceipts.forEach { app ->
                                    PanelValueRow(
                                        title = app.name,
                                        subtitle = app.statusText,
                                        rightValue = if (app.verifiedInstalled) "Đã kiểm tra" else "Chờ cài",
                                        metrics = metrics,
                                    )
                                }
                                PanelSubtitle("Trạng thái cài đặt không bao gồm dữ liệu riêng và phiên đăng nhập.", metrics)
                            } else {
                                val row = rep.categoryRows.firstOrNull { it.category == cat }
                                if (row != null) {
                                    val missingPart = if (row.okCount < row.totalCount) {
                                        " · ${ViFormatters.formatCount(row.totalCount - row.okCount)} chưa lưu"
                                    } else ""
                                    PanelSubtitle(
                                        "${ViFormatters.formatCount(row.savedNewCount)} mới · ${ViFormatters.formatCount(row.existingCount)} đã có$missingPart",
                                        metrics,
                                    )
                                }
                                rep.folderReceipts.forEachIndexed { idx, f ->
                                    if (f.category == cat) {
                                        val sub = f.errorReason
                                            ?: if (f.sourcePath == f.targetPath) "Giữ vị trí gốc" else "Từ ${f.sourcePath}"
                                        PanelNavRow(
                                            title = f.targetPath,
                                            subtitle = sub,
                                            rightValue = "${ViFormatters.formatCount(f.verifiedCount)} / ${ViFormatters.formatCount(f.totalCount)}",
                                            metrics = metrics,
                                        ) {
                                            onOpenSheet(SheetOverlay.ReportFolderSearch(idx, fromCategory = true))
                                        }
                                    }
                                }
                            }
                            Spacer(modifier = Modifier.height(10.dp))
                            PrimaryAction("Đóng", metrics, onClick = onDismiss)
                        }
                    }

                    is SheetOverlay.ReportFolderSearch -> {
                        val rep = state.report
                        val folder = rep?.folderReceipts?.getOrNull(overlay.folderIndex)
                        if (folder != null) {
                            var query by remember { mutableStateOf("") }
                            PanelSubtitle(folder.targetPath, metrics)
                            Box(
                                modifier = Modifier
                                    .padding(vertical = 8.dp)
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(Color(0xFFEDF4FC))
                                    .padding(14.dp),
                            ) {
                                if (query.isEmpty()) {
                                    Text(
                                        text = "Tìm theo tên",
                                        style = v31TextStyle(
                                            fontSizeSp = 15.sp,
                                            color = MoveLookColors.TextSecondary,
                                        ),
                                    )
                                }
                                BasicTextField(
                                    value = query,
                                    onValueChange = { query = it },
                                    modifier = Modifier.fillMaxWidth(),
                                    textStyle = v31TextStyle(fontSizeSp = 15.sp),
                                    singleLine = true,
                                )
                            }
                            val normQ = normalizeVi(query)
                            val matchedIndices = folder.verifiedItemNames.indices.filter { i ->
                                normalizeVi(folder.verifiedItemNames[i]).contains(normQ)
                            }
                            if (matchedIndices.isEmpty()) {
                                PanelSubtitle("Không tìm thấy mục phù hợp.", metrics)
                            } else {
                                matchedIndices.forEach { i ->
                                    val name = folder.verifiedItemNames[i]
                                    val targetUri = folder.targetUris.getOrNull(i)
                                    PanelNavRow(
                                        title = name,
                                        subtitle = if (targetUri != null) "Đã kiểm tra · Chạm để mở" else "Đã kiểm tra",
                                        metrics = metrics,
                                    ) {
                                        if (targetUri != null) {
                                            onOpenReceivedUri(targetUri, null)
                                        }
                                    }
                                }
                            }
                            Spacer(modifier = Modifier.height(10.dp))
                            SecondaryAction("Quay lại", metrics) {
                                if (overlay.fromCategory) {
                                    onOpenSheet(SheetOverlay.ReportCategory(folder.category.index))
                                } else {
                                    onOpenSheet(SheetOverlay.ReportReceipts)
                                }
                            }
                        }
                    }

                    SheetOverlay.FollowUps -> {
                        val rep = state.report
                        if (rep != null) {
                            val pending = rep.followUpTasks.filter { it.kind != FollowUpKind.Info && !it.userMarkedDone }
                            val rest = rep.followUpTasks.filter { it !in pending }

                            pending.forEach { task ->
                                val idx = rep.followUpTasks.indexOf(task)
                                PanelNavRow(task.title, task.why, metrics) {
                                    onOpenSheet(SheetOverlay.FollowUpRead(idx))
                                }
                            }
                            if (rest.isNotEmpty()) {
                                if (pending.isNotEmpty()) {
                                    Spacer(modifier = Modifier.height(12.dp))
                                    Text(
                                        text = "Thông tin thêm",
                                        style = v31TextStyle(fontSizeSp = 15.sp, weight = FontWeight.Bold),
                                    )
                                }
                                rest.forEach { task ->
                                    val idx = rep.followUpTasks.indexOf(task)
                                    val sub = if (task.userMarkedDone) "Bạn đã đánh dấu xong" else task.why
                                    PanelNavRow(task.title, sub, metrics) {
                                        onOpenSheet(SheetOverlay.FollowUpRead(idx))
                                    }
                                }
                            }
                            Spacer(modifier = Modifier.height(10.dp))
                            SecondaryAction("Hướng dẫn chuyển thủ công", metrics) {
                                onOpenSheet(SheetOverlay.ManualLibrary)
                            }
                            PanelSubtitle("Giữ dữ liệu trên máy gửi đến khi kiểm tra xong.", metrics)
                            PlainAction("Về báo cáo", metrics, onClick = onDismiss)
                        }
                    }

                    is SheetOverlay.FollowUpRead -> {
                        val rep = state.report
                        val task = rep?.followUpTasks?.getOrNull(overlay.taskIndex)
                        if (task != null) {
                            PanelSubtitle(task.why, metrics)
                            task.steps.forEachIndexed { i, step ->
                                NumberedStepLine(index = i + 1, text = step, metrics = metrics)
                            }
                            Spacer(modifier = Modifier.height(12.dp))
                            when (task.kind) {
                                FollowUpKind.Retry -> {
                                    PrimaryAction("Tiếp tục xử lý", metrics, onClick = onRetryFailedItems)
                                }
                                FollowUpKind.Manual -> {
                                    PrimaryAction(
                                        label = if (task.userMarkedDone) "Đánh dấu cần làm" else "Tôi đã làm xong",
                                        metrics = metrics,
                                        onClick = { onToggleFollowUpNote(overlay.taskIndex) },
                                    )
                                }
                                else -> {
                                    PrimaryAction("Đóng", metrics, onClick = onDismiss)
                                }
                            }
                            Spacer(modifier = Modifier.height(4.dp))
                            PlainAction("Quay lại", metrics) {
                                onOpenSheet(SheetOverlay.FollowUps)
                            }
                            if (task.kind == FollowUpKind.Manual) {
                                Text(
                                    text = "Ghi chú của bạn. MoveLook không tự xác minh bước này.",
                                    style = v31TextStyle(
                                        fontSizeSp = 12.sp,
                                        color = MoveLookColors.TextSecondary,
                                    ),
                                )
                            }
                        }
                    }

                    SheetOverlay.CancelSession -> {
                        PanelSubtitle("Bản gốc vẫn ở máy gửi. Mục đã lưu trên máy nhận được giữ lại.", metrics)
                        Spacer(modifier = Modifier.height(12.dp))
                        PrimaryAction("Quay lại", metrics, onClick = onDismiss)
                        Spacer(modifier = Modifier.height(6.dp))
                        PlainAction(
                            label = "Hủy phiên",
                            metrics = metrics,
                            isDanger = true,
                            onClick = onConfirmCancelSession,
                        )
                    }

                    is SheetOverlay.PickSourceOptions -> {
                        PanelSubtitle("Đã chọn ${overlay.alreadySelectedCount} mục.", metrics)
                        PrimaryAction("Xong", metrics, onClick = onDismiss)
                    }
                }
            }
        }
    }
}

@Composable
private fun PanelSubtitle(text: String, metrics: MoveLookMetrics) {
    Text(
        text = text,
        modifier = Modifier.padding(vertical = 8.dp),
        style = v31TextStyle(
            fontSizeSp = metrics.baseFont.sp,
            lineHeightSp = metrics.bodyLineHeight.sp,
            color = MoveLookColors.TextSecondary,
        ),
    )
}

@Composable
private fun PanelNavRow(
    title: String,
    subtitle: String?,
    metrics: MoveLookMetrics,
    rightValue: String? = null,
    onClick: () -> Unit,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .v31Clickable(onClick = onClick)
                .padding(vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        weight = FontWeight.Bold,
                    ),
                )
                if (!subtitle.isNullOrBlank()) {
                    Spacer(modifier = Modifier.height(3.dp))
                    Text(
                        text = subtitle,
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                }
            }
            if (!rightValue.isNullOrBlank()) {
                Text(
                    text = rightValue,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        weight = FontWeight.Bold,
                        tabularNums = true,
                    ),
                )
            }
            MoveLookIcon(name = "next", size = 16.dp)
        }
        SectionRule()
    }
}

@Composable
private fun PanelValueRow(
    title: String,
    subtitle: String,
    rightValue: String,
    metrics: MoveLookMetrics,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .padding(vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        weight = FontWeight.Bold,
                    ),
                )
                Spacer(modifier = Modifier.height(3.dp))
                Text(
                    text = subtitle,
                    style = v31TextStyle(
                        fontSizeSp = metrics.smallFont.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            }
            if (rightValue.isNotBlank()) {
                Text(
                    text = rightValue,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        weight = FontWeight.Bold,
                        tabularNums = true,
                    ),
                )
            }
        }
        SectionRule()
    }
}

@Composable
private fun NumberedStepLine(index: Int, text: String, metrics: MoveLookMetrics) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = "$index.",
            style = v31TextStyle(
                fontSizeSp = 14.sp,
                weight = FontWeight.Bold,
                color = Color(0xFF2465C6),
            ),
        )
        Text(
            text = text,
            modifier = Modifier.weight(1f),
            style = v31TextStyle(
                fontSizeSp = 14.sp,
                lineHeightSp = (14f * 1.55f).sp,
                color = MoveLookColors.TextPrimary,
            ),
        )
    }
}

private fun normalizeVi(input: String): String {
    val nfd = Normalizer.normalize(input, Normalizer.Form.NFD)
    return nfd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
        .replace('đ', 'd')
        .replace('Đ', 'd')
        .lowercase()
}
