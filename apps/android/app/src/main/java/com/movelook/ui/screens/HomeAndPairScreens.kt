package com.movelook.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.movelook.core.model.DeviceRole
import com.movelook.core.model.PermissionPromptUi
import com.movelook.core.model.SessionUiState
import com.movelook.platform.qr.LiveCameraQrReader
import com.movelook.platform.qr.RealQrCodeCard
import com.movelook.ui.components.*
import com.movelook.ui.theme.CssText
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics
import com.movelook.ui.theme.v31TextStyle

@Composable
fun HomeScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onSelectRole: (DeviceRole) -> Unit,
    onHelpClick: () -> Unit,
    onIntroFinished: () -> Unit,
) {
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    var introMs by remember(state.introCompleted, reduceMotion) {
        mutableFloatStateOf(if (reduceMotion || state.introCompleted) 2000f else 0f)
    }

    LaunchedEffect(state.introCompleted, reduceMotion) {
        if (reduceMotion || state.introCompleted) {
            introMs = 2000f
            return@LaunchedEffect
        }
        var startNanos = -1L
        while (introMs < 1620f) {
            withFrameNanos { nanos ->
                if (startNanos < 0L) startNanos = nanos
                introMs = ((nanos - startNanos) / 1_000_000L).toFloat()
            }
        }
        introMs = 2000f
        onIntroFinished()
    }

    val (topAlpha, topOffsetY) = MoveLookLogoMath.sampleChromeReveal(introMs, 0)
    val (h1Alpha, h1OffsetY) = MoveLookLogoMath.sampleChromeReveal(introMs, 1)
    val (fieldAlpha, fieldOffsetY) = MoveLookLogoMath.sampleChromeReveal(introMs, 2)
    val giveSample = MoveLookLogoMath.sampleIntroTile(introMs, 0)
    val receiveSample = MoveLookLogoMath.sampleIntroTile(introMs, 1)

    Box(
        modifier = Modifier
            .fillMaxSize()
            .then(
                if (introMs < 1580f) {
                    Modifier.clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                    ) {
                        // Early tap settles intro immediately without triggering accidental send/receive (QA01)
                        introMs = 2000f
                        onIntroFinished()
                    }
                } else {
                    Modifier
                }
            ),
    ) {
        // Stream Bezier field at y=0.28H, h=0.31H, full width W
        TransferField(
            isHome = true,
            modifier = Modifier
                .offset(y = metrics.homeFieldTop.dp)
                .fillMaxWidth()
                .height(metrics.homeFieldHeight.dp)
                .v31Measured("field-1")
                .graphicsLayer {
                    alpha = fieldAlpha
                    translationY = fieldOffsetY * density
                },
        )

        // Two-tile negative-space masked logo board (390x810 coordinate system)
        HomeLogoBoard(
            introTimeMs = introMs,
            modifier = Modifier.fillMaxSize(),
        )

        // Top bar & two-line title inside home horizontal padding (0.076W)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(
                    top = metrics.padTopNormal.dp,
                    start = metrics.padHHome.dp,
                    end = metrics.padHHome.dp,
                ),
        ) {
            HomeTopBar(
                metrics = metrics,
                onHelpClick = onHelpClick,
                modifier = Modifier.graphicsLayer {
                    alpha = topAlpha
                    translationY = topOffsetY * density
                },
            )
            Spacer(modifier = Modifier.height(metrics.homeTitleMarginTop.dp))
            val titleAnnotated = remember {
                buildAnnotatedString {
                    append("Chuyển\ndữ liệu")
                    withStyle(SpanStyle(color = MoveLookColors.DotBlue)) {
                        append(".")
                    }
                }
            }
            CssText(
                text = titleAnnotated,
                modifier = Modifier
                    .v31Measured("h1-1")
                    .fillMaxWidth()
                    .graphicsLayer {
                        alpha = h1Alpha
                        translationY = h1OffsetY * density
                    },
                style = v31TextStyle(
                    fontSizeSp = metrics.homeTitleFont.sp,
                    weight = FontWeight.Bold,
                    lineHeightSp = metrics.homeTitleLineHeight.sp,
                    letterSpacingSp = metrics.homeTitleTracking.sp,
                ),
            )
        }

        // Role button 1: Gửi (higher on left: x=0.06W, y=0.60H, w=0.41W, h=0.23H)
        if (giveSample.labelAlpha > 0.01f) {
            RoleButton(
                isReceive = false,
                metrics = metrics,
                measureIndex = 1,
                onClick = { onSelectRole(DeviceRole.Sender) },
                modifier = Modifier
                    .offset(x = metrics.roleGiveX.dp, y = metrics.roleGiveY.dp)
                    .graphicsLayer {
                        alpha = giveSample.labelAlpha
                        translationY = giveSample.labelOffsetY * density
                    },
            )
        }

        // Role button 2: Nhận (lower on right: x=0.53W, y=0.67H, w=0.41W, h=0.23H)
        if (receiveSample.labelAlpha > 0.01f) {
            RoleButton(
                isReceive = true,
                metrics = metrics,
                measureIndex = 2,
                onClick = { onSelectRole(DeviceRole.Receiver) },
                modifier = Modifier
                    .offset(x = metrics.roleReceiveX.dp, y = metrics.roleReceiveY.dp)
                    .graphicsLayer {
                        alpha = receiveSample.labelAlpha
                        translationY = receiveSample.labelOffsetY * density
                    },
            )
        }
    }
}

