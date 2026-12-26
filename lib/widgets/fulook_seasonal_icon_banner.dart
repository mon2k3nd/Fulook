import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_intro_overlay.dart';

/// Non-blocking, theme-matched floating banner that greets the user with rich
/// seasonal storytelling & icon preview whenever Fulook updates its Home Screen
/// icon (especially replacing Apple's plain OK-only alert on iOS).
class FulookSeasonalIconBannerHost extends StatefulWidget {
  final Widget child;
  final Duration displayDuration;

  const FulookSeasonalIconBannerHost({
    super.key,
    required this.child,
    this.displayDuration = const Duration(milliseconds: 5200),
  });

  @override
  State<FulookSeasonalIconBannerHost> createState() =>
      _FulookSeasonalIconBannerHostState();
}

class _FulookSeasonalIconBannerHostState
    extends State<FulookSeasonalIconBannerHost> {
  SeasonalIconAnnouncement? _active;
  bool _visible = false;
  Timer? _autoDismissTimer;
  Timer? _hideCleanupTimer;
  Timer? _introWaitTimer;

  @override
  void initState() {
    super.initState();
    SeasonalIconService.instance.latestAnnouncementNotifier.addListener(
      _onAnnouncementChanged,
    );
    final initial =
        SeasonalIconService.instance.latestAnnouncementNotifier.value;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _presentAnnouncement(initial);
      });
    }
  }

  @override
  void dispose() {
    SeasonalIconService.instance.latestAnnouncementNotifier.removeListener(
      _onAnnouncementChanged,
    );
    _autoDismissTimer?.cancel();
    _hideCleanupTimer?.cancel();
    _introWaitTimer?.cancel();
    super.dispose();
  }

  void _onAnnouncementChanged() {
    if (!mounted) return;
    final next = SeasonalIconService.instance.latestAnnouncementNotifier.value;
    if (next == null) {
      _dismissBanner(clearService: false);
      return;
    }
    if (_active?.id == next.id && _visible) return;
    _presentAnnouncement(next);
  }

  void _presentAnnouncement(SeasonalIconAnnouncement announcement) {
    _introWaitTimer?.cancel();
    if (FulookIntroOverlay.isCurrentlyShowing) {
      _introWaitTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted &&
            SeasonalIconService.instance.latestAnnouncementNotifier.value?.id ==
                announcement.id) {
          _presentAnnouncement(announcement);
        }
      });
      return;
    }
    _autoDismissTimer?.cancel();
    _hideCleanupTimer?.cancel();
    setState(() {
      _active = announcement;
      _visible = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _active?.id != announcement.id) return;
      HapticFeedback.lightImpact();
      setState(() => _visible = true);
    });
    _autoDismissTimer = Timer(widget.displayDuration, () {
      if (mounted) _dismissBanner(clearService: true);
    });
  }

  void _dismissBanner({required bool clearService}) {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _introWaitTimer?.cancel();
    _introWaitTimer = null;
    if (clearService) {
      SeasonalIconService.instance.dismissAnnouncement();
    }
    if (!mounted) return;
    if (!_visible && _active == null) return;
    setState(() => _visible = false);
    _hideCleanupTimer?.cancel();
    _hideCleanupTimer = Timer(const Duration(milliseconds: 260), () {
      if (mounted && !_visible) {
        setState(() => _active = null);
      }
    });
  }

  Color _accentFor(SeasonalIconId icon, bool isDark) => switch (icon) {
        SeasonalIconId.tet =>
          isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309),
        SeasonalIconId.midAutumn =>
          isDark ? const Color(0xFFFCD34D) : const Color(0xFFA16207),
        SeasonalIconId.vietnam =>
          isDark ? const Color(0xFFF87171) : const Color(0xFFB91C1C),
        SeasonalIconId.christmas =>
          isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D),
        SeasonalIconId.defaultIcon =>
          isDark ? const Color(0xFF38BDF8) : const Color(0xFF0369A1),
      };

  Color _iconBgFor(SeasonalIconId icon) => switch (icon) {
        SeasonalIconId.tet => const Color(0xFFFFF0DB),
        SeasonalIconId.midAutumn => const Color(0xFFFFF1CD),
        SeasonalIconId.vietnam => const Color(0xFFFFF5E8),
        SeasonalIconId.christmas => const Color(0xFFEBF7EF),
        SeasonalIconId.defaultIcon => const Color(0xFFFEFEFE),
      };

  @override
  Widget build(BuildContext context) {
    final announcement = _active;
    if (announcement == null) return widget.child;

    final colors = context.fulook;
    final accent = _accentFor(announcement.icon, colors.isDark);
    final topInset = MediaQuery.paddingOf(context).top;

    return Stack(
      children: [
        widget.child,
        Positioned(
          top: topInset + 10,
          left: 12,
          right: 12,
          child: IgnorePointer(
            ignoring: !_visible,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AnimatedSlide(
                  offset: _visible ? Offset.zero : const Offset(0, -0.35),
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: _visible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOut,
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.25,
                      child: GestureDetector(
                        key: const ValueKey('fulook_seasonal_icon_banner'),
                        onVerticalDragEnd: (details) {
                          if ((details.primaryVelocity ?? 0) < -120) {
                            _dismissBanner(clearService: true);
                          }
                        },
                        onTap: () => _dismissBanner(clearService: true),
                        child: Material(
                          color: Colors.transparent,
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
                            decoration: BoxDecoration(
                              color: colors.bgCard.withValues(
                                alpha: colors.isDark ? 0.96 : 0.98,
                              ),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: accent.withValues(
                                  alpha: colors.isDark ? 0.42 : 0.28,
                                ),
                                width: 1.1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: colors.isDark ? 0.48 : 0.14,
                                  ),
                                  blurRadius: 24,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: _iconBgFor(announcement.icon),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.35),
                                      width: 1.0,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.18),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.asset(
                                      announcement.icon.assetPath,
                                      key: const ValueKey(
                                        'fulook_seasonal_banner_icon',
                                      ),
                                      fit: BoxFit.contain,
                                      cacheWidth: 160,
                                      errorBuilder: (_, _, _) => Icon(
                                        Icons.auto_awesome_rounded,
                                        color: accent,
                                        size: 24,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: accent.withValues(
                                            alpha: colors.isDark ? 0.22 : 0.12,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          announcement.badgeLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: accent,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        announcement.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: colors.ink,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          height: 1.2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        announcement.subtitle,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: colors.ink2,
                                          fontSize: 11.5,
                                          height: 1.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Semantics(
                                  button: true,
                                  label: AppStrings.t('Đóng thông báo', 'Dismiss'),
                                  child: GestureDetector(
                                    key: const ValueKey(
                                      'fulook_seasonal_banner_close',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () =>
                                        _dismissBanner(clearService: true),
                                    child: SizedBox(
                                      width: 30,
                                      height: 30,
                                      child: Center(
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: colors.ink2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
