import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/location.dart';
import 'package:geotag_capture/main.dart';
import 'package:geotag_capture/photo_export.dart';
import 'package:geotag_capture/saved_projects.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'capture_queue_test.dart' show FakeTrust;

export 'capture_queue_test.dart' show FakeTrust, accepted, refused;

Map<String, Object?> project(String code, {String? name, double? lat = 14.6, double lon = 121, String? contract, int photos = 0, String? note, double? area = 100}) => {
  'contract_id': code,
  'name': name ?? 'Synthetic $code',
  'source_contract_id': contract,
  'agency': 'Sample Office',
  'region': 'Sample Region',
  'province': null,
  'cities': ['SAMPLE TOWN'],
  'infra_types': ['Roads'],
  'latitude': lat,
  'longitude': lat == null ? null : lon,
  'location_note': note,
  'geofence_m': area,
  'capture_count': photos,
};

/// Answers the project endpoints, and records what it was asked. No connection while [projects] is null.
class FakeServer {
  FakeServer({this.projects = const []});

  List<Map<String, Object?>>? projects;
  Map<String, Object?> map = {'pins': <Object>[], 'clusters': <Object>[]};
  final requests = <Uri>[];
  bool mapFails = false;
  Completer<void>? holdLookup;
  final saved = MemorySaved();
  final location = FakeLocation();
  late CaptureQueue queue;

  Iterable<Uri> to(String path) => requests.where((r) => r.path == path);

  late final api = Api('http://server', MockClient((request) async {
    requests.add(request.url);
    final found = projects;
    if (found == null || request.method != 'GET') throw const SocketException('offline');
    if (mapFails && request.url.path == '/v1/project-map') throw const SocketException('offline');
    final id = request.url.queryParameters['id']?.toLowerCase();
    if (id != null) await holdLookup?.future;
    final listed = [
      for (final p in found)
        if (id == null || '${p['contract_id']}'.toLowerCase() == id || '${p['source_contract_id']}'.toLowerCase() == id) p,
    ];
    return http.Response(
      jsonEncode(switch (request.url.path) {
        '/v1/project-map' => map,
        '/v1/project-filters' => {
          'regions': [{'value': 'Sample Region', 'count': 2}, {'value': 'none', 'count': 1}],
          'provinces': <Object>[],
          'infra_types': <Object>[],
        },
        _ => {'total': listed.length, 'projects': listed},
      }),
      200,
    );
  }));

  Future<void> open(WidgetTester tester) async {
    final trust = FakeTrust();
    queue = CaptureQueue(Directory('unused'), api, trust);
    await tester.pumpWidget(
      CaptureApp(api: api, queue: queue, trust: trust, saved: saved, location: location, export: FakeExport(), tiles: BlankTiles()),
    );
    await settle(tester);
  }
}

class MemorySaved implements SavedProjects {
  SavedList? list;
  @override
  Future<SavedList?> load() async => list;
  @override
  Future<void> replace(List<Project> projects) async => list = (savedAt: DateTime.utc(2026, 1, 10, 4), projects: projects);
}

class FakeLocation implements LocationSource {
  LatLng? here;
  bool allowed = false; // given before the app opened
  LocationProblem? problem;
  final asked = <bool>[];

  @override
  Future<LatLng?> current({required bool ask}) async {
    asked.add(ask);
    if (!ask && !allowed) return null;
    if (problem case final problem?) throw problem;
    return here;
  }
}

/// Records which photos were handed to other apps.
class FakeExport implements PhotoExport {
  final shared = <(File, String, String)>[];
  final saved = <(File, String)>[];
  final deletedCopies = <String?>[];
  bool read = false;
  bool changesMind = false;
  bool fails = false;

  @override
  Future<bool> get noticeRead async => read;
  @override
  Future<void> rememberNotice() async => read = true;
  @override
  Future<void> deleteCopies([String? name]) async => deletedCopies.add(name);
  @override
  Future<void> share(File photo, {required String name, required String text}) async {
    if (fails) throw const FileSystemException('full');
    shared.add((photo, name, text));
  }

  @override
  Future<bool> save(File photo, {required String name}) async {
    if (fails) throw const FileSystemException('full');
    if (!changesMind) saved.add((photo, name));
    return !changesMind;
  }
}

class BlankTiles extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => MemoryImage(_pixel);
  static final _pixel = Uint8List.fromList(base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  ));
}

/// The camera screen may keep a spinner going, so pumpAndSettle could wait forever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
