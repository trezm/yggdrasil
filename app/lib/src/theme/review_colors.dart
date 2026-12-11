import 'package:material_ui/material_ui.dart';

/// Review-specific colours and styles that Material's [ColorScheme] has no
/// slot for: diff tints, comment surfaces, call-site links and the syntax
/// palette.
///
/// Obtain it with [ReviewColors.of].
@immutable
class ReviewColors extends ThemeExtension<ReviewColors> {
  /// Creates a palette. Prefer [ReviewColors.light] / [ReviewColors.dark].
  const ReviewColors({
    required this.addedRow,
    required this.addedGutter,
    required this.addedAccent,
    required this.removedRow,
    required this.removedGutter,
    required this.removedAccent,
    required this.modifiedAccent,
    required this.selectedRow,
    required this.hoverRow,
    required this.gutterText,
    required this.gapRow,
    required this.gapText,
    required this.commentSurface,
    required this.commentBorder,
    required this.draftSurface,
    required this.draftBorder,
    required this.callLink,
    required this.ambiguousLink,
    required this.dimmedText,
    required this.treeGuide,
    required this.syntax,
  });

  /// Background of an added row's code area.
  final Color addedRow;

  /// Background of an added row's line-number gutter (stronger than the row).
  final Color addedGutter;

  /// Foreground for additions: `+` markers, `+a` counts, "added" icons.
  final Color addedAccent;

  /// Background of a removed row's code area.
  final Color removedRow;

  /// Background of a removed row's line-number gutter.
  final Color removedGutter;

  /// Foreground for removals: `−` markers, `−d` counts, "removed" icons.
  final Color removedAccent;

  /// Foreground for "modified" icons.
  final Color modifiedAccent;

  /// Background of selected rows (tree selection, comment line range).
  final Color selectedRow;

  /// Background of the row under the pointer.
  final Color hoverRow;

  /// Line numbers.
  final Color gutterText;

  /// Background and text of gap / collapsed-context separators.
  final Color gapRow;
  final Color gapText;

  /// Surface and outline of existing review threads.
  final Color commentSurface;
  final Color commentBorder;

  /// Surface and outline of pending (draft) comments and the composer.
  final Color draftSurface;
  final Color draftBorder;

  /// Style applied on top of the syntax style for call sites of changed
  /// blocks.
  final TextStyle callLink;

  /// Like [callLink] but for name-only ([EdgeConfidence.ambiguous]) matches.
  final TextStyle ambiguousLink;

  /// De-emphasised foreground: ambiguous edges, viewed rows, scope prefixes.
  final Color dimmedText;

  /// Indent guides in the tree.
  final Color treeGuide;

  /// Syntax palette, keyed by tree-sitter highlight scope (without `@`).
  final Map<String, TextStyle> syntax;

  /// The palette of the nearest [Theme], or the light palette when the theme
  /// does not carry one.
  static ReviewColors of(BuildContext context) =>
      Theme.of(context).extension<ReviewColors>() ?? ReviewColors.light;

  /// The style for a tree-sitter highlight [scope], matching by dotted prefix,
  /// longest first: `function.method.builtin` → `function.method` →
  /// `function` → null.
  TextStyle? styleFor(String scope) {
    var key = scope;
    while (true) {
      final style = syntax[key];
      if (style != null) return style;
      final dot = key.lastIndexOf('.');
      if (dot <= 0) return null;
      key = key.substring(0, dot);
    }
  }

