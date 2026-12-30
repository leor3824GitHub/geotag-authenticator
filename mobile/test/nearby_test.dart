import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_screen.dart';
import 'package:geotag_capture/location.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const here = LatLng(14.599512, 120.984222);
final near = project('P-near', lat: 14.6, lon: 120.984);
final far = project('P-far', lat: 14.7, lon: 120.984);
final unpinned = project('P-none', lat: null, note: 'doubtful');

void main() {
  Future<void> open(WidgetTester tester, FakeServer server) async {
    tester.view
      ..physicalSize = const Size(400, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await server.open(tester);
  }

  List<String> listed(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) (tile.title! as Text).data!,
  ];

  testWidgets('opens without asking for the location, and saves nothing', (tester) async {
    final server = FakeServer(projects: [near, far]);
    server.location.here = here;
    await open(tester, server);
    expect(server.location.asked, [false]);
    expect(find.text('2 projects'), findsOneWidget);
    expect(server.to('/v1/projects').single.queryParameters.keys, ['limit', 'offset']);
    expect(server.saved.list, isNull);
    expect(find.text('An independent tool, not an official government portal.'), findsOneWidget);
  });

  testWidgets('uses the location when asked, sends it rounded, sorts exactly and saves the list', (tester) async {
    final server = FakeServer(projects: [unpinned, far, near]);
    server.location.here = here;
    await open(tester, server);
    await tester.tap(find.widgetWithText(TextButton, 'Use my location'));
    await settle(tester);
    expect(server.location.asked, [false, true]);
    final sent = server.to('/v1/projects').last.queryParameters;
    expect((sent['lat'], sent['lon'], sent['limit']), ('14.60', '120.98', '100'));
    expect(listed(tester), ['Synthetic P-near', 'Synthetic P-far', 'Synthetic P-none']);
    expect(server.saved.list!.projects, hasLength(3));
    expect(find.textContaining('nearest first'), findsOneWidget);
    for (final request in server.requests) {
      expect('$request', isNot(matches(RegExp(r'\d\.\d{3}'))), reason: 'only rounded places leave the phone');
    }
    expect(server.to('/v1/project-map'), isNotEmpty);
  });

  testWidgets('what is sent and saved is the same anywhere in the same rounded place', (tester) async {
    Future<(List<String>, List<String>)> from(LatLng position) async {
      final server = FakeServer(projects: [project('P-a', lat: 14.601, lon: 120.98), project('P-b', lat: 14.599, lon: 120.98)]);
      server.location
        ..here = position
        ..allowed = true;
      await open(tester, server);
      final result = ([for (final r in server.requests) '$r'], [for (final p in server.saved.list!.projects) p.code]);
      await tester.pumpWidget(const SizedBox());
      return result;
    }

    final (requests, saved) = await from(const LatLng(14.6049, 120.9849));
    final (otherRequests, otherSaved) = await from(const LatLng(14.5951, 120.9751));
    expect(requests.where((r) => r.contains('project-map')), isNotEmpty);
    expect(otherRequests.toSet(), requests.toSet());
    expect(otherSaved, saved);
  });

  testWidgets('a failed map is explained and can be tried again', (tester) async {
    final server = FakeServer(projects: [near])..mapFails = true;
    await open(tester, server);
    expect(find.text('The map could not be loaded. Check your connection.'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Synthetic P-near. No signed photos yet')), findsOneWidget);
    server.mapFails = false;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('The map could not be loaded. Check your connection.'), findsNothing);
  });

  testWidgets('a slow pin lookup does not open its card over the camera', (tester) async {
    final server = FakeServer()
      ..holdLookup = Completer()
      ..map = {
        'clusters': <Object>[],
        'pins': [
          {
            'latitude': 14.6,
            'longitude': 121.0,
            'projects': [
              {'contract_id': 'P-near', 'name': 'Synthetic P-near', 'has_photos': true},
            ],
          },
        ],
      };
    await open(tester, server);
    await tester.tap(find.bySemanticsLabel(RegExp('Synthetic P-near. Has signed photos')));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Camera'));
    await settle(tester);
    server.holdLookup!.complete();
    await settle(tester);
    expect(find.byType(CaptureScreen), findsOneWidget);
    expect(find.text('Project code P-near'), findsNothing);
    // Without the camera on top, the card opens, and does not guess the number of photos.
    Navigator.of(tester.element(find.byType(CaptureScreen))).pop();
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('Synthetic P-near. Has signed photos')));
    await settle(tester);
    expect(find.text('Project code P-near'), findsOneWidget);
    expect(find.textContaining('signed photos'), findsNothing);
  });

  testWidgets('uses a location that was already allowed', (tester) async {
    final server = FakeServer(projects: [far, near]);
    server.location
      ..here = here
      ..allowed = true;
    await open(tester, server);
    expect(server.location.asked, [false]);
    expect(listed(tester).first, 'Synthetic P-near');
  });

  testWidgets('a refused location is explained, and browsing still works', (tester) async {
    final server = FakeServer(projects: [near]);
    server.location.problem = const LocationProblem('Location is not allowed. You can still search and browse the map.');
    await open(tester, server);
    await tester.tap(find.widgetWithText(TextButton, 'Use my location'));
    await settle(tester);
    expect(find.textContaining('Location is not allowed'), findsOneWidget);
    expect(listed(tester), ['Synthetic P-near']);
  });

  testWidgets('taking a photo of a listed project fills in its ID', (tester) async {
    await open(tester, FakeServer(projects: [near]));
    await tester.tap(find.text('Synthetic P-near'));
    await settle(tester);
    expect(find.textContaining('may be wrong.'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, 'Take photo'));
    await settle(tester);
    final camera = tester.widget<CaptureScreen>(find.byType(CaptureScreen));
    expect((camera.target!.id, camera.target!.name), ('P-near', 'Synthetic P-near'));
  });

  testWidgets('says that photos of a project without a pin will not count', (tester) async {
    await open(tester, FakeServer(projects: [unpinned]));
    await tester.tap(find.text('Synthetic P-none'));
    await settle(tester);
    expect(find.textContaining('Location doubtful. You can send a photo, but it will not count'), findsOneWidget);
  });

  testWidgets('a pin opens its project, and a shared pin asks which one', (tester) async {
    final server = FakeServer(projects: [near, far]);
    server.map = {
      'clusters': <Object>[],
      'pins': [
        {
          'latitude': 14.6,
          'longitude': 121.0,
          'projects': [
            {'contract_id': 'P-near', 'name': 'Synthetic P-near', 'has_photos': false},
            {'contract_id': 'P-far', 'name': 'Synthetic P-far', 'has_photos': true},
          ],
        },
      ],
    };
    await open(tester, server);
    await tester.tap(find.bySemanticsLabel(RegExp('2 projects at this point. Has signed photos')));
    await settle(tester);
    await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Synthetic P-far')));
    await settle(tester);
    expect(find.text('Project code P-far'), findsOneWidget);
  });

  testWidgets('a cluster zooms in', (tester) async {
    final server = FakeServer(projects: [near]);
    server.map = {
      'pins': <Object>[],
      'clusters': [
        {'latitude': 12.5, 'longitude': 122.0, 'count': 1234, 'west': 121.5, 'south': 12.0, 'east': 122.5, 'north': 13.0},
      ],
    };
    await open(tester, server);
    int zoom() => int.parse(server.to('/v1/project-map').last.queryParameters['zoom']!);
    final before = zoom();
    await tester.tap(find.text('1,234'));
    await settle(tester);
    expect(zoom(), greaterThan(before));
  });

  testWidgets('without a connection, shows the saved list and its date, and it can be photographed', (tester) async {
    final server = FakeServer(projects: null);
    await server.saved.replace([Project.fromJson(near), Project.fromJson(far)]);
    await open(tester, server);
    expect(find.textContaining('No connection. These are the projects saved on'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Synthetic P-near. No signed photos yet')), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'P-FAR');
    await settle(tester);
    await tester.tap(find.byTooltip('Show or hide the list'));
    await settle(tester);
    expect(listed(tester), ['Synthetic P-far']);
    await tester.tap(find.text('Synthetic P-far').last);
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Take photo'));
    await settle(tester);
    expect(tester.widget<CaptureScreen>(find.byType(CaptureScreen)).target!.id, 'P-far');
  });

  testWidgets('with nothing saved, says so and can try again', (tester) async {
    final server = FakeServer(projects: null);
    await open(tester, server);
    expect(find.text('The projects could not be loaded. Check your connection.'), findsOneWidget);
    server.projects = [near];
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(listed(tester), ['Synthetic P-near']);
  });

  testWidgets('filters are sent, are counted, do not replace the saved list, and can be cleared', (tester) async {
    final server = FakeServer(projects: [near]);
    server.location
      ..here = here
      ..allowed = true;
    await open(tester, server);
    final saved = server.saved.list;
    await tester.tap(find.byTooltip('Filters'));
    await settle(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await settle(tester);
    await tester.tap(find.text('Not stated (1)').last);
    await settle(tester);
    await tester.tap(find.text('Show projects'));
    await settle(tester);
    expect(server.to('/v1/projects').last.queryParameters['region'], 'none');
    expect(server.to('/v1/project-map').last.queryParameters['region'], 'none');
    expect(server.saved.list, same(saved));
    await tester.tap(find.text('Clear search and filters'));
    await settle(tester);
    expect(server.to('/v1/projects').last.queryParameters, isNot(contains('region')));
  });

  testWidgets('no results', (tester) async {
    await open(tester, FakeServer());
    expect(find.text('No project matches.'), findsOneWidget);
  });

  testWidgets('the camera button opens the camera without a project', (tester) async {
    await open(tester, FakeServer());
    await tester.tap(find.text('Camera'));
    await settle(tester);
    expect(tester.widget<CaptureScreen>(find.byType(CaptureScreen)).target, isNull);
  });
}
