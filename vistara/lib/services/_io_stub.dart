// Stub used on web — none of these functions are ever called at runtime
// (all call sites are guarded by `kIsWeb == false`), but the web compiler
// still needs the symbols to exist so it can tree-shake them.

Future<String> writeNativePdf({
  required List<int> pdfBytes,
  required String safeName,
  required int timestamp,
}) async {
  throw UnsupportedError('writeNativePdf is not supported on web.');
}

Future<void> deleteNativeFile(String path) async {
  throw UnsupportedError('deleteNativeFile is not supported on web.');
}

Future<List<int>?> readNativeFile(String path) async {
  throw UnsupportedError('readNativeFile is not supported on web.');
}

Future<bool> nativeFileExists(String path) async => false;
