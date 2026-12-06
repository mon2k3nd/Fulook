import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

const int _maxLogoBytes = 12 * 1024 * 1024;

/// Opens the browser's native file chooser (`<input type="file" accept="image/*">`)
/// and returns selected image bytes cleanly on Chrome/Safari/Edge.
Future<Uint8List?> pickCustomLogoImageBytes() async {
  final doc = globalContext.getProperty<JSObject?>('document'.toJS);
  if (doc == null) return null;

  final input = doc.callMethod<JSObject?>('createElement'.toJS, 'input'.toJS);
  if (input == null) return null;

  input.setProperty('type'.toJS, 'file'.toJS);
  input.setProperty('accept'.toJS, 'image/*'.toJS);
  final style = input.getProperty<JSObject?>('style'.toJS);
  style?.setProperty('display'.toJS, 'none'.toJS);

  final body = doc.getProperty<JSObject?>('body'.toJS);
  body?.callMethod<JSAny?>('appendChild'.toJS, input);

  final completer = Completer<Uint8List?>();
  Timer? focusFallbackTimer;
  late final JSFunction onChange;
  late final JSFunction onCancel;
  late final JSFunction onWindowFocus;

  void finish(Uint8List? bytes) {
    focusFallbackTimer?.cancel();
    focusFallbackTimer = null;
    if (!completer.isCompleted) {
      final valid =
          (bytes != null && bytes.isNotEmpty && bytes.length <= _maxLogoBytes)
              ? bytes
              : null;
      completer.complete(valid);
    }
    try {
      input.callMethod<JSAny?>('removeEventListener'.toJS, 'change'.toJS, onChange);
      input.callMethod<JSAny?>('removeEventListener'.toJS, 'cancel'.toJS, onCancel);
      globalContext.callMethod<JSAny?>(
        'removeEventListener'.toJS,
        'focus'.toJS,
        onWindowFocus,
      );
      input.callMethod<JSAny?>('remove'.toJS);
    } catch (_) {}
  }

  onChange = ((JSAny? _) {
    final files = input.getProperty<JSObject?>('files'.toJS);
    final file = files?.callMethod<JSObject?>('item'.toJS, 0.toJS);
    if (file == null) {
      finish(null);
      return;
    }
    final promise = file.callMethod<JSPromise<JSArrayBuffer>>('arrayBuffer'.toJS);
    promise.toDart.then(
      (buf) => finish(buf.toDart.asUint8List()),
      onError: (_) => finish(null),
    );
  }).toJS;

  onCancel = ((JSAny? _) => finish(null)).toJS;

  // Safari/older WebViews may not dispatch 'cancel' when the file dialog closes.
  onWindowFocus = ((JSAny? _) {
    focusFallbackTimer?.cancel();
    focusFallbackTimer = Timer(const Duration(milliseconds: 600), () {
      if (completer.isCompleted) return;
      final files = input.getProperty<JSObject?>('files'.toJS);
      final len = (files?.getProperty<JSNumber?>('length'.toJS))?.toDartInt ?? 0;
      if (len == 0) {
        finish(null);
      }
    });
  }).toJS;

  input.callMethod<JSAny?>('addEventListener'.toJS, 'change'.toJS, onChange);
  input.callMethod<JSAny?>('addEventListener'.toJS, 'cancel'.toJS, onCancel);
  globalContext.callMethod<JSAny?>(
    'addEventListener'.toJS,
    'focus'.toJS,
    onWindowFocus,
  );
  try {
    input.callMethod<JSAny?>('click'.toJS);
  } catch (_) {
    finish(null);
  }

  return completer.future;
}
