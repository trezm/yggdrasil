import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yggdrasil/src/theme/review_colors.dart';
import 'package:yggdrasil/src/theme/ygg_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

void main() {
  for (final (name, theme) in [
    ('light', YggTheme.light()),
    ('dark', YggTheme.dark()),
  ]) {
    group(name, () {
      final review = theme.extension<ReviewColors>()!;
      final backgrounds = {
        'surface': theme.colorScheme.surface,
        'added': review.addedRow,
        'removed': review.removedRow,
        'selected': review.selectedRow,
      };

      test('is Material 3 with compact density and ReviewColors', () {
        expect(theme.useMaterial3, isTrue);
        expect(theme.visualDensity, VisualDensity.compact);
      });

      test('syntax colours stay readable on every row tint (WCAG AA)', () {
        for (final MapEntry(key: scope, value: style)
            in review.syntax.entries) {
          for (final MapEntry(key: bg, value: color) in backgrounds.entries) {
            expect(
              _contrast(style.color!, color),
              greaterThanOrEqualTo(4.5),
              reason: '$scope on $bg',
            );
          }
        }
        for (final MapEntry(key: bg, value: color) in backgrounds.entries) {
          expect(
            _contrast(theme.colorScheme.onSurface, color),
            greaterThanOrEqualTo(7),
            reason: 'text on $bg',
          );
        }
      });

      test('line numbers and markers are legible on gutters', () {
        expect(
          _contrast(review.gutterText, theme.colorScheme.surface),
          greaterThanOrEqualTo(3.5),
        );
        expect(
          _contrast(review.addedAccent, review.addedRow),
          greaterThanOrEqualTo(3),
        );
        expect(
          _contrast(review.removedAccent, review.removedRow),
          greaterThanOrEqualTo(3),
        );
      });
    });
  }
}
