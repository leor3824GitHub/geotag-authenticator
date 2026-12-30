import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'geo.dart';

/// The server understood the request and refused it. Sending it again will not help.
class RejectedException implements Exception {
  const RejectedException(this.code, this.message);
  final String? code;
  final String message;
}

/// No usable answer: no connection, a server fault, or another network's login page.
class UnavailableException implements Exception {
  const UnavailableException();
}

class Receipt {
  const Receipt({required this.code, required this.url, required this.duplicate});

  factory Receipt.fromJson(Map<String, dynamic> json) => Receipt(
    code: json['verification_code'] as String,
    url: json['verification_url'] as String,
    duplicate: json['status'] == 'FLAGGED_DUPLICATE',
  );

  final String code;
  final String url;
  final bool duplicate;

  Map<String, Object?> toJson() => {
    'verification_code': code,
    'verification_url': url,
    'status': duplicate ? 'FLAGGED_DUPLICATE' : null,
  };
}

class Project {
  const Project({
    required this.code,
    required this.name,
    this.contractId,
    this.agency = '',
    this.region,
    this.province,
    this.cities = const [],
    this.infraTypes = const [],
    this.location,
    this.locationNote,
    this.geofenceM,
    this.photoCount,
  });

  /// Reads the server's answer, and [toJson]'s copy of it.
  factory Project.fromJson(Map<String, dynamic> json) => Project(
    code: json['contract_id'] as String,
    name: json['name'] as String,
    contractId: json['source_contract_id'] as String?,
    agency: json['agency'] as String? ?? '',
    region: json['region'] as String?,
    province: json['province'] as String?,
    cities: [...?(json['cities'] as List?)?.cast<String>()],
    infraTypes: [...?(json['infra_types'] as List?)?.cast<String>()],
    location: json['latitude'] == null ? null : _point(json),
    locationNote: json['location_note'] as String?,
    geofenceM: (json['geofence_m'] as num?)?.toDouble(),
    photoCount: json['capture_count'] as int? ?? 0,
  );

  /// The source's project code, which the server calls contract_id. The billboard shows [contractId].
  final String code;
  final String name;
  final String? contractId;
  final String agency;
  final String? region;
  final String? province;
  final List<String> cities;
  final List<String> infraTypes;

  /// Null when the source gives no usable location.
  final LatLng? location;
  final String? locationNote;

  /// Radius of the project's area, in metres.
  final double? geofenceM;

  /// Null when the server could not be asked.
  final int? photoCount;
  bool get hasPhotos => (photoCount ?? 0) > 0;

  String get place => cities.isEmpty ? province ?? region ?? '' : cities.join('; ');

  Map<String, Object?> toJson() => {
    'contract_id': code,
    'name': name,
    'source_contract_id': contractId,
    'agency': agency,
    'region': region,
    'province': province,
    'cities': cities,
    'infra_types': infraTypes,
    'latitude': location?.latitude,
    'longitude': location?.longitude,
    'location_note': locationNote,
    'geofence_m': geofenceM,
    'capture_count': photoCount,
  };
}

LatLng _point(Map<String, dynamic> json) =>
    LatLng((json['latitude'] as num).toDouble(), (json['longitude'] as num).toDouble());

/// Which projects to show. The value [notStated] means that the source leaves the field blank.
class ProjectFilters {
  const ProjectFilters({this.words = '', this.region, this.province, this.infraType, this.hasPhotos});

  static const notStated = 'none';

  final String words;
  final String? region;
  final String? province;
  final String? infraType;
  final bool? hasPhotos;

  /// How many are chosen, besides the search words.
  int get count => [region, province, infraType, hasPhotos].nonNulls.length;
  bool get isEmpty => count == 0 && words.isEmpty;

  ProjectFilters withWords(String words) => ProjectFilters(
    words: words,
    region: region,
    province: province,
    infraType: infraType,
    hasPhotos: hasPhotos,
  );

  Map<String, String> get query => {
    if (words.isNotEmpty) 'q': words,
    'region': ?region,
    'province': ?province,
    'infra_type': ?infraType,
    if (hasPhotos != null) 'has_photos': '$hasPhotos',
  };

  /// The same test as the server's, for saved projects.
  bool matches(Project p) {
    final text = [p.code, p.contractId ?? '', p.name, p.agency].join(' ').toLowerCase();
    bool same(String? wanted, String? value) => wanted == null || wanted == (value ?? notStated);
    return words.toLowerCase().split(RegExp(r'\s+')).every(text.contains) &&
        same(region, p.region) &&
        same(province, p.province) &&
        (infraType == null || (infraType == notStated ? p.infraTypes.isEmpty : p.infraTypes.contains(infraType))) &&
        (hasPhotos == null || hasPhotos == p.hasPhotos);
  }
}

