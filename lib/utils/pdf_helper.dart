import 'dart:typed_data';

import 'pdf_helper_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.io) 'pdf_helper_io.dart'
    // ignore: uri_does_not_exist
    if (dart.library.html) 'pdf_helper_web.dart';

/// Open [bytes] as a PDF in the system viewer (mobile) or in a new browser tab (web).
Future<void> openPdfBytes(Uint8List bytes, String fileName) =>
    platformOpenPdf(bytes, fileName);

/// Share [bytes] as a PDF via the share sheet (mobile) or trigger a browser download (web).
Future<void> sharePdfBytes(Uint8List bytes, String fileName) =>
    platformSharePdf(bytes, fileName);
