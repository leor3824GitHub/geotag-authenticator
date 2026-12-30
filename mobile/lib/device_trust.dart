import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'manifest.dart';

/// Signing and attestation, which each platform implements natively.
abstract interface class DeviceTrust {
  /// The device's public key, DER SubjectPublicKeyInfo.
  Future<Uint8List> publicKey();

  /// ECDSA P-256 / SHA-256 signature, DER.
  Future<Uint8List> sign(String message);

  /// A token bound to the manifest, or null when attestation is unavailable.
  Future<String?> attest(String manifestSha256);
}

extension DeviceId on DeviceTrust {
  Future<String> deviceIdHash() async => sha256Hex(await publicKey());
}

/// Uses the channel implemented by MainActivity.kt.
class NativeDeviceTrust implements DeviceTrust {
  static const _channel = MethodChannel('geotag/device_key');

  @override
  Future<Uint8List> publicKey() async {
    final key = (await _channel.invokeMapMethod<String, Object>('publicKey'))!;
    // Emulators may only have software keys, so allow those outside release builds.
    if (kReleaseMode && key['hardwareBacked'] != true) {
      throw PlatformException(code: 'device_key', message: 'This phone cannot store signing keys in secure hardware.');
    }
    return key['der']! as Uint8List;
  }

  @override
  Future<Uint8List> sign(String message) async =>
      (await _channel.invokeMethod<Uint8List>('sign', utf8.encode(message)))!;

  /// Play Integrity is not built yet, so the server labels captures UNAVAILABLE.
  @override
  Future<String?> attest(String manifestSha256) async => null;
}
