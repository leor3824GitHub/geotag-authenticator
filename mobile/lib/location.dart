import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

/// Android's own location service. The default, Google's, first asks people to share more data,
/// and gives no location at all if they decline.
AndroidSettings phoneLocationSettings({Duration? timeLimit}) => AndroidSettings(
  accuracy: LocationAccuracy.best,
  forceLocationManager: true,
  intervalDuration: const Duration(seconds: 2),
  timeLimit: timeLimit,
);

/// Why there is no location, in English; translated when shown.
class LocationProblem implements Exception {
  const LocationProblem(this.message);
  final String message;
}

/// Where the person is, for finding projects nearby.
abstract interface class LocationSource {
  /// Null when [ask] is false and permission has not been given.
  Future<LatLng?> current({required bool ask});
}

class PhoneLocation implements LocationSource {
  @override
  Future<LatLng?> current({required bool ask}) async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && ask) permission = await Geolocator.requestPermission();
    if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) {
      if (!ask) return null;
      throw const LocationProblem('Location is not allowed. You can still search and browse the map.');
    }
    if (!await Geolocator.isLocationServiceEnabled()) throw const LocationProblem('Location is turned off on this phone.');
    // GPS can take 20 seconds, and finding projects needs no fresh fix. Captures always take one.
    final recent = await Geolocator.getLastKnownPosition(forceAndroidLocationManager: true);
    if (recent != null && DateTime.now().difference(recent.timestamp).abs() < const Duration(minutes: 5)) {
      return LatLng(recent.latitude, recent.longitude);
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: phoneLocationSettings(timeLimit: const Duration(seconds: 20)),
      );
      return LatLng(position.latitude, position.longitude);
    } on Exception {
      final age = recent == null ? null : DateTime.now().difference(recent.timestamp).abs();
      if (recent == null || age! > const Duration(hours: 1)) throw const LocationProblem('Your location could not be found. Try again in the open.');
      return LatLng(recent.latitude, recent.longitude);
    }
  }
}
