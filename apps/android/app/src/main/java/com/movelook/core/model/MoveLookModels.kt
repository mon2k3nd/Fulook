package com.movelook.core.model

import androidx.compose.runtime.Immutable

enum class DeviceRole(val index: Int) {
    Sender(0),
    Receiver(1),
}

enum class PlatformKind(val displayName: String) {
    Android("Android"),
    IOS("iOS"),
}

enum class TransportKind(val protocolName: String) {
    LAN("LAN"),
    WiFiDirect("WiFiDirect"),
    USB("USB"),
}

enum class SessionPhase(val wireName: String) {
    Home("home"),
    Access("access"),
    Pair("pair"),
    Cable("cable"),
    Link("link"),
    Scan("scan"),
    Pick("pick"),
    Custom("custom"),
    Items("items"),
    Review("review"),
    Auth("auth25"),
    AuthRejected("rejected25"),
    Run("run"),
    Lost("lost"),
    Verify("verify"),
    Sort("sort"),
    Report("report"),
}

enum class DataPreset(val index: Int) {
    All(0),
    Basic(1),
    Custom(2),
}

enum class CustomTab(val index: Int) {
    All(0),
    Transferable(1),
    Attention(2),
}

enum class PermissionStatus {
    Unknown,
    Requesting,
    Allowed,
    Partial,
    DeniedCanRetry,
    BlockedSettings,
    ManagedBlocked,
    Skipped,
}

enum class DataCategory(
    val index: Int,
    val iconName: String,
    val titleVi: String,
    val reportTitleVi: String = titleVi,
    val basicIncluded: Boolean = false,
) {
    Photos(0, "photo", "Ảnh", basicIncluded = true),
    Videos(1, "video", "Video"),
    Contacts(2, "user", "Danh bạ", basicIncluded = true),
    Documents(3, "file", "Tài liệu", basicIncluded = true),
    Apps(4, "apps", "Ứng dụng"),
    Music(5, "music", "Nhạc"),
    Recordings(6, "record", "Ghi âm"),
    Notes(7, "notes", "Ghi chú đã xuất", reportTitleVi = "Ghi chú"),
    Wallpaper(8, "wallpaper", "Hình nền", reportTitleVi = "Ảnh nền"),
    Calendar(9, "calendar", "Lịch");

    fun destinationLabel(receiverPlatform: PlatformKind): String = when (receiverPlatform) {
        PlatformKind.IOS -> when (this) {
            Photos -> "Ảnh · Thư viện"
            Videos -> "Ảnh · Video"
            Contacts -> "Danh bạ"
            Documents -> "Tệp · Documents"
            Apps -> "App Store"
            Music -> "Tệp · Music"
            Recordings -> "Tệp · Recordings"
            Notes -> "Tệp · Notes"
            Wallpaper -> "Ảnh · Hình nền"
            Calendar -> "Lịch"
        }
        PlatformKind.Android -> when (this) {
            Photos -> "DCIM/Camera"
            Videos -> "Movies"
            Contacts -> "Danh bạ"
            Documents -> "Documents"
            Apps -> "Google Play"
            Music -> "Music"
            Recordings -> "Recordings"
            Notes -> "Documents/Notes"
            Wallpaper -> "Pictures/Wallpaper"
            Calendar -> "Lịch"
        }
    }

    companion object {
        fun fromIndex(idx: Int): DataCategory = entries.first { it.index == idx }
    }
}

@Immutable
data class TransferItemEntry(
    val id: String,
    val category: DataCategory,
    val displayName: String,
    val relativePath: String,
    val mimeType: String,
    val sizeBytes: Long,
    val modifiedEpochMs: Long = 0L,
    val localUriString: String = "",
    val packageName: String? = null,
    val sha256Hex: String? = null,
    val selected: Boolean = true,
)

@Immutable
data class CategoryGroupSummary(
    val category: DataCategory,
    val totalCount: Int,
    val selectedCount: Int,
    val totalSizeMb: Double,
    val selectedSizeMb: Double,
    val permissionSkipped: Boolean = false,
    val items: List<TransferItemEntry> = emptyList(),
)

