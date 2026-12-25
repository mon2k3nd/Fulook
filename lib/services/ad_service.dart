import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/pro_service.dart';

/// Centralized Google AdMob configuration & lifecycle manager.
///
/// - Automatically uses Google's official Test IDs in debug/profile builds
///   (`!kReleaseMode`) so development never risks AdMob policy strikes.
/// - Before Play Store / App Store submission, paste your real Ad Unit IDs
///   into the `_prod*` constants below (and your App ID into
///   `AndroidManifest.xml` & `ios/Runner/Info.plist`).
class AdService {
  AdService._();
  static final AdService instance = AdService._();

  // ---------------------------------------------------------------------------
  // Test Ad Unit IDs (Google Official — always used in Debug/Profile)
  // ---------------------------------------------------------------------------
  static const String _testAndroidBannerId =
      'ca-app-pub-3940256099942544/6300978111';
  static const String _testIosBannerId =
      'ca-app-pub-3940256099942544/2934735716';
  static const String _testAndroidInterstitialId =
      'ca-app-pub-3940256099942544/1033173712';
  static const String _testIosInterstitialId =
      'ca-app-pub-3940256099942544/4411468910';

  // ---------------------------------------------------------------------------
  // Production Ad Unit IDs
  // ---------------------------------------------------------------------------
  static const String _prodAndroidBannerId =
      'ca-app-pub-9429562045098639/4371956745';
  static const String _prodIosBannerId = String.fromEnvironment(
    'FULOOK_IOS_BANNER_AD_UNIT_ID',
    defaultValue: _testIosBannerId,
  );
  static const String _prodAndroidInterstitialId =
      'ca-app-pub-9429562045098639/6955731360';
  static const String _prodIosInterstitialId = String.fromEnvironment(
    'FULOOK_IOS_INTERSTITIAL_AD_UNIT_ID',
    defaultValue: _testIosInterstitialId,
  );

  // Frequency capping for Interstitial ads
  static const Duration _interstitialCooldown = Duration(minutes: 3);
  static const int _minExitsBeforeFirstInterstitial = 2;
  static const Duration _initDeferral = Duration(milliseconds: 1200);
  static const MethodChannel _networkChannel =
      MethodChannel('com.fulook.fulook/network');

  final DateTime _createdAt = DateTime.now();
  final Completer<void> _cameraReadyCompleter = Completer<void>();
  bool _initialized = false;

  void markCameraReadyForAds() {
    if (!_cameraReadyCompleter.isCompleted) {
      _cameraReadyCompleter.complete();
    }
  }
  static const int _maxPreloadedBanners = 2;
  Future<void>? _initFuture;
  InterstitialAd? _interstitialAd;
  bool _isLoadingInterstitial = false;
  final List<BannerAd> _preloadedBanners = <BannerAd>[];
  bool _isPreloadingBanner = false;
  DateTime? _lastInterstitialShownAt;
  int _screenExitCount = 0;

  static bool get isSupportedPlatform {
    if (Platform.isAndroid) return true;
    if (Platform.isIOS) {
      // Never serve Google test ad units in an iOS Release build when
      // production iOS AdMob IDs haven't both been injected via --dart-define.
      if (kReleaseMode &&
          (_prodIosBannerId == _testIosBannerId ||
              _prodIosInterstitialId == _testIosInterstitialId)) {
        return false;
      }
      return true;
    }
    return false;
  }

