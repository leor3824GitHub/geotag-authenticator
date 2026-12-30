import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'capture_queue.dart';
import 'language.dart';
import 'marks.dart';
import 'photo_export.dart';
import 'project_choice.dart';
import 'theme.dart';

String _nameOf(Receipt receipt) => '${receipt.code}.jpg';

/// The photos taken on this phone, with their codes.
class MyPhotosScreen extends StatefulWidget {
  const MyPhotosScreen({
    super.key,
    required this.api,
    required this.queue,
    required this.export,
    required this.onSend,
    required this.onTakePhoto,
  });

  final Api api;
  final CaptureQueue queue;
  final PhotoExport export;
  final VoidCallback onSend;
  final VoidCallback onTakePhoto;

  @override
  State<MyPhotosScreen> createState() => _MyPhotosScreenState();
}

class _MyPhotosScreenState extends State<MyPhotosScreen> {
  bool _choosing = false;
  bool _exporting = false;

  Future<void> _chooseProject(QueuedCapture capture) async {
    if (_choosing) return;
    setState(() => _choosing = true);
    try {
      await _askProject(capture);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  void _say(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t(message))));
  }

  Future<void> _share(QueuedCapture capture) => _give(capture, (photo, receipt, name) async {
    await widget.export.share(
      photo,
      name: name,
      text: context.t('Signed photo {code}. Check it at {link}', {'code': receipt.code, 'link': receipt.url}),
    );
  });

  Future<void> _savePhoto(QueuedCapture capture) => _give(capture, (photo, _, name) async {
    if (await widget.export.save(photo, name: name)) _say('Photo saved.');
  });

  /// Shows what sharing reveals the first time, then hands over the photo, named after its code.
  Future<void> _give(QueuedCapture capture, Future<void> Function(File, Receipt, String) hand) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      if (!await widget.export.noticeRead) {
        if (!mounted || !await _showNotice(asks: true)) return;
        await widget.export.rememberNotice();
      }
      if (!mounted) return;
      if (!widget.queue.hasSentPhoto(capture)) return _say('The photo is no longer on this phone.');
      final receipt = capture.receipt!;
      await hand(widget.queue.photoOf(capture), receipt, _nameOf(receipt));
    } on Exception {
      _say('The photo could not be shared or saved. Check free storage and try again.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// With [asks], true only when the person chose to continue.
  Future<bool> _showNotice({required bool asks}) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(context.t('Before you share a photo')),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconLine(
                Icons.privacy_tip_outlined,
                context.t(
                  'Look for faces, license plates and house numbers. The app does not blur them, and an edited copy '
                  'is no longer an exact match.',
                ),
              ),
              const SizedBox(height: 12),
              IconLine(
                Icons.place_outlined,
                context.t(
                  'Anyone who gets the photo can look up the day, the approximate place and the distance from the '
                  'project, and may connect them with you.',
                ),
              ),
              const SizedBox(height: 12),
              IconLine(
                Icons.attach_file,
                context.t(
                  'Many chat apps compress photos. To keep an exact match, save the photo and send it as a file or '
                  'document.',
                ),
              ),
            ],
          ),
          actions: [
            if (asks) TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t('Cancel'))),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(asks ? context.t('Continue') : context.t('Close')),
            ),
          ],
        ),
      ) ??
      false;

  /// Asks first, because the phone may hold the only copy.
  Future<void> _deletePhotos(String question, Future<void> Function() delete) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t(question)),
        content: Text(
          context.t(
            'The code stays here. Unless you saved or shared a copy, the photo is lost for good, because the server '
            'does not keep photos.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(context.t('Delete'))),
        ],
      ),
    );
    if (!(sure ?? false)) return;
    try {
      await delete();
    } on Exception {
      _say('The photo could not be deleted. Try again.');
    }
  }

  Future<void> _askProject(QueuedCapture capture) async {
    final List<Project> projects;
    try {
      projects = await widget.api.findProjects(capture.contractId!);
    } on Exception {
      return _say('The projects could not be loaded. Check your connection.');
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
      _say('The photo could not be signed and saved. Check free storage and try again.');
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
        final photos = captures.where(queue.hasSentPhoto).length;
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
                export: widget.export,
                onChooseProject: _choosing ? null : () => unawaited(_chooseProject(capture)),
                onShare: _exporting ? null : () => unawaited(_share(capture)),
                onSave: _exporting ? null : () => unawaited(_savePhoto(capture)),
                onDeletePhoto: () => unawaited(_deletePhotos('Delete this photo?', () async {
                  await queue.deletePhoto(capture);
                  await widget.export.deleteCopies(_nameOf(capture.receipt!));
                })),
              ),
            if (photos > 0) ...[
              const SizedBox(height: 8),
              Text(
                context.t(
                  'Sent photos stay in this app until you delete them. Removing the app deletes them too.',
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => unawaited(_showNotice(asks: false)),
                    child: Text(context.t('Before you share a photo')),
                  ),
                  if (photos > 1)
                    TextButton(
                      onPressed: () => unawaited(_deletePhotos('Delete all sent photos?', () async {
                        await queue.deleteSentPhotos();
                        await widget.export.deleteCopies();
                      })),
                      child: Text(context.t('Delete all sent photos')),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 32),
            Text(
              context.t(
                'Your phone signs the photo with its time and location, so that others can check it later. '
                'Anyone with the code can see the day, the approximate place and the distance from the project.',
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
  const _CaptureTile({
    required this.capture,
    required this.queue,
    required this.export,
    required this.onChooseProject,
    required this.onShare,
    required this.onSave,
    required this.onDeletePhoto,
  });

  final QueuedCapture capture;
  final CaptureQueue queue;
  final PhotoExport export;
  final VoidCallback? onChooseProject;
  final VoidCallback? onShare;
  final VoidCallback? onSave;
  final VoidCallback onDeletePhoto;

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
    final hasPhoto = queue.hasSentPhoto(capture);
    final stateIcon = Icon(icon, color: capture.state == CaptureState.rejected ? context.colors.caution : scheme.primary);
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
        leading: !hasPhoto
            ? stateIcon
            : ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.file(
                  queue.photoOf(capture),
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  cacheWidth: 224,
                  excludeFromSemantics: true, // the code beside it says which one it is
                  errorBuilder: (_, _, _) => stateIcon,
                ),
              ),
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
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (hasPhoto) ...[
                    OutlinedButton.icon(
                      onPressed: onShare,
                      icon: const Icon(Icons.share),
                      label: Text(context.t('Share photo')),
                    ),
                    OutlinedButton.icon(
                      onPressed: onSave,
                      icon: const Icon(Icons.save_alt),
                      label: Text(context.t('Save photo')),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => _showCode(context, capture.receipt!),
                    icon: const Icon(Icons.qr_code_2),
                    label: Text(context.t('Show QR code')),
                  ),
                ],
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
            : hasPhoto
            ? PopupMenuButton<VoidCallback>(
                tooltip: context.t('Delete or remove'),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: onDeletePhoto, child: Text(context.t('Delete photo, keep code'))),
                  PopupMenuItem(
                    value: () => unawaited(_remove(context)),
                    child: Text(context.t('Remove from this phone')),
                  ),
                ],
              )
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
    final hasPhoto = queue.hasSentPhoto(capture);
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('Remove from this phone?')),
        content: Text(
          isSent
              ? [
                  context.t('Keep the code {code} if you still need it. The signed record stays on the server.', {
                    'code': capture.receipt!.code,
                  }),
                  if (hasPhoto) context.t('The photo in this app is deleted too.'),
                ].join(' ')
              : context.t('This photo was not accepted. Removing it deletes it for good.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(context.t('Remove'))),
        ],
      ),
    );
    if (!(remove ?? false) || queue.isSigning(capture)) return;
    await queue.remove(capture);
    if (capture.receipt case final receipt?) await export.deleteCopies(_nameOf(receipt));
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
