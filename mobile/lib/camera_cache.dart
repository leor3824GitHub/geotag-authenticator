import 'dart:io';

final _cameraPhoto = RegExp(r'^CAP[^/\\]*\.jpg$');

/// Deletes photos that the camera left in the cache when the app stopped before they were signed or discarded.
/// Call it only when the app starts, before the camera can open. A failure must not stop the app from opening.
Future<void> deleteUnsignedPhotos(Directory cache) async {
  try {
    await for (final file in cache.list(followLinks: false)) {
      if (file is! File || !_cameraPhoto.hasMatch(file.uri.pathSegments.last)) continue;
      try {
        await file.delete();
      } on FileSystemException {
        // The next start tries again.
      }
    }
  } on FileSystemException {
    // There is no cache folder yet.
  }
}
