import 'dart:io';

import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'config.dart';
import 'device_trust.dart';
import 'home_screen.dart';
import 'language.dart';
import 'location.dart';
import 'saved_projects.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  checkConfig();
  final trust = NativeDeviceTrust();
  final api = Api(apiBaseUrl, http.Client());
  final support = await getApplicationSupportDirectory();
  final queue = CaptureQueue(Directory('${support.path}/captures'), api, trust);
  await queue.load();
  runApp(
    CaptureApp(
      api: api,
      queue: queue,
      trust: trust,
      saved: SavedProjects(File('${support.path}/nearby_projects.json')),
      location: PhoneLocation(),
    ),
  );
}

class CaptureApp extends StatelessWidget {
  const CaptureApp({
    super.key,
    required this.api,
    required this.queue,
    required this.trust,
    required this.saved,
    required this.location,
    this.tiles,
  });

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;
  final SavedProjects saved;
  final LocationSource location;

  /// Replaces the map images in tests.
  final TileProvider? tiles;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'GeoTag Capture',
    supportedLocales: supportedLanguages,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    localeListResolutionCallback: resolveLanguage,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF12343B),
        primary: const Color(0xFF12343B),
        error: const Color(0xFF8A4B00),
        surface: Colors.white,
      ),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    ),
    home: HomeScreen(api: api, queue: queue, trust: trust, saved: saved, location: location, tiles: tiles),
  );
}
