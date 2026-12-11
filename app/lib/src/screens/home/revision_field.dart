import 'package:material_ui/material_ui.dart';

/// A revision text field that suggests [suggestions] (branch names)
/// matching what was typed.
class RevisionField extends StatefulWidget {
  const RevisionField({
    super.key,
    required this.controller,
    required this.label,
    required this.suggestions,
    this.errorText,
  });

  final TextEditingController controller;
  final String label;
  final List<String> suggestions;
  final String? errorText;

  @override
  State<RevisionField> createState() => _RevisionFieldState();
}

class _RevisionFieldState extends State<RevisionField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<String>(
    textEditingController: widget.controller,
    focusNode: _focus,
    optionsBuilder: (value) {
      final query = value.text.trim().toLowerCase();
      return widget.suggestions
          .where((b) => b.toLowerCase().contains(query))
          .take(12);
    },
    fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
        TextField(
          controller: controller,
          focusNode: focusNode,
          onSubmitted: (_) => onSubmitted(),
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: widget.errorText,
            errorMaxLines: 2,
          ),
        ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240, maxWidth: 320),
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            shrinkWrap: true,
            children: [
              for (final option in options)
                ListTile(
                  dense: true,
                  title: Text(option),
                  onTap: () => onSelected(option),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
