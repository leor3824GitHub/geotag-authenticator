// Takes a real photo on a device or emulator and sends it to a running backend.
// Grant camera and location first; see README.md.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/main.dart' as app;
import 'package:integration_test/integration_test.dart';

Future<void> waitFor(WidgetTester tester, bool Function() ready, String what) async {
  for (var i = 0; i < 120; i++) {
    if (ready()) return;
    await tester.pump(const Duration(milliseconds: 500));
  }
  fail('Timed out waiting for $what');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('takes, signs and sends a photo', (tester) async {
    await app.main();
    await waitFor(tester, () => find.text('Enter a contract ID').evaluate().isNotEmpty, 'the home screen');
    final before = find.textContaining(RegExp(r'^VT-'), skipOffstage: false).evaluate().length;
    await tester.tap(find.text('Enter a contract ID'));
    await waitFor(tester, () => find.text('Open camera').evaluate().isNotEmpty, 'the ID box');

    await tester.enterText(find.byType(TextField).last, 'SAMPLE-0001');
    await tester.tap(find.text('Open camera'));
    final shutter = find.widgetWithText(FilledButton, 'Take photo');
    await waitFor(
      tester,
      () =>
          shutter.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(shutter).onPressed != null &&
          find.textContaining('No connection').evaluate().isEmpty,
      'the camera, location and nonce',
    );
    await tester.tap(shutter);
    await waitFor(tester, () => find.text('Sign and send').evaluate().isNotEmpty, 'the review');
    await tester.tap(find.text('The project matches its record'));
    await tester.pump();
    await tester.ensureVisible(find.text('Sign and send'));
    await tester.tap(find.text('Sign and send'));
    await waitFor(
      tester,
      () => find.textContaining(RegExp(r'^VT-')).evaluate().length > before,
      'the verification code',
    );
    expect(find.textContaining('Offline capture'), findsNothing);
  });

  testWidgets('suggests the project at this place, and links it after one tap', (tester) async {
    await app.main();
    await waitFor(tester, () => find.textContaining('nearest first').evaluate().isNotEmpty, 'the projects nearby');
    await tester.tap(find.byIcon(Icons.photo_camera));
    await waitFor(tester, () => find.textContaining('Are you at').evaluate().isNotEmpty, 'the suggestion');
    await tester.tap(find.text('Yes'));
    final shutter = find.widgetWithText(FilledButton, 'Take photo');
    await waitFor(tester, () => find.textContaining('No connection').evaluate().isEmpty, 'the nonce');
    await tester.tap(shutter);
    await waitFor(tester, () => find.text('Sign and send').evaluate().isNotEmpty, 'the review');
    expect(find.text('What did you see? (optional)'), findsOneWidget); // only shown with a project
    await tester.ensureVisible(find.text('Sign and send'));
    await tester.tap(find.text('Sign and send'));
    await waitFor(
      tester,
      () => find.textContaining(RegExp(r'^VT-')).evaluate().length > 1,
      'the second verification code',
    );
    expect(find.textContaining('Offline capture'), findsNothing);
  });
}
