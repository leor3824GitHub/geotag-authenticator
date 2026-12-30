import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

final road = project('P-1', name: 'Synthetic road', contract: '26XX0001');
final bridge = project('P-2', name: 'Synthetic bridge', contract: '26XX0001');

void main() {
  /// Types a contract ID and opens the camera.
  Future<void> enter(WidgetTester tester, FakeServer server, [String id = '26XX0001']) async {
    await server.open(tester);
    await tester.tap(find.text('Enter a contract ID'));
    await settle(tester);
    server.requests.clear();
    await tester.enterText(find.byType(TextField).last, id);
    await tester.tap(find.text('Open camera'));
    await settle(tester);
  }

  CaptureScreen camera(WidgetTester tester) => tester.widget(find.byType(CaptureScreen));
  Finder option(String text) => find.descendant(of: find.byType(SimpleDialog), matching: find.text(text));

  testWidgets('one match signs the project code, not the contract ID', (tester) async {
    final server = FakeServer(projects: [road]);
    await enter(tester, server);
    expect(server.to('/v1/projects').first.toString(), 'http://server/v1/projects?id=26XX0001');
    expect((camera(tester).target!.id, camera(tester).target!.name), ('P-1', 'Synthetic road'));
  });

  testWidgets('several matches ask which project', (tester) async {
    await enter(tester, FakeServer(projects: [road, bridge]));
    expect(find.byType(CaptureScreen), findsNothing);
    await tester.tap(option('Synthetic bridge'));
    await settle(tester);
    expect(camera(tester).target!.id, 'P-2');
  });

  testWidgets('closing the choice does not open the camera', (tester) async {
    await enter(tester, FakeServer(projects: [road, bridge]));
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(find.byType(CaptureScreen), findsNothing);
  });

  testWidgets('no match shows an error', (tester) async {
    await enter(tester, FakeServer());
    expect(find.text('No project has this contract ID.'), findsOneWidget);
    expect(find.byType(CaptureScreen), findsNothing);
  });

  testWidgets('offline keeps an unknown ID as typed', (tester) async {
    await enter(tester, FakeServer(projects: null));
    expect((camera(tester).target!.id, camera(tester).target!.name), ('26XX0001', null));
  });

  testWidgets('offline finds a saved project by its code', (tester) async {
    final server = FakeServer(projects: null);
    await server.saved.replace([Project.fromJson(road)]);
    await enter(tester, server, 'p-1');
    expect((camera(tester).target!.id, camera(tester).target!.name), ('P-1', 'Synthetic road'));
  });

  testWidgets('offline, a saved contract ID may still mean a project that is not saved', (tester) async {
    final server = FakeServer(projects: null);
    await server.saved.replace([Project.fromJson(road)]);
    await enter(tester, server);
    expect(option('Synthetic road'), findsOneWidget);
    await tester.tap(option('Another project on this contract'));
    await settle(tester);
    expect((camera(tester).target!.id, camera(tester).target!.name), ('26XX0001', null));
  });
}
