import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'config.dart';
import 'device_trust.dart';
import 'language.dart';
import 'manifest.dart';

/// A photo that has been taken but not signed yet.
typedef _Shot = ({File photo, Position position, DateTime takenAt, String? nonce});

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.api,
    required this.queue,
    required this.trust,
    required this.contractId,
    required this.projectName,
  });

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;
  final String? contractId;
  final String? projectName;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  static const _maxPositionAge = Duration(seconds: 15);

  late final AppLifecycleListener _lifecycle;
  late final Timer _ticker;
  CameraController? _camera;
  StreamSubscription<Position>? _positions;
  Position? _position;
  DateTime? _positionAt;
  ({String value, DateTime at})? _nonce;
  bool _requestingNonce = false;
  String? _problem; // in English; translated when shown
  _Shot? _shot;
  Report? _report;
  bool _starting = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _start, onHide: () => setState(_stop));
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) {
      _refreshNonce();
      if (mounted) setState(() {}); // so that an old position disables the shutter
    });
    _refreshNonce();
    _start();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker.cancel();
    _stop();
    _discardShot();
    super.dispose();
  }

  Future<void> _start() async {
    if (_starting || _camera != null) return;
    _starting = true;
    CameraController? camera;
    try {
      final cameras = await availableCameras();
      final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull;
      if (back == null) throw const _Problem('This phone has no rear camera.');
      camera = CameraController(back, ResolutionPreset.veryHigh, enableAudio: false);
      await camera.initialize();
      await _startLocation();
      if (!mounted) {
        await camera.dispose();
        return;
      }
      setState(() {
        _camera = camera;
        _problem = null;
      });
    } on Exception catch (e) {
      await camera?.dispose();
      _showProblem(switch (e) {
        _Problem(:final message) => message,
        CameraException(:final code) when code.contains('Access') || code.contains('Permission') =>
          'Allow camera access for this app in your phone settings.',
        _ => 'The camera or location could not start. Go back and try again.',
      });
    } finally {
      _starting = false;
    }
  }

  Future<void> _startLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw const _Problem('Turn on location, then come back here.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw const _Problem('Allow precise location access for this app in your phone settings.');
    }
    await _positions?.cancel();
    _positions = Geolocator.getPositionStream(
      // Android's own location service. The default, Google's, first asks people to share more data,
      // and gives no location at all if they decline.
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.best,
        forceLocationManager: true,
        intervalDuration: const Duration(seconds: 2),
      ),
    ).listen(
      (position) {
        if (!mounted) return;
        setState(() {
          _position = position;
          _positionAt = DateTime.now();
        });
      },
      onError: (Object _) => _showProblem('Location stopped working. Check that it is turned on.'),
    );
  }

  void _stop() {
    unawaited(_positions?.cancel());
    _positions = null;
    _position = null;
    final camera = _camera;
    _camera = null;
    unawaited(camera?.dispose());
  }

  void _showProblem(String message) {
    if (mounted) setState(() => _problem = message);
  }

  /// Keep a recent nonce ready, so that pressing the shutter never waits for the network.
  Future<void> _refreshNonce() async {
    final nonce = _nonce;
    final isRecent = nonce != null && DateTime.now().difference(nonce.at) < const Duration(minutes: 2);
    if (_requestingNonce || _shot != null || isRecent) return;
    _requestingNonce = true;
    try {
      final requestedAt = DateTime.now();
      final value = await widget.api.requestNonce(
        deviceIdHash: await widget.trust.deviceIdHash(),
        contractId: widget.contractId,
      );
      _nonce = (value: value, at: requestedAt);
    } on Exception {
      // No nonce: the capture will be an offline one.
    } finally {
      _requestingNonce = false;
    }
    if (mounted) setState(() {});
  }

  String? get _usableNonce {
    final nonce = _nonce;
    return nonce != null && DateTime.now().difference(nonce.at) < nonceLifetime ? nonce.value : null;
  }

  /// Why a photo cannot be taken now, as English text and its values, or null when it can.
  (String, Map<String, Object>)? get _locationProblem {
    final position = _position;
    final isOld = _positionAt == null || DateTime.now().difference(_positionAt!) > _maxPositionAge;
    if (position == null || isOld || position.accuracy <= 0) return ('Finding your location…', const {});
    if (position.accuracy > maxAccuracyM) {
      return (
        'Location is accurate to {accuracy} m. It needs {limit} m or better. Move into the open and wait.',
        {'accuracy': position.accuracy.round(), 'limit': maxAccuracyM.round()},
      );
    }
    return null;
  }

  Future<void> _takePhoto() async {
    setState(() => _busy = true);
    try {
      final photo = File((await _camera!.takePicture()).path);
      final position = _position;
      if (position == null || _locationProblem != null) {
        await photo.delete();
        return;
      }
      _shot = (photo: photo, position: position, takenAt: DateTime.now(), nonce: _usableNonce);
      _nonce = null; // Each nonce works once.
    } on Exception {
      _showProblem('The photo could not be taken. Go back and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _discardShot() {
    final shot = _shot;
    _shot = null;
    _report = null;
    if (shot != null) unawaited(shot.photo.delete().then<void>((_) {}, onError: (Object _) {}));
  }

  Future<void> _save() async {
    final shot = _shot!;
    setState(() => _busy = true);
    try {
      await widget.queue.add(
        shot.photo,
        CaptureDetails(
          contractId: widget.contractId,
          nonce: shot.nonce,
          capturedAt: shot.takenAt,
          latitude: shot.position.latitude,
          longitude: shot.position.longitude,
          accuracyM: shot.position.accuracy,
          isMockLocation: shot.position.isMocked,
          report: _report,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } on Exception {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.t('The photo could not be signed and saved. Check free storage and try again.')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.projectName ?? widget.contractId ?? context.t('No contract ID'))),
    body: SafeArea(child: _shot == null ? _buildCamera() : _buildReview(_shot!)),
  );

  Widget _buildCamera() {
    final camera = _camera;
    if (_problem != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(context.t(_problem!))));
    }
    if (camera == null) return const Center(child: CircularProgressIndicator());
    final problem = _locationProblem;
    final (locationText, values) =
        problem ?? ('Location is accurate to {accuracy} m.', {'accuracy': _position!.accuracy.round()});
    return Column(
      children: [
        Expanded(child: Center(child: CameraPreview(camera))),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.t(locationText, values)),
              if (_position?.isMocked ?? false)
                Text(context.t('This phone is reporting a simulated location. The capture will be labeled.')),
              if (_usableNonce == null)
                Text(context.t('No connection to the server. This will be an offline capture, which is lower trust.')),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: problem != null || _busy ? null : _takePhoto,
                icon: const Icon(Icons.camera),
                label: Text(context.t('Take photo')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReview(_Shot shot) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360), child: Image.file(shot.photo)),
      const SizedBox(height: 16),
      Text(context.t('Retake the photo if it shows faces or license plates.')),
      if (widget.contractId != null) ...[
        const SizedBox(height: 16),
        Text(context.t('What did you see? (optional)'), style: Theme.of(context).textTheme.titleMedium),
        RadioGroup<Report>(
          groupValue: _report,
          onChanged: (value) => setState(() => _report = value),
          child: Column(
            children: [
              for (final report in Report.values)
                RadioListTile(
                  value: report,
                  title: Text(context.t(report.label)),
                  toggleable: true,
                  contentPadding: EdgeInsets.zero,
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 16),
      FilledButton(onPressed: _busy ? null : _save, child: Text(context.t('Sign and send'))),
      TextButton(
        onPressed: _busy ? null : () => setState(_discardShot),
        child: Text(context.t('Retake')),
      ),
    ],
  );
}

class _Problem implements Exception {
  const _Problem(this.message);
  final String message;
}
