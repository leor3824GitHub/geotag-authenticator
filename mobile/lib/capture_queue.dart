import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'device_trust.dart';
import 'manifest.dart';
import 'photo_file.dart';

enum CaptureState { waiting, sent, rejected }

class QueuedCapture {
  QueuedCapture({
    required this.id,
    required this.manifest,
    required this.signature,
    required this.publicKey,
    this.isCleaned = false,
    this.state = CaptureState.waiting,
    this.error,
    this.errorCode,
    this.receipt,
  });

  factory QueuedCapture.fromJson(Map<String, dynamic> json) => QueuedCapture(
    id: json['id'] as String,
    manifest: json['manifest'] as String,
    signature: json['signature'] as String,
    publicKey: json['public_key'] as String,
    isCleaned: json['is_cleaned'] == true,
    state: CaptureState.values.byName(json['state'] as String),
    error: json['error'] as String?,
    errorCode: json['error_code'] as String?,
    receipt: json['receipt'] == null ? null : Receipt.fromJson(json['receipt'] as Map<String, dynamic>),
  );

  final String id;

  /// The exact text that was signed. Never re-encode it.
  String manifest;
  String signature;
  String publicKey;

  /// Whether hidden details were removed before signing. False for photos signed by versions that did not.
  final bool isCleaned;
  CaptureState state;
  String? error;
  String? errorCode;
  Receipt? receipt;

  Map<String, dynamic> get fields => jsonDecode(manifest) as Map<String, dynamic>;
  /// Refused because the contract ID stands for several projects, so choosing one can still fix it.
  bool get needsProject => state == CaptureState.rejected && errorCode == 'project_ambiguous';
  bool get isOffline => fields['nonce'] == null;
  String? get contractId => fields['contract_id'] as String?;
  DateTime get capturedAt => DateTime.parse(fields['captured_at'] as String);

  Map<String, Object?> toJson() => {
    'id': id,
    'manifest': manifest,
    'signature': signature,
    'public_key': publicKey,
    'is_cleaned': isCleaned,
    'state': state.name,
    'error': error,
    'error_code': errorCode,
    'receipt': receipt?.toJson(),
  };
}

/// Signed captures and their photos, saved in private app storage until the person deletes them.
class CaptureQueue extends ChangeNotifier {
  CaptureQueue(this._directory, this._api, this._trust);

  final Directory _directory;
  final Api _api;
  final DeviceTrust _trust;
  final List<QueuedCapture> _captures = [];
  Future<void>? _sending;
  final _signing = <String>{}; // being signed again for a chosen project
  final _tried = <String>{}; // in the current run

  /// Newest first.
  List<QueuedCapture> get captures => List.unmodifiable(_captures.reversed);
  bool get hasWaiting => _captures.any((c) => c.state == CaptureState.waiting);
  bool get isSending => _sending != null;

  File photoOf(QueuedCapture capture) => File('${_directory.path}/${capture.id}.jpg');
  File _recordOf(QueuedCapture capture) => File('${_directory.path}/${capture.id}.json');

  Future<void> load() async {
    await _directory.create(recursive: true);
    final files = await _directory.list().toList();
    final records = {for (final f in files) if (f.path.endsWith('.json')) f.path};
    for (final file in files) {
      if (file.path.endsWith('.jpg') && !records.contains(file.path.replaceFirst(RegExp(r'\.jpg$'), '.json'))) {
        await file.delete(); // the app stopped before this capture was saved
      }
      if (!records.contains(file.path)) continue;
      _captures.add(QueuedCapture.fromJson(jsonDecode(await File(file.path).readAsString()) as Map<String, dynamic>));
    }
    _captures.sort((a, b) => a.id.compareTo(b.id));
    for (final capture in _captures) {
      if (capture.state != CaptureState.sent || capture.isCleaned) continue;
      try {
        await _deletePhoto(capture); // the app stopped before it could
      } on FileSystemException {
        // The next start tries again. Until then it still cannot be shared.
      }
    }
    notifyListeners();
  }

