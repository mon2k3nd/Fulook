import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

typedef ProPlanOption = ({
  String sku,
  String title,
  String fallbackPrice,
  String subtitle,
  String? badge,
});

/// Centralized Fulook Pro entitlement & Google Play / App Store billing manager.
class ProService extends ChangeNotifier {
  ProService._();
  static final ProService instance = ProService._();

  static const String skuMonthly = 'fulook_pro_monthly';
  static const String skuYearly = 'fulook_pro_yearly';
  static const String skuLifetime = 'fulook_pro_lifetime';
  static const Set<String> _allSkus = {skuMonthly, skuYearly, skuLifetime};

  static const String _keyIsPro = 'fulook_pro_entitled_v1';
  static const String _keyProSku = 'fulook_pro_entitled_sku_v1';
  static const String _keyLastVerifiedMs = 'fulook_pro_last_verified_ms_v1';
  static const Duration _iapTimeout = Duration(seconds: 6);
  static const Duration _entitlementVerifyCooldown = Duration(hours: 6);
  static String get _offlineErrorMessage => AppStrings.t(
        'Không có kết nối mạng. Vui lòng bật mạng để mua hoặc khôi phục gói Pro.',
        'No internet connection. Please connect to buy or restore Pro.',
      );
  static const MethodChannel _networkChannel =
      MethodChannel('com.fulook.fulook/network');
  static const MethodChannel _iosEntitlementChannel =
      MethodChannel('com.fulook.fulook/iap_entitlement');

  /// Temporary tester switch: keep `false` for normal Free vs Pro locking.
  static const bool temporaryTesterUnlockAllPro = false;

  bool _isPro = false;
  String? _activeProSku;
  int _lastVerifiedMs = 0;
  bool _verifiedInCurrentSession = false;
  bool get hasPaidPro => _isPro;
  bool get isPro => temporaryTesterUnlockAllPro || _isPro;
  String? get activeProSku => _activeProSku;

  bool _storeAvailable = false;
  bool get storeAvailable => _storeAvailable;

  bool _isPurchasing = false;
  bool get isPurchasing => _isPurchasing;

  bool _isRestoring = false;
  bool get isRestoring => _isRestoring;

  bool _lastStoreInitTimedOut = false;
  bool _lastStoreQueryFailed = false;
  Future<void>? _initStoreFuture;
  Future<void>? _entitlementVerifyFuture;
  bool _silentSyncActive = false;
  Completer<bool>? _silentSyncCompleter;

  String? _lastError;
  String? get lastError => _lastError;

  final Map<String, ProductDetails> _products = {};
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  Completer<bool>? _restoreCompleter;

  static bool get _isSupportedPlatform =>
      Platform.isAndroid || Platform.isIOS;

  Timer? _purchaseTimeoutTimer;

  void _armPurchaseTimeout() {
    _purchaseTimeoutTimer?.cancel();
    _purchaseTimeoutTimer = Timer(const Duration(seconds: 45), () {
      if (_isPurchasing) {
        _isPurchasing = false;
        notifyListeners();
      }
    });
  }

  void _clearPurchaseTimeout() {
    _purchaseTimeoutTimer?.cancel();
    _purchaseTimeoutTimer = null;
  }

  String? priceForSku(String sku) => _products[sku]?.price;

  /// Checks native connectivity via `com.fulook.fulook/network` (`isOnline`).
  /// Safely returns `true` when the platform channel is unavailable (e.g. tests).
  Future<bool> _isOnline() async {
    try {
      final online = await _networkChannel
          .invokeMethod<bool>('isOnline')
          .timeout(const Duration(milliseconds: 350));
      return online ?? true;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_keyIsPro) ?? false;
      _activeProSku = prefs.getString(_keyProSku);
      _lastVerifiedMs = prefs.getInt(_keyLastVerifiedMs) ?? 0;
      if (saved != _isPro) {
        _isPro = saved;
        notifyListeners();
      }
    } catch (_) {}

