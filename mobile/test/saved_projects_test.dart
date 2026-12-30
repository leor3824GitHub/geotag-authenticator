import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/saved_projects.dart';

import 'fakes.dart';

void main() {
  late Directory directory;
  late File file;
  Project of(String code, {double? lat = 14.6}) => Project.fromJson(project(code, lat: lat, contract: 'C-1', photos: 2));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('saved_test');
    file = File('${directory.path}/saved.json');
  });
  tearDown(() => directory.delete(recursive: true));

  test('projects survive a restart unchanged', () async {
    final before = [of('P-1'), of('P-2', lat: null)];
    await SavedProjects(file).replace(before);
    final after = (await SavedProjects(file).load())!;
    expect([for (final p in after.projects) p.toJson()], [for (final p in before) p.toJson()]);
    expect(DateTime.now().difference(after.savedAt).inMinutes, 0);
  });

  test('a new set replaces the old one, even when saved at the same time', () async {
    final saved = SavedProjects(file);
    await Future.wait([saved.replace([of('P-1')]), saved.replace([of('P-2')])]);
    expect([for (final p in (await saved.load())!.projects) p.code], ['P-2']);
    expect(file.readAsStringSync(), isNot(contains('P-1')));
    expect(directory.listSync(), hasLength(1));
  });

  for (final damaged in ['', '{', '[]', '{"saved_at": 1}', '{"saved_at": "2026-01-10T04:00:00Z", "projects": [{}]}']) {
    test('ignores the damaged file "$damaged"', () async {
      file.writeAsStringSync(damaged);
      expect(await SavedProjects(file).load(), isNull);
    });
  }

  test('nothing saved', () async => expect(await SavedProjects(file).load(), isNull));
}
