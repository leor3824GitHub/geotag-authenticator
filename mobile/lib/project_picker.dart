import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'geo.dart';
import 'language.dart';
import 'manifest.dart';
import 'marks.dart';
import 'project_choice.dart';

/// What was picked. The target is null for "no project".
typedef Picked = ({CaptureTarget? target});

/// Search for the project in the photo. Starts with the saved projects, nearest first.
class ProjectPicker extends StatefulWidget {
  const ProjectPicker({super.key, required this.api, required this.saved, required this.here, required this.hasProject});

  final Api api;
  final List<Project> saved;
  final LatLng? here; // stays on this phone
  final bool hasProject;

  @override
  State<ProjectPicker> createState() => _ProjectPickerState();
}

class _ProjectPickerState extends State<ProjectPicker> {
  late List<Project> _projects = _savedMatches('');
  Timer? _typing;
  int _request = 0;
  bool _offline = false;
  bool _searching = false;
  bool _searched = false; // the server has answered for these words
  int _notShown = 0;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  double _distance(Project p) =>
      widget.here == null || p.location == null ? double.infinity : distanceM(widget.here!, p.location!);

  List<Project> _savedMatches(String words) =>
      widget.saved.where(ProjectFilters(words: words).matches).toList()
        ..sort((a, b) => _distance(a).compareTo(_distance(b)));

  void _search(String text) {
    final words = text.trim();
    final request = ++_request;
    _typing?.cancel();
    setState(() {
      _projects = _savedMatches(words);
      _offline = false;
      _searching = words.isNotEmpty;
      _searched = false;
      _notShown = 0;
    });
    if (words.isEmpty) return;
    _typing = Timer(const Duration(milliseconds: 400), () async {
      ProjectPage? found;
      try {
        found = await widget.api.searchProjects(ProjectFilters(words: words), limit: 50);
      } on Exception {
        found = null; // keep the saved matches
      }
      if (!mounted || request != _request) return;
      setState(() {
        _searching = false;
        _offline = found == null;
        if (found == null) return;
        _searched = true;
        _notShown = found.total - found.projects.length;
        // The server lists by name, so keep the saved ones: they are the nearest.
        final codes = {for (final p in _projects) p.code};
        _projects = [..._projects, ...found.projects.where((p) => codes.add(p.code))]
          ..sort((a, b) => _distance(a).compareTo(_distance(b)));
      });
    });
  }

  void _pick(CaptureTarget? target) => Navigator.of(context).pop<Picked>((target: target));

  Future<void> _enterId() async {
    final target = await showDialog<CaptureTarget>(
      context: context,
      builder: (context) => ContractIdDialog(
        find: widget.api.findProjects,
        pattern: contractIdPattern,
        savedProjects: () async => widget.saved,
        action: context.t('Choose'),
      ),
    );
    if (target != null && mounted) _pick(target);
  }

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: .9,
    child: Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            maxLength: 100,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            onChanged: _search,
            decoration: InputDecoration(
              hintText: context.t('Search projects'),
              counterText: '',
              prefixIcon: const Icon(Icons.search),
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(onPressed: _enterId, child: Text(context.t('Enter a contract ID'))),
              if (widget.hasProject)
                TextButton(onPressed: () => _pick(null), child: Text(context.t('Continue without a project'))),
            ],
          ),
          if (_offline) Text(context.t('The projects could not be loaded. Check your connection.')),
          Expanded(
            child: ListView(
              children: [
                if (_projects.isEmpty && (_searching || _searched))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(context.t(_searching ? 'Loading projects…' : 'No project matches.')),
                  ),
                for (final p in _projects)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minLeadingWidth: 22,
                    leading: ProjectMark(hasPhotos: p.hasPhotos, hasLocation: p.location != null, size: 18),
                    title: Text(p.name),
                    subtitle: Text(
                      [
                        if (p.location == null) context.t(p.noLocationText),
                        if (_distance(p).isFinite)
                          context.t('{distance} away', {'distance': distanceText(_distance(p))}),
                        if (p.place.isNotEmpty) p.place,
                        p.code,
                      ].join(' · '),
                    ),
                    onTap: () => _pick(p.target),
                  ),
                if (_notShown > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(context.t('More projects match. Type more words to find yours.')),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