    if (_isSupportedPlatform) {
      unawaited(_initStore());
    }
  }

  Future<void> _initStore() {
    return _initStoreFuture ??= _initStoreImpl();
  }

  Future<void> _initStoreImpl() async {
    _lastStoreInitTimedOut = false;
    _lastStoreQueryFailed = false;
    try {
      if (!await _isOnline()) {
        _lastStoreQueryFailed = true;
        return;
      }
      final iap = InAppPurchase.instance;
      _storeAvailable = await iap.isAvailable().timeout(_iapTimeout);
      if (!_storeAvailable) return;

      _purchaseSub?.cancel();
      _purchaseSub = iap.purchaseStream.listen(
        _onPurchaseUpdated,
        onError: (Object err) {
          _isPurchasing = false;
          _clearPurchaseTimeout();
          _isRestoring = false;
          _lastError = err.toString();
          final completer = _restoreCompleter;
          if (completer != null && !completer.isCompleted) {
            completer.complete(false);
          }
          notifyListeners();
        },
      );

      final response = await iap
          .queryProductDetails(_allSkus)
          .timeout(_iapTimeout);
      if (response.error != null) {
        _lastStoreQueryFailed = true;
        debugPrint('ProService.queryProductDetails error: ${response.error}');
      }
      if (response.productDetails.isNotEmpty) {
        for (final p in response.productDetails) {
          _products[p.id] = p;
        }
        notifyListeners();
      } else if (response.error != null || response.notFoundIDs.isEmpty) {
        _lastStoreQueryFailed = true;
      }

      // Silently verify active Store subscriptions / lifetime ownership so
      // cancelled, expired, or refunded plans cannot stay unlocked forever.
      unawaited(verifyEntitlementIfNeeded());
    } on TimeoutException catch (e) {
      _lastStoreInitTimedOut = true;
      _lastStoreQueryFailed = true;
      debugPrint('ProService._initStore timed out: $e');
    } catch (e) {
      _lastStoreQueryFailed = true;
      debugPrint('ProService._initStore skipped: $e');
    } finally {
      _initStoreFuture = null;
    }
  }

  Future<void> _onPurchaseUpdated(List<PurchaseDetails> purchases) async {
    bool batchRestoredPro = false;
    bool batchSawErrorOrCancel = false;
    String? matchedSku;
    for (final purchase in purchases) {
      switch (purchase.status) {
        case PurchaseStatus.pending:
          _isPurchasing = true;
          _lastError = null;
          notifyListeners();
          break;
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final hasVerification =
              purchase.verificationData.localVerificationData.trim().isNotEmpty ||
                  purchase.verificationData.serverVerificationData.trim().isNotEmpty;
          _isPurchasing = false;
          _clearPurchaseTimeout();
          if (!hasVerification || !_allSkus.contains(purchase.productID)) {
            _lastError = AppStrings.t(
              'Dữ liệu xác thực giao dịch không hợp lệ.',
              'Invalid purchase verification data.',
            );
            batchSawErrorOrCancel = true;
            notifyListeners();
          } else {
            _lastError = null;
            matchedSku = _preferHigherTierSku(matchedSku, purchase.productID);
            batchRestoredPro = true;
          }
          break;
        case PurchaseStatus.error:
          _isPurchasing = false;
          _clearPurchaseTimeout();
          _lastError = purchase.error?.message ??
              AppStrings.t('Thanh toán thất bại', 'Purchase failed');
          batchSawErrorOrCancel = true;
          notifyListeners();
          break;
        case PurchaseStatus.canceled:
          _isPurchasing = false;
          _clearPurchaseTimeout();
          _lastError = null;
          batchSawErrorOrCancel = true;
          notifyListeners();
          break;
      }
      if (purchase.pendingCompletePurchase) {
        try {
          await InAppPurchase.instance.completePurchase(purchase);
        } catch (e) {
          debugPrint('ProService.completePurchase error: $e');
        }
      }
    }
    if (batchRestoredPro) {
      await _setProStatus(true, sku: matchedSku, markVerifiedNow: true);
    }
    final silentCompleter = _silentSyncCompleter;
    if (_silentSyncActive &&
        silentCompleter != null &&
        !silentCompleter.isCompleted) {
      if (batchRestoredPro) {
        silentCompleter.complete(true);
      } else if (!batchSawErrorOrCancel) {
        silentCompleter.complete(false);
      }
    }
    final restoreCompleter = _restoreCompleter;
    if (restoreCompleter != null && !restoreCompleter.isCompleted) {
      if (batchRestoredPro) {
        restoreCompleter.complete(true);
      } else if (batchSawErrorOrCancel) {
        restoreCompleter.complete(false);
      }
    }
  }

  static String? _preferHigherTierSku(String? current, String candidate) {
    if (current == skuLifetime) return current;
    if (candidate == skuLifetime) return candidate;
    if (current == skuYearly) return current;
    if (candidate == skuYearly) return candidate;
    return candidate;
  }

  /// Reconciles local Pro entitlement against an authoritative list of active
  /// Store SKUs returned while online. When [verifiedOnline] is `false` (offline
  /// or Store query failure), cached entitlement is preserved so field users
  /// never lose paid access without connectivity.
  @visibleForTesting
  Future<void> reconcileEntitlementsFromActiveSkus(
    Iterable<String> activeSkus, {
    required bool verifiedOnline,
  }) async {
    if (!verifiedOnline) return;
    String? bestSku;
    for (final raw in activeSkus) {
      final sku = raw.trim();
      if (_allSkus.contains(sku)) {
        bestSku = _preferHigherTierSku(bestSku, sku);
      }
    }
    _verifiedInCurrentSession = true;
    if (bestSku != null) {
      await _setProStatus(true, sku: bestSku, markVerifiedNow: true);
    } else {
      await _setProStatus(false, sku: null, markVerifiedNow: true);
    }
  }

  /// Silently verifies active Store purchases/subscriptions on Android (Google
  /// Play Billing `queryPurchasesAsync` via `restorePurchases`) and iOS
  /// (StoreKit 2 `Transaction.currentEntitlements`) without showing UI prompts.
  ///
  /// Revokes cached Pro only after an online, error-free Store response confirms
  /// zero active Pro SKUs. Safe no-op when offline or in headless tests.
  Future<void> verifyEntitlementIfNeeded({bool force = false}) {
    if (!_isSupportedPlatform || _isPurchasing || _isRestoring) {
      return Future.value();
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedMs = nowMs - _lastVerifiedMs;
    final dueBySession = _isPro && !_verifiedInCurrentSession;
    final dueByCooldown = elapsedMs >= _entitlementVerifyCooldown.inMilliseconds;
    if (!force && !dueBySession && !dueByCooldown) {
      return Future.value();
    }
    return _entitlementVerifyFuture ??= _verifyEntitlementImpl();
  }

  Future<void> _verifyEntitlementImpl() async {
    try {
      if (!await _isOnline()) return;

      if (Platform.isIOS) {
        final raw = await _iosEntitlementChannel
            .invokeMapMethod<String, dynamic>('getActiveEntitlements')
            .timeout(_iapTimeout);
        if (raw == null ||
            raw['supported'] != true ||
            raw['verified'] != true) {
          return;
        }
        final rawList = raw['productIds'];
        final activeSkus = rawList is List
            ? rawList.map((e) => e.toString()).toList()
            : const <String>[];
        await reconcileEntitlementsFromActiveSkus(
          activeSkus,
          verifiedOnline: true,
        );
        return;
      }

      if (Platform.isAndroid) {
        if (!_storeAvailable) {
          await _initStore();
          if (!_storeAvailable) return;
        }
        if (_isPurchasing || _isRestoring || _silentSyncActive) return;

        final completer = Completer<bool>();
        _silentSyncActive = true;
        _silentSyncCompleter = completer;
        try {
          await InAppPurchase.instance.restorePurchases().timeout(_iapTimeout);
          final hasActivePro = await completer.future.timeout(
            const Duration(seconds: 3),
          );
          _verifiedInCurrentSession = true;
          if (!hasActivePro) {
            await _setProStatus(false, sku: null, markVerifiedNow: true);
          } else {
            await _persistVerifiedTimestamp();
          }
        } catch (e) {
          // Network drop, Billing service disconnect, or timeout -> preserve
          // cached Pro so offline/intermittent users are never locked out.
          debugPrint('ProService.verifyEntitlementIfNeeded deferred: $e');
        } finally {
          _silentSyncActive = false;
          if (identical(_silentSyncCompleter, completer)) {
            _silentSyncCompleter = null;
          }
        }
      }
    } catch (e) {
      debugPrint('ProService.verifyEntitlementIfNeeded skipped: $e');
    } finally {
      _entitlementVerifyFuture = null;
    }
  }

  /// Initiates Google Play Billing / Apple StoreKit purchase for [sku].
  /// Returns a human-readable status message if Store product isn't ready yet.
  Future<String?> purchaseSku(String sku) async {
    if (!_isSupportedPlatform) {
      return AppStrings.t(
        'Thanh toán chỉ hỗ trợ trên Android và iOS.',
        'Purchases are only supported on Android and iOS.',
      );
    }
    if (_isPurchasing || _isRestoring) {
      return null;
    }
    _isPurchasing = true;
    _lastError = null;
    notifyListeners();

    if (!await _isOnline()) {
      _isPurchasing = false;
      _lastError = _offlineErrorMessage;
      notifyListeners();
      return _offlineErrorMessage;
    }

    if (!_storeAvailable || !_products.containsKey(sku)) {
      await _initStore();
    }
    final product = _products[sku];
    if (!_storeAvailable) {
      _isPurchasing = false;
      final online = await _isOnline();
      final msg = (!online || _lastStoreInitTimedOut)
          ? _offlineErrorMessage
          : (Platform.isIOS
              ? AppStrings.t(
                  'Không thể kết nối App Store. Vui lòng kiểm tra tài khoản Apple ID và thử lại.',
                  'Cannot connect to the App Store. Please check your Apple ID and try again.',
                )
              : AppStrings.t(
                  'Không thể kết nối Google Play. Vui lòng kiểm tra tài khoản CH Play và thử lại.',
                  'Cannot connect to Google Play. Please check your Play Store account and try again.',
                ));
      _lastError = msg;
      notifyListeners();
      return msg;
    }
    if (product == null) {
      _isPurchasing = false;
      final online = await _isOnline();
      final msg = (!online || _lastStoreQueryFailed)
          ? _offlineErrorMessage
          : AppStrings.t(
              'Gói Fulook Pro hiện tạm thời chưa khả dụng. Vui lòng thử lại sau.',
              'Fulook Pro is temporarily unavailable. Please try again later.',
            );
      _lastError = msg;
      notifyListeners();
      return msg;
    }

    try {
      final param = PurchaseParam(productDetails: product);
      final started = await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: param,
      );
      if (!started) {
        _isPurchasing = false;
        _clearPurchaseTimeout();
        notifyListeners();
        return AppStrings.t(
          'Không thể mở hộp thoại thanh toán.',
          'Unable to open the purchase dialog.',
        );
      }
      _armPurchaseTimeout();
      return null;
    } catch (e) {
      _isPurchasing = false;
      notifyListeners();
      if (!await _isOnline()) {
        return _offlineErrorMessage;
      }
      return FulookFeedback.friendlyError(
        e,
        fallback: AppStrings.t(
          'Không thể thực hiện thanh toán lúc này. Vui lòng thử lại sau.',
          'Unable to complete the purchase right now. Please try again later.',
        ),
      );
    }
  }

  Future<String> restorePurchases() async {
    if (!_isSupportedPlatform) {
      return AppStrings.t(
        'Khôi phục giao dịch chỉ hỗ trợ trên Android và iOS.',
        'Restoring purchases is only supported on Android and iOS.',
      );
    }
    if (_isPurchasing || _isRestoring) {
      return AppStrings.t(
        'Đang xử lý giao dịch, vui lòng đợi...',
        'Processing transaction, please wait...',
      );
    }
    _isRestoring = true;
    _lastError = null;
    notifyListeners();

    try {
      if (!await _isOnline()) {
        _lastError = _offlineErrorMessage;
        return _offlineErrorMessage;
      }
      if (!_storeAvailable) {
        await _initStore();
      }
      if (!_storeAvailable) {
        final online = await _isOnline();
        final msg = (!online || _lastStoreInitTimedOut || _lastStoreQueryFailed)
            ? _offlineErrorMessage
            : AppStrings.t(
                'Không kết nối được cửa hàng ứng dụng.',
                'Unable to connect to the app store.',
              );
        _lastError = msg;
        return msg;
      }
      final completer = Completer<bool>();
      _restoreCompleter = completer;
      try {
        await InAppPurchase.instance.restorePurchases().timeout(_iapTimeout);
        if (!_isPro) {
          await completer.future.timeout(
            const Duration(seconds: 2),
            onTimeout: () => _isPro,
          );
        }
      } finally {
        if (identical(_restoreCompleter, completer)) {
          _restoreCompleter = null;
        }
      }
      return _isPro
          ? AppStrings.t(
              'Đã khôi phục gói Fulook Pro!',
              'Fulook Pro restored!',
            )
          : AppStrings.t(
              'Đã kiểm tra lịch sử mua hàng trên cửa hàng.',
              'Store purchase history checked.',
            );
    } on TimeoutException {
      _lastError = _offlineErrorMessage;
      return _offlineErrorMessage;
    } catch (e) {
      if (!await _isOnline()) {
        _lastError = _offlineErrorMessage;
        return _offlineErrorMessage;
      }
      return FulookFeedback.friendlyError(
        e,
        fallback: AppStrings.t(
          'Không thể khôi phục giao dịch lúc này. Vui lòng thử lại sau.',
          'Unable to restore purchases right now. Please try again later.',
        ),
      );
    } finally {
      _isRestoring = false;
      notifyListeners();
    }
  }

  Future<void> _persistVerifiedTimestamp() async {
    _lastVerifiedMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyLastVerifiedMs, _lastVerifiedMs);
    } catch (_) {}
  }

  Future<void> _setProStatus(
    bool value, {
    String? sku,
    bool markVerifiedNow = false,
  }) async {
    final nextSku = value ? (sku ?? _activeProSku) : null;
    final changed = _isPro != value || _activeProSku != nextSku;
    _isPro = value;
    _activeProSku = nextSku;
    if (markVerifiedNow) {
      _lastVerifiedMs = DateTime.now().millisecondsSinceEpoch;
    }
    if (changed) {
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyIsPro, value);
      if (nextSku != null) {
        await prefs.setString(_keyProSku, nextSku);
      } else {
        await prefs.remove(_keyProSku);
      }
      if (markVerifiedNow) {
        await prefs.setInt(_keyLastVerifiedMs, _lastVerifiedMs);
      }
    } catch (e) {
      debugPrint('ProService._setProStatus persist error: $e');
    }
  }

  @visibleForTesting
  Future<void> setProStatus(bool value, {String? sku}) =>
      _setProStatus(value, sku: sku);

  @override
  void dispose() {
    _purchaseSub?.cancel();
    _purchaseSub = null;
    _storeAvailable = false;
    super.dispose();
  }

  /// Single source of truth for subscription / lifetime plans shown in both
  /// the compact paywall sheet and the full-screen Free vs Pro screen.
  static List<ProPlanOption> get plans => [
        (
          sku: skuMonthly,
          title: AppStrings.t('Theo tháng', 'Monthly'),
          fallbackPrice: AppStrings.t('29.000đ / tháng', '\$1.99 / mo'),
          subtitle: AppStrings.t(
            'Linh hoạt, hủy bất kỳ lúc nào',
            'Flexible, cancel anytime',
          ),
          badge: null,
        ),
        (
          sku: skuYearly,
          title: AppStrings.t('Theo năm', 'Yearly'),
          fallbackPrice: AppStrings.t('199.000đ / năm', '\$9.99 / yr'),
          subtitle: AppStrings.t(
            'Chỉ ~16.500đ / tháng',
            'Only ~\$0.83 / month',
          ),
          badge: AppStrings.t('Tiết kiệm 43%', 'Save 43%'),
        ),
        (
          sku: skuLifetime,
          title: AppStrings.t('Trọn đời', 'Lifetime'),
          fallbackPrice: AppStrings.t('499.000đ · 1 lần', '\$24.99 · once'),
          subtitle: AppStrings.t(
            'Thanh toán 1 lần, dùng mãi mãi',
            'Pay once, own forever',
          ),
          badge: AppStrings.t('Tối ưu nhất', 'Best Value'),
        ),
      ];

  /// Single source of truth checking whether [s] activates any Pro-only stamp,
  /// map, sensor, brand, or unwatermarked-original setting. Used consistently
  /// across Camera capture, Hold-to-Burst, Video recording, and live Pro
  /// preview indicators so users can freely try Pro settings in preview while
  /// actual capture/recording remains strictly gated.
  static bool hasProOnlyStampSettings(SettingsModel s) =>
      !s.showWatermark ||
      !s.showDateTime ||
      !s.showAddress ||
      !s.showAppName ||
      !s.showHash ||
      s.hasMiniMapEnabled ||
      s.hasCustomDateTime ||
      s.hasCustomAddress ||
      s.hasCustomMapPin ||
      s.showSensorData ||
      s.saveOriginal ||
      s.customLogoBase64.trim().isNotEmpty;

  /// Human-readable summary of Pro-only stamp/capture features active in [s].
  static String? proStampFeatureSummary(SettingsModel s) {
    final labels = <String>[
      if (s.hasMiniMapEnabled) AppStrings.t('Bản đồ mini', 'Mini map'),
      if (s.hasCustomDateTime)
        AppStrings.t('Ngày giờ tùy chỉnh', 'Custom date/time'),
      if (s.hasCustomAddress)
        AppStrings.t('Địa chỉ tùy chỉnh', 'Custom address'),
      if (s.hasCustomMapPin)
        AppStrings.t('Ghim bản đồ tùy chỉnh', 'Custom map pin'),
      if (s.showSensorData)
        AppStrings.t('Cảm biến áp suất & nhiệt độ', 'Pressure & temp sensors'),
      if (s.customLogoBase64.trim().isNotEmpty)
        AppStrings.t('Logo thương hiệu riêng', 'Custom brand logo'),
      if (s.saveOriginal)
        AppStrings.t('Lưu thêm ảnh gốc', 'Save original photo'),
      if (!s.showWatermark)
        AppStrings.t('Ẩn tem GPS', 'Hide GPS stamp')
      else if (!s.showDateTime ||
          !s.showAddress ||
          !s.showAppName ||
          !s.showHash)
        AppStrings.t('Ẩn thông tin tem', 'Hide stamp info'),
    ];
    return labels.isEmpty ? null : labels.join(' • ');
  }

  /// Reverts every Pro-only preview/capture setting back to Free defaults in
  /// a single atomic settings update.
  static Future<void> revertProCaptureSettingsToFree() async {
    final s = SettingsController.instance.settings;
    await SettingsController.instance.updateSettings(
      showMiniMap: false,
      clearCustomMapPin: true,
      showSensorData: false,
      watermarkStyle: s.watermarkStyle == 4 ? 0 : s.watermarkStyle,
      showWatermark: true,
      showDateTime: true,
      clearCustomDateTime: true,
      useCustomAddress: false,
      customAddress: '',
      showAddress: true,
      showAppName: true,
      showHash: true,
      customLogoBase64: '',
      saveOriginal: false,
    );
  }

  /// Opens the sleek Fulook Pro upgrade sheet.
  static Future<void> showPaywall(
    BuildContext context, {
    String? featureTitle,
    VoidCallback? onSwitchToFree,
    String? switchToFreeLabel,
  }) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FulookProPaywallSheet(
        featureTitle: featureTitle,
        onSwitchToFree: onSwitchToFree,
        switchToFreeLabel: switchToFreeLabel,
      ),
    );
  }

  /// Returns `true` if the user holds Fulook Pro; otherwise opens the paywall
  /// and returns `false` (or `true` if user just upgraded inside the sheet).
  static Future<bool> requirePro(
    BuildContext context, {
    String? featureTitle,
    VoidCallback? onSwitchToFree,
    String? switchToFreeLabel,
  }) async {
    if (instance.isPro) return true;
    await showPaywall(
      context,
      featureTitle: featureTitle,
      onSwitchToFree: onSwitchToFree,
      switchToFreeLabel: switchToFreeLabel,
    );
    return instance.isPro;
  }
}

