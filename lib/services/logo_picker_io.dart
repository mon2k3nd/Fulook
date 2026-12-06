import 'package:flutter/services.dart';

const MethodChannel _mediaPickerChannel =
    MethodChannel('com.fulook.fulook/media_picker');

/// Picks raw image bytes from the host Android system file picker.
Future<Uint8List?> pickCustomLogoImageBytes() async {
  try {
    final res = await _mediaPickerChannel
        .invokeMethod<Uint8List>('pickImageBytes');
    if (res == null || res.isEmpty) return null;
    return res;
  } catch (_) {
    return null;
  }
}
