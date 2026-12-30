import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/geo.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('areas are rounded outward to two decimals', () {
    final area = MapArea.outward(west: 120.9142, south: 14.5011, east: 121.0461, north: 14.6999);
    expect(area.query, {'west': '120.91', 'south': '14.50', 'east': '121.05', 'north': '14.70'});
  });

  test('negative numbers are rounded outward too', () {
    final area = MapArea.outward(west: -0.004, south: -14.506, east: 0.004, north: -14.501);
    expect(area.query, {'west': '-0.01', 'south': '-14.51', 'east': '0.01', 'north': '-14.50'});
  });

  test('values already on the grid stay', () {
    for (var i = -18000; i < 18000; i += 7) {
      final area = MapArea.outward(west: i / 100, south: 0, east: (i + 1) / 100, north: 1);
      expect(area.query['west'], (i / 100).toStringAsFixed(2));
      expect(area.query['east'], ((i + 1) / 100).toStringAsFixed(2));
    }
  });

  test('areas stay on the globe, and one that has nothing left is empty', () {
    final world = MapArea.outward(west: -300, south: -95, east: 300, north: 95);
    expect((world.west, world.south, world.east, world.north), (-180, -90, 180, 90));
    expect(world.isEmpty, isFalse);
    expect(MapArea.outward(west: 190, south: 0, east: 200, north: 1).isEmpty, isTrue);
  });

  test('distances', () {
    expect(distanceM(const LatLng(14.5, 120.8), const LatLng(14.5, 120.8)), 0);
    expect(distanceM(const LatLng(14.5, 120.8), const LatLng(14.51, 120.8)), closeTo(1112, 1));
    expect((distanceText(999.4), distanceText(1000)), ('999 m', '1.0 km'));
  });
}
