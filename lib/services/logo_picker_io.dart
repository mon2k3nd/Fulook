import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const int _maxLogoBytes = 12 * 1024 * 1024;

const MethodChannel _mediaPickerChannel =
    MethodChannel('com.fulook.fulook/media_picker');

/// Picks raw image bytes from the host Android system file picker.
Future<Uint8List?> pickCustomLogoImageBytes() async {
  try {
    final res = await _mediaPickerChannel
        .invokeMethod<Uint8List>('pickImageBytes');
    if (res == null || res.isEmpty || res.length > _maxLogoBytes) return null;
    return res;
  } catch (e) {
    debugPrint('pickCustomLogoImageBytes error: $e');
    return null;
  }
}
