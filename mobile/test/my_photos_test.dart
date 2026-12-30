import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/my_photos_screen.dart';
import 'package:geotag_capture/photo_export.dart';
import 'package:geotag_capture/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

const code = 'VT-8K2M-9PXR';
const link = 'https://example.org/v/$code';

void main() {
  late _Queue queue;
  late FakeExport export;

  Future<void> open(WidgetTester tester, List<QueuedCapture> captures, {Set<String> photos = const {}}) async {
    final server = FakeServer();
    queue = _Queue(server.api, captures, {...photos});
    export = FakeExport();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        home: Scaffold(
          body: MyPhotosScreen(api: server.api, queue: queue, export: export, onSend: () {}, onTakePhoto: () {}),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  testWidgets('shares the signed file under its code, after a notice that shows once', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    await tap(tester, 'Share photo');
    expect(find.textContaining('Look for faces'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(export.shared, isEmpty);
    expect(export.read, isFalse);

    await tap(tester, 'Share photo');
    await tap(tester, 'Continue');
    await tap(tester, 'Share photo');
    expect(find.textContaining('Look for faces'), findsNothing);
    expect(export.shared, hasLength(2));
    final (photo, name, text) = export.shared.first;
    expect(photo.path, queue.photoOf(queue.captures.single).path);
    expect((name, text), ('$code.jpg', 'Signed photo $code. Check it at $link'));
  });

  testWidgets('saves under the code, and says so only when it was saved', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    export
      ..read = true
      ..changesMind = true;
    await tap(tester, 'Save photo');
    expect(find.text('Photo saved.'), findsNothing);
    export.changesMind = false;
    await tap(tester, 'Save photo');
    expect(find.text('Photo saved.'), findsOneWidget);
    expect(export.saved.single.$2, '$code.jpg');
  });

  testWidgets('a failure is explained, and the photo can be tried again', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    export
      ..read = true
      ..fails = true;
    await tap(tester, 'Share photo');
    expect(find.textContaining('could not be shared or saved'), findsOneWidget);
    expect(find.text(code), findsOneWidget);
    export.fails = false;
    await tap(tester, 'Share photo');
    expect(export.shared, hasLength(1));
  });

  testWidgets('a photo that has gone missing is explained', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    export.read = true;
    queue.photos.clear();
    await tap(tester, 'Share photo');
    expect(find.text('The photo is no longer on this phone.'), findsOneWidget);
    expect(export.shared, isEmpty);
  });

  testWidgets('only a sent capture that still has its photo can be shared', (tester) async {
    await open(tester, [
      capture('1-1'),
      capture('1-2', state: CaptureState.waiting),
      capture('1-3', state: CaptureState.rejected),
    ], photos: {'1-2', '1-3'});
    expect(find.text('Share photo'), findsNothing);
    expect(find.text('Save photo'), findsNothing);
    expect(find.text('Show QR code'), findsOneWidget);
    expect(find.textContaining('Sent photos stay in this app'), findsNothing);
  });

  testWidgets('deletes a photo only after a second tap, and keeps the code', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    for (final answer in ['Cancel', 'Delete']) {
      expect(queue.photos, {'1-1'});
      await tester.tap(find.byTooltip('Delete or remove'));
      await settle(tester);
      await tap(tester, 'Delete photo, keep code');
      expect(find.textContaining('lost for good'), findsOneWidget);
      await tap(tester, answer);
    }
    expect(queue.photos, isEmpty);
    expect(export.deletedCopies, ['$code.jpg']);
    expect(find.text(code), findsOneWidget);
    expect(find.text('Share photo'), findsNothing);
  });

  testWidgets('removing a capture says that its photo goes too', (tester) async {
    await open(tester, [capture('1-1')], photos: {'1-1'});
    await tester.tap(find.byTooltip('Delete or remove'));
    await settle(tester);
    await tap(tester, 'Remove from this phone');
    expect(find.textContaining('The photo in this app is deleted too.'), findsOneWidget);
  });

  testWidgets('deletes all sent photos after a second tap', (tester) async {
    await open(tester, [capture('1-1'), capture('1-2')], photos: {'1-1', '1-2'});
    await tester.scrollUntilVisible(find.text('Delete all sent photos'), 200, scrollable: find.byType(Scrollable).first);
    await tap(tester, 'Delete all sent photos');
    expect(queue.photos, hasLength(2));
    await tap(tester, 'Delete');
    expect(queue.photos, isEmpty);
    expect(export.deletedCopies, [null]);
    expect(find.text('Delete all sent photos'), findsNothing);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, [capture('1-1')], photos: {'1-1'});
    await tap(tester, 'Share photo');
    expect(tester.takeException(), isNull);
  });

  test('plugins only get an exact copy named after the code, which is deleted afterwards', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final folder = await Directory.systemTemp.createTemp('export_test');
    addTearDown(() => folder.delete(recursive: true));
    final photo = await File('${folder.path}/1767000000000-1.jpg').writeAsBytes([1, 2, 3]);
    final phone = PhonePhotoExport(notice: File('${folder.path}/read'), cache: Directory('${folder.path}/cache'));
    final seen = <String>[];
    Object? answer;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['dev.fluttercommunity.plus/share', 'flutter_file_dialog']) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect('${call.arguments}', isNot(contains('1767000000000')));
        final arguments = call.arguments as Map;
        final path = (arguments['sourceFilePath'] ?? (arguments['paths'] as List).single) as String;
        expect(File(path).readAsBytesSync(), [1, 2, 3]);
        seen.add(File(path).uri.pathSegments.last);
        return answer;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    expect(await phone.save(photo, name: '$code.jpg'), isFalse); // the person went back
    answer = 'somewhere';
    expect(await phone.save(photo, name: '$code.jpg'), isTrue);
    await phone.share(photo, name: '$code.jpg', text: 'text');
    expect(seen, ['$code.jpg', '$code.jpg', '$code.jpg']);
    expect(photo.existsSync(), isTrue);
    expect(Directory('${folder.path}/cache/shared_photos').existsSync(), isFalse);
  });

  test('deletes one copy by name', () async {
    final cache = await Directory.systemTemp.createTemp('export_test');
    addTearDown(() => cache.delete(recursive: true));
    for (final name in ['$code.jpg', 'VT-other.jpg']) {
      await File('${cache.path}/share_plus/$name').create(recursive: true);
    }
    await PhonePhotoExport(notice: File('${cache.path}/read'), cache: cache).deleteCopies('$code.jpg');
    expect(Directory('${cache.path}/share_plus').listSync().single.path, endsWith('VT-other.jpg'));
  });

  test('deletes leftover copies at the start, and nothing else', () async {
    final cache = await Directory.systemTemp.createTemp('export_test');
    addTearDown(() => cache.delete(recursive: true));
    for (final name in ['shared_photos/$code.jpg', 'share_plus/$code.jpg', 'other/map.png']) {
      await (await File('${cache.path}/$name').create(recursive: true)).writeAsString('x');
    }
    final phone = PhonePhotoExport(notice: File('${cache.path}/read'), cache: cache);
    await phone.deleteCopies();
    await phone.deleteCopies(); // nothing left
    expect([for (final f in cache.listSync()) f.uri.pathSegments.lastWhere((s) => s.isNotEmpty)], ['other']);
    expect(await phone.noticeRead, isFalse);
    await phone.rememberNotice();
    expect(await phone.noticeRead, isTrue);
  });
}

QueuedCapture capture(String id, {CaptureState state = CaptureState.sent}) => QueuedCapture(
  id: id,
  manifest: '{"nonce":"n","contract_id":"P-1","captured_at":"2026-01-10T04:00:00Z"}',
  signature: '',
  publicKey: '',
  state: state,
  receipt: state == CaptureState.sent ? const Receipt(code: code, url: link, duplicate: false) : null,
);

/// Pretends that the photos named in [photos] are stored.
class _Queue extends CaptureQueue {
  _Queue(Api api, this.captures, this.photos) : super(Directory('unused'), api, FakeTrust());

  @override
  final List<QueuedCapture> captures;
  final Set<String> photos;

  @override
  bool hasSentPhoto(QueuedCapture capture) => capture.state == CaptureState.sent && photos.contains(capture.id);

  @override
  Future<void> deletePhoto(QueuedCapture capture) async {
    photos.remove(capture.id);
    notifyListeners();
  }

  @override
  Future<void> deleteSentPhotos() async {
    photos.clear();
    notifyListeners();
  }
}
