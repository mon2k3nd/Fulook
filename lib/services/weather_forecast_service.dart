import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';

/// Real tomorrow weather forecast fetched from Open-Meteo and cached locally.
class TomorrowWeatherForecast {
  const TomorrowWeatherForecast({
    required this.dateIso,
    required this.tempMinC,
    required this.tempMaxC,
    required this.weatherCode,
    required this.precipProbability,
    this.placeName,
  });

  /// Date in `YYYY-MM-DD` format.
  final String dateIso;
  final double tempMinC;
  final double tempMaxC;
  final int weatherCode;
  final int precipProbability;
  final String? placeName;

  /// Formats [dateIso] (`YYYY-MM-DD`) as `dd/MM` for Vietnamese copy.
  String get formattedDateDdMm {
    final parts = dateIso.split('-');
    if (parts.length == 3) {
      return '${parts[2]}/${parts[1]}';
    }
    return dateIso;
  }

  String get emoji => WeatherForecastService.emojiForWmoCode(weatherCode);

  String get descriptionVi =>
      WeatherForecastService.describeWmoCodeVi(weatherCode);

  String get zaloTipVi => WeatherForecastService.buildZaloTipVi(this);
}

/// Fetches and caches real tomorrow weather forecasts from Open-Meteo.
///
/// Never fabricates weather data: returns `null` when coordinates are missing
/// or when both network fetch and exact-date cache are unavailable.
class WeatherForecastService {
  WeatherForecastService._();

  static final WeatherForecastService instance = WeatherForecastService._();

  static const String keyCachedLat = 'fulook_cached_lat';
  static const String keyCachedLng = 'fulook_cached_lng';
  static const String keyCachedAddress = 'fulook_cached_address';

  static const String keyForecastDate = 'fulook_tomorrow_forecast_date_v1';
  static const String keyForecastTempMin =
      'fulook_tomorrow_forecast_temp_min_v1';
  static const String keyForecastTempMax =
      'fulook_tomorrow_forecast_temp_max_v1';
  static const String keyForecastCode = 'fulook_tomorrow_forecast_code_v1';
  static const String keyForecastPrecipProb =
      'fulook_tomorrow_forecast_precip_prob_v1';
  static const String keyForecastPlace = 'fulook_tomorrow_forecast_place_v1';
  static const String keyForecastLat = 'fulook_forecast_lat_v1';
  static const String keyForecastLng = 'fulook_forecast_lng_v1';

  static const Duration _requestTimeout = Duration(seconds: 4);

