import 'dart:typed_data';

Future<void> platformOpenPdf(Uint8List bytes, String fileName) async {
  throw UnsupportedError('PDF viewing is not supported on this platform.');
}

Future<void> platformSharePdf(Uint8List bytes, String fileName) async {
  throw UnsupportedError('PDF sharing is not supported on this platform.');
}
