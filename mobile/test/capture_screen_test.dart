import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/capture_screen.dart';
import 'package:geotag_capture/manifest.dart';
import 'package:geotag_capture/project_choice.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'fakes.dart';

final road = project('P-road', name: 'Synthetic road', lat: 14.5, lon: 120.8);
final bridge = project('P-bridge', name: 'Synthetic bridge', lat: 14.5005, lon: 120.8);
final distant = project('P-distant', name: 'Synthetic school', lat: 14.6, lon: 120.8);
final unpinned = project('P-none', name: 'Synthetic drainage', lat: null, note: 'doubtful');
const offlineNotice = 'The project changed after the photo was taken';

void main() {
  late FakePhone phone;
  late List<String?> nonceRequests;
  late List<Uri> searches;
  late RecordingQueue queue;
  Completer<void>? holdNonce;
  late bool online;

  setUp(() {
    phone = FakePhone();
    CameraPlatform.instance = FakeCamera();
    GeolocatorPlatform.instance = phone;
    nonceRequests = [];
    searches = [];
    holdNonce = null;
    online = true;
  });

  Future<void> open(
    WidgetTester tester, {
    List<Map<String, Object?>>? saved = const [],
    CaptureTarget? target,
    bool mocked = false,
    double accuracy = 5,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final trust = FakeTrust();
    final store = MemorySaved();
    if (saved != null) await store.replace([for (final p in saved) Project.fromJson(p)]);
    final api = Api('http://server', MockClient((request) async {
      if (!online) throw const SocketException('offline');
      if (request.method == 'GET') {
        searches.add(request.url);
        return http.Response(jsonEncode({'total': 1, 'projects': [distant]}), 200);
      }
      final id = (jsonDecode(request.body) as Map)['contract_id'] as String?;
      nonceRequests.add(id);
      final number = nonceRequests.length;
      await holdNonce?.future;
      return http.Response(jsonEncode({'nonce': 'nonce-$number-${id ?? 'any'}'}), 201);
    }));
    queue = RecordingQueue(api, trust);
    await tester.pumpWidget(
      MaterialApp(
        home: CaptureScreen(api: api, queue: queue, trust: trust, saved: store, target: target),
      ),
    );
    await settle(tester);
    phone.move(accuracy: accuracy, mocked: mocked);
    await settle(tester);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  /// Opens the list from "Choose project", "Choose another" or "Change", and picks a project.
  Future<void> pick(WidgetTester tester, String button, String name) async {
    await tap(tester, button);
    await tap(tester, name);
  }

  Future<CaptureDetails> send(WidgetTester tester) async {
    await tap(tester, 'Sign and send');
    return queue.added.single;
  }

  testWidgets('one match: one extra tap links the photo and stays online', (tester) async {
    await open(tester, saved: [road, distant]);
    expect(find.text('Are you at Synthetic road?'), findsOneWidget);
    await tap(tester, 'Yes');
    expect(find.text('Synthetic road'), findsOneWidget);
    await tap(tester, 'Take photo');
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-road', 'nonce-1-any'));
    expect(nonceRequests, [null]);
    expect(searches, isEmpty); // matching sent nothing
  });

  testWidgets('a suggestion that is not tapped is never linked, and does not block the shutter', (tester) async {
    await open(tester, saved: [road]);
    await tap(tester, 'Take photo');
    expect(find.text('Are you at Synthetic road?'), findsOneWidget); // can still be chosen
    expect(find.textContaining('What did you see?'), findsNothing);
    expect((await send(tester)).contractId, isNull);
  });

  testWidgets('several matches are listed nearest first', (tester) async {
    await open(tester, saved: [distant, bridge, road]);
    expect(find.text('Several projects are here.'), findsOneWidget);
    expect(find.textContaining('Are you at'), findsNothing);
    await tap(tester, 'Choose project');
    final names = [for (final t in tester.widgetList<ListTile>(find.byType(ListTile))) (t.title! as Text).data];
    expect(names, ['Synthetic road', 'Synthetic bridge', 'Synthetic school']);
    await tap(tester, 'Synthetic bridge');
    expect(find.text('Synthetic bridge'), findsOneWidget);
  });

  for (final (name, saved, mocked, accuracy) in [
    ('nothing near', [distant], false, 5.0),
    ('nothing saved', null, false, 5.0),
    ('no pin', [unpinned], false, 5.0),
    ('a simulated location', [road], true, 5.0),
    ('an inaccurate location', [road], false, 50.1),
  ]) {
    testWidgets('no suggestion with $name', (tester) async {
      await open(tester, saved: saved, mocked: mocked, accuracy: accuracy);
      expect(find.text('No project chosen'), findsOneWidget);
    });
  }

  testWidgets('suggests at exactly the accuracy limit', (tester) async {
    await open(tester, saved: [road], accuracy: 50);
    expect(find.textContaining('Are you at'), findsOneWidget);
  });

  testWidgets('search finds a project that is not saved, without sending the location', (tester) async {
    await open(tester, saved: [unpinned]);
    await tap(tester, 'Choose project');
    expect(find.text('Synthetic drainage'), findsOneWidget); // no pin, but can be found
    await tester.enterText(find.byType(TextField), 'school');
    await settle(tester);
    expect(searches.single.queryParameters.keys, unorderedEquals(['q', 'limit', 'offset']));
    await tap(tester, 'Synthetic school');
    expect(find.text('Synthetic school'), findsOneWidget);
  });

  testWidgets('offline search uses the saved projects', (tester) async {
    online = false;
    await open(tester, saved: [road, distant]);
    await tap(tester, 'Choose another');
    await tester.enterText(find.byType(TextField), 'school');
    await settle(tester);
    expect(find.text('Synthetic road'), findsNothing);
    await tap(tester, 'Synthetic school');
    await tap(tester, 'Take photo');
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-distant', null));
  });

  testWidgets('changed before the photo: a nonce for the old project is replaced', (tester) async {
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road'));
    await pick(tester, 'Change', 'Synthetic school');
    expect(nonceRequests, ['P-road', 'P-distant']);
    await tap(tester, 'Take photo');
    expect(find.textContaining(offlineNotice), findsNothing);
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-distant', 'nonce-2-P-distant'));
  });

  testWidgets('changed while the nonce was on its way: the late one is not used', (tester) async {
    holdNonce = Completer();
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road'));
    await pick(tester, 'Change', 'Synthetic school');
    holdNonce!.complete();
    await settle(tester);
    expect(nonceRequests, ['P-road', 'P-distant']);
    await tap(tester, 'Take photo');
    expect((await send(tester)).nonce, 'nonce-2-P-distant');
  });

  testWidgets('chosen after the photo, nonce without a project: stays online', (tester) async {
    await open(tester, saved: [road]);
    await tap(tester, 'Take photo');
    await tap(tester, 'Yes');
    expect(find.textContaining(offlineNotice), findsNothing);
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-road', 'nonce-1-any'));
  });

  testWidgets('changed after the photo, nonce for the old project: offline, unless changed back', (tester) async {
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road'));
    await tap(tester, 'Take photo');
    await pick(tester, 'Change', 'Synthetic school');
    expect(find.textContaining(offlineNotice), findsOneWidget);
    await pick(tester, 'Change', 'Synthetic road');
    expect(find.textContaining(offlineNotice), findsNothing);
    await pick(tester, 'Change', 'Continue without a project');
    expect(find.textContaining(offlineNotice), findsOneWidget);
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), (null, null));
  });

  testWidgets('retaking after a change gives an online photo again', (tester) async {
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road'));
    await tap(tester, 'Take photo');
    await pick(tester, 'Change', 'Synthetic school');
    await tap(tester, 'Retake');
    await tap(tester, 'Take photo');
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-distant', 'nonce-2-P-distant'));
  });

  testWidgets('changing the project clears the report', (tester) async {
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road'));
    await tap(tester, 'Take photo');
    await tap(tester, 'I found no project here');
    await pick(tester, 'Change', 'Synthetic road'); // the same one: keep the answer
    expect(tester.widget<RadioGroup<Report>>(find.byType(RadioGroup<Report>)).groupValue, Report.noProject);
    await pick(tester, 'Change', 'Synthetic school');
    expect((await send(tester)).report, isNull);
  });
}

