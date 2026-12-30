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

  /// Deletes the copy made for another app, or all copies.
  Future<void> deleteCopies([String? name]);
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

  @override
  Future<void> share(File photo, {required String name, required String text}) => _withCopy(photo, name, (copy) async {
    // The plugin makes its own copy for the other app.
    await SharePlus.instance.share(ShareParams(files: [XFile(copy.path, mimeType: 'image/jpeg')], text: text));
  });

  @override
  Future<bool> save(File photo, {required String name}) => _withCopy(photo, name, (copy) async {
    final saved = await FlutterFileDialog.saveFile(
      params: SaveFileDialogParams(sourceFilePath: copy.path, fileName: name, mimeTypesFilter: ['image/jpeg']),
    );
    return saved != null;
  });

  /// Other apps see the file's name, and plugins log its path. The app's own name for it holds the exact time, so
  /// they only ever get a copy that is named after the code.
  Future<T> _withCopy<T>(File photo, String name, Future<T> Function(File copy) use) async {
    await _delete(_copies);
    await _copies.create(recursive: true);
    try {
      return await use(await photo.copy('${_copies.path}/$name'));
    } finally {
      await _delete(_copies);
    }
  }

  /// The app that received a photo may still be reading its copy, so call this only when the app starts, or when
  /// the person deletes the photo. A failure must not stop either.
  @override
  Future<void> deleteCopies([String? name]) async {
    for (final folder in [_copies, Directory('${_cache.path}/share_plus')]) {
      await _delete(name == null ? folder : File('${folder.path}/$name'));
    }
  }

  static Future<void> _delete(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) await entity.delete(recursive: true);
    } on FileSystemException {
      // The next start tries again.
    }
  }
}
