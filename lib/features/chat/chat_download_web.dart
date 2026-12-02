import 'dart:js_interop';

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external String get visibilityState;
  external _DownloadLink createElement(String tag);
}

extension type _DownloadLink(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
}

Future<void> downloadChatFile(Future<Uri> Function() authorize) async {
  final uri = await authorize();
  if (uri.scheme != 'https' || uri.host.isEmpty) {
    throw StateError('Download unavailable');
  }
  // The authorized signed URL sets Content-Disposition: attachment.
  _document.createElement('a')
    ..href = uri.toString()
    ..download = ''
    ..click();
}

bool chatDocumentVisible() => _document.visibilityState == 'visible';
