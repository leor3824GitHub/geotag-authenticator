import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/api.dart';
import 'package:geotag_capture/capture_queue.dart';
import 'package:geotag_capture/language.dart';
import 'package:geotag_capture/main.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'capture_queue_test.dart' show FakeTrust, accepted;

/// Text in the screens: sentences, and anything passed directly to t().
Set<String> appText() {
  const literal = r"'(?:[^'\\\n]|\\.)*'";
  final texts = <String>{};
  for (final name in ['home_screen', 'capture_screen', 'manifest', 'api']) {
    final source = File('lib/$name.dart').readAsStringSync().replaceAll(RegExp(r'//.*'), '');
    // Adjacent literals are one string.
    for (final match in RegExp('(\\bt\\(\\s*)?($literal(?:\\s+$literal)*)').allMatches(source)) {
      final text = RegExp(literal).allMatches(match[2]!).map((m) => m[0]!.substring(1, m[0]!.length - 1)).join();
      if (match[1] != null || RegExp(r'^[A-Z{].* ').hasMatch(text)) texts.add(text);
    }
  }
  return texts
    ..addAll(['Sending…', 'Send now'])
    ..remove('GeoTag Capture');
}

/// Refusals the backend can send for a capture.
Set<String> serverText() => {
  for (final name in ['main', 'manifest', 'imaging'])
    for (final match in RegExp(
      r'api_error\(\s*\d+, "(\w+)", "([^"]+)"',
    ).allMatches(File('../backend/$name.py').readAsStringSync()))
      if (!{
        'location_incomplete',
        'area_incomplete',
        'area_invalid',
        'capture_not_found',
      }.contains(match[1]))
        match[2]!,
  'GPS accuracy must be 50 m or better.', // the limit is a setting on the server
};

void main() {
  test('every text has a Filipino version, and none is left over', () {
    final shown = {...appText(), ...serverText()};
    expect(serverText().length, greaterThan(10));
    expect(shown.difference(filipino.keys.toSet()), isEmpty);
    expect(filipino.keys.toSet().difference(shown), isEmpty);
  });

  test('translations keep the placeholders', () {
    List<String> names(String text) => [for (final m in RegExp(r'\{\w+\}').allMatches(text)) m[0]!]..sort();
    filipino.forEach((english, translated) => expect(names(translated), names(english), reason: english));
  });

  test('the phone lists the same languages as the app', () {
    final config = File('android/app/src/main/res/xml/locales_config.xml').readAsStringSync();
    final listed = [for (final m in RegExp('locale android:name="([^"]+)"').allMatches(config)) m[1]];
    expect(listed, [for (final locale in supportedLanguages) locale.toLanguageTag()]);
  });

  group('home screen', () {
    const english = 'Photograph a public works project';

    Future<void> open(WidgetTester tester, List<Locale> phone) async {
      tester.view
        ..physicalSize = const Size(360, 800)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.localesTestValue = phone;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final api = Api('http://server', MockClient((_) async => accepted()));
      final trust = FakeTrust();
      await tester.pumpWidget(CaptureApp(api: api, queue: CaptureQueue(Directory('unused'), api, trust), trust: trust));
      await tester.pumpAndSettle();
    }

    for (final (phone, shown) in [
      ([const Locale('en', 'PH')], english),
      ([const Locale('fil', 'PH')], filipino[english]!),
      ([const Locale('tl')], filipino[english]!),
      ([const Locale('ceb'), const Locale('fil')], filipino[english]!), // the phone's second choice
      ([const Locale('ja')], english),
    ]) {
      testWidgets('shows the right language when the phone uses $phone', (tester) async {
        await open(tester, phone);
        expect(find.text(shown), findsOneWidget);
      });
    }

    testWidgets('changes at once with the phone, keeping what was typed and the error', (tester) async {
      await open(tester, [const Locale('en')]);
      await tester.enterText(find.byType(TextField), 'bad id');
      await tester.tap(find.text('Open camera'));
      await tester.pump();
      const error = 'Use only letters, numbers, dots, hyphens and underscores.';
      expect(find.text(error), findsOneWidget);
      tester.platformDispatcher.localesTestValue = [const Locale('fil')];
      await tester.pumpAndSettle();
      expect(find.text(filipino[error]!), findsOneWidget);
      expect(find.text('bad id'), findsOneWidget);
    });

    testWidgets("the button opens the phone's language settings, and says so if it cannot", (tester) async {
      await open(tester, [const Locale('fil')]);
      const channel = MethodChannel('geotag/language');
      final calls = <String>[];
      var fails = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (fails) throw PlatformException(code: 'language');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.tap(find.text('Filipino'));
      await tester.pumpAndSettle();
      expect(calls, ['openSettings']);
      expect(find.byType(SnackBar), findsNothing);
      fails = true;
      await tester.tap(find.text('Filipino'));
      await tester.pump();
 
       expect(find.textContaining('Hindi mabuksan ang language settings'), findsOneWidget);
    });
  });
}
