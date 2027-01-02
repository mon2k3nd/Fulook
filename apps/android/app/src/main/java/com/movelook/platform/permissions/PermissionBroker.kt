package com.movelook.platform.permissions

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.movelook.core.model.DeviceRole
import com.movelook.core.model.PermissionPromptUi

/**
 * Single source of truth for OS permissions per role (docs/02-PERMISSIONS.md).
 * - Never fabricates OS permission dialogs.
 * - Requests one capability group at a time directly via native Android ActivityResult APIs.
 * - Distinguishes first-time request vs retryable denial vs blocked (Open Settings).
 */
class PermissionBroker(private val context: Context) {

    data class CapabilityStep(
        val key: String,
        val title: String,
        val reasonSender: String,
        val reasonReceiver: String,
        val deniedHeadlineSender: String,
        val deniedHeadlineReceiver: String,
        val iconName: String,
        val androidPermissions: (DeviceRole) -> List<String>,
        val requiredForPairing: Boolean = false,
    )

    private val promptedOnceKeys = mutableSetOf<String>()
    private val skippedKeys = mutableSetOf<String>()

    fun resetSessionSkips() {
        skippedKeys.clear()
    }

    fun markPrompted(key: String) {
        promptedOnceKeys.add(key)
    }

    fun skipCapability(key: String) {
        skippedKeys.add(key)
    }

    fun isSkipped(key: String): Boolean = key in skippedKeys

