import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:geotag_capture/location.dart';
import 'package:latlong2/latlong.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// Indoors: no fresh position, only the last one, taken [age] ago.
class IndoorPhone extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  IndoorPhone(this.age);
  final Duration? age;
  int fixes = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async {
    fixes++;
    throw const LocationServiceDisabledException();
  }

  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => age == null
      ? null
      : Position(
          latitude: 14.5,
          longitude: 120.8,
          timestamp: DateTime.now().subtract(age!),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
}

void main() {
  for (final (age, fixes, found) in [
    (const Duration(minutes: 4), 0, true), // used at once
    (const Duration(minutes: 6), 1, true), // only when GPS finds nothing
    (const Duration(minutes: 59), 1, true),
    (const Duration(minutes: 61), 1, false), // the person may be somewhere else by now
    (null, 1, false),
  ]) {
    test('a last position from $age ago', () async {
      final phone = IndoorPhone(age);
      GeolocatorPlatform.instance = phone;
      final here = PhoneLocation().current(ask: true);
      await expectLater(here, found ? completion(const LatLng(14.5, 120.8)) : throwsA(isA<LocationProblem>()));
      expect(phone.fixes, fixes);
    });
  }
}
