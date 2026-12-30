import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/capture_screen.dart';
import 'package:geotag_capture/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'capture_queue_test.dart' show FakeTrust;

const road = {'contract_id': 'P-1', 'name': 'Synthetic road'};
const bridge = {'contract_id': 'P-2', 'name': 'Synthetic bridge'};

void main() {
  late List<Uri> lookups;

  /// Types a contract ID and opens the camera. A null list means no connection.
  Future<void> enter(WidgetTester tester, List<Map<String, String>>? projects) async {
    lookups = [];
    final api = Api('http://server', MockClient((request) async {
      if (request.method != 'GET' || projects == null) throw const SocketException('offline');
      lookups.add(request.url);
      return http.Response(jsonEncode({'total': projects.length, 'projects': projects}), 200);
    }));
    final trust = FakeTrust();
    await tester.pumpWidget(CaptureApp(api: api, queue: CaptureQueue(Directory('unused'), api, trust), trust: trust));
    await tester.enterText(find.byType(TextField), '26XX0001');
    await tester.tap(find.text('Open camera'));
    await settle(tester);
  }

  CaptureScreen camera(WidgetTester tester) => tester.widget(find.byType(CaptureScreen));

  testWidgets('one match signs the project code, not the contract ID', (tester) async {
    await enter(tester, [road]);
    expect(lookups.single.toString(), 'http://server/v1/projects?id=26XX0001');
    expect((camera(tester).contractId, camera(tester).projectName), ('P-1', 'Synthetic road'));
  });

  testWidgets('several matches ask which project', (tester) async {
    await enter(tester, [road, bridge]);
    expect(find.byType(CaptureScreen), findsNothing);
    await tester.tap(find.text('Synthetic bridge'));
    await settle(tester);
    expect(camera(tester).contractId, 'P-2');
  });

  testWidgets('closing the choice does not open the camera', (tester) async {
    await enter(tester, [road, bridge]);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(find.text('Synthetic bridge'), findsNothing);
    expect(find.byType(CaptureScreen), findsNothing);
  });

  testWidgets('no match shows an error', (tester) async {
    await enter(tester, []);
    expect(find.text('No project has this contract ID. Check it, or leave it blank.'), findsOneWidget);
    expect(find.byType(CaptureScreen), findsNothing);
  });

  testWidgets('offline keeps the ID as typed', (tester) async {
    await enter(tester, null);
    expect((camera(tester).contractId, camera(tester).projectName), ('26XX0001', null));
  });
}

/// The camera screen may keep a spinner going, so pumpAndSettle could wait forever.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
