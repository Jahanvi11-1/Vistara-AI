// Native implementation — available on Android, iOS, Windows, macOS, Linux.
// Never compiled on web because of the conditional import in
// report_storage_service.dart.

import 'dart:io';
import 'package:path_provider/path_provider.dart';

Future<String> writeNativePdf({
  required List<int> pdfBytes,
  required String safeName,
  required int timestamp,
}) async {
  final directory = await getApplicationDocumentsDirectory();
  final reportsDir = Directory('${directory.path}/vistara_reports');

  if (!reportsDir.existsSync()) {
    reportsDir.createSync(recursive: true);
  }

  final pdfPath = '${reportsDir.path}/${safeName}_$timestamp.pdf';
  await File(pdfPath).writeAsBytes(pdfBytes, flush: true);
  return pdfPath;
}

Future<void> deleteNativeFile(String path) async {
  final file = File(path);
  if (file.existsSync()) {
    await file.delete();
  }
}

Future<List<int>?> readNativeFile(String path) async {
  final file = File(path);
  if (!file.existsSync()) return null;
  return file.readAsBytes();
}

Future<bool> nativeFileExists(String path) async {
  return File(path).existsSync();
}
