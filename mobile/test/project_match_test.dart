import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/project_match.dart';
import 'package:latlong2/latlong.dart';

import 'fakes.dart' show project;

void main() {
  const here = LatLng(14.5, 120.8);
  List<String> at(List<Map<String, Object?>> projects, {LatLng position = here, double accuracy = 10}) => [
    for (final p in projectsAt(position, accuracy, projects.map(Project.fromJson))) p.code,
  ];

  // The backend tests use the same positions.
  final shared = jsonDecode(File('../backend/tests/geofence_v1.json').readAsStringSync()) as Map<String, dynamic>;
  final pin = project(
    'P-1',
    lat: shared['latitude'] as double,
    lon: shared['longitude'] as double,
    area: (shared['geofence_m'] as num).toDouble(),
  );
  for (final p in (shared['positions'] as List).cast<Map<String, dynamic>>()) {
    test('agrees with the server: ${p['name']}', () {
      final position = LatLng((p['lat_e7'] as int) / 1e7, (p['lon_e7'] as int) / 1e7);
      expect(at([pin], position: position, accuracy: (p['accuracy_mm'] as int) / 1000), hasLength(p['within'] as bool ? 1 : 0));
    });
  }

  test('without the accuracy margin, the same position is outside', () {
    const position = LatLng(14.5009851, 120.8); // 109 m north
    expect(at([pin], position: position), ['P-1']);
    expect(at([pin], position: position, accuracy: 1), isEmpty);
  });

  test('overlapping areas come nearest first', () {
    expect(
      at([project('P-far', lat: 14.5008, lon: 120.8), project('P-near', lat: 14.5001, lon: 120.8)]),
      ['P-near', 'P-far'],
    );
  });

  test('nothing matches without a pin, an area or any projects', () {
    expect(at([project('P-1', lat: null), project('P-2', lat: 14.5, lon: 120.8, area: null)]), isEmpty);
    expect(at([]), isEmpty);
  });

  test('a nonce for one project does not work for another, or for none', () {
    Nonce nonce(String? id) => (value: 'n', at: DateTime(2026), projectId: id);
    expect([for (final id in ['P-1', 'P-2', null]) nonce(null).worksFor(id)], [true, true, true]);
    expect([for (final id in ['P-1', 'P-2', null]) nonce('P-1').worksFor(id)], [true, false, false]);
  });
}
