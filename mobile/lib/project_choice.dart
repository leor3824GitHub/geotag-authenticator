import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'language.dart';

/// Asks which project is meant. Null when closed without a choice.
Future<PinnedProject?> chooseProject(BuildContext context, String title, List<PinnedProject> projects) =>
    showDialog<PinnedProject>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final project in projects)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(project),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(project.name),
                subtitle: Text(project.code),
              ),
            ),
        ],
      ),
    );

extension Pinned on Project {
  PinnedProject get pinned => (code: code, name: name, hasPhotos: hasPhotos);
  CaptureTarget get target => (id: code, name: name, noLocation: location == null);

  /// In English; translated when shown.
  String get noLocationText => locationNote == 'doubtful' ? 'Location doubtful' : 'No usable location';
}

/// What to photograph: a project code, or a contract ID that could not be checked and so has no name.
/// Photos of a project without a usable location never count toward a public status, so say so.
typedef CaptureTarget = ({String id, String? name, bool noLocation});

/// Takes the contract ID from a billboard. Closes with the project, or with the ID as typed when offline.
class ContractIdDialog extends StatefulWidget {
  const ContractIdDialog({super.key, required this.find, required this.pattern, required this.savedProjects, required this.action});

  final Future<List<Project>> Function(String id) find;
  final RegExp pattern;
  final Future<List<Project>> Function() savedProjects;

  /// The label of the button that accepts the ID.
  final String action;

  @override
  State<ContractIdDialog> createState() => _ContractIdDialogState();
}

class _ContractIdDialogState extends State<ContractIdDialog> {
  final _id = TextEditingController();
  String? _error; // in English; translated when shown
  bool _checking = false;

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final id = _id.text.trim();
    if (!widget.pattern.hasMatch(id)) {
      setState(() => _error = 'Use only letters, numbers, dots, hyphens and underscores.');
      return;
    }
    setState(() {
      _error = null;
      _checking = true;
    });
    bool same(String? other) => other?.toLowerCase() == id.toLowerCase();
    final saved = await widget.savedProjects();
    // A project code stands for one project. A contract ID may have others that are not saved, so ask the server.
    var matches = [for (final p in saved) if (same(p.code)) p];
    var checked = matches.isNotEmpty;
    if (!checked) {
      try {
        matches = await widget.find(id);
        checked = true;
      } on RejectedException {
        checked = true;
      } on UnavailableException {
        matches = [for (final p in saved) if (same(p.contractId)) p];
      }
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (checked && matches.isEmpty) _error = 'No project has this contract ID.';
    });
    if (_error != null) return;
    if (matches.isEmpty) return _close((id: id, name: null, noLocation: false));
    if (checked && matches.length == 1) return _close(matches.single.target);
    final PinnedProject other = (code: id, name: context.t('Another project on this contract'), hasPhotos: false);
    final chosen = await chooseProject(
      context,
      context.t('This contract covers several projects. Choose the one you are at.'),
      [for (final p in matches) p.pinned, if (!checked) other],
    );
    if (!mounted || chosen == null) return;
    if (chosen == other) return _close((id: id, name: null, noLocation: false));
    _close(matches.firstWhere((p) => p.code == chosen.code).target);
  }

  void _close(CaptureTarget target) => Navigator.of(context).pop(target);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('Enter a contract ID')),
    content: TextField(
      controller: _id,
      autofocus: true,
      autocorrect: false,
      onSubmitted: (_) => _checking ? null : _submit(),
      decoration: InputDecoration(
        labelText: context.t('Contract ID'),
        helperText: context.t('Printed on the project billboard'),
        errorText: _error == null ? null : context.t(_error!),
        errorMaxLines: 2,
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('Cancel'))),
      FilledButton(onPressed: _checking ? null : _submit, child: Text(widget.action)),
    ],
  );
}
