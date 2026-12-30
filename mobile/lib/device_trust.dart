import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config.dart';
import 'manifest.dart';

/// Signing and attestation, which each platform implements natively.
abstract interface class DeviceTrust {
  /// The device's public key, DER SubjectPublicKeyInfo.
  Future<Uint8List> publicKey();

  /// A hash that stays the same when the app is installed again, so that one phone counts once. Null when the
  /// phone gives no ID: its captures are kept, but never count toward a public status.
  Future<String?> phoneIdHash();

  /// ECDSA P-256 / SHA-256 signature, DER.
  Future<Uint8List> sign(String message);

  /// A token bound to the manifest, or null when attestation is unavailable.
  Future<String?> attest(String manifestSha256);
}

extension DeviceId on DeviceTrust {
  Future<String> deviceIdHash() async => sha256Hex(await publicKey());
}

/// Uses the channels implemented by MainActivity.kt.
class NativeDeviceTrust implements DeviceTrust {
  NativeDeviceTrust({this._cloudProject = playCloudProject});

  static const _channel = MethodChannel('geotag/device_key');
  static const _attestation = MethodChannel('geotag/attestation');

  final int _cloudProject;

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
  Future<String?> phoneIdHash() => _channel.invokeMethod<String>('phoneIdHash');

  @override
  Future<Uint8List> sign(String message) async =>
      (await _channel.invokeMethod<Uint8List>('sign', utf8.encode(message)))!;

  /// Null when Google Play cannot check this phone, even after trying again. The capture is then sent without a
  /// token and labeled as unchecked, so that a phone without Google Play can still contribute.
  @override
  Future<String?> attest(String manifestSha256) async {
    if (_cloudProject == 0) return null;
    try {
      return await _attestation.invokeMethod<String>('token', {
        'cloudProject': _cloudProject,
        'requestHash': manifestSha256,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null; // a platform without attestation yet
    }
  }
}
