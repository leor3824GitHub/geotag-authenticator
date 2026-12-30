import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'language.dart';
import 'project_choice.dart';

/// The photos taken on this phone, with their codes.
class MyPhotosScreen extends StatefulWidget {
  const MyPhotosScreen({super.key, required this.api, required this.queue, required this.onSend});

  final Api api;
  final CaptureQueue queue;
  final VoidCallback onSend;

  @override
  State<MyPhotosScreen> createState() => _MyPhotosScreenState();
}

class _MyPhotosScreenState extends State<MyPhotosScreen> {
  bool _choosing = false;

  Future<void> _chooseProject(QueuedCapture capture) async {
    if (_choosing) return;
    setState(() => _choosing = true);
    try {
      await _askProject(capture);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _askProject(QueuedCapture capture) async {
    void say(String message) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t(message))));
    }

    final List<Project> projects;
    try {
      projects = await widget.api.findProjects(capture.contractId!);
    } on Exception {
      return say('The projects could not be loaded. Check your connection.');
    }
    // The person may have opened the camera or removed the capture meanwhile.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true) || !widget.queue.canChooseProject(capture)) return;
    final chosen = await chooseProject(
      context,
      context.t('This contract covers several projects. Choose the one you photographed.'),
      [for (final p in projects) p.pinned],
    );
    if (chosen == null || !widget.queue.canChooseProject(capture)) return;
    try {
      await widget.queue.chooseProject(capture, chosen.code);
      widget.onSend();
    } on Exception {
      say('The photo could not be signed and saved. Check free storage and try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final MyPhotosScreen(:queue, :onSend) = widget;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final captures = queue.captures;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Expanded(child: Text(context.t('Your captures'), style: text.titleLarge)),
                if (queue.hasWaiting)
                  TextButton(
                    onPressed: queue.isSending ? null : onSend,
                    child: Text(context.t(queue.isSending ? 'Sending…' : 'Send now')),
                  ),
              ],
            ),
            if (captures.isEmpty) Text(context.t('Photos you take appear here with their verification codes.')),
            for (final capture in captures)
              _CaptureTile(
                capture: capture,
                queue: queue,
                onChooseProject: _choosing ? null : () => unawaited(_chooseProject(capture)),
              ),
            const SizedBox(height: 32),
            Text(
              context.t(
                'Your phone signs the photo with its time and location, so that others can check it later. '
                'Anyone with the code can see where and when it was taken.',
              ),
              style: text.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(
              context.t(
                'Map images come from OpenStreetMap, which can tell roughly which area you are viewing. '
                'This phone keeps the last list of projects near you, and map images you viewed, for use without a '
                'connection.',
              ),
              style: text.bodySmall,
            ),
            const SizedBox(height: 12),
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
    );
  }
}

class _CaptureTile extends StatelessWidget {
  const _CaptureTile({required this.capture, required this.queue, required this.onChooseProject});

  final QueuedCapture capture;
  final CaptureQueue queue;
  final VoidCallback? onChooseProject;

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
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              capture.contractId ?? context.t('No contract ID'),
              when,
              if (capture.isOffline) context.t('Offline capture: lower trust, does not count toward public status'),
              if (capture.receipt?.duplicate ?? false) context.t('Resembles an earlier photo'),
              if (detail != null) context.t(detail),
            ].join('\n'),
          ),
          if (capture.needsProject)
            OutlinedButton(onPressed: onChooseProject, child: Text(context.t('Choose project'))),
        ],
      ),
      trailing: capture.state == CaptureState.waiting
          ? null
          : IconButton(
              tooltip: context.t('Remove from this phone'),
              icon: const Icon(Icons.close),
              onPressed: queue.isSigning(capture) ? null : () => queue.remove(capture),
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