  /// Checks native connectivity via `com.fulook.fulook/network` (`isOnline`).
  /// Safely returns `true` when the platform channel is unavailable (e.g. tests).
  static Future<bool> isOnline() async {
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

  static String get bannerAdUnitId {
    if (Platform.isIOS) {
      return kReleaseMode ? _prodIosBannerId : _testIosBannerId;
    }
    return kReleaseMode ? _prodAndroidBannerId : _testAndroidBannerId;
  }

  static String get interstitialAdUnitId {
    if (Platform.isIOS) {
      return kReleaseMode ? _prodIosInterstitialId : _testIosInterstitialId;
    }
    return kReleaseMode
        ? _prodAndroidInterstitialId
        : _testAndroidInterstitialId;
  }

  /// Non-blocking MobileAds SDK initialization. Safe to call offline (never throws).
  /// Enforces a 1200ms cooldown from first access so frame-1 widgets (e.g. CameraScreen)
  /// never trigger MobileAds initialization during cold start.
  Future<void> initialize() {
    if (!isSupportedPlatform || _initialized || ProService.instance.isPro) {
      return Future.value();
    }
    return _initFuture ??= _initializeImpl();
  }

  Future<void> _initializeImpl() async {
    try {
      await Future.any<void>([
        _cameraReadyCompleter.future,
        Future<void>.delayed(const Duration(seconds: 4)),
      ]);
      final elapsed = DateTime.now().difference(_createdAt);
      if (elapsed < _initDeferral) {
        await Future<void>.delayed(_initDeferral - elapsed);
      }
      if (!isSupportedPlatform || _initialized || ProService.instance.isPro) {
        return;
      }
      await MobileAds.instance.initialize();
      _initialized = true;
      unawaited(_preloadInterstitial());
      unawaited(_preloadBannerPool());
    } catch (e) {
      debugPrint('AdService.initialize skipped: $e');
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _preloadInterstitial() async {
    if (!isSupportedPlatform ||
        !_initialized ||
        ProService.instance.isPro ||
        _interstitialAd != null ||
        _isLoadingInterstitial) {
      return;
    }
    _isLoadingInterstitial = true;
    try {
      if (!await isOnline()) {
        _isLoadingInterstitial = false;
        return;
      }
      if (!isSupportedPlatform ||
          !_initialized ||
          ProService.instance.isPro ||
          _interstitialAd != null) {
        _isLoadingInterstitial = false;
        return;
      }
      await InterstitialAd.load(
        adUnitId: interstitialAdUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            _isLoadingInterstitial = false;
            if (ProService.instance.isPro) {
              ad.dispose();
              return;
            }
            _interstitialAd = ad;
          },
          onAdFailedToLoad: (LoadAdError error) {
            _isLoadingInterstitial = false;
            _interstitialAd = null;
          },
        ),
      );
    } catch (_) {
      _isLoadingInterstitial = false;
    }
  }

  /// Called when the user returns from Gallery or Stamp Studio.
  /// Shows an interstitial at most once every 3 minutes and only after >= 2 exits.
  void maybeShowInterstitialOnReturn() {
    if (!isSupportedPlatform || !_initialized || ProService.instance.isPro) {
      return;
    }
    _screenExitCount += 1;
    if (_screenExitCount < _minExitsBeforeFirstInterstitial) {
      unawaited(_preloadInterstitial());
      return;
    }
    final last = _lastInterstitialShownAt;
    if (last != null &&
        DateTime.now().difference(last) < _interstitialCooldown) {
      return;
    }
    final ad = _interstitialAd;
    if (ad == null) {
      unawaited(_preloadInterstitial());
      return;
    }
    _interstitialAd = null;
    _lastInterstitialShownAt = DateTime.now();
    var cleanedUp = false;
    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (InterstitialAd ad) {
        if (!cleanedUp) {
          cleanedUp = true;
          ad.dispose();
          unawaited(_preloadInterstitial());
        }
      },
      onAdFailedToShowFullScreenContent: (InterstitialAd ad, AdError err) {
        if (!cleanedUp) {
          cleanedUp = true;
          ad.dispose();
          unawaited(_preloadInterstitial());
        }
      },
    );
    try {
      unawaited(
        ad.show().catchError((Object _) {
          if (!cleanedUp) {
            cleanedUp = true;
            ad.dispose();
            unawaited(_preloadInterstitial());
          }
        }),
      );
    } catch (_) {
      if (!cleanedUp) {
        cleanedUp = true;
        ad.dispose();
        unawaited(_preloadInterstitial());
      }
    }
  }

  BannerAd? takePreloadedBanner() {
    if (ProService.instance.isPro) {
      disposePreloadedAds();
      return null;
    }
    if (_preloadedBanners.isEmpty) {
      if (_initialized) unawaited(_preloadBannerPool());
      return null;
    }
    final ad = _preloadedBanners.removeAt(0);
    unawaited(_preloadBannerPool());
    return ad;
  }

  void disposePreloadedAds() {
    for (final ad in _preloadedBanners) {
      ad.dispose();
    }
    _preloadedBanners.clear();
    _interstitialAd?.dispose();
    _interstitialAd = null;
  }

