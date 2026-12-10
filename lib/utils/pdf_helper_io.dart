import 'dart:io';
import 'dart:typed_data';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

Future<void> platformOpenPdf(Uint8List bytes, String fileName) async {
  final path = await _writeTempFile(bytes, fileName);
  await OpenFilex.open(path);
}

Future<void> platformSharePdf(Uint8List bytes, String fileName) async {
  final path = await _writeTempFile(bytes, fileName);
  // share_plus 10.x API
  await Share.shareXFiles(
    [XFile(path, mimeType: 'application/pdf')],
    subject: fileName,
  );
}

Future<String> _writeTempFile(Uint8List bytes, String fileName) async {
  final dir = await getTemporaryDirectory();
  final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
  final file = File('${dir.path}/$safe');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
