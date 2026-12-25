/// Centralized official Fulook web, legal, support, and API endpoints.
///
/// Never expose internal admin/studio URLs in user-facing builds.
abstract final class AppLinks {
  /// Official Fulook website.
  static const String website = 'https://fulook.phd.ap.vn/';

  /// Official support & FAQ section.
  static const String supportFaq = 'https://fulook.phd.ap.vn/#ho-tro';

  /// Privacy Policy page.
  static const String privacyPolicy = 'https://fulook.phd.ap.vn/privacy-policy';

  /// Terms of Use page.
  static const String termsOfUse = 'https://fulook.phd.ap.vn/terms';

  /// Seasonal launcher & in-app icon remote configuration API.
  static const String seasonalIconApi =
      'https://fulook.phd.ap.vn/api/fulook/seasonal-icon';

  /// Official developer website (PHD Developer).
  static const String developerWebsite = 'https://phd.ap.vn/';

  /// Standardized User-Agent identifying Fulook for OpenStreetMap / Nominatim.
  static const String osmUserAgent =
      'Fulook/1.0 (https://fulook.phd.ap.vn/; mon2k3nd@gmail.com)';
}
