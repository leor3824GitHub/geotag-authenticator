import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'language.dart';
import 'marks.dart';
import 'project_choice.dart';
import 'theme.dart';

/// The photos taken on this phone, with their codes.
class MyPhotosScreen extends StatefulWidget {
  const MyPhotosScreen({super.key, required this.api, required this.queue, required this.onSend, required this.onTakePhoto});

  final Api api;
  final CaptureQueue queue;
  final VoidCallback onSend;
  final VoidCallback onTakePhoto;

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
                  FilledButton(
                    onPressed: queue.isSending ? null : onSend,
                    child: Text(context.t(queue.isSending ? 'Sending…' : 'Send now')),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (captures.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
                decoration: BoxDecoration(color: context.colors.ground, borderRadius: BorderRadius.circular(8)),
                child: Column(
                  children: [
                    const ProjectMark(hasPhotos: true, size: 36),
                    const SizedBox(height: 16),
                    Text(
                      context.t('Photos you take appear here with their verification codes.'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: widget.onTakePhoto,
                      icon: const Icon(Icons.photo_camera),
                      label: Text(context.t('Take photo')),
                    ),
                  ],
                ),
              ),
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
    final scheme = Theme.of(context).colorScheme;
    final isSent = capture.state == CaptureState.sent;
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
        titleAlignment: ListTileTitleAlignment.top,
        leading: Icon(icon, color: capture.state == CaptureState.rejected ? context.colors.caution : scheme.primary),
        title: Text(title, style: signStyle.copyWith(fontSize: 19, letterSpacing: isSent ? .5 : 0)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text([capture.contractId ?? context.t('No contract ID'), when].join('\n')),
            for (final caution in [
              if (capture.isOffline) context.t('Offline capture: lower trust, does not count toward public status'),
              if (capture.receipt?.duplicate ?? false) context.t('Resembles an earlier photo'),
              if (detail != null) context.t(detail),
            ])
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(caution, style: TextStyle(color: context.colors.caution)),
              ),
            if (isSent) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _showCode(context, capture.receipt!),
                icon: const Icon(Icons.qr_code_2),
                label: Text(context.t('Show QR code')),
              ),
            ],
            if (capture.needsProject) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: onChooseProject, child: Text(context.t('Choose project'))),
            ],
          ],
        ),
        trailing: capture.state == CaptureState.waiting
            ? null
            : IconButton(
                tooltip: context.t('Remove from this phone'),
                icon: const Icon(Icons.close),
                onPressed: queue.isSigning(capture) ? null : () => unawaited(_remove(context)),
              ),
        onTap: isSent ? () => _showCode(context, capture.receipt!) : null,
      ),
    );
  }

  /// Asks first, because a code that was not written down cannot be found again.
  Future<void> _remove(BuildContext context) async {
    final isSent = capture.state == CaptureState.sent;
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('Remove from this phone?')),
        content: Text(
          isSent
              ? context.t('Keep the code {code} if you still need it. The signed record stays on the server.', {
                  'code': capture.receipt!.code,
                })
              : context.t('This photo was not accepted. Removing it deletes it for good.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(context.t('Remove'))),
        ],
      ),
    );
    if ((remove ?? false) && !queue.isSigning(capture)) await queue.remove(capture);
  }

  Future<void> _showCode(BuildContext context, Receipt receipt) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(receipt.code, textAlign: TextAlign.center, style: signStyle.copyWith(fontSize: 28, letterSpacing: 1)),
      content: SizedBox(
        width: 240,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              data: receipt.url,
              size: 220,
              backgroundColor: Colors.white, // also in dark mode, or scanners cannot read it
              semanticsLabel: context.t('QR code for {code}', {'code': receipt.code}),
            ),
            const SizedBox(height: 8),
            SelectableText(receipt.url, textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final copied = context.t('Link copied.');
            Navigator.of(context).pop();
            await Clipboard.setData(ClipboardData(text: receipt.url));
            messenger.showSnackBar(SnackBar(content: Text(copied)));
          },
          child: Text(context.t('Copy link')),
        ),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('Close'))),
      ],
    ),
  );
}
