import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Single-key shortcuts of the review screen, active while no text field has
/// focus: `j` / `k` next / previous block, `v` toggle viewed, `/` filter,
/// `r` reload.
class ReviewShortcuts extends StatelessWidget {
  const ReviewShortcuts({
    super.key,
    required this.focusNode,
    required this.onNext,
    required this.onPrevious,
    required this.onToggleViewed,
    required this.onFocusFilter,
    required this.onReload,
    required this.child,
  });

  /// Focused at start so the shortcuts work before anything is clicked.
  final FocusNode focusNode;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback onToggleViewed;
  final VoidCallback onFocusFilter;
  final VoidCallback onReload;
  final Widget child;

  /// Whether the focused widget is a text field (which owns typed keys).
  static bool get isTyping {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorStateOfType<EditableTextState>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (isTyping ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final action = switch (event.logicalKey) {
      LogicalKeyboardKey.keyJ => onNext,
      LogicalKeyboardKey.keyK => onPrevious,
      LogicalKeyboardKey.keyV when event is KeyDownEvent => onToggleViewed,
      LogicalKeyboardKey.slash when event is KeyDownEvent => onFocusFilter,
      LogicalKeyboardKey.keyR when event is KeyDownEvent => onReload,
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focusNode,
    autofocus: true,
    onKeyEvent: _onKey,
    child: child,
  );
}