  Future<void> _preloadBannerPool() async {
    if (!isSupportedPlatform ||
        !_initialized ||
        ProService.instance.isPro ||
        _isPreloadingBanner ||
        _preloadedBanners.length >= _maxPreloadedBanners) {
      return;
    }
    if (!await isOnline()) return;
    _isPreloadingBanner = true;
    try {
      while (_preloadedBanners.length < _maxPreloadedBanners &&
          _initialized &&
          !ProService.instance.isPro) {
        final completer = Completer<BannerAd?>();
        var timedOut = false;
        final ad = BannerAd(
          adUnitId: bannerAdUnitId,
          size: AdSize.banner,
          request: const AdRequest(),
          listener: BannerAdListener(
            onAdLoaded: (Ad loadedAd) {
              if (timedOut) {
                return;
              }
              if (!completer.isCompleted) {
                completer.complete(loadedAd as BannerAd);
              }
            },
            onAdFailedToLoad: (Ad failedAd, LoadAdError error) {
              if (!timedOut) {
                failedAd.dispose();
              }
              if (!completer.isCompleted) completer.complete(null);
            },
          ),
        );
        await ad.load();
        final loaded = await completer.future.timeout(
          const Duration(seconds: 8),
          onTimeout: () {
            timedOut = true;
            ad.dispose();
            return null;
          },
        );
        if (loaded == null) break;
        if (ProService.instance.isPro) {
          loaded.dispose();
          break;
        }
        _preloadedBanners.add(loaded);
      }
    } catch (_) {
    } finally {
      _isPreloadingBanner = false;
    }
  }
}

/// Offline-safe, smoothly animated Anchored Adaptive AdMob banner.
/// - Collapses cleanly to `0px` when offline, failed, unsupported, or hidden.
/// - Retries with exponential backoff (35s -> 70s -> 140s -> 300s max) and
///   skips ad loads while offline.
class FulookAdBanner extends StatefulWidget {
  final bool visible;
  final bool showOfflineHouseCard;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;
  final ValueChanged<bool>? onAdVisibilityChanged;

  const FulookAdBanner({
    super.key,
    this.visible = true,
    this.showOfflineHouseCard = false,
    this.backgroundColor,
    this.padding = EdgeInsets.zero,
    this.onAdVisibilityChanged,
  });

  @override
  State<FulookAdBanner> createState() => _FulookAdBannerState();
}

class _FulookAdBannerState extends State<FulookAdBanner> {
  static const List<Duration> _retryBackoffSchedule = [
    Duration(seconds: 35),
    Duration(seconds: 70),
    Duration(seconds: 140),
    Duration(seconds: 300),
  ];

  BannerAd? _bannerAd;
  AdSize? _adSize;
  bool _isLoaded = false;
  bool _isLoading = false;
  int _retryAttempt = 0;
  Timer? _retryTimer;

  @override
  void initState() {
    super.initState();
    ProService.instance.addListener(_onProChanged);
  }

  void _onProChanged() {
    if (!ProService.instance.isPro) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
    final ad = _bannerAd;
    _bannerAd = null;
    _isLoading = false;
    final wasLoaded = _isLoaded;
    _isLoaded = false;
    ad?.dispose();
    AdService.instance.disposePreloadedAds();
    if (mounted) {
      if (wasLoaded) {
        widget.onAdVisibilityChanged?.call(false);
      }
      setState(() {});
    }
  }