  /// Light palette: GitHub-like tints, syntax colours chosen to keep at least
  /// 4.5:1 contrast on both the added and the removed tint.
  static const ReviewColors light = ReviewColors(
    addedRow: Color(0xFFE8F6EC),
    addedGutter: Color(0xFFCDEBD6),
    addedAccent: Color(0xFF1A7F37),
    removedRow: Color(0xFFFCECEC),
    removedGutter: Color(0xFFF6D3D3),
    removedAccent: Color(0xFFC4313B),
    modifiedAccent: Color(0xFF9A6700),
    selectedRow: Color(0xFFDDE8F8),
    hoverRow: Color(0x0F1F2328),
    gutterText: Color(0xFF7A828B),
    gapRow: Color(0xFFF0F3F7),
    gapText: Color(0xFF59636E),
    commentSurface: Color(0xFFFFFFFF),
    commentBorder: Color(0xFFD5DBE1),
    draftSurface: Color(0xFFFFFBEB),
    draftBorder: Color(0xFFE8C766),
    callLink: TextStyle(
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFF0B5CBF),
      decorationThickness: 1.2,
    ),
    ambiguousLink: TextStyle(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dashed,
      decorationColor: Color(0xFF8A929A),
    ),
    dimmedText: Color(0xFF6E7781),
    treeGuide: Color(0xFFD8DEE4),
    syntax: _lightSyntax,
  );

  /// Dark palette: low-saturation tints so syntax colours stay legible on
  /// added and removed rows.
  static const ReviewColors dark = ReviewColors(
    addedRow: Color(0xFF15291D),
    addedGutter: Color(0xFF1E3D2A),
    addedAccent: Color(0xFF4FC26B),
    removedRow: Color(0xFF2E1719),
    removedGutter: Color(0xFF4A2226),
    removedAccent: Color(0xFFF2777C),
    modifiedAccent: Color(0xFFD9A93A),
    selectedRow: Color(0xFF1E3350),
    hoverRow: Color(0x14E6EDF3),
    gutterText: Color(0xFF7D8590),
    gapRow: Color(0xFF1A2027),
    gapText: Color(0xFF9198A1),
    commentSurface: Color(0xFF1B2129),
    commentBorder: Color(0xFF323B46),
    draftSurface: Color(0xFF252113),
    draftBorder: Color(0xFF6B5A22),
    callLink: TextStyle(
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFF6CB6FF),
      decorationThickness: 1.2,
    ),
    ambiguousLink: TextStyle(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dashed,
      decorationColor: Color(0xFF7D8590),
    ),
    dimmedText: Color(0xFF8B949E),
    treeGuide: Color(0xFF2D343C),
    syntax: _darkSyntax,
  );

  @override
  ReviewColors copyWith({
    Color? addedRow,
    Color? addedGutter,
    Color? addedAccent,
    Color? removedRow,
    Color? removedGutter,
    Color? removedAccent,
    Color? modifiedAccent,
    Color? selectedRow,
    Color? hoverRow,
    Color? gutterText,
    Color? gapRow,
    Color? gapText,
    Color? commentSurface,
    Color? commentBorder,
    Color? draftSurface,
    Color? draftBorder,
    TextStyle? callLink,
    TextStyle? ambiguousLink,
    Color? dimmedText,
    Color? treeGuide,
    Map<String, TextStyle>? syntax,
  }) => ReviewColors(
    addedRow: addedRow ?? this.addedRow,
    addedGutter: addedGutter ?? this.addedGutter,
    addedAccent: addedAccent ?? this.addedAccent,
    removedRow: removedRow ?? this.removedRow,
    removedGutter: removedGutter ?? this.removedGutter,
    removedAccent: removedAccent ?? this.removedAccent,
    modifiedAccent: modifiedAccent ?? this.modifiedAccent,
    selectedRow: selectedRow ?? this.selectedRow,
    hoverRow: hoverRow ?? this.hoverRow,
    gutterText: gutterText ?? this.gutterText,
    gapRow: gapRow ?? this.gapRow,
    gapText: gapText ?? this.gapText,
    commentSurface: commentSurface ?? this.commentSurface,
    commentBorder: commentBorder ?? this.commentBorder,
    draftSurface: draftSurface ?? this.draftSurface,
    draftBorder: draftBorder ?? this.draftBorder,
    callLink: callLink ?? this.callLink,
    ambiguousLink: ambiguousLink ?? this.ambiguousLink,
    dimmedText: dimmedText ?? this.dimmedText,
    treeGuide: treeGuide ?? this.treeGuide,
    syntax: syntax ?? this.syntax,
  );

  @override
  ReviewColors lerp(ReviewColors? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return ReviewColors(
      addedRow: c(addedRow, other.addedRow),
      addedGutter: c(addedGutter, other.addedGutter),
      addedAccent: c(addedAccent, other.addedAccent),
      removedRow: c(removedRow, other.removedRow),
      removedGutter: c(removedGutter, other.removedGutter),
      removedAccent: c(removedAccent, other.removedAccent),
      modifiedAccent: c(modifiedAccent, other.modifiedAccent),
      selectedRow: c(selectedRow, other.selectedRow),
      hoverRow: c(hoverRow, other.hoverRow),
      gutterText: c(gutterText, other.gutterText),
      gapRow: c(gapRow, other.gapRow),
      gapText: c(gapText, other.gapText),
      commentSurface: c(commentSurface, other.commentSurface),
      commentBorder: c(commentBorder, other.commentBorder),
      draftSurface: c(draftSurface, other.draftSurface),
      draftBorder: c(draftBorder, other.draftBorder),
      callLink: TextStyle.lerp(callLink, other.callLink, t)!,
      ambiguousLink: TextStyle.lerp(ambiguousLink, other.ambiguousLink, t)!,
      dimmedText: c(dimmedText, other.dimmedText),
      treeGuide: c(treeGuide, other.treeGuide),
      // Palettes are discrete; switch halfway like other non-lerpable values.
      syntax: t < 0.5 ? syntax : other.syntax,
    );
  }
}

