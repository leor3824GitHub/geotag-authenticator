import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

/// What a contributor saw. Names match the server's values.
enum Report {
  matchesClaim('matches_claim', 'The project matches its record'),
  noProject('no_project', 'I found no project here'),
  substandard('substandard', 'The work appears substandard');

  const Report(this.value, this.label);
  final String value;
  final String label;
}

/// Everything about a photo that is known when it is taken.
class CaptureDetails {
  const CaptureDetails({
    required this.contractId,
    required this.nonce,
    required this.capturedAt,
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.isMockLocation,
    this.report,
  });

  final String? contractId;

  /// Null for an offline capture.
  final String? nonce;
  final DateTime capturedAt;
  final double latitude;
  final double longitude;
  final double accuracyM;
  final bool isMockLocation;
  final Report? report;

  /// Field formats are defined by backend/manifest.py.
  Map<String, Object?> toManifest({
    required String deviceIdHash,
    required String? phoneIdHash,
    required String imageSha256,
  }) => {
    'version': 1,
    'contract_id': contractId,
    'device_id_hash': deviceIdHash,
    'phone_id_hash': phoneIdHash,
    'nonce': nonce,
    'captured_at': '${capturedAt.toUtc().toIso8601String().substring(0, 19)}Z',
    'lat_e7': (latitude * 1e7).round(),
    'lon_e7': (longitude * 1e7).round(),
    'accuracy_mm': (accuracyM * 1000).ceil(),
    'is_mock_location': isMockLocation,
    'image_sha256': imageSha256,
    'report': report?.value,
  };
}

/// Sorted keys and no spaces: the exact text that is signed and sent.
String canonicalJson(Map<String, Object?> fields) => jsonEncode(SplayTreeMap<String, Object?>.of(fields));

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

final contractIdPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');