  bool get _canAttemptLoad =>
      !ProService.instance.isPro &&
      widget.visible &&
      _bannerAd == null &&
      !_isLoading &&
      !(_retryTimer?.isActive ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ProService.instance.isPro) return;
    if (_canAttemptLoad) {
      unawaited(_loadAdaptiveBanner());
    }
  }

  @override
  void didUpdateWidget(covariant FulookAdBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (ProService.instance.isPro) return;
    if (!widget.visible) {
      _retryTimer?.cancel();
      _retryTimer = null;
      return;
    }
    if (_canAttemptLoad) {
      unawaited(_loadAdaptiveBanner());
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (ProService.instance.isPro || !mounted || !widget.visible) return;
    final index = _retryAttempt.clamp(0, _retryBackoffSchedule.length - 1);
    final delay = _retryBackoffSchedule[index];
    if (_retryAttempt < _retryBackoffSchedule.length - 1) {
      _retryAttempt += 1;
    }
    _retryTimer = Timer(delay, () async {
      if (!mounted ||
          ProService.instance.isPro ||
          !widget.visible ||
          _bannerAd != null ||
          _isLoading) {
        return;
      }
      if (!await AdService.isOnline()) {
        _scheduleRetry();
        return;
      }
      if (!mounted ||
          ProService.instance.isPro ||
          !widget.visible ||
          _bannerAd != null ||
          _isLoading) {
        return;
      }
      unawaited(_loadAdaptiveBanner());
    });
  }

  Future<void> _loadAdaptiveBanner() async {
    if (ProService.instance.isPro ||
        !AdService.isSupportedPlatform ||
        _bannerAd != null ||
        _isLoading) {
      return;
    }
    _isLoading = true;
    BannerAd? ad;
    try {
      final preloaded = AdService.instance.takePreloadedBanner();
      if (preloaded != null) {
        if (!mounted || ProService.instance.isPro) {
          preloaded.dispose();
          _isLoading = false;
          return;
        }
        _bannerAd = preloaded;
        _isLoading = false;
        _retryTimer?.cancel();
        _retryTimer = null;
        _retryAttempt = 0;
        setState(() {
          _adSize = AdSize.banner;
          _isLoaded = true;
        });
        widget.onAdVisibilityChanged?.call(widget.visible);
        return;
      }
      if (!await AdService.isOnline()) {
        _isLoading = false;
        if (_retryAttempt < 2) {
          _scheduleRetry();
        }
        return;
      }
      if (!mounted || ProService.instance.isPro) {
        _isLoading = false;
        return;
      }
      await AdService.instance.initialize();
      if (!mounted || ProService.instance.isPro) {
        _isLoading = false;
        return;
      }
      final resolvedSize = AdSize.banner;
      ad = BannerAd(
        adUnitId: AdService.bannerAdUnitId,
        size: resolvedSize,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (Ad loadedAd) {
            _isLoading = false;
            _retryTimer?.cancel();
            _retryTimer = null;
            _retryAttempt = 0;
            if (!mounted || ProService.instance.isPro) {
              if (identical(_bannerAd, loadedAd)) {
                _bannerAd = null;
                loadedAd.dispose();
              }
              return;
            }
            setState(() {
              _adSize = resolvedSize;
              _isLoaded = true;
            });
            widget.onAdVisibilityChanged?.call(widget.visible);
          },
          onAdFailedToLoad: (Ad failedAd, LoadAdError error) {
            _isLoading = false;
            if (identical(_bannerAd, failedAd)) {
              _bannerAd = null;
              failedAd.dispose();
            }
            if (mounted) {
              setState(() {
                _isLoaded = false;
              });
              widget.onAdVisibilityChanged?.call(false);
              _scheduleRetry();
            } else {
              _isLoaded = false;
            }
          },
        ),
      );
      _bannerAd = ad;
      await ad.load();
    } catch (_) {
      _isLoading = false;
      if (identical(_bannerAd, ad)) {
        _bannerAd = null;
      }
      ad?.dispose();
      _scheduleRetry();
    }
  }

  @override
  void dispose() {
    ProService.instance.removeListener(_onProChanged);
    _retryTimer?.cancel();
    _retryTimer = null;
    _bannerAd?.dispose();
    _bannerAd = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final showAd = !ProService.instance.isPro &&
            widget.visible &&
            _isLoaded &&
            _bannerAd != null &&
            _adSize != null;
        final showHouse = !ProService.instance.isPro &&
            widget.visible &&
            !showAd &&
            widget.showOfflineHouseCard &&
            AdService.isSupportedPlatform;
        if (!showAd && !showHouse) return const SizedBox.shrink();
        if (showHouse) {
          final bg = widget.backgroundColor ??
              Theme.of(context).scaffoldBackgroundColor;
          final isDarkBg = bg.computeLuminance() < 0.35;
          final borderColor = isDarkBg
              ? const Color(0x26FFFFFF)
              : const Color(0x14000000);
          final titleColor = isDarkBg
              ? const Color(0xFFF1F5F9)
              : const Color(0xFF1F2937);
          final actionColor = isDarkBg
              ? const Color(0xFF38BDF8)
              : const Color(0xFF0284C7);
          return Container(
            width: double.infinity,
            color: widget.backgroundColor,
            padding: widget.padding,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => unawaited(
                  ProService.showPaywall(
                    context,
                    featureTitle: AppStrings.t(
                      'Bản đồ mini • Chỉnh ngày giờ & địa chỉ • Xóa quảng cáo',
                      'Mini-map • Custom date/time & address • Ad-free',
                    ),
                  ),
                ),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: borderColor, width: 0.6),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.workspace_premium_rounded,
                        size: 18,
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            'Fulook Pro • Bản đồ mini, Ghim, Ngày giờ & Địa chỉ tùy chỉnh',
                            'Fulook Pro • Mini-map, Custom Pin, Date & Address',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: titleColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        AppStrings.t('Mở khóa', 'Unlock'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: actionColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            key: ValueKey<int>(_bannerAd.hashCode),
            tween: Tween<double>(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            builder: (context, opacity, child) => Opacity(
              opacity: opacity,
              child: child,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  color: widget.backgroundColor,
                  padding: widget.padding,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: _adSize!.width.toDouble(),
                    height: _adSize!.height.toDouble(),
                    child: AdWidget(ad: _bannerAd!),
                  ),
                ),
                Container(
                  height: 0.5,
                  color: Colors.black.withValues(alpha: 0.06),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