  /// Computes a DST-safe local calendar date offset by [days] from today.
  static DateTime _localCalendarDateOffset(int days) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + days);
  }

  /// Returns real tomorrow's weather forecast for [latitude]/[longitude] or
  /// the cached coordinates in `SharedPreferences`.
  ///
  /// Returns `null` if no coordinates are available or if fetching fails and
  /// no cached forecast for tomorrow's exact `YYYY-MM-DD` exists.
  Future<TomorrowWeatherForecast?> getTomorrowForecast({
    double? latitude,
    double? longitude,
    String? placeName,
    bool forceRefresh = false,
  }) async {
    final tomorrow = _localCalendarDateOffset(1);
    final tomorrowIso = formatDateIso(tomorrow);

    final prefs = await SharedPreferences.getInstance();
    final lat = latitude ?? prefs.getDouble(keyCachedLat);
    final lng = longitude ?? prefs.getDouble(keyCachedLng);

    final cachedLat = prefs.getDouble(keyForecastLat);
    final cachedLng = prefs.getDouble(keyForecastLng);
    final bool sameLocation;
    if (lat == null || lng == null) {
      sameLocation = true;
    } else if (cachedLat == null || cachedLng == null) {
      sameLocation = false;
    } else {
      sameLocation =
          (lat - cachedLat).abs() < 0.05 && (lng - cachedLng).abs() < 0.05;
    }

    if (!forceRefresh && sameLocation) {
      final cached = await getCachedTomorrowForecast(
        expectedDateIso: tomorrowIso,
      );
      if (cached != null) {
        return cached;
      }
    }

    if (lat == null || lng == null) {
      return getCachedTomorrowForecast(expectedDateIso: tomorrowIso);
    }

    final resolvedPlace = _normalizePlace(
      placeName ??
          prefs.getString(keyCachedAddress) ??
          (sameLocation ? prefs.getString(keyForecastPlace) : null),
    );

    final fetched = await _fetchOpenMeteoForDate(
      latitude: lat,
      longitude: lng,
      targetIso: tomorrowIso,
      forecastDays: 2,
      placeName: resolvedPlace,
    );

    if (fetched != null) {
      await _persistForecast(prefs, fetched);
      await prefs.setDouble(keyForecastLat, lat);
      await prefs.setDouble(keyForecastLng, lng);
      return fetched;
    }

    return sameLocation
        ? getCachedTomorrowForecast(expectedDateIso: tomorrowIso)
        : null;
  }

  /// Fetches real weather forecast for [daysAhead] days from today (e.g. `2`
  /// for the day after tomorrow when scheduling tomorrow night's 21:00 slot).
  /// Does not overwrite the cached `tomorrow` (`now + 1 day`) forecast.
  Future<TomorrowWeatherForecast?> getForecastForDayOffset(
    int daysAhead, {
    double? latitude,
    double? longitude,
    String? placeName,
  }) async {
    if (daysAhead < 1) return null;
    if (daysAhead == 1) {
      return getTomorrowForecast(
        latitude: latitude,
        longitude: longitude,
        placeName: placeName,
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final lat = latitude ?? prefs.getDouble(keyCachedLat);
    final lng = longitude ?? prefs.getDouble(keyCachedLng);
    if (lat == null || lng == null) return null;

    final targetDate = _localCalendarDateOffset(daysAhead);
    final targetIso = formatDateIso(targetDate);
    final cachedLat = prefs.getDouble(keyForecastLat);
    final cachedLng = prefs.getDouble(keyForecastLng);
    final sameLocation = cachedLat != null &&
        cachedLng != null &&
        (lat - cachedLat).abs() < 0.05 &&
        (lng - cachedLng).abs() < 0.05;
    final resolvedPlace = _normalizePlace(
      placeName ??
          prefs.getString(keyCachedAddress) ??
          (sameLocation ? prefs.getString(keyForecastPlace) : null),
    );

    return _fetchOpenMeteoForDate(
      latitude: lat,
      longitude: lng,
      targetIso: targetIso,
      forecastDays: daysAhead + 1,
      placeName: resolvedPlace,
    );
  }

  /// Reads the cached forecast if it matches [expectedDateIso] (defaults to
  /// tomorrow's local `YYYY-MM-DD`).
  Future<TomorrowWeatherForecast?> getCachedTomorrowForecast({
    String? expectedDateIso,
  }) async {
    final targetIso =
        expectedDateIso ?? formatDateIso(_localCalendarDateOffset(1));
    final prefs = await SharedPreferences.getInstance();

    final date = prefs.getString(keyForecastDate);
    if (date != targetIso) return null;

    final tempMin = prefs.getDouble(keyForecastTempMin);
    final tempMax = prefs.getDouble(keyForecastTempMax);
    final code = prefs.getInt(keyForecastCode);
    final precip = prefs.getInt(keyForecastPrecipProb);
    if (tempMin == null || tempMax == null || code == null || precip == null) {
      return null;
    }

    final place = _normalizePlace(prefs.getString(keyForecastPlace));
    return TomorrowWeatherForecast(
      dateIso: date!,
      tempMinC: tempMin,
      tempMaxC: tempMax,
      weatherCode: code,
      precipProbability: precip,
      placeName: place,
    );
  }

  Future<TomorrowWeatherForecast?> _fetchOpenMeteoForDate({
    required double latitude,
    required double longitude,
    required String targetIso,
    required int forecastDays,
    String? placeName,
  }) async {
    final client = HttpClient()..connectionTimeout = _requestTimeout;
    try {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': latitude.toStringAsFixed(4),
        'longitude': longitude.toStringAsFixed(4),
        'daily':
            'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max',
        'timezone': 'auto',
        'forecast_days': '$forecastDays',
      });

      final request = await client.getUrl(uri).timeout(_requestTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(_requestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        return null;
      }

      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);
      return parseOpenMeteoTomorrowResponse(
        body,
        tomorrowIso: targetIso,
        placeName: placeName,
      );
    } catch (e) {
      debugPrint('WeatherForecastService Open-Meteo fetch failed: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Parses an Open-Meteo `/v1/forecast` daily JSON payload for [tomorrowIso].
  @visibleForTesting
  TomorrowWeatherForecast? parseOpenMeteoTomorrowResponse(
    String jsonBody, {
    required String tomorrowIso,
    String? placeName,
  }) {
    try {
      final decoded = jsonDecode(jsonBody);
      if (decoded is! Map<String, dynamic>) return null;
      final daily = decoded['daily'];
      if (daily is! Map<String, dynamic>) return null;

      final times = daily['time'];
      final codes = daily['weather_code'];
      final maxTemps = daily['temperature_2m_max'];
      final minTemps = daily['temperature_2m_min'];
      final precipProbs = daily['precipitation_probability_max'];

      if (times is! List ||
          codes is! List ||
          maxTemps is! List ||
          minTemps is! List) {
        return null;
      }

      final idx = times.indexWhere((e) => e?.toString() == tomorrowIso);
      if (idx < 0 ||
          idx >= codes.length ||
          idx >= maxTemps.length ||
          idx >= minTemps.length) {
        return null;
      }

      final codeVal = codes[idx];
      final maxVal = maxTemps[idx];
      final minVal = minTemps[idx];
      if (codeVal is! num || maxVal is! num || minVal is! num) {
        return null;
      }

      int precip = 0;
      if (precipProbs is List && idx < precipProbs.length) {
        final pVal = precipProbs[idx];
        if (pVal is num) {
          precip = pVal.round().clamp(0, 100);
        }
      }

      return TomorrowWeatherForecast(
        dateIso: tomorrowIso,
        tempMinC: minVal.toDouble(),
        tempMaxC: maxVal.toDouble(),
        weatherCode: codeVal.toInt(),
        precipProbability: precip,
        placeName: placeName,
      );
    } catch (e) {
      debugPrint('WeatherForecastService parse failed: $e');
      return null;
    }
  }

  Future<void> _persistForecast(
    SharedPreferences prefs,
    TomorrowWeatherForecast forecast,
  ) async {
    await prefs.setString(keyForecastDate, forecast.dateIso);
    await prefs.setDouble(keyForecastTempMin, forecast.tempMinC);
    await prefs.setDouble(keyForecastTempMax, forecast.tempMaxC);
    await prefs.setInt(keyForecastCode, forecast.weatherCode);
    await prefs.setInt(keyForecastPrecipProb, forecast.precipProbability);
    if (forecast.placeName != null && forecast.placeName!.isNotEmpty) {
      await prefs.setString(keyForecastPlace, forecast.placeName!);
    } else {
      await prefs.remove(keyForecastPlace);
    }
  }

  static String formatDateIso(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String? _normalizePlace(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    // Keep a concise location label if a full multi-part address is stored.
    final parts = trimmed
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    if (parts.length <= 2) return parts.join(', ');
    return '${parts[parts.length - 2]}, ${parts.last}';
  }

  /// Returns a localized weather description for a WMO code.
  static String describeWmoCodeVi(int code) =>
      AppStrings.current.describeWmoCode(code);

  /// Returns an appropriate weather emoji for a WMO code.
  static String emojiForWmoCode(int code) {
    if (code == 0 || code == 1) return '☀️';
    if (code == 2) return '⛅';
    if (code == 3) return '☁️';
    if (code == 45 || code == 48) return '🌫️';
    if (code >= 51 && code <= 57) return '🌦️';
    if (code >= 61 && code <= 67) return '🌧️';
    if (code >= 71 && code <= 77 || code == 85 || code == 86) return '❄️';
    if (code >= 80 && code <= 82) return '🌦️';
    if (code >= 95) return '⛈️';
    return '🌤️';
  }

  /// Builds a cute, Zalo-style helpful tip strictly from real forecast numbers.
  static String buildZaloTipVi(TomorrowWeatherForecast forecast) {
    return AppStrings.current.zaloWeatherTip(
      code: forecast.weatherCode,
      precipProbability: forecast.precipProbability,
      tempMinC: forecast.tempMinC,
      tempMaxC: forecast.tempMaxC,
    );
  }
}