    fun isUsbHostDataSupported(): Boolean {
        val usb = context.getSystemService(Context.USB_SERVICE) as? UsbManager ?: return false
        val hasFeature = context.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_HOST) ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_ACCESSORY)
        val connected = usb.deviceList.isNotEmpty() || !usb.accessoryList.isNullOrEmpty()
        return hasFeature && connected
    }

    fun orderedStepsForRole(role: DeviceRole, useCable: Boolean): List<CapabilityStep> {
        val steps = mutableListOf<CapabilityStep>()
        if (role == DeviceRole.Receiver && !useCable) {
            steps.add(
                CapabilityStep(
                    key = "cam",
                    title = "Camera",
                    reasonSender = "",
                    reasonReceiver = "Quét mã QR trên máy gửi.",
                    deniedHeadlineSender = "Không thể quét mã",
                    deniedHeadlineReceiver = "Không thể quét mã",
                    iconName = "video",
                    androidPermissions = { listOf(Manifest.permission.CAMERA) },
                    requiredForPairing = true,
                )
            )
        }
        if (!useCable && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            steps.add(
                CapabilityStep(
                    key = "net",
                    title = "Kết nối gần",
                    reasonSender = "Kết nối với máy nhận ở gần.",
                    reasonReceiver = "Tìm máy gửi ở gần.",
                    deniedHeadlineSender = "Chưa thể kết nối không dây",
                    deniedHeadlineReceiver = "Chưa thể kết nối không dây",
                    iconName = "wifi",
                    androidPermissions = { listOf(Manifest.permission.NEARBY_WIFI_DEVICES) },
                )
            )
        }
        steps.add(
            CapabilityStep(
                key = "media",
                title = "Ảnh và video",
                reasonSender = "Tìm ảnh và video để gửi.",
                reasonReceiver = "Thêm ảnh và video vào thư viện.",
                deniedHeadlineSender = "Chưa thể đọc ảnh và video",
                deniedHeadlineReceiver = "Chưa thể lưu ảnh và video",
                iconName = "photo",
                androidPermissions = { r ->
                    if (r == DeviceRole.Sender) {
                        if (Build.VERSION.SDK_INT >= 34) {
                            listOf(
                                Manifest.permission.READ_MEDIA_IMAGES,
                                Manifest.permission.READ_MEDIA_VIDEO,
                                "android.permission.READ_MEDIA_VISUAL_USER_SELECTED",
                            )
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            listOf(
                                Manifest.permission.READ_MEDIA_IMAGES,
                                Manifest.permission.READ_MEDIA_VIDEO,
                            )
                        } else {
                            listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
                        }
                    } else {
                        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P) {
                            listOf(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                        } else {
                            emptyList() // MediaStore scoped insert works without broad read grant on API 29+
                        }
                    }
                },
            )
        )
        if (role == DeviceRole.Sender && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            steps.add(
                CapabilityStep(
                    key = "audio",
                    title = "Nhạc và ghi âm",
                    reasonSender = "Đọc tệp nhạc và bản ghi âm để gửi.",
                    reasonReceiver = "",
                    deniedHeadlineSender = "Chưa thể đọc nhạc và ghi âm",
                    deniedHeadlineReceiver = "Chưa thể đọc nhạc và ghi âm",
                    iconName = "music",
                    androidPermissions = { listOf(Manifest.permission.READ_MEDIA_AUDIO) },
                )
            )
        }
        steps.add(
            CapabilityStep(
                key = "people",
                title = "Danh bạ",
                reasonSender = "Đọc các liên hệ bạn muốn chuyển.",
                reasonReceiver = "Thêm liên hệ vào danh bạ.",
                deniedHeadlineSender = "Chưa thể chuyển danh bạ",
                deniedHeadlineReceiver = "Chưa thể chuyển danh bạ",
                iconName = "user",
                androidPermissions = { r ->
                    if (r == DeviceRole.Sender) {
                        listOf(Manifest.permission.READ_CONTACTS)
                    } else {
                        listOf(Manifest.permission.WRITE_CONTACTS, Manifest.permission.READ_CONTACTS)
                    }
                },
            )
        )
        steps.add(
            CapabilityStep(
                key = "calendar",
                title = "Lịch",
                reasonSender = "Đọc các sự kiện để gửi.",
                reasonReceiver = "Thêm sự kiện vào lịch.",
                deniedHeadlineSender = "Chưa thể chuyển lịch",
                deniedHeadlineReceiver = "Chưa thể chuyển lịch",
                iconName = "calendar",
                androidPermissions = { r ->
                    if (r == DeviceRole.Sender) {
                        listOf(Manifest.permission.READ_CALENDAR)
                    } else {
                        listOf(Manifest.permission.WRITE_CALENDAR, Manifest.permission.READ_CALENDAR)
                    }
                },
            )
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            steps.add(
                CapabilityStep(
                    key = "notify",
                    title = "Thông báo",
                    reasonSender = "Báo khi gửi xong hoặc mất kết nối.",
                    reasonReceiver = "Báo khi cần bạn xử lý hoặc khi nhận xong.",
                    deniedHeadlineSender = "Thông báo đang tắt",
                    deniedHeadlineReceiver = "Thông báo đang tắt",
                    iconName = "bell",
                    androidPermissions = { listOf(Manifest.permission.POST_NOTIFICATIONS) },
                )
            )
        }
        return steps
    }

    fun isStepGranted(step: CapabilityStep, role: DeviceRole): Boolean {
        val perms = step.androidPermissions(role)
        if (perms.isEmpty()) return true
        if (role == DeviceRole.Receiver && step.key == "people") {
            return ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_CONTACTS) ==
                PackageManager.PERMISSION_GRANTED
        }
        if (role == DeviceRole.Receiver && step.key == "calendar") {
            return ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_CALENDAR) ==
                PackageManager.PERMISSION_GRANTED
        }
        return perms.any { perm ->
            ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun nextUnresolvedStep(role: DeviceRole, useCable: Boolean): CapabilityStep? {
        return orderedStepsForRole(role, useCable).firstOrNull { step ->
            step.key !in skippedKeys && !isStepGranted(step, role)
        }
    }

    fun isBlockedInSettings(activity: Activity?, step: CapabilityStep, role: DeviceRole): Boolean {
        if (activity == null) return false
        if (step.key !in promptedOnceKeys) return false
        val perms = step.androidPermissions(role)
        if (perms.isEmpty()) return false
        val anyCanShowRationale = perms.any { perm ->
            ActivityCompat.shouldShowRequestPermissionRationale(activity, perm)
        }
        return !anyCanShowRationale && !isStepGranted(step, role)
    }

    fun buildDeniedPromptUi(
        activity: Activity?,
        step: CapabilityStep,
        role: DeviceRole,
    ): PermissionPromptUi {
        val blocked = isBlockedInSettings(activity, step, role)
        val headline = if (role == DeviceRole.Sender) step.deniedHeadlineSender else step.deniedHeadlineReceiver
        val reason = when {
            blocked -> "Mở Cài đặt, chọn MoveLook rồi bật quyền ${step.title.lowercase()}."
            step.key == "notify" -> "Bạn vẫn có thể xem tiến độ trong MoveLook."
            role == DeviceRole.Sender -> step.reasonSender
            else -> step.reasonReceiver
        }
        return PermissionPromptUi(
            key = step.key,
            title = step.title,
            description = reason,
            iconName = step.iconName,
            deniedHeadline = headline,
            isBlockedInSettings = blocked,
            canUseCableAlternative = step.key == "cam",
            isNotification = step.key == "notify",
        )
    }

    fun createAppSettingsIntent(): Intent = Intent(
        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
        Uri.fromParts("package", context.packageName, null),
    ).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    fun createUsbTetheringSettingsIntent(): Intent {
        val tether = Intent().apply {
            setClassName("com.android.settings", "com.android.settings.TetherSettings")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return if (context.packageManager.resolveActivity(tether, 0) != null) {
            tether
        } else {
            Intent(Settings.ACTION_WIRELESS_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }
    }
}