@Immutable
data class LimitationNotice(
    val index: Int,
    val title: String,
    val iconName: String,
    val shortWhy: String,
    val detailedReason: String,
    val actionGuidance: String,
    val manualSteps: List<String>,
)

@Immutable
data class AccountConfirmationItem(
    val id: String,
    val label: String,
    val selected: Boolean = true,
    val confirmed: Boolean = false,
)

@Immutable
data class OrganizeTaskLine(
    val iconName: String,
    val title: String,
    val countText: String,
    val subtitle: String,
    val progressFraction: Float,
)

@Immutable
data class ReportStorageSegment(
    val categoryIndex: Int,
    val label: String,
    val sizeMb: Double,
    val isOther: Boolean = false,
)

@Immutable
data class ReportFolderReceipt(
    val category: DataCategory,
    val sourcePath: String,
    val targetPath: String,
    val verifiedCount: Int,
    val totalCount: Int,
    val duplicateCount: Int = 0,
    val retryCount: Int = 0,
    val errorReason: String? = null,
    val verifiedItemNames: List<String> = emptyList(),
    val targetUris: List<String> = emptyList(),
)

@Immutable
data class ReportAppReceipt(
    val id: String,
    val name: String,
    val packageName: String?,
    val statusText: String,
    val verifiedInstalled: Boolean,
    val preExisting: Boolean = false,
)

@Immutable
data class ReportCategoryRow(
    val category: DataCategory,
    val okCount: Int,
    val totalCount: Int,
    val savedNewCount: Int,
    val existingCount: Int,
    val savedNewSizeMb: Double,
    val detailText: String,
) {
    val isComplete: Boolean get() = okCount == totalCount
}

@Immutable
data class FollowUpTask(
    val id: String,
    val title: String,
    val why: String,
    val steps: List<String>,
    val kind: FollowUpKind,
    val userMarkedDone: Boolean = false,
)

enum class FollowUpKind {
    Retry,
    Manual,
    Skip,
    Info,
}

@Immutable
data class ReportUiModel(
    val sessionId: String,
    val senderName: String,
    val receiverName: String,
    val durationText: String,
    val isComplete: Boolean,
    val isAppsOnly: Boolean,
    val headline: String,
    val newSavedSizeMb: Double,
    val newSavedCount: Int,
    val existingCount: Int,
    val totalCheckedCount: Int,
    val totalPlannedCount: Int,
    val installedAppsCount: Int,
    val plannedAppsCount: Int,
    val storageSegments: List<ReportStorageSegment>,
    val categoryRows: List<ReportCategoryRow>,
    val folderReceipts: List<ReportFolderReceipt>,
    val appReceipts: List<ReportAppReceipt>,
    val followUpTasks: List<FollowUpTask>,
    val hasRecoverableBlock: Boolean,
    val sentTotalSizeMb: Double = newSavedSizeMb,
) {
    val pendingFollowUpCount: Int
        get() = followUpTasks.count { it.kind != FollowUpKind.Info && !it.userMarkedDone }
}

@Immutable
data class PermissionPromptUi(
    val key: String,
    val title: String,
    val description: String,
    val iconName: String,
    val deniedHeadline: String,
    val isBlockedInSettings: Boolean,
    val canUseCableAlternative: Boolean,
    val isNotification: Boolean,
)

@Immutable
data class HistorySummaryEntry(
    val sessionId: String,
    val timestampEpochMs: Long,
    val dateLabel: String,
    val peerName: String,
    val role: DeviceRole,
    val sizeText: String,
    val headline: String,
    val report: ReportUiModel?,
    val savedBytes: Long = 0L,
    val savedCount: Int = 0,
    val existingCount: Int = 0,
    val failedCount: Int = 0,
)

