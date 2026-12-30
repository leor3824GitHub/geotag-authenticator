import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'capture_screen.dart';
import 'device_trust.dart';
import 'language.dart';
import 'manifest.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api, required this.queue, required this.trust});

  final Api api;
  final CaptureQueue queue;
  final DeviceTrust trust;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _contract = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  late final Timer _retry;
  String? _contractError;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _send);
    _retry = Timer.periodic(const Duration(seconds: 30), (_) => _send());
    _send();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _retry.cancel();
    _contract.dispose();
    super.dispose();
  }

  void _send() {
    if (widget.queue.hasWaiting) unawaited(widget.queue.sendWaiting());
  }

  Future<void> _takePhoto() async {
    final contractId = _contract.text.trim();
    if (contractId.isNotEmpty && !contractIdPattern.hasMatch(contractId)) {
      setState(() => _contractError = 'Use only letters, numbers, dots, hyphens and underscores.');
      return;
    }
    setState(() {
      _contractError = null;
      _opening = true;
    });
    List<Project>? matches; // null when offline: the server checks the ID when the capture is sent
    try {
      if (contractId.isNotEmpty) matches = await widget.api.findProjects(contractId);
    } on RejectedException {
      matches = const [];
    } on UnavailableException {
      matches = null;
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      if (matches?.isEmpty ?? false) _contractError = 'No project has this contract ID. Check it, or leave it blank.';
    });
    if (_contractError != null) return;
    final project = matches == null || matches.length == 1 ? matches?.single : await _chooseProject(matches);
    if (!mounted || (matches != null && project == null)) return;
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CaptureScreen(
          api: widget.api,
          queue: widget.queue,
          trust: widget.trust,
          contractId: project?.code ?? (contractId.isEmpty ? null : contractId),
          projectName: project?.name,
        ),
      ),
    );
    _send();
  }

  Future<Project?> _chooseProject(List<Project> projects) => showDialog<Project>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(context.t('This contract covers several projects. Choose the one you are at.')),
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

  Future<void> _changeLanguage() async {
    try {
      await openLanguageSettings();
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.t('The language settings could not be opened. Open them from your phone settings.')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('GeoTag Capture'),
        actions: [
          Tooltip(
            message: context.t('Change language'),
            child: TextButton.icon(
              onPressed: _changeLanguage,
              icon: const Icon(Icons.language),

               label: Text(context.isFilipino ? 'Filipino' : 'English'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.queue,
          builder: (context, _) {
            final captures = widget.queue.captures;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(context.t('Photograph a public works project'), style: text.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  context.t(
                    'Your phone signs the photo with its time and location, so that others can check it later. '
                    'Anyone with the code can see where and when it was taken.',
                  ),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _contract,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: context.t('Contract ID (optional)'),
                    helperText: context.t('Printed on the project billboard'),
                    errorText: _contractError == null ? null : context.t(_contractError!),
                    errorMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _opening ? null : _takePhoto,
                  icon: const Icon(Icons.photo_camera),
                  label: Text(context.t('Open camera')),
                ),
                const SizedBox(height: 32),
                Row(
                  children: [
                    Expanded(child: Text(context.t('Your captures'), style: text.titleLarge)),
                    if (widget.queue.hasWaiting)
                      TextButton(
                        onPressed: widget.queue.isSending ? null : _send,
                        child: Text(context.t(widget.queue.isSending ? 'Sending…' : 'Send now')),
                      ),
                  ],
                ),
                if (captures.isEmpty) 
                  Text(context.t('Photos you take appear here with their verification codes.')),
                for (final capture in captures) _CaptureTile(capture: capture, queue: widget.queue),
                const SizedBox(height: 32),
                Text(
                  context.t(
                    'An independent civic-tech tool. Not an official portal or audit determination of COA, DBM, DPWH, '
                    'or any Philippine government agency.',
                  ),
                  style: text.bodySmall,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CaptureTile extends StatelessWidget {
  const _CaptureTile({required this.capture, required this.queue});

  final QueuedCapture capture;
  final CaptureQueue queue;

  @override
  Widget build(BuildContext context) {
    final (icon, title, detail) = switch (capture.state) {
      CaptureState.waiting => (Icons.schedule, context.t('Waiting to send'), null),
      CaptureState.sent => (Icons.check_circle_outline, capture.receipt!.code, null),
      CaptureState.rejected => (Icons.error_outline, context.t('Not accepted'), capture.error),
    };
    final local = capture.capturedAt.toLocal();
    final when = '${MaterialLocalizations.of(context).formatMediumDate(local)}, '
        '${TimeOfDay.fromDateTime(local).format(context)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text([
        capture.contractId ?? context.t('No contract ID'),
        when,
        if (capture.isOffline) context.t('Offline capture: lower trust, does not count toward public status'),
        if (capture.receipt?.duplicate ?? false) context.t('Resembles an earlier photo'),
        if (detail != null) context.t(detail),
      ].join('\n')),
      trailing: capture.state == CaptureState.waiting
          ? null
          : IconButton(
              tooltip: context.t('Remove from this phone'),
              icon: const Icon(Icons.close),
              onPressed: () => queue.remove(capture),
            ),
      onTap: capture.state == CaptureState.sent ? () => _showCode(context, capture.receipt!) : null,
    );
  }

  Future<void> _showCode(BuildContext context, Receipt receipt) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(receipt.code),
      content: SizedBox(
        width: 240,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              data: receipt.url,
              size: 220,
              semanticsLabel: context.t('QR code for {code}', {'code': receipt.code}),
            ),
            const SizedBox(height: 8),
            SelectableText(receipt.url, textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('Close')))],
    ),
  );
}
