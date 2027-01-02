package com.movelook.ui.screens

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import com.movelook.core.model.*
import com.movelook.ui.components.v31PageRoot
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics

private val PageTransitionEasing = CubicBezierEasing(0.20f, 0.77f, 0.22f, 1.0f)

/**
 * Root MoveLook V31 surface:
 * - Background gradient extends edge-to-edge to screen borders.
 * - Safe area (WindowInsets.safeDrawing) is applied ONCE when [applySafeAreaInsets] is true,
 *   yielding usable content frame W x H for MoveLookMetrics(W, H).
 * - Screen entrance transition: y = 10dp -> 0dp, opacity = 0.28 -> 1.0 in 300ms cubic-bezier(.2,.77,.22,1)
 *   (skipped when Reduce Motion is enabled or on Home intro).
 */
@Composable
fun MoveLookRootScreen(
    state: SessionUiState,
    applySafeAreaInsets: Boolean = true,
    enableLiveCamera: Boolean = true,
    onIntroFinished: () -> Unit = {},
    onSelectRole: (DeviceRole) -> Unit = {},
    onBackToHome: () -> Unit = {},
    onQrDecoded: (String) -> Unit = {},
    onUseUsb: () -> Unit = {},
    onPickFiles: () -> Unit = {},
    onRegenerateQr: () -> Unit = {},
    onPermissionPrimary: () -> Unit = {},
    onPermissionSecondary: () -> Unit = {},
    onSelectPreset: (DataPreset) -> Unit = {},
    onReturnFromCustom: () -> Unit = { onSelectPreset(DataPreset.All) },
    onSelectCustomTab: (CustomTab) -> Unit = {},
    onToggleSelectAll: () -> Unit = {},
    onOpenCategory: (Int) -> Unit = {},
    onReturnFromCategory: () -> Unit = {},
    onToggleCategory: (DataCategory) -> Unit = {},
    onToggleSingleItem: (String) -> Unit = {},
    onToggleAllInActiveCategory: () -> Unit = {},
    onToggleAccount: (Int) -> Unit = {},
    onProceedToReview: () -> Unit = {},
    onBackFromReview: () -> Unit = {},
    onStartTransfer: () -> Unit = {},
    onApproveAccount: () -> Unit = {},
    onRejectAccount: () -> Unit = {},
    onPauseResume: () -> Unit = {},
    onRequestCancel: () -> Unit = {},
    onConfirmCancel: () -> Unit = {},
    onToggleReportExpandAll: () -> Unit = {},
    onToggleFollowUpNote: (Int) -> Unit = {},
    onRetryFailedItems: () -> Unit = {},
    onCommitStagedAfterLost: () -> Unit = {},
    onFinishReport: () -> Unit = {},
    onOpenSheet: (SheetOverlay?) -> Unit = {},
    onOpenReceivedUri: (String, String?) -> Unit = { _, _ -> },
    onOpenSystemSettings: () -> Unit = {},
    onOpenUsbTetherSettings: () -> Unit = {},
    onReopenPreviousReport: (HistorySummaryEntry?) -> Unit = {},
    onClearHistory: () -> Unit = {},
    onCleanStaging: () -> Unit = {},
) {
    val isHome = state.phase == SessionPhase.Home
    val isReceiverReport = state.phase == SessionPhase.Report && state.role == DeviceRole.Receiver
    val isWorkScreen = (state.phase == SessionPhase.Scan && state.role == DeviceRole.Receiver) ||
        state.phase == SessionPhase.Run ||
        state.phase == SessionPhase.Verify

    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val enterAnim = remember(state.phase, state.role) {
        Animatable(if (reduceMotion || isHome) 1f else 0f)
    }
    LaunchedEffect(state.phase, state.role, reduceMotion) {
        if (reduceMotion || isHome) {
            enterAnim.snapTo(1f)
        } else {
            enterAnim.snapTo(0f)
            enterAnim.animateTo(
                targetValue = 1f,
                animationSpec = tween(durationMillis = 300, easing = PageTransitionEasing),
            )
        }
    }

    // Full-bleed edge-to-edge background gradient matching locked V31 CSS angles & color stops
    Box(
        modifier = Modifier
            .fillMaxSize()
            .drawBehind {
                val brush = when {
                    isHome -> MoveLookColors.cssLinearGradient(
                        angleDeg = 165f,
                        widthPx = size.width,
                        heightPx = size.height,
                        0.12f to Color.White,
                        0.54f to Color(0xFFEAF6FF),
                        0.85f to Color(0xFFFAFDFF),
                    )
                    isWorkScreen -> MoveLookColors.cssLinearGradient(
                        angleDeg = 180f,
                        widthPx = size.width,
                        heightPx = size.height,
                        0.0f to Color.White,
                        0.50f to Color(0xFFF7FBFF),
                        1.0f to Color(0xFFEDF7FF),
                    )
                    isReceiverReport -> MoveLookColors.cssLinearGradient(
                        angleDeg = 180f,
                        widthPx = size.width,
                        heightPx = size.height,
                        0.0f to Color(0xFFF5FAFF),
                        0.29f to Color.White,
                        1.0f to Color.White,
                    )
                    else -> MoveLookColors.cssLinearGradient(
                        angleDeg = 172f,
                        widthPx = size.width,
                        heightPx = size.height,
                        0.0f to Color(0xFFF4F9FF),
                        0.44f to Color.White,
                        1.0f to Color.White,
                    )
                }
                drawRect(brush = brush)
            }
            .then(
                if (applySafeAreaInsets) {
                    Modifier.windowInsetsPadding(WindowInsets.safeDrawing)
                } else {
                    Modifier
                }
            ),
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .v31PageRoot()
                .graphicsLayer {
                    val p = enterAnim.value
                    alpha = if (isHome) 1f else (0.28f + 0.72f * p)
                    translationY = if (isHome) 0f else ((1f - p) * 10f * density)
                },
        ) {
            val metrics = remember(maxWidth, maxHeight) {
                MoveLookMetrics(w = maxWidth.value, h = maxHeight.value)
            }

            when (state.phase) {
                SessionPhase.Home -> HomeScreen(
                    state = state,
                    metrics = metrics,
                    onSelectRole = onSelectRole,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onIntroFinished = onIntroFinished,
                )

                SessionPhase.Access -> {
                    val prompt = state.currentPermissionPrompt
                    if (prompt != null) {
                        AccessPermissionScreen(
                            prompt = prompt,
                            role = state.role,
                            metrics = metrics,
                            onBackClick = onBackToHome,
                            onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                            onPrimaryAction = onPermissionPrimary,
                            onSecondaryAction = onPermissionSecondary,
                        )
                    } else {
                        CenteredWaitingScreen(
                            headline = if (state.role == DeviceRole.Receiver) "Đang chuẩn bị nhận" else "Đang chuẩn bị gửi",
                            subtitle = state.localDeviceName,
                            metrics = metrics,
                            plainLabel = "Hủy",
                            onPlainClick = onBackToHome,
                        )
                    }
                }

                SessionPhase.Pair -> PairQrAndCameraScreen(
                    state = state,
                    metrics = metrics,
                    enableLiveCamera = enableLiveCamera,
                    onBackClick = onBackToHome,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onQrDecoded = onQrDecoded,
                    onUseUsbClick = onUseUsb,
                    onPickFilesClick = onPickFiles,
                    onRegenerateQrClick = onRegenerateQr,
                )

                SessionPhase.Cable -> {
                    when {
                        state.cableSearching -> {
                            CenteredWaitingScreen(
                                headline = "Đang tìm máy gửi qua cáp",
                                subtitle = "Giữ hai máy mở khóa trên màn hình USB.",
                                metrics = metrics,
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                plainLabel = "Dùng mã QR",
                                onPlainClick = onRegenerateQr,
                            )
                        }
                        state.role == DeviceRole.Receiver && state.cableSasCode != null -> {
                            CenteredWaitingScreen(
                                headline = "Đúng hai máy này?",
                                subtitle = "Chỉ tiếp tục khi máy gửi (${state.peerDeviceName}) cùng hiển thị mã ${state.cableSasCode}.",
                                metrics = metrics,
                                iconOverride = "usb",
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                primaryLabel = "Trùng khớp · Kết nối",
                                onPrimaryClick = onUseUsb,
                                plainLabel = "Không khớp · Dùng mã QR",
                                onPlainClick = onRegenerateQr,
                            )
                        }
                        state.role == DeviceRole.Sender && state.cablePeerAwaitingSenderApproval && state.cableSasCode != null -> {
                            CenteredWaitingScreen(
                                headline = "Đúng hai máy này?",
                                subtitle = "Chỉ cho phép khi máy nhận (${state.peerDeviceName}) cùng hiển thị mã ${state.cableSasCode}.",
                                metrics = metrics,
                                iconOverride = "usb",
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                primaryLabel = "Trùng khớp · Cho phép",
                                onPrimaryClick = onUseUsb,
                                plainLabel = "Không khớp · Ngắt kết nối",
                                plainIsDanger = true,
                                onPlainClick = onRegenerateQr,
                            )
                        }
                        state.role == DeviceRole.Sender && state.cableSasCode != null && !state.cableCheckedUnsupported -> {
                            CenteredWaitingScreen(
                                headline = "Mã cáp: ${state.cableSasCode}",
                                subtitle = "Nối cáp USB, bật Chia sẻ kết nối qua USB rồi bấm Đã nối cáp trên máy nhận.",
                                metrics = metrics,
                                iconOverride = "usb",
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                primaryLabel = "Mở cài đặt chia sẻ USB",
                                onPrimaryClick = onOpenUsbTetherSettings,
                                plainLabel = "Dùng mã QR",
                                onPlainClick = onRegenerateQr,
                            )
                        }
                        state.cableCheckedUnsupported -> {
                            CenteredWaitingScreen(
                                headline = "Chưa thấy kênh dữ liệu cáp",
                                subtitle = "Mở MoveLook → Gửi → Dùng cáp USB ở máy gửi và bật Chia sẻ kết nối qua USB (hoặc Điểm truy cập cá nhân trên iPhone), rồi thử lại.",
                                metrics = metrics,
                                iconOverride = "usb",
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                primaryLabel = "Thử lại qua cáp",
                                onPrimaryClick = onUseUsb,
                                secondaryLabel = "Mở cài đặt chia sẻ USB",
                                secondaryIcon = "usb",
                                onSecondaryClick = onOpenUsbTetherSettings,
                                plainLabel = "Dùng mã QR",
                                onPlainClick = onRegenerateQr,
                            )
                        }
                        else -> {
                            CenteredWaitingScreen(
                                headline = "Nối hai máy",
                                subtitle = "Cắm cáp truyền dữ liệu, bật Chia sẻ kết nối qua USB (hoặc Điểm truy cập cá nhân trên iPhone), rồi bấm Đã nối cáp.",
                                metrics = metrics,
                                iconOverride = "usb",
                                topNavTitle = "USB",
                                onBackClick = onBackToHome,
                                onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                                primaryLabel = "Đã nối cáp",
                                onPrimaryClick = onUseUsb,
                                secondaryLabel = "Mở cài đặt chia sẻ USB",
                                secondaryIcon = "usb",
                                onSecondaryClick = onOpenUsbTetherSettings,
                                plainLabel = "Dùng mã QR",
                                onPlainClick = onRegenerateQr,
                            )
                        }
                    }
                }

                SessionPhase.Link -> CenteredWaitingScreen(
                    headline = "Đang kết nối với",
                    subtitle = state.peerDeviceName,
                    metrics = metrics,
                    plainLabel = "Hủy",
                    onPlainClick = onBackToHome,
                )

                SessionPhase.Scan -> {
                    if (state.role == DeviceRole.Sender) {
                        CenteredWaitingScreen(
                            headline = if (state.paused) "Đã tạm dừng" else "Đã kết nối với",
                            subtitle = state.peerDeviceName,
                            metrics = metrics,
                            paused = state.paused,
                            secondaryLabel = if (state.paused) "Tiếp tục" else "Tạm dừng",
                            secondaryIcon = if (state.paused) "play" else "pause",
                            onSecondaryClick = onPauseResume,
                            plainLabel = "Hủy",
                            plainIsDanger = true,
                            onPlainClick = onRequestCancel,
                        )
                    } else {
                        WorkProgressScreen(
                            state = state,
                            metrics = metrics,
                            onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                            onPauseResumeClick = onPauseResume,
                            onCancelClick = onRequestCancel,
                            onOpenQueueClick = { onOpenSheet(SheetOverlay.LiveQueue) },
                        )
                    }
                }

                SessionPhase.Pick -> {
                    if (state.role == DeviceRole.Sender) {
                        CenteredWaitingScreen(
                            headline = "Đã kết nối với",
                            subtitle = state.peerDeviceName,
                            metrics = metrics,
                            plainLabel = "Hủy",
                            onPlainClick = onRequestCancel,
                        )
                    } else {
                        PickDataScreen(
                            state = state,
                            metrics = metrics,
                            onBackClick = onRequestCancel,
                            onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                            onSelectPreset = onSelectPreset,
                            onOpenLimitationsClick = { onOpenSheet(SheetOverlay.UnavailableItems) },
                            onContinueClick = onProceedToReview,
                        )
                    }
                }

                SessionPhase.Custom -> CustomSelectionScreen(
                    state = state,
                    metrics = metrics,
                    onBackClick = onReturnFromCustom,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onSelectTab = onSelectCustomTab,
                    onToggleSelectAll = onToggleSelectAll,
                    onOpenCategory = onOpenCategory,
                    onToggleCategory = onToggleCategory,
                    onToggleAccount = onToggleAccount,
                    onExplainLimitation = { idx -> onOpenSheet(SheetOverlay.LimitationWhy(idx)) },
                    onContinueClick = onProceedToReview,
                )

                SessionPhase.Items -> CategoryItemsScreen(
                    state = state,
                    metrics = metrics,
                    onBackClick = onReturnFromCategory,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onToggleAllInCategory = onToggleAllInActiveCategory,
                    onToggleSingleItem = onToggleSingleItem,
                    onExplainLimitation = { idx -> onOpenSheet(SheetOverlay.LimitationWhy(idx)) },
                )

                SessionPhase.Review -> ReviewBeforeTransferScreen(
                    state = state,
                    metrics = metrics,
                    onBackClick = onBackFromReview,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onOpenLimitationsClick = { onOpenSheet(SheetOverlay.UnavailableItems) },
                    onEditAccountsClick = { onSelectPreset(DataPreset.Custom) },
                    onStartTransferClick = onStartTransfer,
                )

                SessionPhase.Auth, SessionPhase.AuthRejected -> AccountApprovalScreen(
                    state = state,
                    metrics = metrics,
                    onApproveClick = onApproveAccount,
                    onRejectClick = onRejectAccount,
                    onCancelSessionClick = onRequestCancel,
                )

                SessionPhase.Run, SessionPhase.Verify -> WorkProgressScreen(
                    state = state,
                    metrics = metrics,
                    onHelpClick = { onOpenSheet(SheetOverlay.Help) },
                    onPauseResumeClick = onPauseResume,
                    onCancelClick = onRequestCancel,
                    onOpenQueueClick = { onOpenSheet(SheetOverlay.LiveQueue) },
                )

                SessionPhase.Lost -> {
                    val lostSubtitle = when {
                        state.stagedReadyCountBeforeLost > 0 ->
                            "Đã lưu tạm ${ViFormatters.formatCount(state.stagedReadyCountBeforeLost)} mục (${state.transferPercent}%). Bạn có thể lưu ngay phần đã nhận hoặc kết nối lại."
                        state.transferPercent > 0 ->
                            "Đã lưu tiến độ ${state.transferPercent}%. Kiểm tra kết nối giữa hai máy rồi thử lại."
                        else ->
                            "Kiểm tra hai máy đang kết nối cùng mạng Wi-Fi nội bộ (không bật cách ly thiết bị) hoặc cáp dữ liệu rồi thử lại."
                    }
                    CenteredWaitingScreen(
                        headline = "Mất kết nối",
                        subtitle = lostSubtitle,
                        metrics = metrics,
                        iconOverride = "wifi",
                        primaryLabel = "Kết nối lại",
                        onPrimaryClick = onRegenerateQr,
                        secondaryLabel = if (state.stagedReadyCountBeforeLost > 0) {
                            "Lưu ${ViFormatters.formatCount(state.stagedReadyCountBeforeLost)} mục đã nhận"
                        } else null,
                        onSecondaryClick = if (state.stagedReadyCountBeforeLost > 0) onCommitStagedAfterLost else null,
                        plainLabel = "Hủy",
                        onPlainClick = onRequestCancel,
                    )
                }

                SessionPhase.Sort -> {
                    if (state.role == DeviceRole.Sender) {
                        SenderDoneScreen(
                            state = state,
                            metrics = metrics,
                            onDoneClick = onFinishReport,
                        )
                    } else {
                        OrganizeSortScreen(
                            state = state,
                            metrics = metrics,
                            onPrimaryResolveClick = onRetryFailedItems,
                            onOpenDetailsClick = { onOpenSheet(SheetOverlay.ReportReceipts) },
                            onMinimizeClick = {},
                        )
                    }
                }

                SessionPhase.Report -> {
                    if (state.role == DeviceRole.Sender) {
                        SenderDoneScreen(
                            state = state,
                            metrics = metrics,
                            onDoneClick = onFinishReport,
                        )
                    } else {
                        val rep = state.report
                        if (rep != null) {
                            ReceiverReportV31Screen(
                                report = rep,
                                expandedAllRows = state.reportExpandedAllRows,
                                metrics = metrics,
                                onDetailsClick = { onOpenSheet(SheetOverlay.ReportReceipts) },
                                onStorageBarClick = { onOpenSheet(SheetOverlay.ReportStorageSizes) },
                                onToggleExpandAll = onToggleReportExpandAll,
                                onCategoryRowClick = { cat -> onOpenSheet(SheetOverlay.ReportCategory(cat.index)) },
                                onFollowUpClick = { onOpenSheet(SheetOverlay.FollowUps) },
                                onContinueProcessingClick = onRetryFailedItems,
                                onDoneClick = onFinishReport,
                            )
                        } else {
                            CenteredWaitingScreen(
                                headline = "Chưa có kết quả",
                                subtitle = "Hãy bắt đầu phiên chuyển dữ liệu.",
                                metrics = metrics,
                                primaryLabel = "Về trang đầu",
                                onPrimaryClick = onBackToHome,
                            )
                        }
                    }
                }
            }

            // Active Modal / Sheet overlay
            val sheet = state.sheetType
            if (sheet != null) {
                MoveLookModalOverlay(
                    overlay = sheet,
                    state = state,
                    metrics = metrics,
                    onDismiss = { onOpenSheet(null) },
                    onOpenSheet = { onOpenSheet(it) },
                    onToggleFollowUpNote = onToggleFollowUpNote,
                    onRetryFailedItems = onRetryFailedItems,
                    onOpenReceivedUri = onOpenReceivedUri,
                    onConfirmCancelSession = onConfirmCancel,
                    onOpenSystemSettings = onOpenSystemSettings,
                    onPickAdditionalFiles = onPickFiles,
                    onReopenPreviousReport = onReopenPreviousReport,
                    onClearHistory = onClearHistory,
                    onCleanStaging = onCleanStaging,
                )
            }
        }
    }
}
