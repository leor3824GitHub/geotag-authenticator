import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/my_photos_screen.dart';
import 'package:geotag_capture/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'fakes.dart';

void main() {
  Brightness shown(WidgetTester tester) => Theme.of(tester.element(find.byType(NavigationBar))).brightness;

  testWidgets('follows the phone until light or dark is chosen', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await FakeServer().open(tester);
    expect(shown(tester), Brightness.dark);
    Future<void> choose(String name) async {
      await tester.tap(find.byTooltip('Appearance'));
      await settle(tester);
      await tester.tap(find.text(name));
      await settle(tester);
    }

    await choose('Light');
    expect(shown(tester), Brightness.light);
    await choose('Same as phone');
    expect(shown(tester), Brightness.dark);
  });

  test('remembers the choice, and ignores a damaged file', () async {
    final folder = Directory.systemTemp.createTempSync('geotag-appearance');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/appearance');
    Future<ThemeMode> saved() async {
      final appearance = Appearance(file);
      await appearance.load();
      return appearance.value;
    }

    expect(await saved(), ThemeMode.system); // nothing saved yet
    await Appearance(file).choose(ThemeMode.dark);
    expect(await saved(), ThemeMode.dark);
    file.writeAsStringSync('purple');
    expect(await saved(), ThemeMode.system);
  });

  test('text is readable in both themes', () {
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance() + .05, b.computeLuminance() + .05);
      return x > y ? x / y : y / x;
    }

    for (final brightness in Brightness.values) {
      final theme = appTheme(brightness);
      final scheme = theme.colorScheme;
      final colors = theme.extension<AppColors>()!;
      for (final (text, ground) in [
        (scheme.onSurface, scheme.surface),
        (scheme.onSurfaceVariant, scheme.surface),
        (scheme.onSurfaceVariant, colors.ground),
        (scheme.onPrimary, scheme.primary),
        (colors.caution, scheme.surface),
        (colors.caution, colors.cautionGround),
      ]) {
        expect(contrast(text, ground), greaterThanOrEqualTo(4.5), reason: '$brightness: $text on $ground');
      }
      for (final mark in [colors.record, colors.photo]) {
        expect(contrast(mark, scheme.surface), greaterThanOrEqualTo(3), reason: '$brightness: $mark');
      }
    }
  });

  group('my photos', () {
    late _SentQueue queue;

    Future<void> open(WidgetTester tester) async {
      final server = FakeServer();
      queue = _SentQueue(server.api);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.dark),
          home: Scaffold(body: MyPhotosScreen(api: server.api, queue: queue, export: FakeExport(), onSend: () {}, onTakePhoto: () {})),
        ),
      );
    }

    testWidgets('a code is only removed after a second tap', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Remove from this phone'));
      await settle(tester);
      expect(find.textContaining('Keep the code VT-8K2M-9P'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(queue.removed, isEmpty);
      await tester.tap(find.byTooltip('Remove from this phone'));
      await settle(tester);
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect(queue.removed, hasLength(1));
    });

    testWidgets('the QR code stays on white in dark mode', (tester) async {
      await open(tester);
      await tester.tap(find.text('Show QR code'));
      await settle(tester);
      expect(tester.widget<QrImageView>(find.byType(QrImageView)).backgroundColor, Colors.white);
    });
  });
}

class _SentQueue extends CaptureQueue {
  _SentQueue(Api api) : super(Directory('unused'), api, FakeTrust());

  final removed = <QueuedCapture>[];

  @override
  List<QueuedCapture> get captures => [
    QueuedCapture(
      id: 'x',
      manifest: '{"nonce":"n","contract_id":"P-1","captured_at":"2026-01-10T04:00:00Z"}',
      signature: '',
      publicKey: '',
      state: CaptureState.sent,
      receipt: const Receipt(code: 'VT-8K2M-9P', url: 'https://example.org/v/VT-8K2M-9P', duplicate: false),
    ),
  ];

  @override
  Future<void> remove(QueuedCapture capture) async => removed.add(capture);
}
