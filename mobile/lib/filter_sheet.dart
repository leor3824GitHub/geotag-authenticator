import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'language.dart';

/// Chooses filters. Closes with the new ones, or with null when dismissed.
class FilterSheet extends StatefulWidget {
  const FilterSheet({super.key, required this.api, required this.filters});

  final Api api;
  final ProjectFilters filters;

  @override
  State<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<FilterSheet> {
  late ProjectFilters _filters = widget.filters;
  FilterChoices? _choices;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    try {
      final choices = await widget.api.filterChoices(_filters);
      if (!mounted || request != _request) return;
      setState(() {
        _choices = choices;
        _failed = false;
      });
    } on Exception {
      if (mounted && request == _request) setState(() => _failed = true);
    }
  }

  void _change({String? region, String? province, String? infraType, bool? hasPhotos}) {
    setState(() {
      _filters = ProjectFilters(
        words: _filters.words,
        region: region,
        province: province,
        infraType: infraType,
        hasPhotos: hasPhotos,
      );
    });
    _load();
  }

  Widget _menu(String label, String? value, List<Choice>? choices, void Function(String?) onChanged) {
    String name(String value) => value == ProjectFilters.notStated ? context.t('Not stated') : value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DropdownButtonFormField<String>(
        key: ValueKey((label, value, choices)), // the field otherwise keeps its first value
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem(child: Text(context.t('All'))),
          for (final choice in choices ?? const <Choice>[])
            DropdownMenuItem(
              value: choice.value,
              child: Text('${name(choice.value)} (${choice.count})', overflow: TextOverflow.ellipsis),
            ),
          if (value != null && !(choices ?? const []).any((c) => c.value == value))
            DropdownMenuItem(value: value, child: Text(name(value), overflow: TextOverflow.ellipsis)),
        ],
        onChanged: onChanged,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = _filters;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.t('Filters'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            if (_failed) ...[
              Text(context.t('The filters need a connection to the server.')),
              const SizedBox(height: 16),
            ],
            _menu(
              context.t('Region'),
              f.region,
              _choices?.regions,
              // A province belongs to one region, so it goes when the region changes.
              (v) => _change(region: v, infraType: f.infraType, hasPhotos: f.hasPhotos),
            ),
            _menu(
              context.t('Province'),
              f.province,
              _choices?.provinces,
              (v) => _change(region: f.region, province: v, infraType: f.infraType, hasPhotos: f.hasPhotos),
            ),
            _menu(
              context.t('Project type'),
              f.infraType,
              _choices?.infraTypes,
              (v) => _change(region: f.region, province: f.province, infraType: v, hasPhotos: f.hasPhotos),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.t('Only projects without signed photos')),
              value: f.hasPhotos == false,
              onChanged: (on) => _change(
                region: f.region,
                province: f.province,
                infraType: f.infraType,
                hasPhotos: on ? false : null,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.of(context).pop(f), child: Text(context.t('Show projects'))),
            TextButton(
              onPressed: () => Navigator.of(context).pop(ProjectFilters(words: f.words)),
              child: Text(context.t('Clear filters')),
            ),
          ],
        ),
      ),
    );
  }
}
