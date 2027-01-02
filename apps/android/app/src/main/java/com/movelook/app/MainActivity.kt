package com.movelook.app

import android.animation.ValueAnimator
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.movelook.core.model.SessionPhase
import com.movelook.core.session.SessionCoordinator
import com.movelook.ui.screens.MoveLookRootScreen
import com.movelook.ui.theme.MoveLookTheme

class MainActivity : ComponentActivity() {

    private lateinit var coordinator: SessionCoordinator

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.light(
                Color.Transparent.toArgb(),
                Color.Transparent.toArgb(),
            ),
            navigationBarStyle = SystemBarStyle.light(
                Color.Transparent.toArgb(),
                Color.Transparent.toArgb(),
            ),
        )
        super.onCreate(savedInstanceState)

        coordinator = SessionCoordinator(applicationContext)
        intent?.dataString?.let { coordinator.handleIncomingPairingDeepLink(it) }

        setContent {
            val systemReduceMotion = remember { isSystemAnimatorDisabled() }
            MoveLookTheme(reduceMotion = systemReduceMotion) {
                MoveLookAppHost(
                    activity = this@MainActivity,
                    coordinator = coordinator,
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (::coordinator.isInitialized) {
            intent.dataString?.let { coordinator.handleIncomingPairingDeepLink(it) }
        }
    }

    private fun isSystemAnimatorDisabled(): Boolean {
        return try {
            val scale = Settings.Global.getFloat(
                contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            )
            scale == 0f || !ValueAnimator.areAnimatorsEnabled()
        } catch (_: Exception) {
            false
        }
    }
}

@Composable
private fun MoveLookAppHost(
    activity: ComponentActivity,
    coordinator: SessionCoordinator,
) {
    val state by coordinator.uiState.collectAsState()

    lateinit var launchPermissions: (Array<String>) -> Unit

    val permissionsLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        coordinator.onSystemPermissionCallback(
            activity = activity,
            requestPermissionsLauncher = { perms -> launchPermissions(perms) },
        )
    }
    launchPermissions = { perms -> permissionsLauncher.launch(perms) }

    val settingsLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult(),
    ) {
        coordinator.onReturnedFromAppSettings(
            activity = activity,
            requestPermissionsLauncher = launchPermissions,
        )
    }

    val openDocumentsLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        coordinator.onUserPickedAdditionalFiles(uris)
    }

    BackHandler(enabled = state.phase != SessionPhase.Home || state.sheetType != null) {
        when {
            state.sheetType != null -> coordinator.openSheet(null)
            state.phase == SessionPhase.Items -> coordinator.returnFromCategoryItems()
            state.phase == SessionPhase.Review -> coordinator.backFromReview()
            state.phase == SessionPhase.Custom -> coordinator.selectPreset(com.movelook.core.model.DataPreset.All)
            state.phase == SessionPhase.Report -> coordinator.finishAndCloseReport()
            state.phase in setOf(SessionPhase.Pair, SessionPhase.Access, SessionPhase.Cable) ->
                coordinator.confirmCancelSession()
            else -> coordinator.requestCancelConfirmation()
        }
    }

    MoveLookRootScreen(
        state = state,
        applySafeAreaInsets = true,
        enableLiveCamera = true,
        onIntroFinished = coordinator::markIntroCompleted,
        onSelectRole = { role ->
            coordinator.selectRoleAndStart(
                role = role,
                activity = activity,
                requestPermissionsLauncher = launchPermissions,
            )
        },
        onBackToHome = coordinator::confirmCancelSession,
        onQrDecoded = coordinator::onReceiverQrScanned,
        onUseUsb = coordinator::onUsbCableAction,
        onPickFiles = {
            openDocumentsLauncher.launch(arrayOf("image/*", "application/pdf", "*/*"))
        },
        onRegenerateQr = coordinator::onQrOrReturnFromCableAction,
        onPermissionPrimary = {
            coordinator.retryCurrentPermission(
                activity = activity,
                requestPermissionsLauncher = launchPermissions,
                openAppSettingsLauncher = {
                    settingsLauncher.launch(coordinator.permissionBroker.createAppSettingsIntent())
                },
            )
        },
        onPermissionSecondary = {
            coordinator.skipCurrentPermission(
                activity = activity,
                requestPermissionsLauncher = launchPermissions,
            )
        },
        onSelectPreset = coordinator::selectPreset,
        onSelectCustomTab = coordinator::selectCustomTab,
        onToggleSelectAll = coordinator::toggleSelectEveryEligibleItem,
        onOpenCategory = coordinator::openCategoryItems,
        onReturnFromCategory = coordinator::returnFromCategoryItems,
        onToggleCategory = coordinator::toggleCategoryGroupSelection,
        onToggleSingleItem = coordinator::toggleSingleItem,
        onToggleAllInActiveCategory = coordinator::toggleAllItemsInActiveCategory,
        onProceedToReview = coordinator::proceedToReview,
        onBackFromReview = coordinator::backFromReview,
        onStartTransfer = coordinator::approvePlanAndStartTransfer,
        onPauseResume = coordinator::togglePauseResume,
        onRequestCancel = coordinator::requestCancelConfirmation,
        onConfirmCancel = coordinator::confirmCancelSession,
        onToggleReportExpandAll = coordinator::toggleReportExpandAll,
        onToggleFollowUpNote = coordinator::toggleFollowUpUserNote,
        onRetryFailedItems = coordinator::retryFailedItemsFromReport,
        onFinishReport = coordinator::finishAndCloseReport,
        onOpenSheet = coordinator::openSheet,
        onOpenReceivedUri = coordinator::openReceivedFileFromReport,
        onOpenSystemSettings = {
            settingsLauncher.launch(coordinator.permissionBroker.createAppSettingsIntent())
        },
        onReopenPreviousReport = coordinator::reopenPreviousReport,
        onClearHistory = coordinator::clearSavedHistory,
        onCleanStaging = coordinator::cleanInactiveStagingFiles,
    )
}
