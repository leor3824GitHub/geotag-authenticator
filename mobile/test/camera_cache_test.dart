import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/camera_cache.dart';

void main() {
  late Directory cache;
  setUp(() async => cache = await Directory.systemTemp.createTemp('camera_cache_test'));
  tearDown(() async {
    if (await cache.exists()) await cache.delete(recursive: true);
  });

  test('deletes only photos that the camera left', () async {
    for (final name in ['CAP1.jpg', 'CAP22.jpg', 'CAP1.txt', 'other.jpg']) {
      await File('${cache.path}/$name').writeAsString('synthetic');
    }
    await Directory('${cache.path}/CAPfolder.jpg').create();
    await deleteUnsignedPhotos(cache);
    final left = [await for (final f in cache.list()) f.path.split(RegExp(r'[/\\]')).last]..sort();
    expect(left, ['CAP1.txt', 'CAPfolder.jpg', 'other.jpg']);
  });

  test('a missing cache folder does not stop the app', () async {
    await cache.delete();
    await deleteUnsignedPhotos(cache);
  });
}
