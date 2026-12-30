import 'dart:io';

import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'camera_cache.dart';
import 'capture_queue.dart';
import 'config.dart';
import 'device_trust.dart';
import 'home_screen.dart';
import 'language.dart';
import 'location.dart';
import 'saved_projects.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  checkConfig();
  final trust = NativeDeviceTrust();
  final api = Api(apiBaseUrl, http.Client());
  final support = await getApplicationSupportDirectory();
  final queue = CaptureQueue(Directory('${support.path}/captures'), api, trust);
  final appearance = Appearance(File('${support.path}/appearance'));
  await Future.wait([queue.load(), appearance.load(), getTemporaryDirectory().then(deleteUnsignedPhotos)]);
  runApp(
    CaptureApp(
      api: api,
      queue: queue,
      trust: trust,
      saved: SavedProjects(File('${support.path}/nearby_projects.json')),
      location: PhoneLocation(),
      appearance: appearance,
    ),
  );
}

class CaptureApp extends StatelessWidget {
  CaptureApp({
    super.key,
    required this.api,
    required this.queue,
    required this.trust,
    required this.saved,
    required this.location,
    this.tiles,
    Appearance? appearance,
  }) : appearance = appearance ?? Appearance();

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;
  final SavedProjects saved;
  final LocationSource location;
  final Appearance appearance;

  /// Replaces the map images in tests.
  final TileProvider? tiles;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: appearance,
    builder: (context, mode, home) => MaterialApp(
      title: 'GeoTag Capture',
      supportedLocales: supportedLanguages,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      localeListResolutionCallback: resolveLanguage,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      themeMode: mode,
      home: home,
    ),
    child: HomeScreen(
      api: api,
      queue: queue,
      trust: trust,
      saved: saved,
      location: location,
      appearance: appearance,
      tiles: tiles,
    ),
  );
}
