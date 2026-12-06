import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// Opens the browser's native file chooser (`<input type="file" accept="image/*">`)
/// and returns selected image bytes cleanly on Chrome/Safari/Edge.
Future<Uint8List?> pickCustomLogoImageBytes() async {
  final doc = globalContext.getProperty<JSObject?>('document'.toJS);
  if (doc == null) return null;

  final input = doc.callMethod<JSObject?>('createElement'.toJS, 'input'.toJS);
  if (input == null) return null;

  input.setProperty('type'.toJS, 'file'.toJS);
  input.setProperty('accept'.toJS, 'image/*'.toJS);

  final completer = Completer<Uint8List?>();
  void finish(Uint8List? bytes) {
    if (!completer.isCompleted) {
      completer.complete(bytes);
    }
  }

  final onChange = ((JSAny? _) {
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

  final onCancel = ((JSAny? _) => finish(null)).toJS;

  input.callMethod<JSAny?>('addEventListener'.toJS, 'change'.toJS, onChange);
  input.callMethod<JSAny?>('addEventListener'.toJS, 'cancel'.toJS, onCancel);
  input.callMethod<JSAny?>('click'.toJS);

  return completer.future;
}