@Composable
fun PairQrAndCameraScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    enableLiveCamera: Boolean,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onQrDecoded: (String) -> Unit,
    onUseUsbClick: () -> Unit,
    onPickFilesClick: () -> Unit,
    onRegenerateQrClick: () -> Unit,
) {
    val isReceiver = state.role == DeviceRole.Receiver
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
        NavTopBar(
            title = if (isReceiver) "Máy nhận" else "Máy gửi",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        // Centered .mid block (gap = 14dp)
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            if (state.qrExpired || state.pairingErrorCode != null) {
                val isNoNetwork = state.pairingErrorCode == "NO_NETWORK"
                val isExpired = !isNoNetwork && (state.qrExpired || state.pairingErrorCode == "PAIR_EXPIRED")
                MoveLookIcon(
                    name = when {
                        isNoNetwork -> "wifi"
                        isReceiver -> "video"
                        else -> "qr"
                    },
                    size = 56.dp,
                    modifier = Modifier.v31Measured("code-1"),
                )
                Spacer(modifier = Modifier.height((if (metrics.isShort637) 14f + 0.02f * metrics.h else 14f).dp))
                CssText(
                    text = when {
                        isNoNetwork -> "Chưa kết nối mạng nội bộ"
                        isExpired -> "Mã đã hết hạn"
                        else -> "Mã không hợp lệ"
                    },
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
                    text = when {
                        isNoNetwork -> "Bật Wi-Fi hoặc Điểm phát sóng cá nhân trên máy này rồi thử lại, hoặc dùng cáp USB."
                        isExpired -> "Mã trước không còn dùng được."
                        else -> "Quét mã MoveLook đang hiển thị trên máy gửi."
                    },
                    modifier = Modifier.v31Measured("p-1"),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        lineHeightSp = metrics.bodyLineHeight.sp,
                        letterSpacingSp = metrics.baseTracking.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            } else {
                val boxSize = metrics.qrBoxSize.dp
                val boxPad = metrics.qrBoxPadding.dp
                if (isReceiver) {
                    LiveCameraQrReader(
                        boxSizeDp = boxSize,
                        paddingDp = boxPad,
                        enableLiveCamera = enableLiveCamera,
                        fallbackQrPayloadForUiTest = state.qrPayload,
                        onQrDecoded = onQrDecoded,
                        modifier = Modifier
                            .v31Measured("code-1")
                            .size(boxSize),
                    )
                } else {
                    val payload = state.qrPayload ?: "movelook-initializing"
                    RealQrCodeCard(
                        payload = payload,
                        boxSizeDp = boxSize,
                        paddingDp = boxPad,
                        modifier = Modifier
                            .v31Measured("code-1")
                            .size(boxSize),
                    )
                }
                Spacer(modifier = Modifier.height((if (metrics.isShort637) 14f + 0.02f * metrics.h else 14f).dp))
                CssText(
                    text = if (isReceiver) "Quét mã QR" else "Gửi dữ liệu",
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
                    text = if (isReceiver) {
                        if (state.showSimulationBadgeInTest) "Chạm vào mã để thử quét" else "Đặt mã trên máy gửi vào khung"
                    } else {
                        "Dùng máy nhận quét mã này"
                    },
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
        }

        PageFooter(metrics = metrics) {
            if (state.qrExpired || state.pairingErrorCode != null) {
                val isNoNetwork = state.pairingErrorCode == "NO_NETWORK"
                PrimaryAction(
                    label = when {
                        isNoNetwork -> "Thử lại"
                        isReceiver -> "Quét lại"
                        else -> "Tạo mã mới"
                    },
                    metrics = metrics,
                    onClick = onRegenerateQrClick,
                )
                if (isNoNetwork) {
                    SecondaryAction(
                        label = "Dùng cáp USB",
                        iconName = "usb",
                        metrics = metrics,
                        onClick = onUseUsbClick,
                    )
                }
            } else {
                SecondaryAction(
                    label = "Dùng cáp USB",
                    iconName = "usb",
                    metrics = metrics,
                    onClick = onUseUsbClick,
                )
            }
        }
    }
}

@Composable
fun AccessPermissionScreen(
    prompt: PermissionPromptUi,
    role: DeviceRole,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onPrimaryAction: () -> Unit,
    onSecondaryAction: () -> Unit,
) {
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
        NavTopBar(
            title = if (role == DeviceRole.Receiver) "Máy nhận" else "Máy gửi",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Box(
                modifier = Modifier
                    .v31Measured("badge25-1")
                    .size(88.dp),
                contentAlignment = Alignment.Center,
            ) {
                MoveLookIcon(name = prompt.iconName, size = 36.dp)
            }
            Spacer(modifier = Modifier.height((if (metrics.isShort637) 26f + 0.02f * metrics.h else 26f).dp))
            CssText(
                text = prompt.deniedHeadline,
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
                text = prompt.description,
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
                label = if (prompt.isBlockedInSettings) "Mở Cài đặt" else "Thử lại",
                metrics = metrics,
                onClick = onPrimaryAction,
            )
            SecondaryAction(
                label = when {
                    prompt.canUseCableAlternative -> "Dùng cáp USB"
                    prompt.isNotification -> "Tiếp tục không có thông báo"
                    else -> "Bỏ qua lần này"
                },
                metrics = metrics,
                onClick = onSecondaryAction,
            )
        }
    }
}

/**
 * Shared centered waiting / connection / lost screen (link, scanWait, lost).
 */
@Composable
fun CenteredWaitingScreen(
    headline: String,
    subtitle: String,
    metrics: MoveLookMetrics,
    paused: Boolean = false,
    iconOverride: String? = null,
    topNavTitle: String? = null,
    onBackClick: (() -> Unit)? = null,
    onHelpClick: (() -> Unit)? = null,
    primaryLabel: String? = null,
    onPrimaryClick: (() -> Unit)? = null,
    secondaryLabel: String? = null,
    secondaryIcon: String? = null,
    onSecondaryClick: (() -> Unit)? = null,
    plainLabel: String? = null,
    plainIsDanger: Boolean = false,
    onPlainClick: (() -> Unit)? = null,
) {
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
        if (topNavTitle != null && onBackClick != null && onHelpClick != null) {
            NavTopBar(
                title = topNavTitle,
                metrics = metrics,
                onBackClick = onBackClick,
                onHelpClick = onHelpClick,
            )
        }
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            if (iconOverride != null) {
                MoveLookIcon(name = iconOverride, size = 60.dp)
                Spacer(modifier = Modifier.height(14.dp))
            } else {
                val linkSize = metrics.linkingSize.dp
                Box(
                    modifier = Modifier
                        .v31Measured("linking-1")
                        .size(linkSize),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookMark(
                        size = linkSize,
                        animateWaitingLoop = true,
                        paused = paused,
                        modifier = Modifier.v31Measured("mark-1"),
                    )
                }
                Spacer(modifier = Modifier.height((metrics.linkingMarginBottom + 14f).dp))
            }

            if (metrics.isShort637) {
                Spacer(modifier = Modifier.height((0.02f * metrics.h).dp))
            }
            CssText(
                text = headline,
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
                text = subtitle,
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
            if (primaryLabel != null && onPrimaryClick != null) {
                PrimaryAction(
                    label = primaryLabel,
                    metrics = metrics,
                    onClick = onPrimaryClick,
                )
            }
            if (secondaryLabel != null && onSecondaryClick != null) {
                SecondaryAction(
                    label = secondaryLabel,
                    iconName = secondaryIcon,
                    metrics = metrics,
                    onClick = onSecondaryClick,
                )
            }
            if (plainLabel != null && onPlainClick != null) {
                PlainAction(
                    label = plainLabel,
                    metrics = metrics,
                    isDanger = plainIsDanger,
                    onClick = onPlainClick,
                )
            }
        }
    }
}
