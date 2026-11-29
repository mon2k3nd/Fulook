import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import '../models/settings_model.dart';
import 'location_service.dart';

/// High performance image watermark stamping service.
/// Uses package:image to decode raw image, bake EXIF orientation, draw clean flat
/// typography directly onto image pixels with subtle shadow contrast, and re-encode to high quality JPEG.
/// 100% offline, zero server required.
class WatermarkService {
  static final WatermarkService instance = WatermarkService._();
  WatermarkService._();

  factory WatermarkService() => instance;

  /// Normalize Vietnamese text and special typography characters for safe rendering with bitmap fonts.
  static String normalizeVietnamese(String str) => _normalizeVietnamese(str);

  /// Apply watermark on image file at [imagePath], returning the stamped [File].
  Future<File> applyWatermark({
    required String imagePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    DateTime? timestamp,
  }) async {
    final bytes = await File(imagePath).readAsBytes();
    final stampedBytes = await applyWatermarkToBytes(
      imageBytes: bytes,
      settings: settings,
      position: position,
      address: address,
      timestamp: timestamp,
    );

    final outputFile = File(imagePath);
    await outputFile.writeAsBytes(stampedBytes);
    return outputFile;
  }

  /// Apply watermark directly on raw image bytes.
  Future<Uint8List> applyWatermarkToBytes({
    required Uint8List imageBytes,
    required SettingsModel settings,
    Position? position,
    String? address,
    DateTime? timestamp,
  }) async {
    return compute(_stampImageIsolate, _WatermarkJob(
      imageBytes: imageBytes,
      settings: settings,
      position: position != null ? _PositionDto.fromPosition(position) : null,
      address: address,
      timestamp: timestamp ?? DateTime.now(),
    ));
  }
}

/// DTO for isolating Geolocator Position data across Isolate boundary.
class _PositionDto {
  final double latitude;
  final double longitude;
  final double altitude;
  final double heading;
  final double accuracy;

  const _PositionDto({
    required this.latitude,
    required this.longitude,
    required this.altitude,
    required this.heading,
    required this.accuracy,
  });

  factory _PositionDto.fromPosition(Position position) {
    return _PositionDto(
      latitude: position.latitude,
      longitude: position.longitude,
      altitude: position.altitude,
      heading: position.heading,
      accuracy: position.accuracy,
    );
  }
}

class _WatermarkJob {
  final Uint8List imageBytes;
  final SettingsModel settings;
  final _PositionDto? position;
  final String? address;
  final DateTime timestamp;

  _WatermarkJob({
    required this.imageBytes,
    required this.settings,
    required this.position,
    this.address,
    required this.timestamp,
  });
}

/// Strip Vietnamese accents and normalize special typographic characters
/// (smart quotes, dashes, ellipsis, bullet points, special spaces) for clean,
/// infallible rendering with bitmap fonts.
String _normalizeVietnamese(String str) {
  // Normalize typography characters to safe standard ASCII
  String result = str
      .replaceAll('…', '...')
      .replaceAll(RegExp(r'[–—―−‐‑]'), '-')
      .replaceAll(RegExp(r'[“”„‟″«»]'), '"')
      .replaceAll(RegExp(r"[‘’‚‛′‵´`']"), "'")
      .replaceAll(RegExp(r'[•◦‣∙·]'), '-')
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u200B', '');

  const vietnameseMap = {
    'a': 'áàảãạăắằẳẵặâấầẩẫậ',
    'A': 'ÁÀẢÃẠĂẮẰẲẴẶÂẤẦẨẪẬ',
    'd': 'đ',
    'D': 'Đ',
    'e': 'éèẻẽẹêếềểễệ',
    'E': 'ÉÈẺẼẸÊẾỀỂỄỆ',
    'i': 'íìỉĩị',
    'I': 'ÍÌỈĨỊ',
    'o': 'óòỏõọôốồổỗộơớờởỡợ',
    'O': 'ÓÒỎÕỌÔỐỒỔỖỘƠỚỜỞỠỢ',
    'u': 'úùủũụưứừửữự',
    'U': 'ÚÙỦŨỤƯỨỪỬỮỰ',
    'y': 'ýỳỷỹỵ',
    'Y': 'ÝỲỶỸỴ',
  };
  vietnameseMap.forEach((replacement, chars) {
    for (int i = 0; i < chars.length; i++) {
      result = result.replaceAll(chars[i], replacement);
    }
  });
  return result;
}

