import 'dart:convert';
import 'dart:io';

import 'api.dart';

typedef SavedList = ({DateTime savedAt, List<Project> projects});

/// The projects last found nearby, in private app storage, for use without a connection.
/// Each set replaces the one before, so that no history of places builds up.
class SavedProjects {
  SavedProjects(this._file);

  final File _file;
  Future<void> _writing = Future.value();

  /// Null when nothing usable is saved.
  Future<SavedList?> load() async {
    try {
      final json = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return (
        savedAt: DateTime.parse(json['saved_at'] as String),
        projects: [for (final p in json['projects'] as List) Project.fromJson(p as Map<String, dynamic>)],
      );
    } on Exception {
      return null;
    } on TypeError {
      return null; // damaged, or from another version of the app
    }
  }

  Future<void> replace(List<Project> projects) => _writing = _writing.then((_) => _write(projects));

  Future<void> _write(List<Project> projects) async {
    try {
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'saved_at': DateTime.now().toUtc().toIso8601String(),
          'projects': [for (final p in projects) p.toJson()],
        }),
        flush: true,
      );
      await temporary.rename(_file.path);
    } on FileSystemException {
      // Storage is full. The list still works while there is a connection.
    }
  }
}
