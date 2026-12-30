import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/device_trust.dart';
import 'package:geotag_capture/manifest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'photo_file_test.dart' show exif, plainJpeg, segment, withSegments;

class FakeTrust implements DeviceTrust {
  @override
  Future<Uint8List> publicKey() async => Uint8List.fromList([1, 2, 3]);
  @override
  Future<String?> phoneIdHash() async => 'ab' * 32;
  @override
  Future<Uint8List> sign(String message) async => Uint8List.fromList(utf8.encode('signed:$message'));
  @override
  Future<String?> attest(String manifestSha256) async => null;
}

http.Response accepted([String? status]) => http.Response(
  jsonEncode({'verification_code': 'VT-8K2M-9P', 'verification_url': 'http://x/v/VT-8K2M-9P', 'status': status}),
  201,
);

http.Response refused(int status, String code) =>
    http.Response(jsonEncode({'detail': {'code': code, 'message': 'Reason: $code'}}), status);

void main() {
  late Directory directory;
  late List<String> bodies;
  late FutureOr<http.Response> Function() respond;
  late CaptureQueue queue;

  CaptureQueue newQueue() => CaptureQueue(
    Directory('${directory.path}/queue'),
    Api('http://server', MockClient((request) async {
      bodies.add(latin1.decode(request.bodyBytes));
      return respond();
    })),
    FakeTrust(),
  );

  Future<QueuedCapture> addCapture({String? nonce = 'a-nonce-of-enough-length', Report? report, List<int>? photoBytes}) async {
    final photo = await File('${directory.path}/photo.jpg').writeAsBytes(photoBytes ?? plainJpeg);
    return queue.add(
      photo,
      CaptureDetails(
        contractId: 'SAMPLE-0001',
        nonce: nonce,
        capturedAt: DateTime.now(),
        latitude: 14.5,
        longitude: 120.8,
        accuracyM: 5,
        isMockLocation: false,
        report: report,
      ),
    );
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('queue_test');
    bodies = [];
    respond = accepted;
    queue = newQueue();
    await queue.load();
  });
  tearDown(() => directory.delete(recursive: true));

  test('sends a capture, and keeps the receipt and the exact photo, also after a restart', () async {
    final capture = await addCapture();
    expect(queue.hasSentPhoto(capture), isFalse); // someone else could sign a copy first
    await queue.sendWaiting();
    expect(capture.state, CaptureState.sent);
    expect(capture.receipt!.code, 'VT-8K2M-9P');
    expect(bodies.single, contains(capture.manifest));
    queue = newQueue();
    await queue.load();
    final after = queue.captures.single;
    expect(queue.hasSentPhoto(after), isTrue);
    expect(sha256Hex(queue.photoOf(after).readAsBytesSync()), after.fields['image_sha256']);
  });

  test('signs and sends the photo without its hidden details', () async {
    final capture = await addCapture(photoBytes: withSegments([segment(0xE1, exif(rotation: 1))]));
    expect(capture.fields['image_sha256'], sha256Hex(plainJpeg));
    await queue.sendWaiting();
    expect(bodies.single, isNot(contains('SecretPhone')));
    expect(queue.photoOf(capture).readAsBytesSync(), plainJpeg);
  });

  test('does not sign a file that is not a photo', () async {
    await expectLater(addCapture(photoBytes: [9, 8, 7]), throwsFormatException);
    expect(queue.captures, isEmpty);
    expect(Directory('${directory.path}/queue').listSync(), isEmpty);
  });

  /// Rewrites a stored record as the version before cleaning left it.
  void makeOld(QueuedCapture capture) {
    queue.photoOf(capture).writeAsBytesSync(withSegments([segment(0xE1, exif(rotation: 1))]));
    final record = File(queue.photoOf(capture).path.replaceFirst('.jpg', '.json'));
    final fields = jsonDecode(record.readAsStringSync()) as Map<String, dynamic>..remove('is_cleaned');
    record.writeAsStringSync(jsonEncode(fields));
  }

  test('a photo signed before cleaning existed is sent unchanged, then deleted', () async {
    makeOld(await addCapture());
    queue = newQueue();
    await queue.load();
    await queue.sendWaiting();
    final capture = queue.captures.single;
    expect(bodies.single, contains('SecretPhone'));
    expect((capture.state, queue.photoOf(capture).existsSync()), (CaptureState.sent, false));
  });

  test('an uncleaned photo left by a crash after sending is deleted at the next start', () async {
    final capture = await addCapture();
    await queue.sendWaiting();
    makeOld(capture);
    queue = newQueue();
    await queue.load();
    expect(queue.hasSentPhoto(queue.captures.single), isFalse);
    expect(queue.photoOf(capture).existsSync(), isFalse);
    expect(queue.captures.single.receipt!.code, 'VT-8K2M-9P');
  });

  test('keeps the photo while its receipt cannot be saved, because the code would be lost', () async {
    final capture = await addCapture();
    // A folder in the way makes saving the record fail, as full storage would.
    final blocker = Directory('${queue.photoOf(capture).path.replaceFirst('.jpg', '.json')}.tmp')..createSync();
    await queue.sendWaiting();
    expect(capture.state, CaptureState.sent);
    await expectLater(queue.deletePhoto(capture), throwsA(isA<FileSystemException>()));
    await expectLater(queue.deleteSentPhotos(), throwsA(isA<FileSystemException>()));
    expect(queue.photoOf(capture).existsSync(), isTrue);
    blocker.deleteSync();
    await queue.deletePhoto(capture);
    queue = newQueue();
    await queue.load();
    expect(queue.captures.single.receipt!.code, 'VT-8K2M-9P');
  });

  test('deletes a sent photo and keeps its code', () async {
    final capture = await addCapture();
    await expectLater(queue.deletePhoto(capture), throwsStateError);
    await queue.sendWaiting();
    await queue.deletePhoto(capture);
    queue = newQueue();
    await queue.load();
    final after = queue.captures.single;
    expect((queue.hasSentPhoto(after), after.receipt!.code), (false, 'VT-8K2M-9P'));
  });

  test('deletes all sent photos, but none that is waiting or was refused', () async {
    final sent = [await addCapture(), await addCapture()];
    await queue.sendWaiting();
    final notSent = await addCapture();
    respond = () => refused(404, 'project_not_found');
    await queue.sendWaiting();
    final waiting = await addCapture();
    await queue.deleteSentPhotos();
    expect(sent.any((c) => queue.photoOf(c).existsSync()), isFalse);
    expect([notSent, waiting].every((c) => queue.photoOf(c).existsSync()), isTrue);
    expect([notSent, waiting].any(queue.hasSentPhoto), isFalse);
    expect(queue.captures, hasLength(4));
  });

  test('removing a sent capture deletes its photo too', () async {
    final capture = await addCapture();
    await queue.sendWaiting();
    await queue.remove(capture);
    expect(Directory('${directory.path}/queue').listSync(), isEmpty);
  });

  for (final (name, response) in [
    ('a connection failure', () => throw const SocketException('offline')),
    ('a server fault', () => http.Response('{"detail":"x"}', 500)),
    ('a login page', () => http.Response('<html>', 200)),
    ('a refusal from a proxy', () => http.Response('{}', 403)),
  ]) {
    test('keeps a capture after $name and resends the same manifest', () async {
      final capture = await addCapture();
      final signed = capture.manifest;
      respond = response;
      await queue.sendWaiting();
      expect(capture.state, CaptureState.waiting);
      expect(queue.photoOf(capture).existsSync(), isTrue);
      respond = accepted;
      await queue.sendWaiting();
      expect(capture.state, CaptureState.sent);
      expect(bodies, everyElement(contains(signed)));
    });
  }

  test('survives an app restart', () async {
    final before = await addCapture();
    queue = newQueue();
    await queue.load();
    final after = queue.captures.single;
    expect((after.manifest, after.signature, after.state), (before.manifest, before.signature, CaptureState.waiting));
    await queue.sendWaiting();
    queue = newQueue();
    await queue.load();
    expect(queue.captures.single.receipt!.code, 'VT-8K2M-9P');
  });

  test('signs a capture again as offline when its nonce has expired', () async {
    final capture = await addCapture();
    respond = () => bodies.length == 1 ? refused(409, 'nonce_invalid') : accepted();
    await queue.sendWaiting();
    expect(capture.state, CaptureState.sent);
    expect(capture.isOffline, isTrue);
    expect(utf8.decode(base64Decode(capture.signature)), 'signed:${capture.manifest}');
    expect(bodies, hasLength(2));
  });

  test('keeps the reason when the server refuses a capture', () async {
    final capture = await addCapture(nonce: null);
    respond = () => refused(409, 'nonce_invalid');
    await queue.sendWaiting();
    expect(capture.state, CaptureState.rejected);
    expect(capture.error, 'Reason: nonce_invalid');
    await queue.sendWaiting();
    expect(bodies, hasLength(1));
    await queue.remove(capture);
    expect(Directory('${directory.path}/queue').listSync(), isEmpty);
  });

  test('signs a refused capture again for the chosen project, changing nothing else', () async {
    final capture = await addCapture();
    respond = () => refused(409, 'project_ambiguous');
    await queue.sendWaiting();
    expect(capture.needsProject, isTrue);
    final before = capture.fields;

    queue = newQueue(); // the choice can wait until the app is opened again
    await queue.load();
    final again = queue.captures.single;
    expect(again.needsProject, isTrue);
    await queue.chooseProject(again, 'P-2');
    expect(again.fields, {...before, 'contract_id': 'P-2'});
    expect(utf8.decode(base64Decode(again.signature)), 'signed:${again.manifest}');
    expect(queue.photoOf(again).readAsBytesSync(), plainJpeg);

    respond = accepted;
    await queue.sendWaiting();
    expect(again.state, CaptureState.sent);
    expect(() => queue.chooseProject(again, 'P-1'), throwsStateError);
  });

  test('a chosen project whose nonce has expired is sent as offline', () async {
    final capture = await addCapture();
    respond = () => refused(409, 'project_ambiguous');
    await queue.sendWaiting();
    await queue.chooseProject(capture, 'P-2');
    respond = () => bodies.length == 2 ? refused(409, 'nonce_invalid') : accepted();
    await queue.sendWaiting();
    expect((capture.state, capture.isOffline, capture.contractId), (CaptureState.sent, true, 'P-2'));
  });

  test('choosing a project clears the report, which was not about that project', () async {
    final capture = await addCapture(report: Report.noProject);
    respond = () => refused(409, 'project_ambiguous');
    await queue.sendWaiting();
    expect(capture.fields['report'], 'no_project');
    await queue.chooseProject(capture, 'P-2');
    expect((capture.fields['report'], capture.contractId), (null, 'P-2'));
  });

  test('only one project can be chosen, and the capture stays while it is signed', () async {
    final capture = await addCapture();
    respond = () => refused(409, 'project_ambiguous');
    await queue.sendWaiting();
    final first = queue.chooseProject(capture, 'P-1');
    expect(queue.canChooseProject(capture), isFalse);
    await expectLater(queue.chooseProject(capture, 'P-2'), throwsStateError);
    await expectLater(queue.remove(capture), throwsStateError);
    await first;
    expect(capture.contractId, 'P-1');
  });

  test('a removed capture does not come back when its project is chosen late', () async {
    final capture = await addCapture();
    respond = () => refused(409, 'project_ambiguous');
    await queue.sendWaiting();
    await queue.remove(capture);
    expect(queue.canChooseProject(capture), isFalse);
    await expectLater(queue.chooseProject(capture, 'P-1'), throwsStateError);
    expect(Directory('${directory.path}/queue').listSync(), isEmpty);
  });

  test('a project chosen during an upload is sent in the same run', () async {
    final first = await addCapture();
    await addCapture();
    respond = () async {
      if (bodies.length == 1) return refused(409, 'project_ambiguous');
      if (bodies.length == 2) await queue.chooseProject(first, 'P-1');
      return accepted();
    };
    await queue.sendWaiting();
    expect((first.state, first.contractId, bodies.length), (CaptureState.sent, 'P-1', 3));
  });

  test('a missing photo does not hold up the captures after it, and can be removed', () async {
    final broken = await addCapture();
    final next = await addCapture();
    queue.photoOf(broken).deleteSync();
    await queue.sendWaiting();
    expect((broken.state, broken.error), (CaptureState.rejected, 'The photo is no longer on this phone.'));
    expect(next.state, CaptureState.sent);
    await queue.remove(broken);
  });

  test('a photo left without its record is deleted at the next start, and no other', () async {
    final capture = await addCapture();
    final orphan = File('${directory.path}/queue/1-1.jpg')..writeAsBytesSync([1]);
    queue = newQueue();
    await queue.load();
    expect(orphan.existsSync(), isFalse);
    expect(queue.photoOf(capture).existsSync(), isTrue);
  });

  test('other refusals do not offer a project', () async {
    final capture = await addCapture();
    respond = () => refused(404, 'project_not_found');
    await queue.sendWaiting();
    expect(capture.needsProject, isFalse);
    expect(() => queue.chooseProject(capture, 'P-2'), throwsStateError);
  });

  test('does not send twice when asked twice, and will not remove a waiting capture', () async {
    final capture = await addCapture();
    expect(() => queue.remove(capture), throwsStateError);
    await Future.wait([queue.sendWaiting(), queue.sendWaiting()]);
    expect(bodies, hasLength(1));
  });
}
