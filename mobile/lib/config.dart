import 'package:flutter/foundation.dart';

/// 10.0.2.2 is the development PC as seen from the Android emulator.
const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: kReleaseMode ? '' : 'http://10.0.2.2:8000',
);

/// The number of the Google Cloud project that checks this app with Play Integrity. 0 means no check, and the
/// server labels the captures as unchecked.
const playCloudProject = int.fromEnvironment('PLAY_CLOUD_PROJECT');

/// The server rejects less accurate captures.
const maxAccuracyM = 50.0;

/// Slightly less than the server's 5 minutes, to allow for the upload.
const nonceLifetime = Duration(minutes: 4, seconds: 30);

void checkConfig() {
  if (kReleaseMode && !apiBaseUrl.startsWith('https://')) {
    throw StateError('Build with --dart-define=API_BASE_URL=https://...');
  }
}
