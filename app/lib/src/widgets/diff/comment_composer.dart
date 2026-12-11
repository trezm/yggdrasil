import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A multi-line comment editor with Cancel and a submit button.
///
/// Ctrl+Enter (Cmd+Enter on macOS) submits, Esc cancels. An empty (or
/// whitespace-only) body cannot be submitted. While [busy], input and buttons
/// are disabled and a progress bar is shown; [error] is shown below the field
/// and the text is kept.
class CommentComposer extends StatelessWidget {
  const CommentComposer({
    super.key,
    required this.controller,
    required this.submitLabel,
    required this.onSubmit,
    required this.onCancel,
    this.title,
    this.hintText = 'Leave a comment',
    this.busy = false,
    this.error,
    this.autofocus = true,
  });

  final TextEditingController controller;
  final String submitLabel;

  /// Called with the trimmed body.
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;

  /// Optional line above the field, e.g. "Commenting on lines 12–15".
  final String? title;
  final String hintText;
  final bool busy;
  final String? error;
  final bool autofocus;

  void _submit() {
    final body = controller.text.trim();
    if (body.isEmpty || busy) return;
    onSubmit(body);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _submit,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _submit,
        const SingleActivator(LogicalKeyboardKey.escape): onCancel,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                title!,
                style: small?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          TextField(
            controller: controller,
            autofocus: autofocus,
            enabled: !busy,
            minLines: 3,
            maxLines: 12,
            keyboardType: TextInputType.multiline,
            style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: hintText,
              fillColor: scheme.surface,
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline, size: 15, color: scheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Markdown supported · Ctrl+Enter to submit · Esc to cancel',
                  style: small,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: busy ? null : onCancel,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) => FilledButton(
                  onPressed: busy || controller.text.trim().isEmpty
                      ? null
                      : _submit,
                  child: Text(submitLabel),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
