// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

Future<void> platformOpenPdf(Uint8List bytes, String fileName) async {
  _triggerBrowserAction(bytes, fileName, download: false);
}

Future<void> platformSharePdf(Uint8List bytes, String fileName) async {
  _triggerBrowserAction(bytes, fileName, download: true);
}

void _triggerBrowserAction(
  Uint8List bytes,
  String fileName, {
  required bool download,
}) {
  final blob = html.Blob([bytes], 'application/pdf');
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)
    ..target = download ? '_self' : '_blank'
    ..rel = 'noopener';
  if (download) anchor.download = fileName;
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  html.Url.revokeObjectUrl(url);
}
