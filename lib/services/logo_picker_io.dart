import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const int defaultMaxLogoPickerBytes = 12 * 1024 * 1024;
const int defaultMaxInspectPickerBytes = 32 * 1024 * 1024;

const MethodChannel _mediaPickerChannel =
    MethodChannel('com.fulook.fulook/media_picker');

class PickedImageResult {
  const PickedImageResult({this.bytes, this.tooLarge = false});

  final Uint8List? bytes;
  final bool tooLarge;

  bool get hasBytes => bytes != null && bytes!.isNotEmpty;
}

/// Picks image bytes via native system picker, distinguishing user cancel from
/// oversized files (`FILE_TOO_LARGE`) and optionally preserving embedded metadata.
Future<PickedImageResult> pickImageBytesDetailed({
  bool preserveMetadata = false,
  int maxBytes = defaultMaxLogoPickerBytes,
}) async {
  try {
    final Map<String, Object>? args =
        (preserveMetadata || maxBytes != defaultMaxLogoPickerBytes)
            ? <String, Object>{
                'preserveMetadata': preserveMetadata,
                'maxBytes': maxBytes,
              }
            : null;
    final res = await _mediaPickerChannel.invokeMethod<Uint8List>(
      'pickImageBytes',
      args,
    );
    if (res == null || res.isEmpty) return const PickedImageResult();
    if (res.length > maxBytes) return const PickedImageResult(tooLarge: true);
    return PickedImageResult(bytes: res);
  } on PlatformException catch (e) {
    if (e.code == 'FILE_TOO_LARGE') {
      return const PickedImageResult(tooLarge: true);
    }
    debugPrint('pickImageBytesDetailed PlatformException: $e');
    return const PickedImageResult();
  } catch (e) {
    debugPrint('pickImageBytesDetailed error: $e');
    return const PickedImageResult();
  }
}

/// Picks raw image bytes from the host Android/iOS system file picker.
Future<Uint8List?> pickCustomLogoImageBytes() async {
  final result = await pickImageBytesDetailed();
  return result.bytes;
}