class _FulookProPaywallSheet extends StatefulWidget {
  final String? featureTitle;
  final VoidCallback? onSwitchToFree;
  final String? switchToFreeLabel;

  const _FulookProPaywallSheet({
    this.featureTitle,
    this.onSwitchToFree,
    this.switchToFreeLabel,
  });

  @override
  State<_FulookProPaywallSheet> createState() => _FulookProPaywallSheetState();
}

class _FulookProPaywallSheetState extends State<_FulookProPaywallSheet> {
  int _selectedPlan = 1; // 0 = Monthly, 1 = Yearly (Best Value), 2 = Lifetime
  bool _didAutoPop = false;

  @override
  void initState() {
    super.initState();
    ProService.instance.addListener(_onProUpdated);
  }

  void _onProUpdated() {
    if (!mounted || _didAutoPop || !ProService.instance.hasPaidPro) return;
    _didAutoPop = true;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    ProService.instance.removeListener(_onProUpdated);
    super.dispose();
  }

  static List<ProPlanOption> get _plans => ProService.plans;

  static List<({IconData icon, String title, String freeLabel, String proLabel})>
      get _comparisonRows => [
        (
          icon: Icons.block_rounded,
          title: AppStrings.t('Không quảng cáo', '100% Ad-Free'),
          freeLabel: AppStrings.t('Có QC', 'Ads'),
          proLabel: AppStrings.t('Sạch 100%', 'Zero Ads'),
        ),
        (
          icon: Icons.picture_as_pdf_rounded,
          title: AppStrings.t(
            'Xuất báo cáo PDF & Scan nhiều trang',
            'PDF Field Reports & Multi-Page Scan',
          ),
          freeLabel: '—',
          proLabel: '✓',
        ),
        (
          icon: Icons.verified_user_rounded,
          title: AppStrings.t(
            'Kiểm tra toàn vẹn hàng loạt & ảnh nhập ngoài',
            'Batch Library Audit & External Photo Check',
          ),
          freeLabel: '—',
          proLabel: '✓',
        ),
        (
          icon: Icons.style_rounded,
          title: AppStrings.t(
            'Bản đồ mini, Logo riêng & Chỉnh ngày/địa chỉ/ghim',
            'Mini-Map, Custom Logo & Date/Address/Pin',
          ),
          freeLabel: AppStrings.t('Cơ bản', 'Basic'),
          proLabel: AppStrings.t('Toàn bộ', 'All'),
        ),
        (
          icon: Icons.photo_library_rounded,
          title: AppStrings.t(
            'Lưu song song ảnh gốc không tem',
            'Keep Original Unstamped Photo',
          ),
          freeLabel: '—',
          proLabel: '✓',
        ),
        (
          icon: Icons.sensors_rounded,
          title: Platform.isIOS
              ? AppStrings.t(
                  'Cảm biến áp suất & Thời tiết hiện trường trực tiếp',
                  'Barometer & Live Field Weather Sensors',
                )
              : AppStrings.t(
                  'Áp suất, nhiệt độ & Biểu đồ vệ tinh trực tiếp',
                  'Barometer, Temperature & Live Satellite View',
                ),
          freeLabel: '—',
          proLabel: '✓',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final media = MediaQuery.of(context);
    final bottomPad = media.padding.bottom;
    final maxSheetHeight = media.size.height * 0.90;
    final plans = _plans;
    final selected = plans[_selectedPlan.clamp(0, plans.length - 1)];

    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final pro = ProService.instance;
        final selectedPrice =
            pro.priceForSku(selected.sku) ?? selected.fallbackPrice;

        return ConstrainedBox(
          key: const ValueKey('pro_paywall_sheet'),
          constraints: BoxConstraints(maxHeight: maxSheetHeight),
          child: Container(
            decoration: BoxDecoration(
              color: c.bgCard,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [c.skyDeep, c.sky],
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.workspace_premium_rounded,
                              size: 14,
                              color: c.onAccent,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'FULOOK PRO',
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: c.ink2, size: 22),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.featureTitle != null &&
                            widget.featureTitle!.trim().isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: c.skyDeep.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.lock_open_rounded,
                                  size: 16,
                                  color: c.skyDeep,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    AppStrings.t(
                                      'Mở khóa Pro để sử dụng: ${widget.featureTitle!.trim()}',
                                      'Unlock Pro to use: ${widget.featureTitle!.trim()}',
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.skyDeep,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text(
                          AppStrings.t(
                            'Mở khóa Fulook Pro',
                            'Unlock Fulook Pro',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            height: 1.22,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppStrings.t(
                            'Gỡ bỏ quảng cáo và dùng trọn bộ tính năng nâng cao:',
                            'Go ad-free and unlock every pro capability:',
                          ),
                          style: TextStyle(
                            color: c.muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          decoration: BoxDecoration(
                            color: c.bgElevated,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: c.hairline),
                          ),
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      AppStrings.t('Tính năng', 'Feature'),
                                      style: TextStyle(
                                        color: c.muted,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 54,
                                    child: Text(
                                      'Free',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: c.muted,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 66,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.skyTint,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'PRO',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: c.skyDeep,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Divider(height: 1, color: c.hairline),
                              for (int r = 0; r < _comparisonRows.length; r++) ...[
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        _comparisonRows[r].icon,
                                        size: 16,
                                        color: c.skyDeep,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _comparisonRows[r].title,
                                          style: TextStyle(
                                            color: c.ink2,
                                            fontSize: 12.2,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 54,
                                        child: Text(
                                          _comparisonRows[r].freeLabel,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: c.muted,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 66,
                                        child: Text(
                                          _comparisonRows[r].proLabel,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: c.skyDeep,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (r < _comparisonRows.length - 1)
                                  Divider(
                                    height: 1,
                                    color: c.hairline.withValues(alpha: 0.55),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        for (int i = 0; i < plans.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedPlan = i);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: _selectedPlan == i
                                      ? c.skyTint
                                      : c.bgElevated,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _selectedPlan == i
                                        ? c.skyDeep
                                        : c.hairline,
                                    width: _selectedPlan == i ? 1.9 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      _selectedPlan == i
                                          ? Icons.radio_button_checked_rounded
                                          : Icons.radio_button_off_rounded,
                                      size: 20,
                                      color: _selectedPlan == i
                                          ? c.skyDeep
                                          : c.muted,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                plans[i].title,
                                                style: TextStyle(
                                                  color: c.ink,
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              if (plans[i].badge != null)
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: _selectedPlan == i
                                                        ? c.skyDeep
                                                        : c.skyDeep.withValues(
                                                            alpha: 0.14,
                                                          ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      8,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    plans[i].badge!,
                                                    style: TextStyle(
                                                      color: _selectedPlan == i
                                                          ? c.onAccent
                                                          : c.skyDeep,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            plans[i].subtitle,
                                            style: TextStyle(
                                              color: c.muted,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 124,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          pro.priceForSku(plans[i].sku) ??
                                              plans[i].fallbackPrice,
                                          maxLines: 1,
                                          style: TextStyle(
                                            color: c.ink,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 6),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 2,
                          runSpacing: 0,
                          children: [
                            TextButton(
                              onPressed: (pro.isPurchasing || pro.isRestoring)
                                  ? null
                                  : () async {
                                      HapticFeedback.selectionClick();
                                      final msg = await pro.restorePurchases();
                                      if (!context.mounted) return;
                                      if (!_didAutoPop) {
                                        _didAutoPop = true;
                                        Navigator.of(context).pop();
                                      }
                                      if (pro.hasPaidPro) {
                                        FulookFeedback.showSuccess(context, msg);
                                      } else {
                                        FulookFeedback.showInfo(context, msg);
                                      }
                                    },
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                              ),
                              child: pro.isRestoring
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          width: 13,
                                          height: 13,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.8,
                                            valueColor: AlwaysStoppedAnimation(
                                              c.ink2,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          AppStrings.t(
                                            'Đang khôi phục...',
                                            'Restoring...',
                                          ),
                                          style: TextStyle(
                                            color: c.ink2,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    )
                                  : Text(
                                      AppStrings.t(
                                        'Khôi phục giao dịch',
                                        'Restore purchases',
                                      ),
                                      style: TextStyle(
                                        color: c.ink2,
                                        fontSize: 12,
                                      ),
                                    ),
                            ),
                            Text('·', style: TextStyle(color: c.muted)),
                            TextButton(
                              onPressed: () async {
                                HapticFeedback.selectionClick();
                                final opened = await LocationService.instance
                                    .openExternalUrl(
                                      LocationService.privacyPolicyUrl,
                                    );
                                if (!opened && context.mounted) {
                                  await Clipboard.setData(
                                    const ClipboardData(
                                      text: LocationService.privacyPolicyUrl,
                                    ),
                                  );
                                  if (context.mounted) {
                                    FulookFeedback.showInfo(
                                      context,
                                      AppStrings.t(
                                        'Đã sao chép liên kết chính sách quyền riêng tư.',
                                        'Privacy policy link copied.',
                                      ),
                                    );
                                  }
                                }
                              },
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                              ),
                              child: Text(
                                AppStrings.t(
                                  'Chính sách riêng tư',
                                  'Privacy Policy',
                                ),
                                style: TextStyle(color: c.ink2, fontSize: 12),
                              ),
                            ),
                            Text('·', style: TextStyle(color: c.muted)),
                            TextButton(
                              onPressed: () async {
                                HapticFeedback.selectionClick();
                                final opened = await LocationService.instance
                                    .openExternalUrl(
                                      LocationService.termsOfUseUrl,
                                    );
                                if (!opened && context.mounted) {
                                  await Clipboard.setData(
                                    const ClipboardData(
                                      text: LocationService.termsOfUseUrl,
                                    ),
                                  );
                                  if (context.mounted) {
                                    FulookFeedback.showInfo(
                                      context,
                                      AppStrings.t(
                                        'Đã sao chép liên kết điều khoản sử dụng.',
                                        'Terms of Use link copied.',
                                      ),
                                    );
                                  }
                                }
                              },
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                              ),
                              child: Text(
                                AppStrings.t(
                                  'Điều khoản sử dụng',
                                  'Terms of Use',
                                ),
                                style: TextStyle(color: c.ink2, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          Platform.isIOS
                              ? AppStrings.t(
                                  'Gói tháng/năm tự động gia hạn qua App Store và có thể hủy bất cứ lúc nào trong Cài đặt tài khoản Apple.',
                                  'Monthly/yearly plans auto-renew via the App Store and can be canceled anytime in your Apple Account settings.',
                                )
                              : AppStrings.t(
                                  'Gói tháng/năm tự động gia hạn qua Google Play và có thể hủy bất cứ lúc nào trong phần quản lý gói thuê bao.',
                                  'Monthly/yearly plans auto-renew via Google Play and can be canceled anytime in your subscription settings.',
                                ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: c.muted,
                            fontSize: 10.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(20, 10, 20, bottomPad + 10),
                  decoration: BoxDecoration(
                    color: c.bgCard,
                    border: Border(top: BorderSide(color: c.hairline, width: 0.7)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 46,
                        child: FilledButton(
                          onPressed: (pro.isPurchasing || pro.isRestoring)
                              ? null
                              : () async {
                                  HapticFeedback.mediumImpact();
                                  final msg = await pro.purchaseSku(selected.sku);
                                  if (!context.mounted) return;
                                  if (msg != null) {
                                    if (!_didAutoPop) {
                                      _didAutoPop = true;
                                      Navigator.of(context).pop();
                                    }
                                    FulookFeedback.showWarning(context, msg);
                                  }
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: c.skyDeep,
                            foregroundColor: c.onAccent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: pro.isPurchasing
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    valueColor: AlwaysStoppedAnimation(c.onAccent),
                                  ),
                                )
                              : Text(
                                  AppStrings.t(
                                    'Tiếp tục · ${selected.title} ($selectedPrice)',
                                    'Continue · ${selected.title} ($selectedPrice)',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                      if (widget.onSwitchToFree != null) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 36,
                          child: TextButton(
                            key: const ValueKey('pro_paywall_revert_free_btn'),
                            onPressed: (pro.isPurchasing || pro.isRestoring)
                                ? null
                                : () {
                                    HapticFeedback.selectionClick();
                                    if (!_didAutoPop) {
                                      _didAutoPop = true;
                                      Navigator.of(context).pop();
                                    }
                                    widget.onSwitchToFree?.call();
                                  },
                            style: TextButton.styleFrom(
                              foregroundColor: c.ink2,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: Text(
                              widget.switchToFreeLabel ??
                                  AppStrings.t(
                                    'Tắt tính năng Pro để chụp Miễn phí',
                                    'Turn off Pro features to shoot Free',
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
