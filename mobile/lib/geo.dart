import 'dart:math';

import 'package:latlong2/latlong.dart';

/// A coordinate rounded to about 1 km. Send only these to the server, whose access logs record them.
String roundedDegrees(double degrees) => degrees.toStringAsFixed(2);

/// The rounded place itself, for a view that is sent or that loads map images.
LatLng roundedPlace(LatLng place) =>
    LatLng(double.parse(roundedDegrees(place.latitude)), double.parse(roundedDegrees(place.longitude)));

/// Part of the map, rounded outward to about 1 km.
class MapArea {
  const MapArea._(this.west, this.south, this.east, this.north);

  factory MapArea.outward({required double west, required double south, required double east, required double north}) =>
      MapArea._(
        _down(west).clamp(-180, 180).toDouble(),
        _down(south).clamp(-90, 90).toDouble(),
        _up(east).clamp(-180, 180).toDouble(),
        _up(north).clamp(-90, 90).toDouble(),
      );

  final double west;
  final double south;
  final double east;
  final double north;

  bool get isEmpty => west >= east || south >= north;

  Map<String, String> get query => {
    'west': roundedDegrees(west),
    'south': roundedDegrees(south),
    'east': roundedDegrees(east),
    'north': roundedDegrees(north),
  };

  // The tolerance keeps a value that is already on the grid, such as 120.91, where it is.
  static double _down(double degrees) => (degrees * 100 + 1e-6).floor() / 100;
  static double _up(double degrees) => (degrees * 100 - 1e-6).ceil() / 100;
}

/// Haversine, in metres. Calculated on the phone, so the exact position never leaves it.
double distanceM(LatLng from, LatLng to) {
  const radians = pi / 180;
  final h =
      pow(sin((to.latitude - from.latitude) * radians / 2), 2) +
      cos(from.latitude * radians) *
          cos(to.latitude * radians) *
          pow(sin((to.longitude - from.longitude) * radians / 2), 2);
  return 2 * 6371000 * asin(sqrt(h));
}

String distanceText(double metres) =>
    metres < 1000 ? '${metres.round()} m' : '${(metres / 1000).toStringAsFixed(1)} km';