typedef ProjectPage = ({int total, List<Project> projects});
typedef PinnedProject = ({String code, String name, bool hasPhotos});
typedef MapPin = ({LatLng point, List<PinnedProject> projects});
typedef MapCluster = ({LatLng point, int count, LatLng southWest, LatLng northEast});
typedef MapContent = ({List<MapPin> pins, List<MapCluster> clusters});
typedef Choice = ({String value, int count});
typedef FilterChoices = ({List<Choice> regions, List<Choice> provinces, List<Choice> infraTypes});

class Api {
  Api(this._baseUrl, this._client);

  final String _baseUrl;
  final http.Client _client;

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  Future<T> _get<T>(String path, Map<String, String> query, T Function(Map<String, dynamic>) read) async {
    final json = await _send(http.Request('GET', _uri(path).replace(queryParameters: query)));
    try {
      return read(json);
    } on TypeError {
      throw const UnavailableException(); // not this API's format
    }
  }

  static List<Project> _projects(Map<String, dynamic> json) => [
    for (final project in json['projects'] as List) Project.fromJson(project as Map<String, dynamic>),
  ];

  /// A page of projects, by name, or nearest first. Only a rounded location is sent, so sort the page again by
  /// exact distance.
  Future<ProjectPage> searchProjects(ProjectFilters filters, {LatLng? near, int offset = 0, int limit = 100}) => _get(
    '/v1/projects',
    {
      ...filters.query,
      if (near != null) ...{'lat': roundedDegrees(near.latitude), 'lon': roundedDegrees(near.longitude)},
      'limit': '$limit',
      'offset': '$offset',
    },
    (json) => (total: json['total'] as int, projects: _projects(json)),
  );

  Future<MapContent> projectMap(ProjectFilters filters, MapArea area, int zoom) =>
      _get('/v1/project-map', {...filters.query, ...area.query, 'zoom': '$zoom'}, (json) {
        final pins = (json['pins'] as List).cast<Map<String, dynamic>>();
        final clusters = (json['clusters'] as List).cast<Map<String, dynamic>>();
        double number(Map<String, dynamic> from, String name) => (from[name] as num).toDouble();
        return (
          pins: [
            for (final pin in pins)
              (
                point: _point(pin),
                projects: [
                  for (final p in (pin['projects'] as List).cast<Map<String, dynamic>>())
                    (code: p['contract_id'] as String, name: p['name'] as String, hasPhotos: p['has_photos'] as bool),
                ],
              ),
          ],
          clusters: [
            for (final c in clusters)
              (
                point: _point(c),
                count: c['count'] as int,
                southWest: LatLng(number(c, 'south'), number(c, 'west')),
                northEast: LatLng(number(c, 'north'), number(c, 'east')),
              ),
          ],
        );
      });

  Future<FilterChoices> filterChoices(ProjectFilters filters) => _get('/v1/project-filters', filters.query, (json) {
    List<Choice> choices(String name) => [
      for (final c in (json[name] as List).cast<Map<String, dynamic>>())
        (value: c['value'] as String, count: c['count'] as int),
    ];
    return (regions: choices('regions'), provinces: choices('provinces'), infraTypes: choices('infra_types'));
  });

  /// The projects with this contract ID or project code. Several projects can share a contract.
  Future<List<Project>> findProjects(String id) => _get('/v1/projects', {'id': id}, _projects);

  Future<String> requestNonce({required String deviceIdHash, String? contractId}) async {
    final request = http.Request('POST', _uri('/v1/captures/challenge'))
      ..headers['content-type'] = 'application/json'
      ..body = jsonEncode({'device_id_hash': deviceIdHash, 'contract_id': contractId});
    return (await _send(request))['nonce'] as String;
  }

  Future<Receipt> submit({
    required File photo,
    required String manifest,
    required String signature,
    required String publicKey,
    String? attestationToken,
  }) async {
    final request = http.MultipartRequest('POST', _uri('/v1/captures'))
      ..fields.addAll({
        'manifest': manifest,
        'signature': signature,
        'public_key': publicKey,
        'attestation_token': ?attestationToken,
      })
      ..files.add(await http.MultipartFile.fromPath('image', photo.path, filename: 'photo.jpg'));
    return Receipt.fromJson(await _send(request, timeout: const Duration(minutes: 2)));
  }

  Future<Map<String, dynamic>> _send(http.BaseRequest request, {Duration timeout = const Duration(seconds: 8)}) async {
    final int status;
    final Object? body;
    try {
      final response = await http.Response.fromStream(await _client.send(request)).timeout(timeout);
      status = response.statusCode;
      body = jsonDecode(response.body);
    } on Exception {
      throw const UnavailableException();
    }
    if (body is! Map<String, dynamic>) throw const UnavailableException();
    if (status >= 200 && status < 300) return body;
    final detail = body['detail'];
    // Only a refusal in this API's own format is final. Anything else may come from a proxy.
    if (status >= 500 || status == 429 || detail == null) throw const UnavailableException();
    if (detail is Map) throw RejectedException(detail['code'] as String?, '${detail['message']}');
    throw RejectedException(null, 'The server did not accept this capture. The app may need an update.');
  }
}
