import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/device_trust.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('geotag/attestation');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function() reply) => messenger.setMockMethodCallHandler(channel, (call) {
    calls.add(call);
    return reply();
  });

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('the token is asked for this manifest', () async {
    answer(() async => 'token');
    expect(await NativeDeviceTrust(cloudProject: 123456789012).attest('abc'), 'token');
    expect(calls.single.method, 'token');
    expect(calls.single.arguments, {'cloudProject': 123456789012, 'requestHash': 'abc'});
  });

  test('without a Cloud project, Google Play is not asked', () async {
    answer(() async => 'token');
    expect(await NativeDeviceTrust(cloudProject: 0).attest('abc'), null);
    expect(calls, isEmpty);
  });

  test('a phone that cannot be checked can still send its capture', () async {
    answer(() async => throw PlatformException(code: 'attestation'));
    expect(await NativeDeviceTrust(cloudProject: 1).attest('abc'), null);
  });

  test('a platform without attestation can still send its capture', () async {
    expect(await NativeDeviceTrust(cloudProject: 1).attest('abc'), null);
  });
}
