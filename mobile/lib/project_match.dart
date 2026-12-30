import 'package:latlong2/latlong.dart';

import 'api.dart';
import 'geo.dart';

/// The projects whose area holds this position, nearest first. The server's test is the one that counts;
/// this one only decides what to suggest. It runs on the phone, so nothing is sent.
List<Project> projectsAt(LatLng here, double accuracyM, Iterable<Project> projects) {
  final near = [
    for (final p in projects)
      if ((p.location, p.geofenceM) case (final pin?, final area?))
        if (distanceM(here, pin) case final distance when distance <= area + accuracyM) (distance, p),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, p) in near) p];
}

/// Permission from the server to take an online photo. One requested for a project works only for that project;
/// one requested without a project works for any.
typedef Nonce = ({String value, DateTime at, String? projectId});

extension NonceUse on Nonce {
  bool worksFor(String? chosen) => projectId == null || projectId == chosen;
}
