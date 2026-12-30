import 'dart:async';
import 'dart:math';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'filter_sheet.dart';
import 'geo.dart';
import 'language.dart';
import 'location.dart';
import 'manifest.dart';
import 'marks.dart';
import 'project_choice.dart';
import 'saved_projects.dart';
import 'theme.dart';

/// A map and list of projects, to photograph one without typing its ID.
class NearbyScreen extends StatefulWidget {
  const NearbyScreen({
    super.key,
    required this.api,
    required this.saved,
    required this.location,
    required this.onTakePhoto,
    this.tiles,
  });

  final Api api;
  final SavedProjects saved;
  final LocationSource location;
  final void Function(CaptureTarget target) onTakePhoto;
  final TileProvider? tiles;

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen> {
  static final _philippines = LatLngBounds(const LatLng(4.6, 116.9), const LatLng(21.1, 126.6));
  static const _peek = .46;

  final _map = MapController();
  final _sheet = DraggableScrollableController();
  final _words = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  late final TileProvider _tiles =
      widget.tiles ??
      NetworkTileProvider(
        silenceExceptions: true, // no connection: the pins and the list still work
        cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(maxCacheSize: 50 * 1000 * 1000),
      );

  ProjectFilters _filters = const ProjectFilters();
  LatLng? _here; // exact, so it stays on this phone
  List<Project> _projects = const [];
  int _total = 0;
  DateTime? _savedAt; // set while the list is the saved one
  MapContent? _content;
  String? _problem; // in English; translated when shown
  bool _loading = false;
  bool _locating = false;
  bool _mapReady = false;
  bool _mapFailed = false;
  bool _opening = false;
  int _listRequest = 0;
  int _mapRequest = 0;
  Timer? _typing;
  Timer? _moving;

  bool get _offline => _savedAt != null || _problem != null || _mapFailed;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _offline ? _reload() : null);
    _loadList();
    _locate(ask: false);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _typing?.cancel();
    _moving?.cancel();
    _words.dispose();
    _sheet.dispose();
    _map.dispose();
    super.dispose();
  }

  void _reload() {
    _loadList();
    _loadMap();
  }

  Future<void> _locate({required bool ask}) async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final here = await widget.location.current(ask: ask);
      if (!mounted || here == null) return;
      setState(() => _here = here);
      _showHere();
      unawaited(_loadList());
    } on LocationProblem catch (e) {
      if (ask) _say(e.message);
    } on Exception {
      if (ask) _say('Your location could not be found. Try again in the open.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Puts the person near the middle of the part of the map that the list leaves free. The view is sent, and
  /// loads map images, so it is centred on the rounded place; only the marker is exact.
  void _showHere() {
    if (!_mapReady || _here == null) return;
    _map.move(roundedPlace(_here!), 13, offset: Offset(0, -_map.camera.nonRotatedSize.height * _peek / 2));
  }

  void _say(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t(message))));
  }

  double _distance(Project p) => _here == null || p.location == null ? double.infinity : distanceM(_here!, p.location!);

  List<Project> _sorted(List<Project> projects) =>
      _here == null ? projects : ([...projects]..sort((a, b) => _distance(a).compareTo(_distance(b))));

  Future<void> _loadList({bool more = false, bool fit = false}) async {
    final request = ++_listRequest;
    final (filters, here) = (_filters, _here);
    setState(() => _loading = true);
    try {
      final page = await widget.api.searchProjects(filters, near: here, offset: more ? _projects.length : 0);
      if (!mounted || request != _listRequest) return;
      // The server sorted by the rounded location, so finish the order here.
      final projects = _sorted(page.projects);
      if (!more && here != null && filters.isEmpty) unawaited(widget.saved.replace(page.projects)); // not in the exact order, which would show where the person was
      setState(() {
        _projects = more ? [..._projects, ...projects] : projects;
        _total = page.total;
        _savedAt = null;
        _problem = null;
        _loading = false;
      });
      if (fit && here == null) _fit([for (final p in projects) ?p.location]);
    } on Exception {
      final saved = more ? null : await widget.saved.load();
      if (!mounted || request != _listRequest) return;
      setState(() {
        _loading = false;
        if (more) return;
        _projects = saved == null ? const [] : _sorted(saved.projects.where(filters.matches).toList());
        _total = _projects.length;
        _savedAt = saved?.savedAt;
        _problem = saved == null ? 'The projects could not be loaded. Check your connection.' : null;
      });
      if (more) _say('The projects could not be loaded. Check your connection.');
    }
  }

  /// Loads the pins once the map has rested for a moment.
  void _loadMap() {
    _moving?.cancel();
    final request = ++_mapRequest;
    _moving = Timer(const Duration(milliseconds: 250), () async {
      if (!_mapReady) return;
      final camera = _map.camera;
      if (camera.nonRotatedSize.isEmpty) return; // not laid out yet; the first fit loads it
      final view = camera.visibleBounds;
      final area = MapArea.outward(west: view.west, south: view.south, east: view.east, north: view.north);
      if (area.isEmpty) return;
      MapContent? content;
      try {
        content = await widget.api.projectMap(_filters, area, camera.zoom.floor().clamp(0, 19));
      } on Exception {
        content = null; // the saved projects are drawn instead, if there are any
      }
      if (mounted && request == _mapRequest) {
        setState(() {
          _content = content;
          _mapFailed = content == null;
        });
      }
    });
  }

  void _fit(List<LatLng> points) {
    if (!_mapReady || points.isEmpty) return;
    final height = _map.camera.nonRotatedSize.height;
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: points,
        maxZoom: 14,
        padding: EdgeInsets.fromLTRB(48, min(96, height * .15), 48, height * _peek + 24),
      ),
    );
  }

  void _filter(ProjectFilters filters) {
    _typing?.cancel();
    setState(() => _filters = filters);
    _loadList(fit: !filters.isEmpty);
    _loadMap();
  }

  Future<void> _openFilters() async {
    final filters = await showModalBottomSheet<ProjectFilters>(
      context: context,
      isScrollControlled: true,
      builder: (_) => FilterSheet(api: widget.api, filters: _filters),
    );
    if (filters != null && mounted) _filter(filters);
  }

  Future<void> _enterId() async {
    final target = await showDialog<CaptureTarget>(
      context: context,
      builder: (context) => ContractIdDialog(
        find: widget.api.findProjects,
        pattern: contractIdPattern,
        savedProjects: () async => (await widget.saved.load())?.projects ?? const [],
        action: context.t('Open camera'),
      ),
    );
    if (target != null) widget.onTakePhoto(target);
  }

  void _zoomTo(MapCluster cluster) {
    final before = _map.camera.zoom;
    final fitted = CameraFit.bounds(
      bounds: LatLngBounds(cluster.southWest, cluster.northEast),
      padding: const EdgeInsets.all(64),
      maxZoom: 17,
    ).fit(_map.camera);
    _map.move(fitted.center, min(19, max(fitted.zoom, before + 1)));
  }

  Future<void> _openPin(MapPin pin) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final project = await _findPinned(pin);
      // The person may have opened the camera meanwhile.
      if (project == null || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      unawaited(_openProject(project));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<Project?> _findPinned(MapPin pin) async {
    var chosen = pin.projects.first;
    if (pin.projects.length > 1) {
      final choice = await chooseProject(context, context.t('Several projects are at this point'), pin.projects);
      if (choice == null) return null;
      chosen = choice;
    }
    // The map only knows the name, so look for the rest.
    var project = _projects.where((p) => p.code == chosen.code).firstOrNull;
    if (project == null) {
      try {
        project = (await widget.api.findProjects(chosen.code)).where((p) => p.code == chosen.code).firstOrNull;
      } on Exception {
        project = null;
      }
    }
    return project ?? Project(code: chosen.code, name: chosen.name, location: pin.point);
  }

  Future<void> _openProject(Project project) async {
    if (!mounted) return;
    final take = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProjectCard(project: project, distance: _distance(project)),
    );
    if (take ?? false) widget.onTakePhoto(project.target);
  }

  void _toggleSheet() {
    if (!_sheet.isAttached) return;
    unawaited(
      _sheet.animateTo(
        _sheet.size > .5 ? _peek : .9,
        duration: MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 1) : const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Stack(
      children: [
        _buildMap(),
        Positioned(
          left: 8,
          bottom: constraints.maxHeight * _peek + 6,
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: .85),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 11)),
            ),
          ),
        ),
        Positioned(
          right: 12,
          bottom: constraints.maxHeight * _peek + 12,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: context.t('Use my location'),
            onPressed: _locating ? null : () => _locate(ask: true),
            child: _locating
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(_here == null ? Icons.location_searching : Icons.my_location),
          ),
        ),
        _buildSearch(),
        if (_opening) const Positioned(left: 0, right: 0, top: 0, child: LinearProgressIndicator()),
        DraggableScrollableSheet(
          controller: _sheet,
          initialChildSize: _peek,
          minChildSize: .14,
          maxChildSize: .9,
          snap: true,
          snapSizes: const [_peek],
          builder: (context, scroll) => Material(
            elevation: 8,
            color: Theme.of(context).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: _buildList(scroll),
          ),
        ),
      ],
    ),
  );

  Widget _buildSearch() => Positioned(
    left: 12,
    right: 12,
    top: 12,
    child: Material(
      elevation: 3,
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _words,
              maxLength: 100,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) {
                _typing?.cancel();
                _typing = Timer(const Duration(milliseconds: 400), () => _filter(_filters.withWords(_words.text.trim())));
              },
              decoration: InputDecoration(
                hintText: context.t('Search projects'),
                counterText: '',
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                prefixIcon: const Icon(Icons.search),
              ),
            ),
          ),
          IconButton(
            tooltip: context.t('Filters'),
            onPressed: _openFilters,
            icon: Badge(
              isLabelVisible: _filters.count > 0,
              label: Text('${_filters.count}'),
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildMap() => FlutterMap(
    mapController: _map,
    options: MapOptions(
      initialCameraFit: CameraFit.bounds(bounds: _philippines, padding: const EdgeInsets.all(16)),
      minZoom: 4,
      maxZoom: 19,
      backgroundColor: context.colors.ground,
      interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
      onMapReady: () {
        _mapReady = true;
        _showHere();
        _loadMap();
      },
      onPositionChanged: (_, _) => _loadMap(),
    ),
    children: [
      TileLayer(
        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        userAgentPackageName: 'io.github.geotagauthenticator.geotag_capture',
        tileProvider: _tiles,
        tileBuilder: context.isDark ? darkModeTileBuilder : null,
      ),
      MarkerLayer(
        markers: [
          if (_here != null)
            Marker(
              point: _here!,
              width: 20,
              height: 20,
              child: Semantics(
                container: true, // or the whole map takes this label
                label: context.t('You are here'),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).colorScheme.surface, width: 4),
                    boxShadow: const [BoxShadow(blurRadius: 3)],
                  ),
                ),
              ),
            ),
          if (_content case final content?) ...[
            for (final cluster in content.clusters) _clusterMarker(cluster),
            for (final pin in content.pins) _pinMarker(pin),
          ] else if (_savedAt != null || _mapFailed)
            for (final p in _projects)
              if (p.location != null) _pinMarker((point: p.location!, projects: [p.pinned])),
        ],
      ),
    ],
  );

  Marker _clusterMarker(MapCluster cluster) => Marker(
    point: cluster.point,
    width: 48,
    height: 48,
    child: Semantics(
      button: true,
      label: context.t('{n} projects. Zoom in.', {'n': cluster.count}),
      excludeSemantics: true,
      onTap: () => _zoomTo(cluster),
      child: GestureDetector(
        onTap: () => _zoomTo(cluster),
        child: Container(
          margin: EdgeInsets.all(cluster.count < 100 ? 6 : 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            shape: BoxShape.circle,
            border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
          ),
          child: Text(
            MaterialLocalizations.of(context).formatDecimal(cluster.count),
            textScaler: TextScaler.noScaling,
            style: TextStyle(color: Theme.of(context).colorScheme.onPrimary, fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ),
      ),
    ),
  );

  Marker _pinMarker(MapPin pin) {
    final photos = pin.projects.any((p) => p.hasPhotos);
    final many = pin.projects.length > 1;
    final name = many
        ? context.t('{n} projects at this point', {'n': pin.projects.length})
        : pin.projects.single.name;
    return Marker(
      point: pin.point,
      width: 48,
      height: 48,
      child: Semantics(
        button: true,
        label: '$name. ${context.t(photos ? 'Has signed photos' : 'No signed photos yet')}',
        excludeSemantics: true,
        onTap: () => _openPin(pin),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque, // the whole 48 pixels, not only the drawing
          onTap: () => _openPin(pin),
          child: Center(child: ProjectMark(hasPhotos: photos, count: many ? pin.projects.length : null)),
        ),
      ),
    );
  }

  Widget _buildList(ScrollController scroll) {
    final hasMore = _savedAt == null && _projects.length < _total;
    return ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      itemCount: _projects.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return _buildListTop();
        if (index <= _projects.length) return _buildTile(_projects[index - 1]);
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasMore)
                OutlinedButton(
                  onPressed: _loading ? null : () => _loadList(more: true),
                  child: Text(context.t('Show more')),
                ),
              const SizedBox(height: 12),
              Text(
                context.t(
                  'These records are copied from public sources and may be wrong or out of date. '
                  'A listing does not show that the work was done.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildListTop() {
    final text = Theme.of(context).textTheme;
    final numbers = MaterialLocalizations.of(context);
    final title = _problem != null
        ? context.t(_problem!)
        : _loading && _projects.isEmpty
        ? context.t('Loading projects…')
        : _total == 0
        ? context.t('No project matches.')
        : _total == 1
        ? context.t('{n} project', {'n': 1})
        : context.t('{n} projects', {'n': numbers.formatDecimal(_total)});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.outline, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text([title, if (_here != null && _total > 0) context.t('nearest first')].join(' · '), style: text.titleMedium),
              ),
            ),
            // The sheet can also be moved without dragging.
            IconButton(tooltip: context.t('Show or hide the list'), onPressed: _toggleSheet, icon: const Icon(Icons.unfold_more)),
          ],
        ),
        if (_savedAt case final savedAt?)
          Text(
            context.t('No connection. These are the projects saved on {date}.', {
              'date': numbers.formatMediumDate(savedAt.toLocal()),
            }),
          ),
        if (_mapFailed && _savedAt == null && _problem == null)
          Text(context.t('The map could not be loaded. Check your connection.')),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (_offline)
              OutlinedButton.icon(
                onPressed: _loading ? null : _reload,
                icon: const Icon(Icons.refresh),
                label: Text(context.t('Try again')),
              ),
            if (!_filters.isEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  _words.clear();
                  _filter(const ProjectFilters());
                },
                icon: const Icon(Icons.close),
                label: Text(context.t('Clear search and filters')),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(padding: const EdgeInsets.only(right: 12)),
              onPressed: _enterId,
              icon: const Icon(Icons.dialpad),
              label: Text(context.t('Enter a contract ID')),
            ),
          ],
        ),
        if (_here == null)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: context.colors.ground, borderRadius: BorderRadius.circular(8)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.t('Your location is sent rounded to about 1 km, only to find projects near you.'),
                  style: text.bodySmall,
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  ),
                  onPressed: _locating ? null : () => _locate(ask: true),
                  icon: const Icon(Icons.my_location),
                  label: Text(context.t('Use my location')),
                ),
              ],
            ),
          ),
        Text(context.t('An independent tool, not an official government portal.'), style: text.bodySmall),
        const SizedBox(height: 8),
        const Divider(),
      ],
    );
  }

  Widget _buildTile(Project p) {
    final distance = _distance(p);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
        minLeadingWidth: 22,
        leading: ProjectMark(hasPhotos: p.hasPhotos, hasLocation: p.location != null, size: 18),
        title: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            if (p.location == null) context.t(p.noLocationText),
            if (p.place.isNotEmpty) p.place,
            if (p.hasPhotos) context.t('Has signed photos'),
          ].join('\n'),
        ),
        trailing: distance.isFinite
            ? Text(
                distanceText(distance),
                semanticsLabel: context.t('{distance} away', {'distance': distanceText(distance)}),
                style: signStyle.copyWith(fontSize: 15, color: Theme.of(context).colorScheme.onSurface),
              )
            : null,
        onTap: () => _openProject(p),
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.distance});

  final Project project;
  final double distance;

  @override
  Widget build(BuildContext context) {
    final p = project;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(p.name, style: text.titleLarge),
            const SizedBox(height: 12),
            for (final (icon, line) in [
              if (distance.isFinite)
                (Icons.near_me_outlined, context.t('{distance} away', {'distance': distanceText(distance)})),
              (Icons.place_outlined, p.place),
              (Icons.account_balance_outlined, p.agency),
              if (p.contractId != null)
                (Icons.description_outlined, context.t('Contract ID {id}', {'id': p.contractId!})),
              (Icons.tag, context.t('Project code {id}', {'id': p.code})),
              if (p.photoCount case final count?)
                (
                  Icons.photo_library_outlined,
                  count == 1 ? context.t('{n} signed photo', {'n': 1}) : context.t('{n} signed photos', {'n': count}),
                ),
            ])
              if (line.isNotEmpty) IconLine(icon, line),
            const SizedBox(height: 12),
            if (p.location == null)
              CautionBox(
                [
                  context.t(p.noLocationText),
                  context.t('You can send a photo, but it will not count toward a public status.'),
                ].join('. '),
              )
            else
              Text(
                context.t('The recorded location is copied from the source and may be wrong.'),
                style: text.bodySmall,
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.photo_camera),
              label: Text(context.t('Take photo')),
            ),
          ],
        ),
      ),
    );
  }
}
