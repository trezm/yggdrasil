import 'package:material_ui/material_ui.dart';

/// A path text field with a "Browse…" button.
class FolderField extends StatelessWidget {
  const FolderField({
    super.key,
    required this.controller,
    required this.onBrowse,
    this.label,
    this.hint,
    this.errorText,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// Shows a folder picker and returns the chosen path, or null.
  final Future<String?> Function() onBrowse;
  final String? label;
  final String? hint;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            errorText: errorText,
            errorMaxLines: 3,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: OutlinedButton(
          onPressed: () async {
            final path = await onBrowse();
            if (path == null) return;
            controller.text = path;
            onChanged?.call(path);
          },
          child: const Text('Browse…'),
        ),
      ),
    ],
  );
}