const _lightSyntax = <String, TextStyle>{
  'keyword': TextStyle(color: Color(0xFFB3261E)),
  'string': TextStyle(color: Color(0xFF0A3069)),
  'string.escape': TextStyle(color: Color(0xFF116329)),
  'escape': TextStyle(color: Color(0xFF116329)),
  'comment': TextStyle(color: Color(0xFF5E6872), fontStyle: FontStyle.italic),
  'number': TextStyle(color: Color(0xFF0550AE)),
  'constant': TextStyle(color: Color(0xFF0550AE)),
  'constant.builtin': TextStyle(color: Color(0xFF0550AE)),
  'boolean': TextStyle(color: Color(0xFF0550AE)),
  'type': TextStyle(color: Color(0xFF8A3B00)),
  'type.builtin': TextStyle(color: Color(0xFF8A3B00)),
  'constructor': TextStyle(color: Color(0xFF8A3B00)),
  'function': TextStyle(color: Color(0xFF6639BA)),
  'function.macro': TextStyle(color: Color(0xFF0550AE)),
  'variable.parameter': TextStyle(color: Color(0xFF953800)),
  'variable.builtin': TextStyle(color: Color(0xFFB3261E)),
  'property': TextStyle(color: Color(0xFF0A4F8F)),
  'operator': TextStyle(color: Color(0xFFB3261E)),
  'punctuation': TextStyle(color: Color(0xFF4B535C)),
  'label': TextStyle(color: Color(0xFF953800)),
  'tag': TextStyle(color: Color(0xFF116329)),
  'attribute': TextStyle(color: Color(0xFF6639BA)),
  'module': TextStyle(color: Color(0xFF8A3B00)),
};

const _darkSyntax = <String, TextStyle>{
  'keyword': TextStyle(color: Color(0xFFFF8E86)),
  'string': TextStyle(color: Color(0xFFA5D6FF)),
  'string.escape': TextStyle(color: Color(0xFF7EE787)),
  'escape': TextStyle(color: Color(0xFF7EE787)),
  'comment': TextStyle(color: Color(0xFF9BA5AF), fontStyle: FontStyle.italic),
  'number': TextStyle(color: Color(0xFF79C0FF)),
  'constant': TextStyle(color: Color(0xFF79C0FF)),
  'constant.builtin': TextStyle(color: Color(0xFF79C0FF)),
  'boolean': TextStyle(color: Color(0xFF79C0FF)),
  'type': TextStyle(color: Color(0xFFFFB86B)),
  'type.builtin': TextStyle(color: Color(0xFFFFB86B)),
  'constructor': TextStyle(color: Color(0xFFFFB86B)),
  'function': TextStyle(color: Color(0xFFD2A8FF)),
  'function.macro': TextStyle(color: Color(0xFF79C0FF)),
  'variable.parameter': TextStyle(color: Color(0xFFFFC799)),
  'variable.builtin': TextStyle(color: Color(0xFFFF8E86)),
  'property': TextStyle(color: Color(0xFF9CCBFF)),
  'operator': TextStyle(color: Color(0xFFFF8E86)),
  'punctuation': TextStyle(color: Color(0xFFB1BAC4)),
  'label': TextStyle(color: Color(0xFFFFC799)),
  'tag': TextStyle(color: Color(0xFF7EE787)),
  'attribute': TextStyle(color: Color(0xFFD2A8FF)),
  'module': TextStyle(color: Color(0xFFFFB86B)),
};
