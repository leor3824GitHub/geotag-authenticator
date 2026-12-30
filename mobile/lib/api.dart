import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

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
  const Project({required this.code, required this.name});

  factory Project.fromJson(Map<String, dynamic> json) =>
      Project(code: json['contract_id'] as String, name: json['name'] as String);

  /// The source's project code, which the server calls contract_id. The billboard shows another ID.
  final String code;
  final String name;
}

class Api {
  Api(this._baseUrl, this._client);

  final String _baseUrl;
  final http.Client _client;

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  /// The projects with this contract ID or project code. Several projects can share a contract.
  Future<List<Project>> findProjects(String id) async {
    final json = await _send(http.Request('GET', _uri('/v1/projects?id=${Uri.encodeQueryComponent(id)}')));
    return [for (final project in json['projects'] as List) Project.fromJson(project as Map<String, dynamic>)];
  }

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
