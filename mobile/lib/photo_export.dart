import 'dart:io';

import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:share_plus/share_plus.dart';

/// Gives signed photos to other apps, always as the exact signed file.
abstract interface class PhotoExport {
  /// Whether the person has read what sharing a photo reveals.
  Future<bool> get noticeRead;
  Future<void> rememberNotice();

  /// Opens the phone's share sheet.
  Future<void> share(File photo, {required String name, required String text});

  /// Lets the person choose where to save the photo. False when they changed their mind.
  Future<bool> save(File photo, {required String name});
}

class PhonePhotoExport implements PhotoExport {
  PhonePhotoExport({required this._notice, required this._cache});

  final File _notice; // exists once the notice was read
  final Directory _cache;

  Directory get _copies => Directory('${_cache.path}/shared_photos');

  @override
  Future<bool> get noticeRead => _notice.exists();

  @override
  Future<void> rememberNotice() async {
    try {
      await _notice.create();
    } on FileSystemException {
      // Storage is full: it is shown again next time.
    }
  }

  /// Copied first, because apps see the file's name, and the app's own name for it holds the exact time.
  @override
  Future<void> share(File photo, {required String name, required String text}) async {
    await _delete(_copies);
    await _copies.create(recursive: true);
    final copy = await photo.copy('${_copies.path}/$name');
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(copy.path, mimeType: 'image/jpeg')], text: text));
    } finally {
      await _delete(_copies); // the plugin made its own copy
    }
  }

  @override
  Future<bool> save(File photo, {required String name}) async =>
      await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(sourceFilePath: photo.path, fileName: name, mimeTypesFilter: ['image/jpeg']),
      ) !=
      null;

  /// Deletes the copies made for other apps. Call it only when the app starts, because the app that received a
  /// photo may still be reading it. A failure must not stop the app from opening.
  Future<void> deleteCopies() async {
    await _delete(_copies);
    await _delete(Directory('${_cache.path}/share_plus'));
  }

  static Future<void> _delete(Directory folder) async {
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } on FileSystemException {
      // The next start tries again.
    }
  }
}