  /// Remove a photo's hidden details, sign it and save it. Call [sendWaiting] to upload it.
  /// Throws a [FormatException] when the photo cannot be read, because it must never be signed uncleaned.
  Future<QueuedCapture> add(File photo, CaptureDetails details) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    final capture = QueuedCapture(id: id, manifest: '', signature: '', publicKey: '', isCleaned: true);
    final bytes = cleanJpeg(await photo.readAsBytes());
    await _sign(
      capture,
      details.toManifest(
        deviceIdHash: await _trust.deviceIdHash(),
        phoneIdHash: await _trust.phoneIdHash(),
        imageSha256: sha256Hex(bytes),
      ),
    );
    try {
      await photoOf(capture).writeAsBytes(bytes, flush: true);
      await _save(capture);
    } on Exception {
      await _deletePhoto(capture);
      rethrow;
    }
    _captures.add(capture);
    notifyListeners();
    return capture;
  }

  /// Send everything that is waiting. Calls made while sending join the current run.
  Future<void> sendWaiting() => _sending ??= _sendAll().whenComplete(() {
    _sending = null;
    notifyListeners();
  });

  Future<void> remove(QueuedCapture capture) async {
    if (capture.state == CaptureState.waiting) throw StateError('This capture has not been sent.');
    if (_signing.contains(capture.id)) throw StateError('This capture is being signed.');
    await _recordOf(capture).delete();
    await _deletePhoto(capture);
    _captures.remove(capture);
    notifyListeners();
  }

  /// Whether the photo can be shared: only once the server has it, or someone else could sign a copy first, and
  /// only without hidden details.
  bool hasSentPhoto(QueuedCapture capture) =>
      capture.state == CaptureState.sent && capture.isCleaned && photoOf(capture).existsSync();

  /// Delete the photo of a sent capture, and keep its code.
  Future<void> deletePhoto(QueuedCapture capture) async {
    if (capture.state != CaptureState.sent) throw StateError('This capture has not been sent.');
    await _saveAndDeletePhoto(capture);
    notifyListeners();
  }

  Future<void> deleteSentPhotos() async {
    try {
      for (final capture in captures.where(hasSentPhoto)) {
        await _saveAndDeletePhoto(capture);
      }
    } finally {
      notifyListeners();
    }
  }

  bool isSigning(QueuedCapture capture) => _signing.contains(capture.id);

  /// False once the capture was removed, or while an earlier choice is being signed.
  bool canChooseProject(QueuedCapture capture) =>
      capture.needsProject && _captures.contains(capture) && !_signing.contains(capture.id);

  /// Sign a capture again for one project of its contract, and queue it. The photo, time and location stay as
  /// they were. The report is cleared, because it was not about this project in particular.
  /// This is safe because the server refused the capture and stored nothing.
  Future<void> chooseProject(QueuedCapture capture, String projectCode) async {
    if (!canChooseProject(capture)) throw StateError('This capture does not need a project.');
    _signing.add(capture.id);
    notifyListeners();
    try {
      await _sign(capture, {...capture.fields, 'contract_id': projectCode, 'report': null});
      capture
        ..state = CaptureState.waiting
        ..error = null
        ..errorCode = null;
      _tried.remove(capture.id); // so that a run that is already going sends it too
      await _save(capture);
    } finally {
      _signing.remove(capture.id);
      notifyListeners();
    }
  }

  Future<void> _sendAll() async {
    // Reads the list each time, so captures added during a run are sent too.
    _tried.clear();
    while (true) {
      final next = _captures.where((c) => c.state == CaptureState.waiting && !_signing.contains(c.id) && _tried.add(c.id)).firstOrNull;
      if (next == null) return;
      try {
        await _send(next);
      } on UnavailableException {
        return; // Still waiting; the next run tries again.
      } on Exception {
        // A problem with this capture's files or signature. It must not hold up the others.
      }
    }
  }

  Future<void> _send(QueuedCapture capture) async {
    if (!await photoOf(capture).exists()) {
      capture
        ..state = CaptureState.rejected
        ..error = 'The photo is no longer on this phone.'
        ..errorCode = null;
      await _save(capture);
      return notifyListeners();
    }
    try {
      capture.receipt = await _submit(capture);
      capture.state = CaptureState.sent;
    } on RejectedException catch (e) {
      if (e.code == 'nonce_invalid' && !capture.isOffline) {
        // The upload came too late. The server looks for an identical capture before it checks the
        // nonce, so this one was never stored, and it is safe to sign it again as an offline capture.
        await _sign(capture, {...capture.fields, 'nonce': null});
        await _save(capture);
        return _send(capture);
      }
      capture
        ..state = CaptureState.rejected
        ..error = e.message
        ..errorCode = e.code;
    }
    await _save(capture);
    if (capture.state == CaptureState.sent && !capture.isCleaned) await _deletePhoto(capture);
    notifyListeners();
  }

  Future<Receipt> _submit(QueuedCapture capture) async => _api.submit(
    photo: photoOf(capture),
    manifest: capture.manifest,
    signature: capture.signature,
    publicKey: capture.publicKey,
    attestationToken: await _trust.attest(sha256Hex(utf8.encode(capture.manifest))),
  );

  Future<void> _sign(QueuedCapture capture, Map<String, Object?> fields) async {
    final key = await _trust.publicKey();
    final manifest = canonicalJson({
      ...fields,
      'device_id_hash': sha256Hex(key),
      'phone_id_hash': await _trust.phoneIdHash(),
    });
    final signature = await _trust.sign(manifest);
    capture
      ..manifest = manifest
      ..signature = base64Encode(signature)
      ..publicKey = base64Encode(key);
  }

  Future<void> _save(QueuedCapture capture) async {
    // Rename is atomic, so a crash cannot leave a half-written record.
    final temporary = File('${_recordOf(capture).path}.tmp');
    await temporary.writeAsString(jsonEncode(capture.toJson()), flush: true);
    await temporary.rename(_recordOf(capture).path);
  }

  /// The receipt may not be on disk yet, if storage was full. Without it, only the photo can bring back the code.
  Future<void> _saveAndDeletePhoto(QueuedCapture capture) async {
    await _save(capture);
    await _deletePhoto(capture);
  }

  Future<void> _deletePhoto(QueuedCapture capture) async {
    final photo = photoOf(capture);
    if (await photo.exists()) await photo.delete();
  }
}
