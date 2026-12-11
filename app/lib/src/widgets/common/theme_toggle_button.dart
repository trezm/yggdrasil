import 'package:material_ui/material_ui.dart';

/// Switches between light and dark. Starts from whatever is showing, so the
/// first press after "follow the system" always flips the visible theme.
class ThemeToggleButton extends StatelessWidget {
  const ThemeToggleButton({super.key, required this.mode});

  final ValueNotifier<ThemeMode> mode;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: dark ? 'Switch to light theme' : 'Switch to dark theme',
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () => mode.value = dark ? ThemeMode.light : ThemeMode.dark,
    );
  }
}
