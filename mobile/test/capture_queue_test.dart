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

class FakeTrust implements DeviceTrust {
  @override
  Future<Uint8List> publicKey() async => Uint8List.fromList([1, 2, 3]);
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
  late http.Response Function() respond;
  late CaptureQueue queue;

  CaptureQueue newQueue() => CaptureQueue(
    Directory('${directory.path}/queue'),
    Api('http://server', MockClient((request) async {
      bodies.add(latin1.decode(request.bodyBytes));
      return respond();
    })),
    FakeTrust(),
  );

  Future<QueuedCapture> addCapture({String? nonce = 'a-nonce-of-enough-length'}) async {
    final photo = await File('${directory.path}/photo.jpg').writeAsBytes([9, 8, 7]);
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

  test('sends a capture, keeps the receipt and deletes the photo', () async {
    final capture = await addCapture();
    expect(queue.photoOf(capture).existsSync(), isTrue);
    await queue.sendWaiting();
    expect(capture.state, CaptureState.sent);
    expect(capture.receipt!.code, 'VT-8K2M-9P');
    expect(queue.photoOf(capture).existsSync(), isFalse);
    expect(bodies.single, contains(capture.manifest));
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
    expect(queue.photoOf(again).readAsBytesSync(), [9, 8, 7]);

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