@Immutable
data class SessionUiState(
    val sessionId: String = "",
    val phase: SessionPhase = SessionPhase.Home,
    val role: DeviceRole = DeviceRole.Sender,
    val localDeviceName: String = "",
    val peerDeviceName: String = "",
    val senderPlatform: PlatformKind = PlatformKind.Android,
    val receiverPlatform: PlatformKind = PlatformKind.Android,
    val transportKind: TransportKind = TransportKind.LAN,
    val usbSupported: Boolean = false,
    val introCompleted: Boolean = false,

    // Permissions
    val currentPermissionPrompt: PermissionPromptUi? = null,

    // Pairing (QR / Camera / USB Cable)
    val qrPayload: String? = null,
    val qrExpired: Boolean = false,
    val pairingErrorCode: String? = null,
    val cableCheckedUnsupported: Boolean = false,
    val cableSearching: Boolean = false,
    val cableSasCode: String? = null,
    val cablePeerAwaitingSenderApproval: Boolean = false,
    val stagedReadyCountBeforeLost: Int = 0,

    // Scan / Discovery
    val scanKnownTotal: Boolean = true,
    val scanPercent: Int = 0,
    val scanCurrentCategoryName: String = "Ảnh",
    val scanCategoryFound: Int = 0,
    val scanCategoryTotal: Int = 0,
    val scanOverallFound: Int = 0,
    val scanOverallTotal: Int = 0,
    val scanSubtitle: String = "Đang đọc danh sách",

    // Pick / Custom / Items / Review
    val preset: DataPreset = DataPreset.All,
    val customTab: CustomTab = CustomTab.All,
    val activeCategoryIndex: Int = 0,
    val categories: List<CategoryGroupSummary> = emptyList(),
    val accounts: List<AccountConfirmationItem> = emptyList(),
    val activeAccountIndex: Int = 0,
    val activeAccountTotal: Int = 0,
    val accountExpired: Boolean = false,
    val selectedItemCount: Int = 0,
    val selectedAppCount: Int = 0,
    val selectedTotalSizeMb: Double = 0.0,
    val transferNeededSizeMb: Double = 0.0,
    val duplicateCount: Int = 0,
    val duplicateSavedSizeMb: Double = 0.0,
    val estimatedSeconds: Int? = null,
    val priorityGroupsSummary: String = "",
    val insufficientStorageShortfallMb: Double = 0.0,

    // Transfer / Verify
    val paused: Boolean = false,
    val transferPercent: Int = 0,
    val transferEtaText: String = "",
    val activeGroupTitle: String = "",
    val activeGroupProgressText: String = "",
    val activeGroupFraction: Float = 0f,
    val bytesProgressText: String = "",
    val readyStagedText: String = "",
    val hasReadyStagedPill: Boolean = false,

    // Organize (Sort)
    val organizeHeadline: String = "Đang sắp xếp",
    val organizeTasks: List<OrganizeTaskLine> = emptyList(),
    val organizePrimaryActionLabel: String? = null,
    val showSimulationBadgeInTest: Boolean = false,

    // Report & History
    val report: ReportUiModel? = null,
    val reportExpandedAllRows: Boolean = false,
    val historyEntries: List<HistorySummaryEntry> = emptyList(),
    val cleanableStagingBytes: Long = 0L,

    // Modal / Bottom sheet state
    val sheetType: SheetOverlay? = null,
)

sealed interface SheetOverlay {
    data object Help : SheetOverlay
    data object Settings : SheetOverlay
    data object Privacy : SheetOverlay
    data object History : SheetOverlay
    data object Diagnostics : SheetOverlay
    data object ManualLibrary : SheetOverlay
    data class ManualDetail(val index: Int) : SheetOverlay
    data class LimitationWhy(val index: Int) : SheetOverlay
    data object UnavailableItems : SheetOverlay
    data object LiveQueue : SheetOverlay
    data object ReportReceipts : SheetOverlay
    data object ReportStorageSizes : SheetOverlay
    data class ReportCategory(val categoryIndex: Int) : SheetOverlay
    data class ReportFolderSearch(val folderIndex: Int, val fromCategory: Boolean) : SheetOverlay
    data object FollowUps : SheetOverlay
    data class FollowUpRead(val taskIndex: Int) : SheetOverlay
    data object CancelSession : SheetOverlay
    data object ClearHistory : SheetOverlay
    data object CleanStaging : SheetOverlay
    data class PickSourceOptions(val alreadySelectedCount: Int) : SheetOverlay
}
