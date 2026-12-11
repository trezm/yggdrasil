import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../session/review_session.dart';
import '../../theme/code_font.dart';

/// "Export" for local reviews: edit the overall comment, preview the
/// Markdown, copy it to the clipboard or save it to a file.
class ExportDialog extends StatefulWidget {
  const ExportDialog({
    super.key,
    required this.session,
    required this.pickSaveLocation,
  });

  final ReviewSession session;
  final Future<String?> Function(String suggestedName) pickSaveLocation;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late final _body = TextEditingController(text: widget.session.reviewBody);
  String? _status;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _body.addListener(() => widget.session.reviewBody = _body.text);
    _copy();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _report(String status, {bool error = false}) => setState(() {
    _status = status;
    _statusIsError = error;
  });

  Future<void> _copy() async {
    await Clipboard.setData(
      ClipboardData(text: widget.session.exportMarkdown()),
    );
    _report('Copied to the clipboard.');
  }

  Future<void> _save() async {
    final name =
        'review-${widget.session.spec.label.replaceAll(RegExp(r'[^\w.-]+'), '-')}.md';
    final path = await widget.pickSaveLocation(name);
    if (path == null || !mounted) return;
    try {
      await File(path).writeAsString('${widget.session.exportMarkdown()}\n');
      _report('Saved to $path');
    } on FileSystemException catch (e) {
      _report('Could not save: ${e.message}', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    final orphaned = session.orphanedDrafts.length;
    return AlertDialog(
      title: const Text('Export review'),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _body,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Overall comment',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '${session.postableDrafts.length} comments'
              '${orphaned == 0 ? '' : ' ($orphaned no longer on the diff are left out)'}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Container(
              height: 300,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: ListenableBuilder(
                listenable: _body,
                builder: (context, _) => SingleChildScrollView(
                  padding: const EdgeInsets.all(10),
                  child: SelectableText(
                    session.exportMarkdown(),
                    key: const ValueKey('export-preview'),
                    style: codeTextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 28,
              child: _status == null
                  ? null
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _status!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _statusIsError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton(onPressed: _save, child: const Text('Save to file…')),
        FilledButton(onPressed: _copy, child: const Text('Copy Markdown')),
      ],
    );
  }
}