class RecordingQueue extends CaptureQueue {
  RecordingQueue(Api api, FakeTrust trust) : super(Directory('unused'), api, trust);
  final added = <CaptureDetails>[];

  @override
  Future<QueuedCapture> add(File photo, CaptureDetails details) async {
    added.add(details);
    return QueuedCapture(id: 'x', manifest: '{}', signature: '', publicKey: '');
  }
}

class FakePhone extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  final _positions = StreamController<Position>.broadcast();

  void move({required double accuracy, required bool mocked}) => _positions.add(
    Position(
      latitude: 14.5,
      longitude: 120.8,
      timestamp: DateTime.now(),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
      isMocked: mocked,
    ),
  );

  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => _positions.stream;
}

class FakeCamera extends CameraPlatform with MockPlatformInterfaceMixin {
  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(name: 'back', lensDirection: CameraLensDirection.back, sensorOrientation: 90),
  ];
  @override
  Future<int> createCameraWithSettings(CameraDescription description, MediaSettings settings) async => 1;
  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}
  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(CameraInitializedEvent(cameraId, 100, 100, ExposureMode.auto, true, FocusMode.auto, true));
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() => const Stream.empty();
  @override
  Future<XFile> takePicture(int cameraId) async {
    final file = File('${Directory.systemTemp.path}/geotag-test-${Random().nextInt(1 << 32)}.png')
      ..writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      ));
    addTearDown(() {
      if (file.existsSync()) file.deleteSync();
    });
    return XFile(file.path);
  }

  @override
  Widget buildPreview(int cameraId) => const SizedBox.expand();
  @override
  Future<void> dispose(int cameraId) async {}
}
