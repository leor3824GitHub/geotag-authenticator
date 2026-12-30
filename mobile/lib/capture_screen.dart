import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'config.dart';
import 'device_trust.dart';
import 'language.dart';
import 'location.dart';
import 'manifest.dart';
import 'marks.dart';
import 'project_choice.dart';
import 'project_match.dart';
import 'project_picker.dart';
import 'saved_projects.dart';
import 'theme.dart';

/// A photo that has been taken but not signed yet.
typedef _Shot = ({File photo, Position position, DateTime takenAt, Nonce? nonce});

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.api,
    required this.queue,
    required this.trust,
    required this.saved,
    required this.target,
  });

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;
  final SavedProjects saved;

  /// Null when the camera was opened without a project. The person may then choose one here.
  final CaptureTarget? target;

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
  Nonce? _nonce;
  bool _requestingNonce = false;
  String? _problem; // in English; translated when shown
  _Shot? _shot;
  late CaptureTarget? _target = widget.target;
  List<Project> _saved = const [];
  Report? _report;
  bool _starting = false;
  bool _busy = false;
  bool _visible = true;
  int _session = 0; // changes whenever the camera and GPS must stop

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _visible = true;
        _start();
      },
      onHide: () {
        _visible = false;
        setState(_stop);
      },
    );
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) {
      _refreshNonce();
      if (_target == null) _loadSaved(); // Nearby may still have been loading them
      if (mounted) setState(() {}); // so that an old position disables the shutter
    });
    _refreshNonce();
    _start();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final saved = await widget.saved.load();
    if (mounted && saved != null) setState(() => _saved = saved.projects);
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
    final session = _session;
    CameraController? camera;
    try {
      final cameras = await availableCameras();
      final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull;
      if (back == null) throw const _Problem('This phone has no rear camera.');
      camera = CameraController(back, ResolutionPreset.veryHigh, enableAudio: false);
      await camera.initialize();
      if (session == _session) await _startLocation(session);
      if (session != _session) {
        await camera.dispose();
        return;
      }
      setState(() {
        _camera = camera;
        _problem = null;
      });
    } on Exception catch (e) {
      await camera?.dispose();
      if (session != _session) return;
      _showProblem(switch (e) {
        _Problem(:final message) => message,
        CameraException(:final code) when code.contains('Access') || code.contains('Permission') =>
          'Allow camera access for this app in your phone settings.',
        _ => 'The camera or location could not start. Go back and try again.',
      });
    } finally {
      _starting = false;
      // Hidden and shown again while starting.
      if (mounted && _visible && session != _session) unawaited(_start());
    }
  }

  Future<void> _startLocation(int session) async {
    if (!await Geolocator.isLocationServiceEnabled()) throw const _Problem('Turn on location, then come back here.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw const _Problem('Allow precise location access for this app in your phone settings.');
    }
    await _positions?.cancel();
    if (session != _session) return; // closed or hidden meanwhile, so do not start the GPS
    _positions = Geolocator.getPositionStream(locationSettings: phoneLocationSettings()).listen((position) {
      if (!mounted) return;
      setState(() {
        _position = position;
        _positionAt = DateTime.now();
      });
    }, onError: (Object _) => _showProblem('Location stopped working. Check that it is turned on.'));
  }

  void _stop() {
    _session++;
    unawaited(_positions?.cancel());
    _positions = null;
    _position = null;
    final camera = _camera;
    _camera = null;
    unawaited(camera?.dispose());
  }

  void _restart() {
    setState(() {
      _stop();
      _problem = null;
    });
    unawaited(_start());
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
    final projectId = _target?.id;
    try {
      final requestedAt = DateTime.now();
      final value = await widget.api.requestNonce(
        deviceIdHash: await widget.trust.deviceIdHash(),
        contractId: projectId,
      );
      _nonce = (value: value, at: requestedAt, projectId: projectId);
    } on Exception {
      // No nonce: the capture will be an offline one.
    } finally {
      _requestingNonce = false;
    }
    if (!mounted) return;
    setState(() {});
    if (_dropUnusableNonce()) await _refreshNonce(); // the project changed while waiting
  }

  /// True when there was a nonce, but for another project.
  bool _dropUnusableNonce() {
    if (_nonce?.worksFor(_target?.id) ?? true) return false;
    _nonce = null;
    return true;
  }

  Nonce? get _usableNonce {
    final nonce = _nonce;
    final isUsable =
        nonce != null && nonce.worksFor(_target?.id) && DateTime.now().difference(nonce.at) < nonceLifetime;
    return isUsable ? nonce : null;
  }

  /// Only ever called after a tap: a wrong project would put evidence in the wrong place.
  void _choose(CaptureTarget? target) {
    if (target?.id == _target?.id) return;
    setState(() {
      _target = target;
      _report = null; // it described another project
      _dropUnusableNonce();
    });
    _refreshNonce();
  }

  Future<void> _pickProject() async {
    final position = _shot?.position ?? _position;
    final picked = await showModalBottomSheet<Picked>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ProjectPicker(
        api: widget.api,
        saved: _saved,
        here: position == null ? null : LatLng(position.latitude, position.longitude),
        hasProject: _target != null,
      ),
    );
    if (picked != null && mounted) _choose(picked.target);
  }

  /// The saved projects at this place, or where the photo was taken.
  List<Project> get _suggestions {
    final position = _shot?.position ?? (_locationProblem == null ? _position : null);
    if (_target != null || position == null || position.isMocked) return const [];
    return projectsAt(LatLng(position.latitude, position.longitude), position.accuracy, _saved);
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

  /// A new nonce cannot rescue a photo that was already taken, so after a change of project the photo may
  /// only be sent as an offline capture.
  bool _keepsNonce(_Shot shot) => shot.nonce?.worksFor(_target?.id) ?? true;

  void _retake() {
    setState(_discardShot);
    _refreshNonce();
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
          contractId: _target?.id,
          nonce: _keepsNonce(shot) ? shot.nonce?.value : null,
          capturedAt: shot.takenAt,
          latitude: shot.position.latitude,
          longitude: shot.position.longitude,
          accuracyM: shot.position.accuracy,
          isMockLocation: shot.position.isMocked,
          report: _report,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              e is FormatException
                  ? 'The photo file is damaged. Retake the photo.'
                  : 'The photo could not be signed and saved. Check free storage and try again.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final shot = _shot;
    final screen = Builder(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(context.t('Camera'))),
        body: SafeArea(child: shot == null ? _buildCamera(context) : _buildReview(context, shot)),
      ),
    );
    // The viewfinder is always dark, so that the picture is easy to see. The review follows the app.
    return shot == null ? Theme(data: _cameraTheme, child: screen) : screen;
  }

  static final _cameraTheme = appTheme(Brightness.dark);

  /// [maxLines] keeps a long name from pushing the buttons away. The review shows all of it.
  Widget _buildProject(BuildContext context, {int? maxLines}) {
    final style = Theme.of(context).textTheme.titleMedium;
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    if (_target case final target?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  target.name ?? context.t('Contract ID {id}', {'id': target.id}),
                  style: style,
                  maxLines: maxLines,
                  overflow: overflow,
                ),
              ),
              TextButton(onPressed: _busy ? null : _pickProject, child: Text(context.t('Change'))),
            ],
          ),
          if (target.noLocation)
            CautionBox(
              [
                context.t('No usable location'),
                context.t('You can send a photo, but it will not count toward a public status.'),
              ].join('. '),
            ),
        ],
      );
    }
    final suggestions = _suggestions;
    if (suggestions.length == 1) {
      final project = suggestions.single;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t('Are you at {project}?', {'project': project.name}),
            style: style,
            maxLines: maxLines,
            overflow: overflow,
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : () => _choose(project.target),
                child: Text(context.t('Yes')),
              ),
              TextButton(onPressed: _busy ? null : _pickProject, child: Text(context.t('Choose another'))),
            ],
          ),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          suggestions.isEmpty ? context.t('No project chosen') : context.t('Several projects are here.'),
          style: style,
        ),
        TextButton(onPressed: _busy ? null : _pickProject, child: Text(context.t('Choose project'))),
      ],
    );
  }

  Widget _buildCamera(BuildContext context) {
    final camera = _camera;
    if (_problem != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(Icons.no_photography_outlined, size: 48, color: context.colors.caution),
              const SizedBox(height: 16),
              Text(context.t(_problem!), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _restart, child: Text(context.t('Try again'))),
            ],
          ),
        ),
      );
    }
    if (camera == null) return const Center(child: CircularProgressIndicator());
    final problem = _locationProblem;
    final (locationText, values) =
        problem ?? ('Location is accurate to {accuracy} m.', {'accuracy': _position!.accuracy.round()});
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: Colors.black,
              child: Center(child: CameraPreview(camera)),
            ),
          ),
          // With large text this part scrolls, so that the shutter below always stays on the screen.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .55),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildProject(context, maxLines: 3),
                  const SizedBox(height: 8),
                  // Whether the photo can be taken, and what would make it lower trust.
                  IconLine(
                    problem == null ? Icons.gps_fixed : Icons.gps_not_fixed,
                    context.t(locationText, values),
                    isCaution: problem != null,
                  ),
                  if (_position?.isMocked ?? false)
                    IconLine(
                      Icons.wrong_location_outlined,
                      context.t('This phone is reporting a simulated location. The capture will be labeled.'),
                      isCaution: true,
                    ),
                  if (_usableNonce == null)
                    IconLine(
                      Icons.cloud_off,
                      context.t('No connection to the server. This will be an offline capture, which is lower trust.'),
                      isCaution: true,
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(60),
                textStyle: signStyle.copyWith(fontSize: 20),
              ),
              onPressed: problem != null || _busy ? null : _takePhoto,
              icon: const Icon(Icons.camera),
              label: Text(context.t('Take photo')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReview(BuildContext context, _Shot shot) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(shot.photo)),
            ),
            const SizedBox(height: 12),
            IconLine(Icons.privacy_tip_outlined, context.t('Retake the photo if it shows faces or license plates.')),
            const SizedBox(height: 12),
            _buildProject(context),
            if (!_keepsNonce(shot))
              CautionBox(
                context.t(
                  'The project changed after the photo was taken. Retake the photo, or send this one as an offline '
                  'capture, which is lower trust.',
                ),
              ),
            if (_target != null) ...[
              const SizedBox(height: 20),
              Text(context.t('What did you see? (optional)'), style: Theme.of(context).textTheme.titleMedium),
              RadioGroup<Report>(
                groupValue: _report,
                onChanged: (value) => setState(() => _report = value),
                child: Column(
                  children: [
                    for (final report in Report.values)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: RadioListTile(
                          value: report,
                          title: Text(context.t(report.label)),
                          toggleable: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          tileColor: report == _report ? context.colors.ground : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: report == _report
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      // Always in reach, however long the page above is.
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton(onPressed: _busy ? null : _retake, child: Text(context.t('Retake'))),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: FilledButton(onPressed: _busy ? null : _save, child: Text(context.t('Sign and send'))),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _Problem implements Exception {
  const _Problem(this.message);
  final String message;
}
