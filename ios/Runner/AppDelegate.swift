import AVFoundation
import AudioToolbox
import BackgroundTasks
import Contacts
import CoreImage
import CoreLocation
import CoreMotion
import CryptoKit
import Flutter
import ImageIO
import Network
import PhotosUI
import Security
import StoreKit
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  private let dailyReminderChannelName = "com.fulook.fulook/daily_reminder"
  private let videoWatermarkChannelName = "com.fulook.fulook/video_watermark"
  private let appUpdateChannelName = "com.fulook.fulook/app_update"
  private let seasonalIconChannelName = "com.fulook.fulook/seasonal_icon"
  private let networkChannelName = "com.fulook.fulook/network"
  private let mediaPickerChannelName = "com.fulook.fulook/media_picker"
  private let geocoderChannelName = "com.fulook.fulook/geocoder"
  private let audioChannelName = "com.fulook.fulook/audio"
  private let integrityChannelName = "com.fulook.fulook/integrity"
  private let iapEntitlementChannelName = "com.fulook.fulook/iap_entitlement"
  private let cameraLensChannelName = "com.fulook.fulook/camera_lens"
  private let imageEncodeChannelName = "com.fulook.fulook/image_encode"
  private let orientationChannelName = "com.fulook.fulook/orientation"
  private let compassChannelName = "com.fulook.fulook/compass"
  static var pendingLaunchMode: String?
  /// Whether the app wants the screen kept awake while active in the foreground.
  /// Managed across both Dart (`setKeepScreenOn`) and native `SceneDelegate`
  /// lifecycle transitions so iOS never dims/auto-locks during active app usage
  /// and never leaves `isIdleTimerDisabled` stuck enabled in background.
  static var desiredKeepScreenOn: Bool = true
  private static var isSceneForegroundActive: Bool = true

  static func syncIdleTimer(active: Bool? = nil) {
    if let active = active {
      isSceneForegroundActive = active
    }
    let shouldDisableIdleTimer = desiredKeepScreenOn && isSceneForegroundActive
    let apply = {
      if shouldDisableIdleTimer {
        // Re-asserting false->true on foreground activation ensures iOS resets
        // any pending auto-lock countdown after permission alerts or resume.
        if active == true && UIApplication.shared.isIdleTimerDisabled {
          UIApplication.shared.isIdleTimerDisabled = false
        }
        UIApplication.shared.isIdleTimerDisabled = true
      } else {
        UIApplication.shared.isIdleTimerDisabled = false
      }
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }
  private let levelChannelName = "com.fulook.fulook/level"
  private let envChannelName = "com.fulook.fulook/env"
  private let envCtrlChannelName = "com.fulook.fulook/env_ctrl"
  private let dailyReminderRefreshTaskId = "com.fulook.fulook.dailyReminderRefresh"
  private let dailyReminderIdentifier = "fulook_daily_21h"
  private let integrityKeychainAccount = "fulook_evidence_hmac_v1"
  private let maxLogoPickerBytes = 12 * 1024 * 1024
  private let maxInspectPickerBytes = 40 * 1024 * 1024

  private var pathMonitor: NWPathMonitor?
  private var isNetworkOnline: Bool = true
  private var pendingLogoPickerResult: FlutterResult?
  private var pendingLogoPickerPreserveMetadata: Bool = false
  private var pendingLogoPickerMaxBytes: Int = 12 * 1024 * 1024
  private var lastTickSoundTime: TimeInterval = 0
  private var savedScreenBrightness: CGFloat?
  private var hasPendingSeasonalIcon: Bool = false
  private var pendingSeasonalIconTarget: String?
  private var seasonalIconActiveObserver: NSObjectProtocol?
  static var isSuppressingAlternateIconAlert: Bool = false
  private static var iconAlertSwizzleInstalled: Bool = false
  private static var iconAlertSuppressResetWorkItem: DispatchWorkItem?

  /// Screenshot / screen-recording protection state (enabled for Free users).
  private var isGlobalScreenGuardEnabled: Bool = false
  private var isLocalScreenSecureEnabled: Bool = false
  private var effectiveScreenGuardEnabled: Bool {
    isGlobalScreenGuardEnabled || isLocalScreenSecureEnabled
  }
  private weak var guardedWindow: UIWindow?
  private var secureGuardField: UITextField?
  private weak var secureGuardHostLayer: CALayer?
  private var screenCaptureShieldView: UIView?
  private var screenCaptureObserver: NSObjectProtocol?
  private var screenOrientationObserver: NSObjectProtocol?
  private let integrityLocationManager = CLLocationManager()
  private lazy var srgbCiContext: CIContext = {
    let srgb = CGColorSpaceCreateDeviceRGB()
    return CIContext(options: [
      .workingColorSpace: srgb,
      .outputColorSpace: srgb,
      .useSoftwareRenderer: false,
    ])
  }()
  private let motionHub = FulookMotionHub()
  private var orientationStreamHandler: FulookOrientationStreamHandler?
  private var compassStreamHandler: FulookCompassStreamHandler?
  private var levelStreamHandler: FulookLevelStreamHandler?
  private var envStreamHandler: FulookEnvStreamHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    startNetworkMonitor()
    registerBackgroundTasks()
    scheduleDailyReminderBackgroundRefresh()
    registerIdleTimerNotifications()
    registerScreenCaptureObserver()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func registerScreenCaptureObserver() {
    if screenCaptureObserver == nil {
      screenCaptureObserver = NotificationCenter.default.addObserver(
        forName: UIScreen.capturedDidChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.updateScreenCaptureShield()
      }
    }
    if screenOrientationObserver == nil {
      screenOrientationObserver = NotificationCenter.default.addObserver(
        forName: UIDevice.orientationDidChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.syncSecureGuardLayerBounds()
      }
    }
  }

  private func syncSecureGuardLayerBounds() {
    guard let window = guardedWindow ?? activeKeyWindow() else { return }
    let fullBounds = CGRect(origin: .zero, size: window.bounds.size)
    if let field = secureGuardField {
      field.frame = fullBounds
      field.layer.frame = fullBounds
      field.leftView?.frame = fullBounds
      secureGuardHostLayer?.frame = fullBounds
    }
    screenCaptureShieldView?.frame = fullBounds
  }

  private func activeKeyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScenes = scenes.filter {
      $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive
    }
    let pool = activeScenes.isEmpty ? scenes : activeScenes
    return pool.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? pool.first?.windows.first
  }

  func reapplyGlobalScreenGuardIfNeeded() {
    DispatchQueue.main.async { [weak self] in
      self?.applyEffectiveScreenGuard()
    }
  }

  private func setGlobalScreenGuard(enabled: Bool) {
    isGlobalScreenGuardEnabled = enabled
    applyEffectiveScreenGuard()
  }

  private func setLocalScreenSecure(enabled: Bool) {
    isLocalScreenSecureEnabled = enabled
    applyEffectiveScreenGuard()
  }

  private func applyEffectiveScreenGuard() {
    let enabled = effectiveScreenGuardEnabled
    guard let window = activeKeyWindow() else { return }

    if enabled {
      if secureGuardField == nil || guardedWindow !== window {
        guard let superlayer = window.layer.superlayer else {
          // WindowServer has not attached window.layer yet on early cold boot;
          // SceneDelegate.sceneDidBecomeActive will retry automatically.
          updateScreenCaptureShield()
          return
        }
        let fullBounds = CGRect(origin: .zero, size: window.bounds.size)
        let field = UITextField(frame: fullBounds)
        field.isSecureTextEntry = true
        field.isUserInteractionEnabled = false
        field.backgroundColor = .clear
        field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        field.layer.masksToBounds = false
        // Proven iOS 17/18 fix: assigning an explicit leftView ensures UIKit
        // materializes the secure canvas container layer cleanly before reparenting.
        let spacer = UIView(frame: fullBounds)
        spacer.isUserInteractionEnabled = false
        spacer.backgroundColor = .clear
        field.leftView = spacer
        field.leftViewMode = .always
        window.addSubview(field)
        field.layoutIfNeeded()

        // CRITICAL iOS 17/18 fix: target `_UITextLayoutCanvasView` or `.last`
        // sublayer (NEVER `.first`, which causes a black screen during normal use).
        let secureCanvasLayer: CALayer? =
          field.subviews.first(where: { sub in
            String(describing: type(of: sub)).contains("TextLayoutCanvas")
          })?.layer ?? field.layer.sublayers?.last
        if let hostLayer = secureCanvasLayer {
          field.layer.frame = fullBounds
          hostLayer.frame = fullBounds
          hostLayer.masksToBounds = false
          if field.layer.superlayer !== superlayer {
            superlayer.addSublayer(field.layer)
          }
          if window.layer.superlayer !== hostLayer {
            hostLayer.addSublayer(window.layer)
          }
          secureGuardField = field
          secureGuardHostLayer = hostLayer
          guardedWindow = window
        } else {
          field.removeFromSuperview()
        }
      } else {
        syncSecureGuardLayerBounds()
      }
      secureGuardField?.isSecureTextEntry = true
    } else {
      secureGuardField?.isSecureTextEntry = false
    }
    updateScreenCaptureShield()
  }

  private func updateScreenCaptureShield() {
    let window = activeKeyWindow()
    let isCaptured = window?.screen.isCaptured ?? UIScreen.main.isCaptured
    let shouldShield = effectiveScreenGuardEnabled && isCaptured
    if shouldShield {
      guard let window = window else { return }
      if screenCaptureShieldView == nil {
        let shield = UIView(frame: window.bounds)
        shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shield.backgroundColor = UIColor(red: 0.055, green: 0.078, blue: 0.106, alpha: 1.0)
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "Fulook"
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        label.textAlignment = .center
        shield.addSubview(label)
        NSLayoutConstraint.activate([
          label.centerXAnchor.constraint(equalTo: shield.centerXAnchor),
          label.centerYAnchor.constraint(equalTo: shield.centerYAnchor),
        ])
        screenCaptureShieldView = shield
      }
      if let shield = screenCaptureShieldView, shield.superview !== window {
        shield.frame = window.bounds
        window.addSubview(shield)
      }
      if let shield = screenCaptureShieldView {
        window.bringSubviewToFront(shield)
      }
    } else {
      screenCaptureShieldView?.removeFromSuperview()
    }
  }

  private static func installIconAlertSuppressorIfNeeded() {
    guard !iconAlertSwizzleInstalled else { return }
    iconAlertSwizzleInstalled = true
    let originalSelector = #selector(UIViewController.present(_:animated:completion:))
    let swizzledSelector = #selector(UIViewController.fulook_present(_:animated:completion:))
    guard let originalMethod = class_getInstanceMethod(UIViewController.self, originalSelector),
          let swizzledMethod = class_getInstanceMethod(UIViewController.self, swizzledSelector) else {
      return
    }
    method_exchangeImplementations(originalMethod, swizzledMethod)
  }

  private static func beginSuppressingAlternateIconAlert() {
    installIconAlertSuppressorIfNeeded()
    iconAlertSuppressResetWorkItem?.cancel()
    isSuppressingAlternateIconAlert = true
    let resetWork = DispatchWorkItem {
      isSuppressingAlternateIconAlert = false
    }
    iconAlertSuppressResetWorkItem = resetWork
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: resetWork)
  }

  private static func endSuppressingAlternateIconAlertSoon() {
    iconAlertSuppressResetWorkItem?.cancel()
    let resetWork = DispatchWorkItem {
      isSuppressingAlternateIconAlert = false
    }
    iconAlertSuppressResetWorkItem = resetWork
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: resetWork)
  }

  private func registerIdleTimerNotifications() {
    let nc = NotificationCenter.default
    nc.addObserver(
      forName: UIApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { _ in
      AppDelegate.syncIdleTimer(active: true)
    }
    nc.addObserver(
      forName: UIApplication.willResignActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      AppDelegate.syncIdleTimer(active: false)
      self?.restoreSavedBrightnessIfNeeded()
    }
    nc.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      AppDelegate.syncIdleTimer(active: false)
      self?.restoreSavedBrightnessIfNeeded()
    }
  }

  func restoreSavedBrightnessIfNeeded() {
    let restore = { [weak self] in
      guard let self = self, let prev = self.savedScreenBrightness else { return }
      UIScreen.main.brightness = prev
      self.savedScreenBrightness = nil
    }
    if Thread.isMainThread {
      restore()
    } else {
      DispatchQueue.main.async(execute: restore)
    }
  }

  private func startNetworkMonitor() {
    guard pathMonitor == nil else { return }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { [weak self] path in
      self?.isNetworkOnline = (path.status == .satisfied)
    }
    monitor.start(queue: DispatchQueue(label: "com.fulook.fulook.networkMonitor", qos: .utility))
    pathMonitor = monitor
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "DailyReminderChannel")?.messenger() {
      registerDailyReminderChannel(messenger: messenger)
    }
    if let videoMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "VideoWatermarkChannel")?.messenger() {
      registerVideoWatermarkChannel(messenger: videoMessenger)
    }
    if let updateMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "AppUpdateChannel")?.messenger() {
      registerAppUpdateChannel(messenger: updateMessenger)
    }
    if let seasonalMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "SeasonalIconChannel")?.messenger() {
      registerSeasonalIconChannel(messenger: seasonalMessenger)
    }
    if let networkMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "NetworkChannel")?.messenger() {
      registerNetworkChannel(messenger: networkMessenger)
    }
    if let mediaMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "MediaPickerChannel")?.messenger() {
      registerMediaPickerChannel(messenger: mediaMessenger)
    }
    if let geoMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "GeocoderChannel")?.messenger() {
      registerGeocoderChannel(messenger: geoMessenger)
    }
    if let audioMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "AudioChannel")?.messenger() {
      registerAudioChannel(messenger: audioMessenger)
    }
    if let integrityMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "IntegrityChannel")?.messenger() {
      registerIntegrityChannel(messenger: integrityMessenger)
    }
    if let iapMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "IapEntitlementChannel")?.messenger() {
      registerIapEntitlementChannel(messenger: iapMessenger)
    }
    if let lensMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "CameraLensChannel")?.messenger() {
      registerCameraLensChannel(messenger: lensMessenger)
    }
    if let imgEncMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "ImageEncodeChannel")?.messenger() {
      registerImageEncodeChannel(messenger: imgEncMessenger)
    }
    if let sensorMessenger = engineBridge.pluginRegistry.registrar(forPlugin: "SensorStreamsChannel")?.messenger() {
      registerSensorChannels(messenger: sensorMessenger)
    }
  }

  private func isAppForegroundActive() -> Bool {
    guard UIApplication.shared.applicationState == .active else { return false }
    return UIApplication.shared.connectedScenes.contains {
      $0.activationState == .foregroundActive
    }
  }

  private func clearPendingSeasonalIcon() {
    hasPendingSeasonalIcon = false
    pendingSeasonalIconTarget = nil
    if let observer = seasonalIconActiveObserver {
      NotificationCenter.default.removeObserver(observer)
      seasonalIconActiveObserver = nil
    }
  }

  private func schedulePendingSeasonalIcon(_ targetName: String?) {
    hasPendingSeasonalIcon = true
    pendingSeasonalIconTarget = targetName
    guard seasonalIconActiveObserver == nil else { return }
    seasonalIconActiveObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
        self?.applyPendingSeasonalIconIfReady()
      }
    }
  }

  private func applyPendingSeasonalIconIfReady() {
    guard hasPendingSeasonalIcon else { return }
    guard isAppForegroundActive() else { return }
    let target = pendingSeasonalIconTarget
    clearPendingSeasonalIcon()
    applyAlternateIcon(target, retriesRemaining: 1, completion: nil)
  }

  private func applyAlternateIcon(
    _ targetName: String?,
    retriesRemaining: Int,
    completion: FlutterResult?
  ) {
    guard UIApplication.shared.supportsAlternateIcons else {
      completion?(false)
      return
    }
    if UIApplication.shared.alternateIconName == targetName {
      completion?(true)
      return
    }
    guard isAppForegroundActive() else {
      schedulePendingSeasonalIcon(targetName)
      completion?(false)
      return
    }
    AppDelegate.beginSuppressingAlternateIconAlert()
    UIApplication.shared.setAlternateIconName(targetName) { [weak self] error in
      DispatchQueue.main.async {
        AppDelegate.endSuppressingAlternateIconAlertSoon()
        guard let self = self else {
          completion?(error == nil)
          return
        }
        guard let error = error else {
          completion?(true)
          return
        }
        let nsError = error as NSError
        NSLog(
          "[Fulook] setAlternateIconName(%@) failed (%@:%ld): %@",
          targetName ?? "default",
          nsError.domain,
          nsError.code,
          nsError.localizedDescription
        )
        if !self.isAppForegroundActive() {
          self.schedulePendingSeasonalIcon(targetName)
          completion?(false)
          return
        }
        let isTransient =
          (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EAGAIN)) ||
          (nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError)
        if retriesRemaining > 0 && isTransient {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.applyAlternateIcon(
              targetName,
              retriesRemaining: retriesRemaining - 1,
              completion: completion
            )
          }
          return
        }
        completion?(false)
      }
    }
  }

  private func registerSeasonalIconChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: seasonalIconChannelName,
      binaryMessenger: messenger
    )
    let iconNameByKey: [String: String?] = [
      "default": nil,
      "tet": "AppIconTet",
      "mid_autumn": "AppIconMidAutumn",
      "vietnam": "AppIconVietnam",
      "christmas": "AppIconChristmas",
    ]
    let keyByIconName: [String: String] = [
      "AppIconTet": "tet",
      "AppIconMidAutumn": "mid_autumn",
      "AppIconVietnam": "vietnam",
      "AppIconChristmas": "christmas",
    ]
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "getCurrentIcon":
        DispatchQueue.main.async {
          if let current = UIApplication.shared.alternateIconName {
            result(keyByIconName[current] ?? "default")
          } else {
            result("default")
          }
        }
      case "setSeasonalIcon":
        let rawKey = ((call.arguments as? [String: Any])?["iconKey"] as? String)?
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased() ?? "default"
        let targetName: String? = iconNameByKey[rawKey] ?? nil
        DispatchQueue.main.async {
          guard let self = self else {
            result(false)
            return
          }
          self.clearPendingSeasonalIcon()
          self.applyAlternateIcon(targetName, retriesRemaining: 1, completion: result)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerAppUpdateChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: appUpdateChannelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "getAppBuildInfo":
        let info = Bundle.main.infoDictionary
        let versionName = (info?["CFBundleShortVersionString"] as? String) ?? "1.0.5"
        let buildStr = (info?["CFBundleVersion"] as? String) ?? "15"
        let versionCode = Int(buildStr) ?? 15
        let bundleId = Bundle.main.bundleIdentifier ?? "com.fulook.fulook"
        result([
          "versionName": versionName,
          "versionCode": versionCode,
          "installerPackage": "app_store",
          "packageName": bundleId,
        ])
      case "openStoreListing":
        let rawUrl = (call.arguments as? [String: Any])?["url"] as? String
        let targetStr = (rawUrl?.isEmpty == false ? rawUrl! : "https://apps.apple.com/search?term=Fulook")
        DispatchQueue.main.async {
          if let url = URL(string: targetStr), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
          } else {
            result(false)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let requestId = notification.request.identifier
    let threadId = notification.request.content.threadIdentifier
    let isPreviewNotification = requestId == "2199"
    let isDailyReminder = !isPreviewNotification && (
      requestId == dailyReminderIdentifier ||
      requestId.hasPrefix(dailyReminderIdentifier) ||
      threadId == dailyReminderIdentifier
    )

    if isDailyReminder {
      let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
      let hour = components.hour ?? 0
      let minute = components.minute ?? 0
      if hour > 21 || (hour == 21 && minute > 5) {
        completionHandler([])
        return
      }
    }

    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list, .sound, .badge])
    } else {
      completionHandler([.alert, .sound, .badge])
    }
  }

  private func registerDailyReminderChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: dailyReminderChannelName,
      binaryMessenger: messenger
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }

      switch call.method {
      case "areNotificationsEnabled":
        if #available(iOS 10.0, *) {
          UNUserNotificationCenter.current().getNotificationSettings { settings in
            let enabled: Bool
            if #available(iOS 14.0, *) {
              enabled = settings.authorizationStatus == .authorized ||
                settings.authorizationStatus == .provisional ||
                settings.authorizationStatus == .ephemeral
            } else {
              enabled = settings.authorizationStatus == .authorized ||
                settings.authorizationStatus == .provisional
            }
            DispatchQueue.main.async {
              result(enabled)
            }
          }
        } else {
          result(true)
        }

      case "openNotificationSettings":
        DispatchQueue.main.async {
          guard let url = URL(string: UIApplication.openSettingsURLString),
                UIApplication.shared.canOpenURL(url) else {
            result(false)
            return
          }
          UIApplication.shared.open(url, options: [:]) { success in
            result(success)
          }
        }

      case "canScheduleExactAlarms",
           "requestExactAlarmPermission",
           "isIgnoringBatteryOptimizations",
           "requestIgnoreBatteryOptimizations":
        result(true)

      case "scheduleDailyReminder":
        self.scheduleDailyReminderBackgroundRefresh()
        result(true)

      case "cancelDailyReminder":
        self.cancelDailyReminderBackgroundRefresh()
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerVideoWatermarkChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: videoWatermarkChannelName,
      binaryMessenger: messenger
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      if call.method == "burnWatermark" {
        self.handleBurnWatermark(call: call, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleBurnWatermark(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let inputPath = (args["inputPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          let outputPath = (args["outputPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !inputPath.isEmpty, !outputPath.isEmpty else {
      result(false)
      return
    }
    let watermarkPngPath = (args["watermarkPngPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let tertiaryPngPath = (args["tertiaryPngPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let targetAspectRatioRaw = (args["targetAspectRatio"] as? NSNumber)?.doubleValue
    let targetAspectRatio: CGFloat? = (targetAspectRatioRaw != nil && targetAspectRatioRaw!.isFinite && targetAspectRatioRaw! >= 0.2 && targetAspectRatioRaw! <= 5.0)
      ? CGFloat(targetAspectRatioRaw!)
      : nil
    let quarterTurns = (((args["quarterTurns"] as? NSNumber)?.intValue ?? 0) % 4 + 4) % 4
    if watermarkPngPath.isEmpty && tertiaryPngPath.isEmpty && targetAspectRatio == nil && quarterTurns == 0 {
      result(false)
      return
    }
    let position = (args["position"] as? String) ?? "bottomLeft"
    let marginFraction = CGFloat(min(max((args["marginFraction"] as? NSNumber)?.doubleValue ?? 0.014, 0.0), 0.25))
    let referenceWidth = CGFloat(min(max((args["referenceWidth"] as? NSNumber)?.doubleValue ?? 720.0, 240.0), 3840.0))
    let overlayPadPx = CGFloat(min(max((args["overlayPadPx"] as? NSNumber)?.doubleValue ?? 0.0, 0.0), 512.0))
    let secondaryPngPath = (args["secondaryPngPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let secondaryPosition = (args["secondaryPosition"] as? String) ?? "bottomRight"
    let secondaryOverlayPadPx = CGFloat(min(max((args["secondaryOverlayPadPx"] as? NSNumber)?.doubleValue ?? 0.0, 0.0), 512.0))
    let tertiaryPosition = (args["tertiaryPosition"] as? String) ?? "topRight"
    let tertiaryOverlayPadPx = CGFloat(min(max((args["tertiaryOverlayPadPx"] as? NSNumber)?.doubleValue ?? 0.0, 0.0), 512.0))

    DispatchQueue.global(qos: .userInitiated).async {
      let inputURL = URL(fileURLWithPath: inputPath)
      let outputURL = URL(fileURLWithPath: outputPath)
      var cgWatermark: CGImage? = nil
      if !watermarkPngPath.isEmpty {
        guard let watermarkImage = UIImage(contentsOfFile: watermarkPngPath),
              let cg = watermarkImage.cgImage else {
          DispatchQueue.main.async { result(false) }
          return
        }
        cgWatermark = cg
      }
      var cgSecondary: CGImage? = nil
      if !secondaryPngPath.isEmpty,
         let secImage = UIImage(contentsOfFile: secondaryPngPath),
         let secCg = secImage.cgImage {
        cgSecondary = secCg
      }
      var cgTertiary: CGImage? = nil
      if !tertiaryPngPath.isEmpty,
         let terImage = UIImage(contentsOfFile: tertiaryPngPath),
         let terCg = terImage.cgImage {
        cgTertiary = terCg
      }

      let asset = AVAsset(url: inputURL)
      guard let videoTrack = asset.tracks(withMediaType: .video).first else {
        DispatchQueue.main.async { result(false) }
        return
      }

      let composition = AVMutableComposition()
      guard let compVideoTrack = composition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      ) else {
        DispatchQueue.main.async { result(false) }
        return
      }

      let timeRange = CMTimeRange(start: .zero, duration: asset.duration)
      do {
        try compVideoTrack.insertTimeRange(timeRange, of: videoTrack, at: .zero)
        if let audioTrack = asset.tracks(withMediaType: .audio).first,
           let compAudioTrack = composition.addMutableTrack(
             withMediaType: .audio,
             preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
          try compAudioTrack.insertTimeRange(timeRange, of: audioTrack, at: .zero)
        }
      } catch {
        DispatchQueue.main.async { result(false) }
        return
      }

      let naturalSize = videoTrack.naturalSize
      let baseRect = CGRect(origin: .zero, size: naturalSize).applying(videoTrack.preferredTransform)
      let baseIsPortrait = abs(baseRect.width) < abs(baseRect.height)
      let effectiveQuarterTurns: Int =
        ((quarterTurns == 1 || quarterTurns == 3) && !baseIsPortrait) ? 0 : quarterTurns
      let extraTransform: CGAffineTransform
      switch effectiveQuarterTurns {
      case 1:
        // landscapeLeft (phone top left): rotate portrait frame 90° CCW in y-down space.
        extraTransform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
      case 2:
        // portraitDown: rotate 180°.
        extraTransform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
      case 3:
        // landscapeRight (phone top right): rotate portrait frame 90° CW in y-down space.
        extraTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
      default:
        extraTransform = .identity
      }
      let combinedTransform = videoTrack.preferredTransform.concatenating(extraTransform)
      let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(combinedTransform)
      let rawW = CGFloat(max(16, Int(abs(transformedRect.width).rounded()) & ~1))
      let rawH = CGFloat(max(16, Int(abs(transformedRect.height).rounded()) & ~1))
      let rawRenderSize = CGSize(width: rawW, height: rawH)
      guard rawRenderSize.width > 0, rawRenderSize.height > 0 else {
        DispatchQueue.main.async { result(false) }
        return
      }

      var renderSize = rawRenderSize
      if let targetAspect = targetAspectRatio {
        let currentAspect = rawRenderSize.width / rawRenderSize.height
        if abs(currentAspect - targetAspect) > 0.015 {
          if targetAspect < currentAspect {
            let newW = CGFloat((Int((rawRenderSize.height * targetAspect).rounded()) & ~1))
            renderSize = CGSize(width: max(16.0, newW), height: rawRenderSize.height)
          } else {
            let newH = CGFloat((Int((rawRenderSize.width / targetAspect).rounded()) & ~1))
            renderSize = CGSize(width: rawRenderSize.width, height: max(16.0, newH))
          }
        }
      }
      let cropShiftX = (rawRenderSize.width - renderSize.width) / 2.0
      let cropShiftY = (rawRenderSize.height - renderSize.height) / 2.0

      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = timeRange
      let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compVideoTrack)
      let fixTransform = CGAffineTransform(
        a: combinedTransform.a,
        b: combinedTransform.b,
        c: combinedTransform.c,
        d: combinedTransform.d,
        tx: combinedTransform.tx - transformedRect.origin.x - cropShiftX,
        ty: combinedTransform.ty - transformedRect.origin.y - cropShiftY
      )
      layerInstruction.setTransform(fixTransform, at: .zero)
      instruction.layerInstructions = [layerInstruction]

      let videoComposition = AVMutableVideoComposition()
      videoComposition.renderSize = renderSize
      let nominalFps = videoTrack.nominalFrameRate > 0 ? Int32(videoTrack.nominalFrameRate.rounded()) : 30
      videoComposition.frameDuration = CMTime(value: 1, timescale: max(nominalFps, 1))
      videoComposition.instructions = [instruction]

      if cgWatermark != nil || cgSecondary != nil || cgTertiary != nil {
        let minDim = min(renderSize.width, renderSize.height)
        let maxMargin = minDim * 0.25
        let minMargin = min(8.0, maxMargin)
        let marginPx = min(max(minDim * marginFraction, minMargin), maxMargin)
        let targetScale = min(max(minDim / referenceWidth, 0.6), 6.0)

        func makeOverlayLayer(cgImg: CGImage, pos: String, padPx: CGFloat) -> CALayer {
          let bmpW = CGFloat(cgImg.width)
          let bmpH = CGFloat(cgImg.height)
          let safePadX = min(max(padPx, 0.0), max(0.0, (bmpW - 2.0) * 0.45))
          let safePadY = min(max(padPx, 0.0), max(0.0, (bmpH - 2.0) * 0.45))
          let contentW = max(1.0, bmpW - 2.0 * safePadX)
          let contentH = max(1.0, bmpH - 2.0 * safePadY)
          let maxAvailW = max(renderSize.width - 2.0 * marginPx, renderSize.width * 0.5)
          let maxAvailH = renderSize.height * 0.45
          let finalScale = max(min(targetScale, maxAvailW / contentW, maxAvailH / contentH), 0.05)
          let drawW = bmpW * finalScale
          let drawH = bmpH * finalScale
          let scaledPadX = safePadX * finalScale
          let scaledPadY = safePadY * finalScale

          let originX: CGFloat = (pos == "bottomRight" || pos == "topRight")
            ? (renderSize.width - marginPx - drawW + scaledPadX)
            : (marginPx - scaledPadX)
          let originY: CGFloat = (pos == "topLeft" || pos == "topRight")
            ? (renderSize.height - marginPx - drawH + scaledPadY)
            : (marginPx - scaledPadY)

          let layer = CALayer()
          layer.contents = cgImg
          layer.frame = CGRect(x: originX, y: originY, width: drawW, height: drawH)
          layer.contentsGravity = .resizeAspect
          return layer
        }

        let parentLayer = CALayer()
        parentLayer.frame = CGRect(origin: .zero, size: renderSize)
        let videoLayer = CALayer()
        videoLayer.frame = CGRect(origin: .zero, size: renderSize)
        parentLayer.addSublayer(videoLayer)
        if let cgWatermark = cgWatermark {
          parentLayer.addSublayer(makeOverlayLayer(cgImg: cgWatermark, pos: position, padPx: overlayPadPx))
        }
        if let cgSecondary = cgSecondary {
          parentLayer.addSublayer(makeOverlayLayer(cgImg: cgSecondary, pos: secondaryPosition, padPx: secondaryOverlayPadPx))
        }
        if let cgTertiary = cgTertiary {
          parentLayer.addSublayer(makeOverlayLayer(cgImg: cgTertiary, pos: tertiaryPosition, padPx: tertiaryOverlayPadPx))
        }

        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
          postProcessingAsVideoLayer: videoLayer,
          in: parentLayer
        )
      }

      try? FileManager.default.removeItem(at: outputURL)
      guard let exportSession = AVAssetExportSession(
        asset: composition,
        presetName: AVAssetExportPresetHighestQuality
      ) else {
        DispatchQueue.main.async { result(false) }
        return
      }
      exportSession.outputURL = outputURL
      exportSession.outputFileType = .mp4
      exportSession.videoComposition = videoComposition
      exportSession.exportAsynchronously {
        let ok = exportSession.status == .completed &&
          FileManager.default.fileExists(atPath: outputPath)
        DispatchQueue.main.async {
          result(ok)
        }
      }
    }
  }

  private func registerBackgroundTasks() {
    if #available(iOS 13.0, *) {
      BGTaskScheduler.shared.register(
        forTaskWithIdentifier: dailyReminderRefreshTaskId,
        using: nil
      ) { [weak self] task in
        guard let refreshTask = task as? BGAppRefreshTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self?.handleDailyReminderRefresh(task: refreshTask)
      }
    }
  }

  private func scheduleDailyReminderBackgroundRefresh() {
    if #available(iOS 13.0, *) {
      let calendar = Calendar.current
      let now = Date()
      var targetComponents = calendar.dateComponents([.year, .month, .day], from: now)
      targetComponents.hour = 20
      targetComponents.minute = 30
      targetComponents.second = 0

      guard var targetDate = calendar.date(from: targetComponents) else { return }
      if targetDate <= now {
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: targetDate) else { return }
        targetDate = nextDay
      }

      let request = BGAppRefreshTaskRequest(identifier: dailyReminderRefreshTaskId)
      request.earliestBeginDate = targetDate
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        // BGTaskScheduler is unavailable on Simulator or when background refresh is restricted.
      }
    }
  }

  private func cancelDailyReminderBackgroundRefresh() {
    if #available(iOS 13.0, *) {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: dailyReminderRefreshTaskId)
    }
  }

  @available(iOS 13.0, *)
  private func handleDailyReminderRefresh(task: BGAppRefreshTask) {
    scheduleDailyReminderBackgroundRefresh()

    let stateLock = NSLock()
    var isCompleted = false
    var activeDataTask: URLSessionDataTask?

    func finishTask(success: Bool) {
      stateLock.lock()
      let shouldComplete = !isCompleted
      isCompleted = true
      stateLock.unlock()
      if shouldComplete {
        task.setTaskCompleted(success: success)
      }
    }

    task.expirationHandler = {
      stateLock.lock()
      let taskToCancel = activeDataTask
      activeDataTask = nil
      stateLock.unlock()
      taskToCancel?.cancel()
      finishTask(success: false)
    }

    let defaults = UserDefaults.standard
    let enabled = (defaults.object(forKey: "flutter.fulook_daily_reminder_enabled_v1") as? Bool) ?? true
    if !enabled {
      finishTask(success: true)
      return
    }

    let now = Date()
    let calendar = Calendar.current
    let hour = calendar.component(.hour, from: now)
    if hour >= 21 {
      // If iOS ran the refresh task at/after 21:00, schedule tomorrow's 21:00
      // reminder so daily reminders never stop when the user hasn't opened the app.
      if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
        let resolvedLang = defaults.string(forKey: "flutter.fulook_resolved_lang_v1") ?? "vi"
        let isEnglish = (resolvedLang != "vi")
        let content = UNMutableNotificationContent()
        content.title = isEnglish ? "Fulook Daily Check-in" : "Nhắc nhở hằng ngày từ Fulook"
        content.body = isEnglish
          ? "Open Fulook to review today’s field captures and plan tomorrow’s survey."
          : "Mở Fulook để xem lại ảnh khảo sát trong ngày và chuẩn bị cho ngày mai."
        content.sound = .default
        content.threadIdentifier = self.dailyReminderIdentifier
        var comps = calendar.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = 21
        comps.minute = 0
        comps.second = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: "2100", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req) { addError in
          finishTask(success: addError == nil)
        }
        return
      }
      finishTask(success: true)
      return
    }

    let isoFormatter = DateFormatter()
    isoFormatter.locale = Locale(identifier: "en_US_POSIX")
    isoFormatter.timeZone = calendar.timeZone
    isoFormatter.dateFormat = "yyyy-MM-dd"
    let todayIso = isoFormatter.string(from: now)

    let sentDate = defaults.string(forKey: "flutter.fulook_daily_reminder_sent_date_v1")
    if sentDate == todayIso {
      finishTask(success: true)
      return
    }

    let countDate = defaults.string(forKey: "flutter.fulook_daily_count_date_v1")
    var photoCount = 0
    var videoCount = 0
    if countDate == todayIso {
      photoCount = defaults.integer(forKey: "flutter.fulook_daily_photo_count_v1")
      videoCount = defaults.integer(forKey: "flutter.fulook_daily_video_count_v1")
    }
    if photoCount + videoCount > 0 {
      finishTask(success: true)
      return
    }

    guard
      let lat = readDouble(from: defaults, key: "flutter.fulook_cached_lat"),
      let lng = readDouble(from: defaults, key: "flutter.fulook_cached_lng"),
      let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: now)
    else {
      finishTask(success: true)
      return
    }

    let tomorrowIso = isoFormatter.string(from: tomorrowDate)
    let resolvedLang = defaults.string(forKey: "flutter.fulook_resolved_lang_v1") ?? "vi"
    let isEnglish = (resolvedLang != "vi")
    let cachedForecastLat = readDouble(from: defaults, key: "flutter.fulook_forecast_lat_v1")
    let cachedForecastLng = readDouble(from: defaults, key: "flutter.fulook_forecast_lng_v1")
    let sameForecastLocation = cachedForecastLat != nil && cachedForecastLng != nil &&
      abs(lat - cachedForecastLat!) < 0.05 && abs(lng - cachedForecastLng!) < 0.05
    let placeName = normalizePlaceName(
      defaults.string(forKey: "flutter.fulook_cached_address")
        ?? (sameForecastLocation ? defaults.string(forKey: "flutter.fulook_tomorrow_forecast_place_v1") : nil)
    )

    let posixLocale = Locale(identifier: "en_US_POSIX")
    var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
    components?.queryItems = [
      URLQueryItem(name: "latitude", value: String(format: "%.4f", locale: posixLocale, lat)),
      URLQueryItem(name: "longitude", value: String(format: "%.4f", locale: posixLocale, lng)),
      URLQueryItem(
        name: "daily",
        value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
      ),
      URLQueryItem(name: "timezone", value: "auto"),
      URLQueryItem(name: "forecast_days", value: "2"),
    ]

    guard let url = components?.url else {
      finishTask(success: false)
      return
    }

    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 4
    config.timeoutIntervalForResource = 4
    let session = URLSession(configuration: config)

    var request = URLRequest(url: url, timeoutInterval: 4)
    request.setValue("application/json", forHTTPHeaderField: "Accept")

    let dataTask = session.dataTask(with: request) { [weak self] data, response, error in
      defer { session.finishTasksAndInvalidate() }
      guard let self = self else {
        finishTask(success: false)
        return
      }

      if error != nil {
        finishTask(success: false)
        return
      }

      guard
        let httpResponse = response as? HTTPURLResponse,
        httpResponse.statusCode == 200,
        let data = data,
        let forecast = self.parseOpenMeteoForecast(data: data, targetIso: tomorrowIso)
      else {
        finishTask(success: false)
        return
      }

      defaults.set(tomorrowIso, forKey: "flutter.fulook_tomorrow_forecast_date_v1")
      defaults.set(forecast.tempMinC, forKey: "flutter.fulook_tomorrow_forecast_temp_min_v1")
      defaults.set(forecast.tempMaxC, forKey: "flutter.fulook_tomorrow_forecast_temp_max_v1")
      defaults.set(forecast.weatherCode, forKey: "flutter.fulook_tomorrow_forecast_code_v1")
      defaults.set(forecast.precipProbability, forKey: "flutter.fulook_tomorrow_forecast_precip_prob_v1")
      defaults.set(lat, forKey: "flutter.fulook_forecast_lat_v1")
      defaults.set(lng, forKey: "flutter.fulook_forecast_lng_v1")
      if let placeName = placeName, !placeName.isEmpty {
        defaults.set(placeName, forKey: "flutter.fulook_tomorrow_forecast_place_v1")
      } else {
        defaults.removeObject(forKey: "flutter.fulook_tomorrow_forecast_place_v1")
      }

      let copy = self.buildWeatherNotificationCopy(
        tomorrowIso: tomorrowIso,
        tempMinC: forecast.tempMinC,
        tempMaxC: forecast.tempMaxC,
        weatherCode: forecast.weatherCode,
        precipProbability: forecast.precipProbability,
        placeName: placeName,
        isEnglish: isEnglish
      )

      let content = UNMutableNotificationContent()
      content.title = copy.title
      content.body = copy.body
      content.sound = .default
      content.threadIdentifier = self.dailyReminderIdentifier

      var triggerComponents = calendar.dateComponents([.year, .month, .day], from: now)
      triggerComponents.hour = 21
      triggerComponents.minute = 0
      triggerComponents.second = 0

      let trigger = UNCalendarNotificationTrigger(dateMatching: triggerComponents, repeats: false)
      let notificationRequest = UNNotificationRequest(
        identifier: "2100",
        content: content,
        trigger: trigger
      )

      UNUserNotificationCenter.current().add(notificationRequest) { addError in
        finishTask(success: addError == nil)
      }
    }

    stateLock.lock()
    if !isCompleted {
      activeDataTask = dataTask
      stateLock.unlock()
      dataTask.resume()
    } else {
      stateLock.unlock()
      session.invalidateAndCancel()
    }
  }

  private func readDouble(from defaults: UserDefaults, key: String) -> Double? {
    if let val = defaults.object(forKey: key) as? Double {
      return val
    }
    if let num = defaults.object(forKey: key) as? NSNumber {
      return num.doubleValue
    }
    return nil
  }

  private func normalizePlaceName(_ raw: String?) -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    let parts = trimmed
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    if parts.isEmpty { return nil }
    if parts.count <= 2 { return parts.joined(separator: ", ") }
    return "\(parts[parts.count - 2]), \(parts[parts.count - 1])"
  }

  private func parseOpenMeteoForecast(
    data: Data,
    targetIso: String
  ) -> (tempMinC: Double, tempMaxC: Double, weatherCode: Int, precipProbability: Int)? {
    guard
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let daily = json["daily"] as? [String: Any],
      let times = daily["time"] as? [Any],
      let codes = daily["weather_code"] as? [Any],
      let maxTemps = daily["temperature_2m_max"] as? [Any],
      let minTemps = daily["temperature_2m_min"] as? [Any],
      let idx = times.firstIndex(where: { ($0 as? String) == targetIso }),
      idx < codes.count,
      idx < maxTemps.count,
      idx < minTemps.count,
      let codeNum = codes[idx] as? NSNumber,
      let maxNum = maxTemps[idx] as? NSNumber,
      let minNum = minTemps[idx] as? NSNumber
    else {
      return nil
    }

    var precip = 0
    if let precipProbs = daily["precipitation_probability_max"] as? [Any],
       idx < precipProbs.count,
       let pNum = precipProbs[idx] as? NSNumber {
      precip = min(max(Int(pNum.doubleValue.rounded()), 0), 100)
    }

    return (
      tempMinC: minNum.doubleValue,
      tempMaxC: maxNum.doubleValue,
      weatherCode: codeNum.intValue,
      precipProbability: precip
    )
  }

  private func buildWeatherNotificationCopy(
    tomorrowIso: String,
    tempMinC: Double,
    tempMaxC: Double,
    weatherCode: Int,
    precipProbability: Int,
    placeName: String?,
    isEnglish: Bool
  ) -> (title: String, body: String) {
    let parts = tomorrowIso.split(separator: "-")
    let ddMm = parts.count == 3 ? "\(parts[2])/\(parts[1])" : tomorrowIso
    let emoji = emojiForWmoCode(weatherCode)
    let desc = describeWmoCode(weatherCode, isEnglish: isEnglish).lowercased()
    let tip = buildZaloTip(
      weatherCode: weatherCode,
      precipProbability: precipProbability,
      tempMinC: tempMinC,
      tempMaxC: tempMaxC,
      isEnglish: isEnglish
    )
    let minT = Int(tempMinC.rounded())
    let maxT = Int(tempMaxC.rounded())

    if isEnglish {
      let placeSuffix = (placeName != nil && !placeName!.isEmpty) ? " in \(placeName!)" : ""
      return (
        title: "\(emoji) Tomorrow's Forecast (\(ddMm))",
        body: "Tomorrow's forecast (\(ddMm))\(placeSuffix): \(minT)°C – \(maxT)°C, \(desc), \(precipProbability)% chance of rain. \(tip)"
      )
    }

    let placeSuffix = (placeName != nil && !placeName!.isEmpty) ? " tại \(placeName!)" : ""
    return (
      title: "\(emoji) Dự báo ngày mai (\(ddMm))",
      body: "Dự báo ngày mai (\(ddMm))\(placeSuffix): \(minT)°C – \(maxT)°C, \(desc), khả năng mưa \(precipProbability)%. \(tip)"
    )
  }

  private func describeWmoCode(_ code: Int, isEnglish: Bool) -> String {
    if isEnglish {
      switch code {
      case 0: return "Clear and sunny"
      case 1: return "Mostly clear, light sun"
      case 2: return "Partly cloudy"
      case 3: return "Overcast"
      case 45, 48: return "Foggy"
      case 51, 53, 55: return "Light drizzle"
      case 56, 57: return "Freezing drizzle"
      case 61, 63: return "Moderate rain"
      case 65: return "Heavy rain"
      case 66, 67: return "Freezing rain"
      case 71...77: return "Snowfall"
      case 80...82: return "Scattered showers"
      case 85, 86: return "Snow showers"
      case 95: return "Thunderstorm"
      case 96, 99: return "Thunderstorm with strong winds"
      default: return "Changing weather"
      }
    }

    switch code {
    case 0: return "Trời quang nắng đẹp"
    case 1: return "Ít mây, nắng nhẹ"
    case 2: return "Có mây rải rác"
    case 3: return "Nhiều mây"
    case 45, 48: return "Có sương mù"
    case 51, 53, 55: return "Mưa phùn nhẹ"
    case 56, 57: return "Mưa phùn lạnh"
    case 61, 63: return "Có mưa vừa"
    case 65: return "Mưa to"
    case 66, 67: return "Mưa lạnh"
    case 71...77: return "Có tuyết rơi"
    case 80...82: return "Mưa rào rải rác"
    case 85, 86: return "Mưa tuyết"
    case 95: return "Có giông"
    case 96, 99: return "Mưa giông kèm gió mạnh"
    default: return "Thời tiết chuyển biến"
    }
  }

  private func emojiForWmoCode(_ code: Int) -> String {
    if code == 0 || code == 1 { return "☀️" }
    if code == 2 { return "⛅" }
    if code == 3 { return "☁️" }
    if code == 45 || code == 48 { return "🌫️" }
    if (51...57).contains(code) { return "🌦️" }
    if (61...67).contains(code) { return "🌧️" }
    if (71...77).contains(code) || code == 85 || code == 86 { return "❄️" }
    if (80...82).contains(code) { return "🌦️" }
    if code >= 95 { return "⛈️" }
    return "🌤️"
  }

  private func buildZaloTip(
    weatherCode: Int,
    precipProbability: Int,
    tempMinC: Double,
    tempMaxC: Double,
    isEnglish: Bool
  ) -> String {
    if isEnglish {
      if weatherCode >= 95 {
        return "Thunderstorms possible tomorrow (\(precipProbability)%), bring a raincoat and stay clear of tall trees!"
      }
      if precipProbability >= 60 || (61...67).contains(weatherCode) || (80...82).contains(weatherCode) {
        return "\(precipProbability)% chance of rain — pack an umbrella or raincoat before heading out!"
      }
      if precipProbability >= 35 || (51...57).contains(weatherCode) {
        return "Light rain possible (\(precipProbability)%), carrying a small umbrella is a good idea!"
      }
      if tempMinC <= 16 {
        return "Chilly morning (\(Int(tempMinC.rounded()))°C), remember to wear an extra layer!"
      }
      if tempMaxC >= 34 {
        return "Quite hot tomorrow (up to \(Int(tempMaxC.rounded()))°C), stay hydrated and wear sunscreen!"
      }
      if weatherCode == 0 || weatherCode == 1 {
        return "Ideal weather to head outside and capture a few moments with Fulook!"
      }
      return "Have a great day tomorrow and don't forget to capture your favorite moments!"
    }

    if weatherCode >= 95 {
      return "Mai có khả năng giông (\(precipProbability)%), ra ngoài nhớ mang áo mưa và tránh đứng dưới cây cao nhé!"
    }
    if precipProbability >= 60 || (61...67).contains(weatherCode) || (80...82).contains(weatherCode) {
      return "Khả năng mưa \(precipProbability)%, nhớ bỏ sẵn ô/áo mưa trong túi trước khi đi làm nhé!"
    }
    if precipProbability >= 35 || (51...57).contains(weatherCode) {
      return "Có thể có mưa nhẹ (\(precipProbability)%), mang theo chiếc ô nhỏ cho yên tâm nha!"
    }
    if tempMinC <= 16 {
      return "Sáng sớm khá lạnh (\(Int(tempMinC.rounded()))°C), nhớ mặc thêm áo ấm nhé!"
    }
    if tempMaxC >= 34 {
      return "Trời khá nắng nóng (tới \(Int(tempMaxC.rounded()))°C), nhớ uống đủ nước và chống nắng nha!"
    }
    if weatherCode == 0 || weatherCode == 1 {
      return "Thời tiết đẹp lý tưởng để ra ngoài và lưu lại vài khoảnh khắc cùng Fulook đó!"
    }
    return "Chúc bạn ngày mai thật nhiều năng lượng và đừng quên lưu lại khoảnh khắc đẹp nhé!"
  }

  // MARK: - iOS Native Parity Bridges (Network, Media Picker, Geocoder, Audio, Integrity, StoreKit 2, Sensors)

  private func registerNetworkChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: networkChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "isOnline" {
        result(self?.isNetworkOnline ?? true)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerAudioChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: audioChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "playShutter":
        AudioServicesPlaySystemSound(1108)
        result(nil)
      case "playTick":
        let now = CACurrentMediaTime()
        if let self = self, (now - self.lastTickSoundTime) >= 0.025 {
          self.lastTickSoundTime = now
          AudioServicesPlaySystemSound(1104)
        }
        result(nil)
      case "resetAudioSession":
        DispatchQueue.global(qos: .userInitiated).async {
          let session = AVAudioSession.sharedInstance()
          try? session.setCategory(.ambient, options: [.mixWithOthers])
          try? session.setActive(false, options: [.notifyOthersOnDeactivation])
          DispatchQueue.main.async { result(nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerCameraLensChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: cameraLensChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "getAppVersion":
        let info = Bundle.main.infoDictionary
        let versionName = (info?["CFBundleShortVersionString"] as? String) ?? "1.0.5"
        let buildStr = (info?["CFBundleVersion"] as? String) ?? "15"
        result("\(versionName)+\(buildStr)")
      case "consumeLaunchMode":
        let mode = AppDelegate.pendingLaunchMode
        AppDelegate.pendingLaunchMode = nil
        result(mode)
      case "setKeepScreenOn":
        let enabled = ((call.arguments as? [String: Any])?["enabled"] as? Bool) ?? false
        DispatchQueue.main.async {
          AppDelegate.desiredKeepScreenOn = enabled
          let hasActiveScene = UIApplication.shared.connectedScenes.contains {
            $0.activationState == .foregroundActive
          }
          let isForeground = hasActiveScene || UIApplication.shared.applicationState == .active
          AppDelegate.syncIdleTimer(active: isForeground)
          result(nil)
        }
      case "setGlobalScreenGuard":
        let secure = ((call.arguments as? [String: Any])?["secure"] as? Bool) ?? false
        DispatchQueue.main.async { [weak self] in
          self?.setGlobalScreenGuard(enabled: secure)
          result(nil)
        }
      case "setSecureScreen":
        let secure = ((call.arguments as? [String: Any])?["secure"] as? Bool) ?? false
        DispatchQueue.main.async { [weak self] in
          self?.setLocalScreenSecure(enabled: secure)
          result(nil)
        }
      case "setWindowBrightness":
        let brightness = ((call.arguments as? [String: Any])?["brightness"] as? NSNumber)?.doubleValue ?? -1.0
        DispatchQueue.main.async { [weak self] in
          guard let self = self else {
            result(nil)
            return
          }
          if brightness < 0.0 {
            if let prev = self.savedScreenBrightness {
              UIScreen.main.brightness = prev
              self.savedScreenBrightness = nil
            }
          } else {
            if self.savedScreenBrightness == nil {
              self.savedScreenBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = CGFloat(min(max(brightness, 0.05), 1.0))
          }
          result(nil)
        }
      case "openExternalUrl":
        let rawUrl = ((call.arguments as? [String: Any])?["url"] as? String)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallbackUrl = ((call.arguments as? [String: Any])?["fallbackUrl"] as? String)?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        DispatchQueue.main.async {
          let openFallback: () -> Void = {
            if !fallbackUrl.isEmpty, let fb = URL(string: fallbackUrl) {
              UIApplication.shared.open(fb, options: [:]) { ok in result(ok) }
            } else {
              result(false)
            }
          }
          if !rawUrl.isEmpty, let url = URL(string: rawUrl) {
            UIApplication.shared.open(url, options: [:]) { ok in
              if ok {
                result(true)
              } else {
                openFallback()
              }
            }
          } else {
            openFallback()
          }
        }
      case "extractVideoFrame":
        self.handleExtractVideoFrame(call: call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleExtractVideoFrame(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let videoPath = (args["videoPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !videoPath.isEmpty else {
      result(nil)
      return
    }
    let positionMs = max(0, (args["positionMs"] as? NSNumber)?.intValue ?? 0)
    let maxWidth = (args["maxWidth"] as? NSNumber)?.intValue

    DispatchQueue.global(qos: .userInitiated).async {
      let url = URL(fileURLWithPath: videoPath)
      guard FileManager.default.fileExists(atPath: videoPath) else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      let asset = AVURLAsset(url: url)
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      if let mw = maxWidth, mw > 0 {
        let clamped = CGFloat(min(max(mw, 64), 4096))
        generator.maximumSize = CGSize(width: clamped, height: clamped)
      }
      let tolerance = positionMs > 0
        ? CMTime(value: 150, timescale: 1000)
        : CMTime(value: 500, timescale: 1000)
      generator.requestedTimeToleranceBefore = tolerance
      generator.requestedTimeToleranceAfter = tolerance
      let requestedTime = CMTime(value: CMTimeValue(positionMs), timescale: 1000)
      do {
        let cgImage = try generator.copyCGImage(at: requestedTime, actualTime: nil)
        let uiImage = UIImage(cgImage: cgImage)
        if let jpegData = uiImage.jpegData(compressionQuality: 0.88), !jpegData.isEmpty {
          DispatchQueue.main.async {
            result(FlutterStandardTypedData(bytes: jpegData))
          }
        } else {
          DispatchQueue.main.async { result(nil) }
        }
      } catch {
        DispatchQueue.main.async { result(nil) }
      }
    }
  }

  private func registerImageEncodeChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: imageEncodeChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "encodeRgbaToJpeg":
        self.handleEncodeRgbaToJpeg(call: call, result: result)
      case "compositePhotoWithOverlay":
        self.handleCompositePhotoWithOverlay(call: call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func makeCgImageFromRgba(data: Data, width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0, data.count >= width * height * 4 else { return nil }
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    )
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo,
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    )
  }

  private func encodeCgImageToJpeg(
    _ cgImage: CGImage,
    quality: Int,
    metadata: [CFString: Any]? = nil
  ) -> Data? {
    let outData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(
      outData as CFMutableData,
      UTType.jpeg.identifier as CFString,
      1,
      nil
    ) else {
      return nil
    }
    var props: [CFString: Any] = metadata ?? [:]
    props[kCGImageDestinationLossyCompressionQuality] = Double(min(max(quality, 50), 100)) / 100.0
    CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return outData as Data
  }

  private func handleEncodeRgbaToJpeg(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let rgbaTyped = args["rgbaBytes"] as? FlutterStandardTypedData,
          let width = (args["width"] as? NSNumber)?.intValue,
          let height = (args["height"] as? NSNumber)?.intValue,
          width > 0, height > 0 else {
      result(nil)
      return
    }
    let quality = min(max((args["quality"] as? NSNumber)?.intValue ?? 92, 50), 100)
    let outputPath = (args["outputPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let rgbaData = rgbaTyped.data

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self,
            let cgImg = self.makeCgImageFromRgba(data: rgbaData, width: width, height: height),
            let jpegData = self.encodeCgImageToJpeg(cgImg, quality: quality) else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      if let outPath = outputPath, !outPath.isEmpty {
        do {
          let outUrl = URL(fileURLWithPath: outPath)
          try FileManager.default.createDirectory(
            at: outUrl.deletingLastPathComponent(),
            withIntermediateDirectories: true
          )
          try jpegData.write(to: outUrl, options: .atomic)
          DispatchQueue.main.async { result(outPath) }
        } catch {
          DispatchQueue.main.async { result(nil) }
        }
      } else {
        DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: jpegData)) }
      }
    }
  }

  private func handleCompositePhotoWithOverlay(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let photoTyped = args["photoBytes"] as? FlutterStandardTypedData,
          !photoTyped.data.isEmpty else {
      result(nil)
      return
    }
    let photoData = photoTyped.data
    let overlayLayers = args["overlayLayers"] as? [[String: Any]]
    let quarterTurns = (args["quarterTurns"] as? NSNumber)?.intValue ?? 0
    let mirror = (args["mirror"] as? Bool) ?? false
    let targetRatioRaw = (args["targetRatio"] as? NSNumber)?.doubleValue
    let exactOutputAspectRaw = (args["exactOutputAspectRatio"] as? NSNumber)?.doubleValue
    let colorMatrixList = (args["colorMatrix"] as? [NSNumber])?.map { $0.doubleValue }
    let quality = min(max((args["quality"] as? NSNumber)?.intValue ?? 92, 50), 100)
    let gpsLat = (args["gpsLatitude"] as? NSNumber)?.doubleValue
    let gpsLng = (args["gpsLongitude"] as? NSNumber)?.doubleValue
    let gpsAlt = (args["gpsAltitude"] as? NSNumber)?.doubleValue
    let gpsDir = (args["gpsDirection"] as? NSNumber)?.doubleValue

    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self = self else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      autoreleasepool {
        guard let imgSource = CGImageSourceCreateWithData(photoData as CFData, nil) else {
          DispatchQueue.main.async { result(nil) }
          return
        }

        // Preserve original EXIF/TIFF/Maker metadata and bake upright orientation.
        var metadata = (CGImageSourceCopyPropertiesAtIndex(imgSource, 0, nil) as? [CFString: Any]) ?? [:]
        metadata[kCGImagePropertyOrientation] = 1
        if var tiff = metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
          tiff[kCGImagePropertyTIFFOrientation] = 1
          metadata[kCGImagePropertyTIFFDictionary] = tiff
        }

        let thumbOpts: [CFString: Any] = [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 4096,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var baseCg = CGImageSourceCreateThumbnailAtIndex(imgSource, 0, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(imgSource, 0, nil) else {
          DispatchQueue.main.async { result(nil) }
          return
        }

        // Apply optional extra quarterTurns (matching Android: extraRotDeg = ((-quarterTurns % 4) * 90))
        // and horizontal mirror.
        let normTurns = ((quarterTurns % 4) + 4) % 4
        if normTurns != 0 || mirror {
          let srcW = CGFloat(baseCg.width)
          let srcH = CGFloat(baseCg.height)
          let swap = (normTurns == 1 || normTurns == 3)
          let rotW = Int(swap ? srcH : srcW)
          let rotH = Int(swap ? srcW : srcH)
          let cs = CGColorSpaceCreateDeviceRGB()
          let bi = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
          )
          if let rotCtx = CGContext(
            data: nil,
            width: rotW,
            height: rotH,
            bitsPerComponent: 8,
            bytesPerRow: rotW * 4,
            space: cs,
            bitmapInfo: bi.rawValue
          ) {
            rotCtx.interpolationQuality = .high
            rotCtx.translateBy(x: CGFloat(rotW) / 2.0, y: CGFloat(rotH) / 2.0)
            if mirror {
              rotCtx.scaleBy(x: -1.0, y: 1.0)
            }
            if normTurns != 0 {
              // CoreGraphics rotates counter-clockwise for positive radians,
              // matching Flutter's -appliedTurns * pi/2 in screen coords -> +normTurns * pi/2 in CG.
              rotCtx.rotate(by: CGFloat(normTurns) * (.pi / 2.0))
            }
            rotCtx.draw(baseCg, in: CGRect(x: -srcW / 2.0, y: -srcH / 2.0, width: srcW, height: srcH))
            if let rotated = rotCtx.makeImage() {
              baseCg = rotated
            }
          }
        }

        // Center crop to exactOutputAspectRatio (Fold/Tablet) or targetRatio when requested.
        let bw = baseCg.width
        let bh = baseCg.height
        var cropRect = CGRect(x: 0, y: 0, width: bw, height: bh)
        let resolvedEffectiveRatio: Double?
        if let exact = exactOutputAspectRaw, exact.isFinite, exact >= 0.25, exact <= 4.0 {
          resolvedEffectiveRatio = exact
        } else if let tr = targetRatioRaw, tr.isFinite, tr > 0.0 {
          let isLandscape = bw > bh
          resolvedEffectiveRatio = isLandscape ? (1.0 / tr) : tr
        } else {
          resolvedEffectiveRatio = nil
        }
        if let effectiveRatio = resolvedEffectiveRatio {
          let curRatio = Double(bw) / Double(max(1, bh))
          if abs(curRatio - effectiveRatio) > 0.01 {
            if curRatio > effectiveRatio {
              let cw = max(1, min(bw, Int((Double(bh) * effectiveRatio).rounded())))
              let cx = max(0, (bw - cw) / 2)
              cropRect = CGRect(x: cx, y: 0, width: cw, height: bh)
            } else {
              let ch = max(1, min(bh, Int((Double(bw) / effectiveRatio).rounded())))
              let cy = max(0, (bh - ch) / 2)
              cropRect = CGRect(x: 0, y: cy, width: bw, height: ch)
            }
            if let cropped = baseCg.cropping(to: cropRect) {
              baseCg = cropped
            }
          }
        }

        // Apply optional 4x5 colorMatrix via CoreImage CIColorMatrix.
        if let m = colorMatrixList, m.count == 20 {
          let ciInput = CIImage(cgImage: baseCg)
          if let filter = CIFilter(name: "CIColorMatrix") {
            filter.setValue(ciInput, forKey: kCIInputImageKey)
            filter.setValue(CIVector(x: CGFloat(m[0]), y: CGFloat(m[1]), z: CGFloat(m[2]), w: CGFloat(m[3])), forKey: "inputRVector")
            filter.setValue(CIVector(x: CGFloat(m[5]), y: CGFloat(m[6]), z: CGFloat(m[7]), w: CGFloat(m[8])), forKey: "inputGVector")
            filter.setValue(CIVector(x: CGFloat(m[10]), y: CGFloat(m[11]), z: CGFloat(m[12]), w: CGFloat(m[13])), forKey: "inputBVector")
            filter.setValue(CIVector(x: CGFloat(m[15]), y: CGFloat(m[16]), z: CGFloat(m[17]), w: CGFloat(m[18])), forKey: "inputAVector")
            filter.setValue(
              CIVector(
                x: CGFloat(m[4] / 255.0),
                y: CGFloat(m[9] / 255.0),
                z: CGFloat(m[14] / 255.0),
                w: CGFloat(m[19] / 255.0)
              ),
              forKey: "inputBiasVector"
            )
            if let ciOut = filter.outputImage {
              if let filteredCg = self.srgbCiContext.createCGImage(ciOut, from: ciInput.extent) {
                baseCg = filteredCg
              }
            }
          }
        }

        let outW = baseCg.width
        let outH = baseCg.height
        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGBitmapInfo(
          rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        guard let ctx = CGContext(
          data: nil,
          width: outW,
          height: outH,
          bitsPerComponent: 8,
          bytesPerRow: outW * 4,
          space: cs,
          bitmapInfo: bi.rawValue
        ) else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        ctx.interpolationQuality = .high
        ctx.draw(baseCg, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // Composite normalized top-left RGBA overlay layers onto upright bottom-left CGContext.
        if let layers = overlayLayers {
          let wF = CGFloat(outW)
          let hF = CGFloat(outH)
          for layer in layers {
            guard let rgbaTyped = layer["rgba"] as? FlutterStandardTypedData,
                  let lw = (layer["width"] as? NSNumber)?.intValue,
                  let lh = (layer["height"] as? NSNumber)?.intValue,
                  lw > 0, lh > 0,
                  let layerCg = self.makeCgImageFromRgba(data: rgbaTyped.data, width: lw, height: lh) else {
              continue
            }
            let lFrac = CGFloat((layer["left"] as? NSNumber)?.doubleValue ?? 0.0)
            let tFrac = CGFloat((layer["top"] as? NSNumber)?.doubleValue ?? 0.0)
            let rFrac = CGFloat((layer["right"] as? NSNumber)?.doubleValue ?? 1.0)
            let bFrac = CGFloat((layer["bottom"] as? NSNumber)?.doubleValue ?? 1.0)
            let dstRect = CGRect(
              x: lFrac * wF,
              y: (1.0 - bFrac) * hF,
              width: max(1.0, (rFrac - lFrac) * wF),
              height: max(1.0, (bFrac - tFrac) * hF)
            )
            ctx.draw(layerCg, in: dstRect)
          }
        }

        guard let finalCg = ctx.makeImage() else {
          DispatchQueue.main.async { result(nil) }
          return
        }

        // Write GPS EXIF tags when valid coordinates are provided.
        metadata[kCGImagePropertyPixelWidth] = outW
        metadata[kCGImagePropertyPixelHeight] = outH
        if let lat = gpsLat, let lng = gpsLng,
           lat.isFinite, lng.isFinite,
           lat >= -90.0, lat <= 90.0,
           lng >= -180.0, lng <= 180.0,
           !(lat == 0.0 && lng == 0.0) {
          var gpsDict = (metadata[kCGImagePropertyGPSDictionary] as? [CFString: Any]) ?? [:]
          gpsDict[kCGImagePropertyGPSLatitude] = abs(lat)
          gpsDict[kCGImagePropertyGPSLatitudeRef] = lat >= 0 ? "N" : "S"
          gpsDict[kCGImagePropertyGPSLongitude] = abs(lng)
          gpsDict[kCGImagePropertyGPSLongitudeRef] = lng >= 0 ? "E" : "W"
          if let alt = gpsAlt, alt.isFinite {
            gpsDict[kCGImagePropertyGPSAltitude] = abs(alt)
            gpsDict[kCGImagePropertyGPSAltitudeRef] = alt >= 0 ? 0 : 1
          }
          if let dir = gpsDir, dir.isFinite {
            let normDir = (dir.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
            gpsDict[kCGImagePropertyGPSImgDirection] = normDir
            gpsDict[kCGImagePropertyGPSImgDirectionRef] = "T"
          }
          metadata[kCGImagePropertyGPSDictionary] = gpsDict
        }

        if let jpegData = self.encodeCgImageToJpeg(finalCg, quality: quality, metadata: metadata) {
          DispatchQueue.main.async {
            result(FlutterStandardTypedData(bytes: jpegData))
          }
        } else {
          DispatchQueue.main.async { result(nil) }
        }
      }
    }
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  private func registerMediaPickerChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: mediaPickerChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      guard call.method == "pickImageBytes" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      let preserveMetadata = (args?["preserveMetadata"] as? Bool) ?? false
      let requestedMax = (args?["maxBytes"] as? NSNumber)?.intValue ?? self.maxLogoPickerBytes
      let clampedMax = max(1024 * 1024, min(requestedMax, self.maxInspectPickerBytes))
      DispatchQueue.main.async {
        if let existing = self.pendingLogoPickerResult {
          existing(nil)
          self.pendingLogoPickerResult = nil
        }
        guard let presenter = self.topViewController() else {
          result(nil)
          return
        }
        self.pendingLogoPickerResult = result
        self.pendingLogoPickerPreserveMetadata = preserveMetadata
        self.pendingLogoPickerMaxBytes = clampedMax
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        if preserveMetadata {
          config.preferredAssetRepresentationMode = .current
        }
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        picker.presentationController?.delegate = self
        presenter.present(picker, animated: true)
      }
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard let callback = pendingLogoPickerResult else { return }
    pendingLogoPickerResult = nil
    pendingLogoPickerPreserveMetadata = false
    pendingLogoPickerMaxBytes = maxLogoPickerBytes
    callback(nil)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let callback = pendingLogoPickerResult else { return }
    let preserveMetadata = pendingLogoPickerPreserveMetadata
    let maxBytes = pendingLogoPickerMaxBytes
    pendingLogoPickerResult = nil
    pendingLogoPickerPreserveMetadata = false
    pendingLogoPickerMaxBytes = maxLogoPickerBytes

    guard let provider = results.first?.itemProvider,
          provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
      callback(nil)
      return
    }
    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
      guard let self = self, let rawData = data, !rawData.isEmpty else {
        DispatchQueue.main.async { callback(nil) }
        return
      }
      let isJpeg = rawData.count >= 2 && rawData[0] == 0xFF && rawData[1] == 0xD8
      let isPng = rawData.count >= 4 &&
        rawData[0] == 0x89 && rawData[1] == 0x50 && rawData[2] == 0x4E && rawData[3] == 0x47
      if preserveMetadata || isJpeg || isPng {
        DispatchQueue.main.async {
          if rawData.count > maxBytes {
            callback(FlutterError(
              code: "FILE_TOO_LARGE",
              message: "Image exceeds size limit",
              details: nil
            ))
          } else {
            callback(FlutterStandardTypedData(bytes: rawData))
          }
        }
        return
      }
      // Normalize HEIC/WebP logos to standard PNG (preserving transparency) or JPEG <= maxBytes
      var normalized: Data? = nil
      var tooLarge = false
      if let img = UIImage(data: rawData) {
        if let png = img.pngData(), png.count <= maxBytes {
          normalized = png
        } else if let jpg = img.jpegData(compressionQuality: 0.9), jpg.count <= maxBytes {
          normalized = jpg
        } else {
          tooLarge = true
        }
      } else if rawData.count <= maxBytes {
        normalized = rawData
      } else {
        tooLarge = true
      }
      DispatchQueue.main.async {
        if let bytes = normalized {
          callback(FlutterStandardTypedData(bytes: bytes))
        } else if tooLarge {
          callback(FlutterError(
            code: "FILE_TOO_LARGE",
            message: "Image exceeds size limit",
            details: nil
          ))
        } else {
          callback(nil)
        }
      }
    }
  }

  private func registerGeocoderChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: geocoderChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "reverseGeocode":
        guard let args = call.arguments as? [String: Any],
              let lat = (args["latitude"] as? NSNumber)?.doubleValue,
              let lng = (args["longitude"] as? NSNumber)?.doubleValue,
              lat.isFinite, lng.isFinite,
              lat >= -90.0, lat <= 90.0,
              lng >= -180.0, lng <= 180.0 else {
          result(nil)
          return
        }
        let loc = CLLocation(latitude: lat, longitude: lng)
        let resolvedLang = UserDefaults.standard.string(forKey: "flutter.fulook_resolved_lang_v1") ?? ""
        let localeIdByLang: [String: String] = [
          "vi": "vi_VN",
          "en": "en_US",
          "zh": "zh_CN",
          "ja": "ja_JP",
          "ko": "ko_KR",
          "fr": "fr_FR",
          "es": "es_ES",
        ]
        let preferredLocale: Locale = localeIdByLang[resolvedLang].map { Locale(identifier: $0) } ?? Locale.current
        // Use a dedicated CLGeocoder per request so overlapping refreshes never
        // cancel each other with kCLErrorGeocodeCanceled on iOS.
        let requestGeocoder = CLGeocoder()
        requestGeocoder.reverseGeocodeLocation(loc, preferredLocale: preferredLocale) { placemarks, _ in
          guard let list = placemarks, !list.isEmpty else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          let payload = Self.buildBestPlacemarkPayload(list)
          DispatchQueue.main.async { result(payload) }
        }

      case "fastLastKnownLocation":
        guard let loc = self.integrityLocationManager.location else {
          result(nil)
          return
        }
        let isMocked = loc.sourceInformation?.isSimulatedBySoftware ?? false
        let tsMs = Int64(loc.timestamp.timeIntervalSince1970 * 1000.0)
        result([
          "latitude": loc.coordinate.latitude,
          "longitude": loc.coordinate.longitude,
          "accuracy": loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : 0.0,
          "altitude": loc.altitude,
          "isMocked": isMocked,
          "timeMs": tsMs,
          "timestampMs": tsMs,
        ])

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func cleanGeoToken(_ raw: String?) -> String? {
    guard let raw = raw else { return nil }
    let trimmed = raw
      .replacingOccurrences(of: "\\S*\\+\\S*", with: "", options: .regularExpression)
      .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let lower = trimmed.lowercased()
    if lower == "unnamed road" || lower == "đường không tên" {
      return nil
    }
    return trimmed
  }

  private static func extractLeadingHouseNumber(from text: String) -> String? {
    let pattern = "^(?:Số\\s+)?(\\d+[A-Za-z0-9/\\-–]*)\\b"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return nil
    }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    guard let match = regex.firstMatch(in: text, options: [], range: range),
          match.numberOfRanges >= 2,
          let numRange = Range(match.range(at: 1), in: text) else {
      return nil
    }
    let token = String(text[numRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    return token.isEmpty ? nil : token
  }

  private static func buildBestPlacemarkPayload(_ placemarks: [CLPlacemark]) -> [String: Any?]? {
    guard !placemarks.isEmpty else { return nil }

    // Prefer a placemark with an explicit house number (subThoroughfare or numbered
    // postalAddress.street / name), then one with a thoroughfare, else first.
    let best = placemarks.first(where: { pm in
      cleanGeoToken(pm.subThoroughfare) != nil && cleanGeoToken(pm.thoroughfare) != nil
    }) ?? placemarks.first(where: { pm in
      if let street = cleanGeoToken(pm.postalAddress?.street),
         extractLeadingHouseNumber(from: street) != nil {
        return true
      }
      if let name = cleanGeoToken(pm.name),
         extractLeadingHouseNumber(from: name) != nil {
        return true
      }
      return false
    }) ?? placemarks.first(where: { pm in
      cleanGeoToken(pm.thoroughfare) != nil
    }) ?? placemarks.first!

    var houseNumber = cleanGeoToken(best.subThoroughfare)
    var road = cleanGeoToken(best.thoroughfare)
    let subLocality = cleanGeoToken(best.subLocality)
    let locality = cleanGeoToken(best.locality)
    let subAdminArea = cleanGeoToken(best.subAdministrativeArea)
    let adminArea = cleanGeoToken(best.administrativeArea)
    let featureName = cleanGeoToken(best.name)
    let postalCode = cleanGeoToken(best.postalCode)
    let postalStreet = cleanGeoToken(best.postalAddress?.street)

    // Apple Maps in Vietnam often places the house number inside `postalAddress.street`
    // (e.g. "42 Phố Vĩnh Phúc") or `pm.name` while leaving `subThoroughfare == nil`.
    if houseNumber == nil, let pStreet = postalStreet {
      let firstLine = pStreet.components(separatedBy: CharacterSet.newlines).first?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? pStreet
      if let extracted = extractLeadingHouseNumber(from: firstLine) {
        houseNumber = extracted
        if road == nil {
          let remainder = firstLine
            .replacingOccurrences(
              of: "^(?:Số\\s+)?\\d+[A-Za-z0-9/\\-–]*\\s*",
              with: "",
              options: [.regularExpression, .caseInsensitive]
            )
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
          if let cleanRem = cleanGeoToken(remainder), !cleanRem.isEmpty {
            road = cleanRem
          }
        }
      } else if road == nil {
        road = cleanGeoToken(firstLine)
      }
    }

    if houseNumber == nil, let feat = featureName {
      let matchesOther = [road, subLocality, locality, subAdminArea, adminArea, postalCode]
        .compactMap { $0?.lowercased() }
        .contains(feat.lowercased())
      if !matchesOther, feat.count <= 48, let extracted = extractLeadingHouseNumber(from: feat) {
        houseNumber = extracted
      }
    }

    var parts: [String] = []
    func addUniquePart(_ raw: String?) {
      guard let cleaned = cleanGeoToken(raw) else { return }
      for rawSeg in cleaned.split(separator: ",") {
        let token = String(rawSeg).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { continue }
        let lower = token.lowercased()
        if lower == "unnamed road" || lower == "đường không tên" { continue }
        let dup = parts.contains { existing in
          let ex = existing.lowercased()
          return ex == lower ||
            (lower.count >= 3 && ex.contains(lower)) ||
            (ex.count >= 3 && lower.contains(ex))
        }
        if !dup { parts.append(token) }
      }
    }

    let street: String?
    if let h = houseNumber, !h.isEmpty, let r = road, !r.isEmpty {
      street = r.lowercased().contains(h.lowercased()) ? r : "\(h) \(r)"
    } else if let r = road, !r.isEmpty {
      street = r
    } else if let h = houseNumber, !h.isEmpty {
      street = h
    } else {
      street = nil
    }

    addUniquePart(street)
    addUniquePart(subLocality)
    addUniquePart(locality)
    addUniquePart(subAdminArea)
    addUniquePart(adminArea)
    if parts.isEmpty, let feat = featureName {
      addUniquePart(feat)
    }

    let hasAdmin = subLocality != nil || locality != nil || subAdminArea != nil || adminArea != nil
    let filtered = (hasAdmin || parts.count >= 2)
      ? parts.filter {
          let l = $0.lowercased()
          return l != "việt nam" && l != "viet nam" && l != "vietnam"
        }
      : parts

    let formatted = filtered.isEmpty ? cleanGeoToken(best.country) : filtered.joined(separator: ", ")
    guard formatted != nil || houseNumber != nil || road != nil || subLocality != nil || locality != nil else {
      return nil
    }
    return [
      "houseNumber": houseNumber,
      "road": road,
      "subLocality": subLocality,
      "locality": locality,
      "subAdminArea": subAdminArea,
      "adminArea": adminArea,
      "featureName": featureName,
      "formatted": formatted,
    ]
  }

  private func registerIapEntitlementChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: iapEntitlementChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "getActiveEntitlements" else {
        result(FlutterMethodNotImplemented)
        return
      }
      Task {
        var activeIds = Set<String>()
        let now = Date()
        for await verification in StoreKit.Transaction.currentEntitlements {
          if case .verified(let tx) = verification {
            if tx.revocationDate != nil { continue }
            if let exp = tx.expirationDate, exp < now { continue }
            activeIds.insert(tx.productID)
          }
        }
        DispatchQueue.main.async {
          result([
            "supported": true,
            "verified": true,
            "productIds": Array(activeIds),
          ])
        }
      }
    }
  }

  private func getOrCreateKeychainHmacKey() -> Data? {
    let service = Bundle.main.bundleIdentifier ?? "com.fulook.fulook"
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: integrityKeychainAccount,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data, data.count == 32 {
      return data
    }

    var newKey = Data(count: 32)
    let genStatus = newKey.withUnsafeMutableBytes { buf -> Int32 in
      guard let base = buf.baseAddress else { return errSecParam }
      return SecRandomCopyBytes(kSecRandomDefault, 32, base)
    }
    guard genStatus == errSecSuccess else { return nil }

    let deleteQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: integrityKeychainAccount,
    ]
    SecItemDelete(deleteQuery as CFDictionary)

    let addQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: integrityKeychainAccount,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: newKey,
    ]
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    return addStatus == errSecSuccess ? newKey : nil
  }

  private func computeKeychainHmac(message: String) -> Data? {
    guard let keyData = getOrCreateKeychainHmacKey() else { return nil }
    let key = SymmetricKey(data: keyData)
    let code = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
    return Data(code)
  }

  private func hexToData(_ hex: String, minBytes: Int, maxBytes: Int) -> Data? {
    let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    guard clean.count % 2 == 0 else { return nil }
    let byteCount = clean.count / 2
    guard byteCount >= minBytes, byteCount <= maxBytes else { return nil }
    var bytes = Data(capacity: byteCount)
    var idx = clean.startIndex
    while idx < clean.endIndex {
      let next = clean.index(idx, offsetBy: 2)
      guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
      bytes.append(b)
      idx = next
    }
    return bytes
  }

  private func registerIntegrityChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: integrityChannelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "signHmacSha256":
        guard let message = (call.arguments as? [String: Any])?["message"] as? String else {
          result(nil)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let hex = self.computeKeychainHmac(message: message)?.map { String(format: "%02X", $0) }.joined()
          DispatchQueue.main.async { result(hex) }
        }

      case "verifyHmacSha256":
        guard let args = call.arguments as? [String: Any],
              let message = args["message"] as? String,
              let hmacHex = args["hmacHex"] as? String else {
          result(nil)
          return
        }
        let allowCompact = (args["allowCompactPrefix"] as? Bool) ?? false
        DispatchQueue.global(qos: .userInitiated).async {
          guard let expected = self.computeKeychainHmac(message: message),
                let actual = self.hexToData(hmacHex, minBytes: allowCompact ? 10 : 32, maxBytes: 32),
                actual.count <= expected.count else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          var diff: UInt8 = 0
          for i in 0..<actual.count {
            diff |= expected[i] ^ actual[i]
          }
          DispatchQueue.main.async { result(diff == 0) }
        }

      case "getIntegrityCapabilities":
        let available = self.getOrCreateKeychainHmacKey() != nil
        result([
          "keystoreAvailable": available,
          "algorithm": "HmacSHA256",
          "keyAlias": self.integrityKeychainAccount,
        ])

      case "checkDeviceTimeAndGpsIntegrity":
        DispatchQueue.global(qos: .utility).async { [weak self] in
          let locEnabled = CLLocationManager.locationServicesEnabled()
          DispatchQueue.main.async {
            let latest = self?.integrityLocationManager.location
            let isMock = latest?.sourceInformation?.isSimulatedBySoftware ?? false
            let fixMs: Int64 = latest.map { Int64($0.timestamp.timeIntervalSince1970 * 1000.0) } ?? 0
            // Avoid reporting the age of a stale cached fix as clock drift;
            // only report signed drift when fix timestamp is ahead of wall clock
            // (clock rolled backward) or within a fresh active fix window.
            let signedAgeSec: Int? = latest.map { Int(Date().timeIntervalSince($0.timestamp)) }
            let driftSec: Int? = signedAgeSec.flatMap { age in
              if age < -60 || (age >= 0 && age <= 30) { return age }
              return nil
            }
            result([
              "isAutoTimeEnabled": true,
              "isAutoTimeZoneEnabled": true,
              "isLocationEnabled": locEnabled,
              "isMockLocationDetected": isMock,
              "gpsTimeDriftSeconds": driftSec as Any,
              "gpsFixTimeMs": fixMs,
            ])
          }
        }

      case "openDateSettings", "openLocationSettings", "openDeveloperSettings":
        DispatchQueue.main.async {
          if let url = URL(string: UIApplication.openSettingsURLString),
             UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
          } else {
            result(false)
          }
        }

      case "openMapCoordinates":
        guard let args = call.arguments as? [String: Any],
              let lat = (args["lat"] as? NSNumber)?.doubleValue,
              let lng = (args["lng"] as? NSNumber)?.doubleValue,
              lat.isFinite, lng.isFinite else {
          result(false)
          return
        }
        let label = (args["label"] as? String) ?? "\(lat),\(lng)"
        var comps = URLComponents(string: "https://maps.apple.com/")
        comps?.queryItems = [
          URLQueryItem(name: "ll", value: "\(lat),\(lng)"),
          URLQueryItem(name: "q", value: label),
        ]
        DispatchQueue.main.async {
          if let url = comps?.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
          } else {
            result(false)
          }
        }

      case "openExternalUrl":
        guard let raw = ((call.arguments as? [String: Any])?["url"] as? String)?
          .trimmingCharacters(in: .whitespacesAndNewlines),
          let url = URL(string: raw),
          url.scheme?.lowercased() == "https" else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
          } else {
            result(false)
          }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerSensorChannels(messenger: FlutterBinaryMessenger) {
    let compassHandler = FulookCompassStreamHandler()
    self.compassStreamHandler = compassHandler
    FlutterEventChannel(name: compassChannelName, binaryMessenger: messenger)
      .setStreamHandler(compassHandler)

    let orientationHandler = FulookOrientationStreamHandler(motionHub: motionHub)
    orientationHandler.onQuarterTurnsChanged = { [weak compassHandler] qt in
      compassHandler?.updatePhysicalQuarterTurns(qt)
    }
    self.orientationStreamHandler = orientationHandler
    FlutterEventChannel(name: orientationChannelName, binaryMessenger: messenger)
      .setStreamHandler(orientationHandler)

    let levelHandler = FulookLevelStreamHandler(motionHub: motionHub)
    self.levelStreamHandler = levelHandler
    FlutterEventChannel(name: levelChannelName, binaryMessenger: messenger)
      .setStreamHandler(levelHandler)

    let envHandler = FulookEnvStreamHandler()
    self.envStreamHandler = envHandler
    FlutterEventChannel(name: envChannelName, binaryMessenger: messenger)
      .setStreamHandler(envHandler)

    let envCtrl = FlutterMethodChannel(name: envCtrlChannelName, binaryMessenger: messenger)
    envCtrl.setMethodCallHandler { [weak envHandler] call, result in
      if call.method == "getEnvironmentNow" {
        result(envHandler?.currentPayload() ?? [
          "pressureHpa": NSNull(),
          "pressureSource": NSNull(),
          "ambientTemperatureC": NSNull(),
          "temperatureC": NSNull(),
          "temperatureSource": NSNull(),
          "hasBarometer": CMAltimeter.isRelativeAltitudeAvailable(),
          "hasAmbientTemp": false,
        ])
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Single shared `CMMotionManager` hub (Apple recommends at most one instance
/// per process) driving both physical hardware orientation (works even when iOS
/// Portrait Orientation Lock is enabled) and the spirit level, while pausing
/// automatically when the app backgrounds.
private final class FulookMotionHub {
  private let motionManager = CMMotionManager()
  private var orientationHandler: ((Double, Double, Double) -> Void)?
  private var levelHandler: ((Double, Double, Double) -> Void)?
  private var isPausedForBackground = false
  private var bgObserver: NSObjectProtocol?
  private var fgObserver: NSObjectProtocol?

  init() {
    let nc = NotificationCenter.default
    bgObserver = nc.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.isPausedForBackground = true
      self?.stopUpdates()
    }
    fgObserver = nc.addObserver(
      forName: UIApplication.didBecomeActiveNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.isPausedForBackground = false
      self?.refreshUpdates()
    }
  }

  deinit {
    stopUpdates()
    if let obs = bgObserver { NotificationCenter.default.removeObserver(obs) }
    if let obs = fgObserver { NotificationCenter.default.removeObserver(obs) }
  }

  func setOrientationListener(_ handler: ((Double, Double, Double) -> Void)?) {
    orientationHandler = handler
    refreshUpdates()
  }

  func setLevelListener(_ handler: ((Double, Double, Double) -> Void)?) {
    levelHandler = handler
    refreshUpdates()
  }

  private func stopUpdates() {
    if motionManager.isDeviceMotionActive {
      motionManager.stopDeviceMotionUpdates()
    }
    if motionManager.isAccelerometerActive {
      motionManager.stopAccelerometerUpdates()
    }
  }

  private func refreshUpdates() {
    let hasOrientation = orientationHandler != nil
    let hasLevel = levelHandler != nil
    guard (hasOrientation || hasLevel) && !isPausedForBackground else {
      stopUpdates()
      return
    }
    let desiredInterval: TimeInterval = hasLevel ? 0.05 : 0.1
    if motionManager.isDeviceMotionAvailable {
      motionManager.deviceMotionUpdateInterval = desiredInterval
      if !motionManager.isDeviceMotionActive {
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
          guard let self = self, let g = motion?.gravity else { return }
          self.orientationHandler?(g.x, g.y, g.z)
          self.levelHandler?(g.x, g.y, g.z)
        }
      }
    } else if motionManager.isAccelerometerAvailable {
      motionManager.accelerometerUpdateInterval = desiredInterval
      if !motionManager.isAccelerometerActive {
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
          guard let self = self, let a = data?.acceleration else { return }
          self.orientationHandler?(a.x, a.y, a.z)
          self.levelHandler?(a.x, a.y, a.z)
        }
      }
    }
  }
}

/// Streams physical device quarter-turns (`0..3`, matching Android's
/// `com.fulook.fulook/orientation` hysteresis & flat-phone hold) directly from
/// CoreMotion gravity so landscape shooting works even when iOS Portrait Lock is ON.
private final class FulookOrientationStreamHandler: NSObject, FlutterStreamHandler {
  private let motionHub: FulookMotionHub
  private var sink: FlutterEventSink?
  private var lastQuarterTurns: Int?
  var onQuarterTurnsChanged: ((Int) -> Void)?

  init(motionHub: FulookMotionHub) {
    self.motionHub = motionHub
    super.init()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    if let existing = lastQuarterTurns {
      events(existing)
    }
    motionHub.setOrientationListener { [weak self] gx, gy, _ in
      self?.handleGravity(gx: gx, gy: gy)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    motionHub.setOrientationListener(nil)
    sink = nil
    return nil
  }

  private func handleGravity(gx: Double, gy: Double) {
    guard let sink = sink else { return }
    let xyNorm = hypot(gx, gy)
    if xyNorm < 0.35 {
      // Hold previous cardinal orientation while held nearly flat (e.g. doc scanning).
      if lastQuarterTurns == nil {
        lastQuarterTurns = 0
        sink(0)
        onQuarterTurnsChanged?(0)
      }
      return
    }
    // Maps iOS CoreMotion gravity to Android OrientationEventListener degrees 0..359:
    // 0° (gx=0, gy=-1) -> 0 (portraitUp)
    // 90° (gx=+1, gy=0) -> 3 (landscapeRight, notch on RIGHT)
    // 180° (gx=0, gy=+1) -> 2 (portraitDown)
    // 270° (gx=-1, gy=0) -> 1 (landscapeLeft, notch on LEFT)
    var angleDeg = atan2(gx, -gy) * 180.0 / .pi
    if angleDeg < 0 { angleDeg += 360.0 }
    let next = computeQuarterTurnsWithHysteresis(angleDeg: angleDeg, currentTurns: lastQuarterTurns)
    if next != lastQuarterTurns {
      lastQuarterTurns = next
      sink(next)
      onQuarterTurnsChanged?(next)
    }
  }

  private func computeQuarterTurnsWithHysteresis(angleDeg: Double, currentTurns: Int?) -> Int {
    let candidates: [(Int, Double)] = [
      (0, 0.0),    // portraitUp
      (3, 90.0),   // landscapeRight
      (2, 180.0),  // portraitDown
      (1, 270.0),  // landscapeLeft
    ]
    if currentTurns == nil {
      var bestTurns = 0
      var bestDist = 360.0
      for (turns, center) in candidates {
        let dist = angularDistance(angleDeg, center)
        if dist < bestDist {
          bestDist = dist
          bestTurns = turns
        }
      }
      return bestTurns
    }
    for (turns, center) in candidates {
      if turns == currentTurns { continue }
      if angularDistance(angleDeg, center) <= 30.0 {
        return turns
      }
    }
    return currentTurns!
  }

  private func angularDistance(_ a: Double, _ b: Double) -> Double {
    let diff = abs(a - b).truncatingRemainder(dividingBy: 360.0)
    return diff > 180.0 ? (360.0 - diff) : diff
  }
}

private final class FulookCompassStreamHandler: NSObject, FlutterStreamHandler, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var sink: FlutterEventSink?
  private var lastEmitTime: TimeInterval = 0
  private var orientationObserver: NSObjectProtocol?
  private var didBeginOrientationNotifications = false
  private var hasPhysicalQuarterTurns = false

  override init() {
    super.init()
    manager.delegate = self
    manager.headingFilter = 1.0
  }

  func updatePhysicalQuarterTurns(_ quarterTurns: Int) {
    hasPhysicalQuarterTurns = true
    switch quarterTurns {
    case 0:
      manager.headingOrientation = .portrait
    case 1:
      manager.headingOrientation = .landscapeLeft
    case 2:
      manager.headingOrientation = .portraitUpsideDown
    case 3:
      manager.headingOrientation = .landscapeRight
    default:
      break
    }
  }

  private func syncHeadingOrientation() {
    // Prefer CoreMotion physical orientation when active so compass heading
    // stays accurate in landscape even when iOS Portrait Orientation Lock is ON.
    guard !hasPhysicalQuarterTurns else { return }
    switch UIDevice.current.orientation {
    case .portrait:
      manager.headingOrientation = .portrait
    case .landscapeLeft:
      manager.headingOrientation = .landscapeLeft
    case .landscapeRight:
      manager.headingOrientation = .landscapeRight
    case .portraitUpsideDown:
      manager.headingOrientation = .portraitUpsideDown
    default:
      // Preserve last valid orientation when held flat (.faceUp / .faceDown)
      // or .unknown so compass heading stays stable during document scanning.
      break
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    guard CLLocationManager.headingAvailable() else {
      events(["hasHardware": false, "accuracy": -1])
      return nil
    }
    if !didBeginOrientationNotifications {
      UIDevice.current.beginGeneratingDeviceOrientationNotifications()
      didBeginOrientationNotifications = true
    }
    syncHeadingOrientation()
    orientationObserver = NotificationCenter.default.addObserver(
      forName: UIDevice.orientationDidChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.syncHeadingOrientation()
    }
    manager.startUpdatingHeading()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    manager.stopUpdatingHeading()
    if let obs = orientationObserver {
      NotificationCenter.default.removeObserver(obs)
      orientationObserver = nil
    }
    if didBeginOrientationNotifications {
      UIDevice.current.endGeneratingDeviceOrientationNotifications()
      didBeginOrientationNotifications = false
    }
    sink = nil
    return nil
  }

  func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
    guard let sink = sink else { return }
    let now = CACurrentMediaTime()
    if (now - lastEmitTime) < 0.1 { return }
    lastEmitTime = now

    let rawAcc = newHeading.headingAccuracy
    let accLevel: Int
    if rawAcc < 0 {
      accLevel = 0
    } else if rawAcc <= 15 {
      accLevel = 3
    } else if rawAcc <= 30 {
      accLevel = 2
    } else {
      accLevel = 1
    }
    let useTrue = newHeading.trueHeading >= 0
    let heading = useTrue ? newHeading.trueHeading : newHeading.magneticHeading
    sink([
      "heading": heading,
      "isTrueNorth": useTrue,
      "accuracy": accLevel,
      "hasHardware": true,
    ])
  }
}

private final class FulookLevelStreamHandler: NSObject, FlutterStreamHandler {
  private let motionHub: FulookMotionHub
  private var sink: FlutterEventSink?
  private var lastEmitTime: TimeInterval = 0
  private var lastStableRoll: Double = 0.0

  init(motionHub: FulookMotionHub) {
    self.motionHub = motionHub
    super.init()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    motionHub.setLevelListener { [weak self] gx, gy, gz in
      guard let self = self, let sink = self.sink else { return }
      let now = CACurrentMediaTime()
      if (now - self.lastEmitTime) < 0.05 { return }
      self.lastEmitTime = now

      // Negate iOS CMDeviceMotion.gravity (-g) to match Android Sensor.TYPE_GRAVITY (+g)
      // across all 3 axes so roll tilt direction and floor/ceiling pitch sign match identically.
      let ax = -gx
      let ay = -gy
      let az = -gz
      let xyNorm = sqrt(ax * ax + ay * ay)
      let rollDeg: Double
      if xyNorm >= 0.25 {
        let rollRad = atan2(ax, ay)
        var r = rollRad * 180.0 / .pi
        let nearestCardinal = (r / 90.0).rounded() * 90.0
        r -= nearestCardinal
        if r > 180.0 { r -= 360.0 }
        if r < -180.0 { r += 360.0 }
        self.lastStableRoll = r
        rollDeg = r
      } else {
        // Hold last stable roll when phone is nearly flat (gimbal lock zone)
        // so spirit level does not spin or fire stray haptics during flat scans.
        rollDeg = self.lastStableRoll
      }
      let pitchDeg = min(max(atan2(-az, xyNorm) * 180.0 / .pi, -90.0), 90.0)
      if rollDeg.isFinite && pitchDeg.isFinite {
        sink(["roll": rollDeg, "pitch": pitchDeg])
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    motionHub.setLevelListener(nil)
    sink = nil
    return nil
  }
}

private final class FulookEnvStreamHandler: NSObject, FlutterStreamHandler {
  private let altimeter = CMAltimeter()
  private var sink: FlutterEventSink?
  private var latestPressureHpa: Double?
  private var lastEmitTime: TimeInterval = 0

  func currentPayload() -> [String: Any] {
    let hasBaro = CMAltimeter.isRelativeAltitudeAvailable()
    let pressure = latestPressureHpa
    return [
      "pressureHpa": pressure ?? NSNull(),
      "pressureSource": pressure != nil ? "hardware_barometer" : NSNull(),
      "ambientTemperatureC": NSNull(),
      "temperatureC": NSNull(),
      "temperatureSource": NSNull(),
      "hasBarometer": hasBaro,
      "hasAmbientTemp": false,
    ]
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    events(currentPayload())
    guard CMAltimeter.isRelativeAltitudeAvailable() else { return nil }
    altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
      guard let self = self, let data = data else { return }
      let hpa = data.pressure.doubleValue * 10.0
      guard hpa.isFinite, hpa >= 300.0, hpa <= 1200.0 else { return }
      let newlyPopulated = (self.latestPressureHpa == nil)
      self.latestPressureHpa = hpa
      let now = CACurrentMediaTime()
      if newlyPopulated || (now - self.lastEmitTime) >= 2.0 {
        self.lastEmitTime = now
        self.sink?(self.currentPayload())
      }
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    altimeter.stopRelativeAltitudeUpdates()
    sink = nil
    return nil
  }
}

private extension UIViewController {
  @objc func fulook_present(
    _ viewControllerToPresent: UIViewController,
    animated flag: Bool,
    completion: (() -> Void)? = nil
  ) {
    // Public-API silent suppression of iOS's built-in "You have changed the icon"
    // confirmation UIAlertController (title == nil && message == nil) ONLY while
    // AppDelegate is actively performing a seasonal alternate-icon update.
    if AppDelegate.isSuppressingAlternateIconAlert,
       let alert = viewControllerToPresent as? UIAlertController,
       alert.preferredStyle == .alert,
       alert.title == nil,
       alert.message == nil,
       alert.actions.count <= 1 {
      completion?()
      return
    }
    self.fulook_present(viewControllerToPresent, animated: flag, completion: completion)
  }
}
