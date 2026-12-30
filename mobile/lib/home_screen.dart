import 'dart:async';

import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'capture_screen.dart';
import 'device_trust.dart';
import 'language.dart';
import 'location.dart';
import 'my_photos_screen.dart';
import 'nearby_screen.dart';
import 'photo_export.dart';
import 'project_choice.dart';
import 'saved_projects.dart';
import 'theme.dart';

/// Nearby and My photos, with the camera between them.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    required this.queue,
    required this.trust,
    required this.saved,
    required this.location,
    required this.export,
    required this.appearance,
    this.tiles,
  });

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;
  final SavedProjects saved;
  final LocationSource location;
  final PhotoExport export;
  final Appearance appearance;
  final TileProvider? tiles;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final AppLifecycleListener _lifecycle;
  late final Timer _retry;
  bool _showPhotos = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _send);
    _retry = Timer.periodic(const Duration(seconds: 30), (_) => _send());
    _send();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _retry.cancel();
    super.dispose();
  }

  void _send() {
    if (widget.queue.hasWaiting) unawaited(widget.queue.sendWaiting());
  }

  /// The camera is a screen of its own, so that the camera and GPS stop when it closes.
  Future<void> _openCamera([CaptureTarget? target]) async {
    final before = widget.queue.captures.length;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CaptureScreen(
          api: widget.api,
          queue: widget.queue,
          trust: widget.trust,
          saved: widget.saved,
          target: target,
        ),
      ),
    );
    if (mounted && widget.queue.captures.length > before) setState(() => _showPhotos = true);
    _send();
  }

  Future<void> _changeLanguage() async {
    try {
      await openLanguageSettings();
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.t('The language settings could not be opened. Open them from your phone settings.')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('GeoTag Capture'),
      actions: [
        PopupMenuButton<ThemeMode>(
          tooltip: context.t('Appearance'),
          icon: Icon(context.isDark ? Icons.dark_mode_outlined : Icons.light_mode_outlined),
          onSelected: (mode) => unawaited(widget.appearance.choose(mode)),
          itemBuilder: (context) => [
            for (final (mode, label) in [
              (ThemeMode.system, context.t('Same as phone')),
              (ThemeMode.light, context.t('Light')),
              (ThemeMode.dark, context.t('Dark')),
            ])
              CheckedPopupMenuItem(value: mode, checked: widget.appearance.value == mode, child: Text(label)),
          ],
        ),
        Tooltip(
          message: context.t('Change language'),
          child: TextButton.icon(
            onPressed: _changeLanguage,
            icon: const Icon(Icons.language),
            label: Text(context.isFilipino ? 'Filipino' : 'English'),
          ),
        ),
      ],
    ),
    body: SafeArea(
      child: IndexedStack(
        index: _showPhotos ? 1 : 0,
        children: [
          NearbyScreen(
            api: widget.api,
            saved: widget.saved,
            location: widget.location,
            tiles: widget.tiles,
            onTakePhoto: _openCamera,
          ),
          MyPhotosScreen(
            api: widget.api,
            queue: widget.queue,
            export: widget.export,
            onSend: _send,
            onTakePhoto: _openCamera,
          ),
        ],
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _showPhotos ? 2 : 0,
      onDestinationSelected: (index) => index == 1 ? _openCamera() : setState(() => _showPhotos = index == 2),
      destinations: [
        NavigationDestination(icon: const Icon(Icons.map_outlined), label: context.t('Nearby')),
        NavigationDestination(
          // The main thing to do here, so it stands out.
          icon: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.photo_camera, color: Theme.of(context).colorScheme.onPrimary),
          ),
          label: context.t('Camera'),
        ),
        NavigationDestination(
          icon: ListenableBuilder(
            listenable: widget.queue,
            builder: (context, _) {
              final unfinished = widget.queue.captures.where((c) => c.state != CaptureState.sent).length;
              return Badge(
                isLabelVisible: unfinished > 0,
                label: Text('$unfinished'),
                child: const Icon(Icons.photo_library_outlined),
              );
            },
          ),
          label: context.t('My photos'),
        ),
      ],
    ),
  );
}
