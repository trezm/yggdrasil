import 'package:flutter/widgets.dart';

/// Primary monospace family used for code. Used when installed; nothing is
/// bundled.
const String kCodeFontFamily = 'JetBrains Mono';

/// Monospace fallbacks, in order: macOS, Windows, Linux, then the generic
/// family understood by the platform font resolver.
const List<String> kCodeFontFallback = [
  'SF Mono',
  'Menlo',
  'Cascadia Mono',
  'Consolas',
  'DejaVu Sans Mono',
  'Liberation Mono',
  'Noto Sans Mono',
  'monospace',
];

/// Font size of code in the diff pane.
const double kCodeFontSize = 12.5;

/// Height of one code row in the diff pane, in logical pixels.
const double kCodeRowHeight = 20;

/// The base text style for code: the code font family with its fallbacks,
/// tabular figures and a line height that centers the text in a code row.
TextStyle codeTextStyle({Color? color, double fontSize = kCodeFontSize}) =>
    TextStyle(
      fontFamily: kCodeFontFamily,
      fontFamilyFallback: kCodeFontFallback,
      fontSize: fontSize,
      height: 1.35,
      color: color,
      // Reviewers must see the literal characters: no `->` → arrow ligatures.
      fontFeatures: const [
        FontFeature.tabularFigures(),
        FontFeature.disable('calt'),
        FontFeature.disable('liga'),
      ],
    );
