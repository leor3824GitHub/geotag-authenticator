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
  late MemorySaved store;
  late int total;

  setUp(() {
    phone = FakePhone();
    CameraPlatform.instance = FakeCamera();
    GeolocatorPlatform.instance = phone;
    nonceRequests = [];
    searches = [];
    holdNonce = null;
    online = true;
    total = 1;
  });

  Future<void> open(
    WidgetTester tester, {
    List<Map<String, Object?>>? saved = const [],
    CaptureTarget? target,
    bool mocked = false,
    double accuracy = 5,
    Size size = const Size(400, 1400),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final trust = FakeTrust();
    store = MemorySaved();
    if (saved != null) await store.replace([for (final p in saved) Project.fromJson(p)]);
    final api = Api('http://server', MockClient((request) async {
      if (!online) throw const SocketException('offline');
      if (request.method == 'GET') {
        searches.add(request.url);
        return http.Response(jsonEncode({'total': total, 'projects': [distant]}), 200);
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

  testWidgets('search keeps the saved match that was already showing, and says when there are more', (tester) async {
    total = 80;
    await open(tester, saved: [road]);
    await tap(tester, 'Choose another');
    await tester.enterText(find.byType(TextField), 'synthetic');
    await settle(tester);
    final names = [for (final t in tester.widgetList<ListTile>(find.byType(ListTile))) (t.title! as Text).data];
    expect(names, ['Synthetic road', 'Synthetic school']);
    expect(find.textContaining('More projects match.'), findsOneWidget);
  });

  testWidgets('does not say that nothing matches before the server answers', (tester) async {
    online = false;
    await open(tester);
    await tap(tester, 'Choose project');
    expect(find.text('No project matches.'), findsNothing);
    await tester.enterText(find.byType(TextField), 'school');
    await tester.pump();
    expect(find.text('Loading projects…'), findsOneWidget);
    await settle(tester);
    expect(find.text('No project matches.'), findsNothing); // unknown without a connection
    expect(find.textContaining('could not be loaded'), findsOneWidget);
  });

  testWidgets('a project without a location is marked, and says that the photo will not count', (tester) async {
    await open(tester, saved: [unpinned]);
    await tap(tester, 'Choose project');
    expect(find.textContaining('Location doubtful'), findsOneWidget);
    await tap(tester, 'Synthetic drainage');
    expect(find.textContaining('will not count toward a public status'), findsOneWidget);
    await tap(tester, 'Take photo');
    expect(find.textContaining('will not count toward a public status'), findsOneWidget);
  });

  testWidgets('suggests a project that Nearby saved after the camera opened', (tester) async {
    await open(tester, saved: null);
    expect(find.text('No project chosen'), findsOneWidget);
    await store.replace([Project.fromJson(road)]);
    phone.move(accuracy: 5, mocked: false);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text('Are you at Synthetic road?'), findsOneWidget);
  });

  for (final chosen in [true, false]) {
    testWidgets('the shutter stays on a small screen with large text (chosen: $chosen)', (tester) async {
      online = false;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final name = 'Synthetic long name ' * 15;
      await open(
        tester,
        saved: [project('P-long', name: name, lat: 14.5, lon: 120.8)],
        target: chosen ? (id: 'P-long', name: name, noLocation: true) : null,
        size: const Size(360, 640),
      );
      expect(tester.takeException(), isNull); // nothing overflows
      expect(tester.getRect(find.widgetWithText(FilledButton, 'Take photo')).bottom, lessThanOrEqualTo(640));
      await tap(tester, 'Take photo');
      expect(find.text(chosen ? name : 'Are you at $name?'), findsOneWidget);
    });
  }

  testWidgets('closing the camera while it starts leaves the GPS off', (tester) async {
    phone.holdPermission = Completer();
    await open(tester);
    await tester.pumpWidget(const SizedBox());
    phone.holdPermission!.complete();
    await settle(tester);
    expect(phone.streams, 0);
  });

  testWidgets('hiding the app while the camera starts does not stop it from starting again', (tester) async {
    phone.holdPermission = Completer();
    await open(tester);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    phone.holdPermission!.complete();
    await settle(tester);
    phone.move(accuracy: 5, mocked: false);
    await settle(tester);
    expect(phone.streams, 1);
    expect(find.text('Location is accurate to 5 m.'), findsOneWidget);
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
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road', noLocation: false));
    await pick(tester, 'Change', 'Synthetic school');
    expect(nonceRequests, ['P-road', 'P-distant']);
    await tap(tester, 'Take photo');
    expect(find.textContaining(offlineNotice), findsNothing);
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-distant', 'nonce-2-P-distant'));
  });

  testWidgets('changed while the nonce was on its way: the late one is not used', (tester) async {
    holdNonce = Completer();
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road', noLocation: false));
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
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road', noLocation: false));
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
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road', noLocation: false));
    await tap(tester, 'Take photo');
    await pick(tester, 'Change', 'Synthetic school');
    await tap(tester, 'Retake');
    await tap(tester, 'Take photo');
    final sent = await send(tester);
    expect((sent.contractId, sent.nonce), ('P-distant', 'nonce-2-P-distant'));
  });

  testWidgets('changing the project clears the report', (tester) async {
    await open(tester, saved: [road, distant], target: (id: 'P-road', name: 'Synthetic road', noLocation: false));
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
  Completer<void>? holdPermission;
  int streams = 0;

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
  Future<LocationPermission> checkPermission() async {
    await holdPermission?.future;
    return LocationPermission.whileInUse;
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    streams++;
    return _positions.stream;
  }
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