List<String> _wrapText(String text, int maxChars) {
  if (text.length <= maxChars) return [text];
  final words = text.split(' ');
  final result = <String>[];
  var currentLine = StringBuffer();

  for (final word in words) {
    if (currentLine.length + word.length + 1 > maxChars) {
      if (currentLine.isNotEmpty) {
        result.add(currentLine.toString());
        currentLine = StringBuffer();
      }
    }
    if (currentLine.isNotEmpty) {
      currentLine.write(' ');
    }
    currentLine.write(word);
  }
  if (currentLine.isNotEmpty) {
    result.add(currentLine.toString());
  }
  return result;
}

/// Top-level isolate function for background pixel manipulation.
Uint8List _stampImageIsolate(_WatermarkJob job) {
  final decoded = img.decodeImage(job.imageBytes);
  if (decoded == null) {
    return job.imageBytes;
  }

  // Bake orientation to ensure pixels align correctly with EXIF tags
  final image = img.bakeOrientation(decoded);

  final lines = <String>[];
  final settings = job.settings;

  // 1. App name
  if (settings.showAppName && settings.appName.trim().isNotEmpty) {
    lines.add(settings.appName.trim().toUpperCase());
  }

  // 2. Date and Time
  if (settings.showDateTime) {
    final formattedDate = DateFormat('yyyy-MM-dd  HH:mm:ss').format(job.timestamp);
    lines.add(formattedDate);
  }

  // 3. Coordinates
  if (settings.showCoordinates) {
    if (job.position != null) {
      final coords = LocationService.formatCoordinatesFromLatLng(
        job.position!.latitude,
        job.position!.longitude,
      );
      lines.add(coords);
    } else {
      lines.add('GPS: Dang tim toa do...');
    }
  }

  // 4. Altitude
  if (settings.showAltitude) {
    if (job.position != null) {
      final alt = LocationService.formatAltitudeFromNum(job.position!.altitude);
      lines.add('Cao do: $alt');
    }
  }

  // 5. Compass Heading
  if (settings.showHeading && job.position != null && job.position!.heading >= 0) {
    final headingStr = _normalizeVietnamese(LocationService.formatHeading(job.position!.heading));
    if (headingStr.isNotEmpty) {
      lines.add('Huong: $headingStr');
    }
  }

  // 6. GPS Accuracy
  if (settings.showAccuracy && job.position != null && job.position!.accuracy > 0) {
    final accStr = LocationService.formatAccuracy(job.position!.accuracy);
    if (accStr.isNotEmpty) {
      lines.add('Sai so: $accStr');
    }
  }

  // 7. Custom Project Note
  if (settings.showCustomNote && settings.customNote.trim().isNotEmpty) {
    final note = _normalizeVietnamese(settings.customNote.trim());
    lines.addAll(_wrapText('Ghi chu: $note', 42));
  }

  // 8. Accurate Address
  if (settings.showAddress && job.address != null && job.address!.trim().isNotEmpty) {
    final cleanAddr = _normalizeVietnamese(job.address!.trim());
    lines.addAll(_wrapText(cleanAddr, 42));
  }

  if (lines.isEmpty) {
    return Uint8List.fromList(img.encodeJpg(image, quality: 92));
  }

  // Select appropriate font size based on image resolution
  final imgWidth = image.width;
  final imgHeight = image.height;
  final minDim = imgWidth < imgHeight ? imgWidth : imgHeight;

  // Use bitmap fonts from package:image
  img.BitmapFont font;
  int lineHeight;
  int shadowOffset;

  if (minDim >= 2000) {
    font = img.arial48;
    lineHeight = 60;
    shadowOffset = 3;
  } else if (minDim >= 1000) {
    font = img.arial24;
    lineHeight = 34;
    shadowOffset = 2;
  } else {
    font = img.arial14;
    lineHeight = 20;
    shadowOffset = 1;
  }

  final margin = (minDim * 0.04).round().clamp(16, 60);

  // Compute text bounds
  int maxLineWidth = 0;
  for (final line in lines) {
    // Each character in arial fonts has approximate width ~0.55 * font.lineHeight
    final estWidth = (line.length * (font.lineHeight * 0.58)).round();
    if (estWidth > maxLineWidth) {
      maxLineWidth = estWidth;
    }
  }

  final totalBlockHeight = lines.length * lineHeight;

  final paddingX = (lineHeight * 0.45).round().clamp(12, 36);
  final paddingY = (lineHeight * 0.4).round().clamp(10, 30);
  final cardRadius = (minDim * 0.012).round().clamp(8, 24);

  // Compute origin (x, y) based on position
  int startX;
  int startY;

  switch (settings.watermarkPosition) {
    case WatermarkPosition.topLeft:
      startX = margin + paddingX;
      startY = margin + paddingY;
      break;
    case WatermarkPosition.topRight:
      startX = imgWidth - margin - maxLineWidth - paddingX;
      startY = margin + paddingY;
      break;
    case WatermarkPosition.bottomRight:
      startX = imgWidth - margin - maxLineWidth - paddingX;
      startY = imgHeight - margin - totalBlockHeight - paddingY;
      break;
    case WatermarkPosition.bottomLeft:
      startX = margin + paddingX;
      startY = imgHeight - margin - totalBlockHeight - paddingY;
      break;
  }

  if (startX < margin + paddingX) startX = margin + paddingX;
  if (startY < margin + paddingY) startY = margin + paddingY;

  // Ensure startX does not cause text to clip past the right border
  final maxAllowedStartX = imgWidth - margin - maxLineWidth - paddingX;
  if (startX > maxAllowedStartX && maxAllowedStartX >= margin + paddingX) {
    startX = maxAllowedStartX;
  }

  final cardX1 = (startX - paddingX).clamp(0, imgWidth - 1);
  final cardY1 = (startY - paddingY).clamp(0, imgHeight - 1);
  final cardX2 = (startX + maxLineWidth + paddingX).clamp(0, imgWidth - 1);
  final cardY2 = (startY + totalBlockHeight + paddingY).clamp(0, imgHeight - 1);

  if (cardX2 > cardX1 && cardY2 > cardY1) {
    // Draw semi-transparent dark rounded container (#0D131D with opacity ~170)
    img.fillRect(
      image,
      x1: cardX1,
      y1: cardY1,
      x2: cardX2,
      y2: cardY2,
      color: img.ColorRgba8(13, 19, 29, 170),
      radius: cardRadius,
    );

    // Draw subtle card border (#243248 with opacity ~190)
    img.drawRect(
      image,
      x1: cardX1,
      y1: cardY1,
      x2: cardX2,
      y2: cardY2,
      color: img.ColorRgba8(36, 50, 72, 190),
      radius: cardRadius,
    );
  }

  // Crisp white foreground and soft black shadow
  final shadowColor = img.ColorRgba8(0, 0, 0, 160);
  final textColor = img.ColorRgba8(255, 255, 255, 255);

  for (int i = 0; i < lines.length; i++) {
    final line = lines[i];
    final y = startY + (i * lineHeight);

    // Subtle 4-directional / drop shadow for maximum readability on any background
    img.drawString(image, line, font: font, x: startX + shadowOffset, y: y + shadowOffset, color: shadowColor);
    img.drawString(image, line, font: font, x: startX - 1, y: y, color: shadowColor);
    img.drawString(image, line, font: font, x: startX, y: y - 1, color: shadowColor);

    // Clean flat primary text
    img.drawString(image, line, font: font, x: startX, y: y, color: textColor);
  }

  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
}
