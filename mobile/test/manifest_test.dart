import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/manifest.dart';

void main() {
  final vector =
      jsonDecode(File('../backend/tests/manifest_v1.json').readAsStringSync()) as Map<String, dynamic>;
  final fields = vector['fields'] as Map<String, dynamic>;

  test('canonical JSON matches the backend', () {
    expect(canonicalJson(fields), vector['canonical']);
  });

  test('capture details produce the same manifest as the backend', () {
    final details = CaptureDetails(
      contractId: 'SAMPLE-0001',
      nonce: fields['nonce'] as String,
      capturedAt: DateTime.utc(2026, 1, 10, 4, 0, 0, 987),
      latitude: 14.5,
      longitude: 120.8,
      accuracyM: 8.5,
      isMockLocation: false,
      report: Report.matchesClaim,
    );
    final manifest = details.toManifest(
      deviceIdHash: fields['device_id_hash'] as String,
      phoneIdHash: fields['phone_id_hash'] as String,
      imageSha256: sha256Hex(utf8.encode('example image bytes')),
    );
    expect(canonicalJson(manifest), vector['canonical']);
  });
}
