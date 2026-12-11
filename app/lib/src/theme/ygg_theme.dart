import 'package:material_ui/material_ui.dart';

import 'review_colors.dart';

/// The application themes: Material 3, compact desktop density, neutral
/// surfaces and a single slate-blue accent, with [ReviewColors] attached.
abstract final class YggTheme {
  static const Color _seed = Color(0xFF3A6EA5);

  /// The light theme.
  static ThemeData light() => _build(
    ColorScheme.fromSeed(
      seedColor: _seed,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    ).copyWith(
      surface: const Color(0xFFFFFFFF),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFF7F8FA),
      surfaceContainer: const Color(0xFFF2F4F7),
      surfaceContainerHigh: const Color(0xFFEBEEF2),
      surfaceContainerHighest: const Color(0xFFE3E7EC),
      onSurface: const Color(0xFF1F2328),
      onSurfaceVariant: const Color(0xFF59636E),
      outline: const Color(0xFF8C959F),
      outlineVariant: const Color(0xFFD5DBE1),
    ),
    ReviewColors.light,
  );

  /// The dark theme.
  static ThemeData dark() => _build(
    ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    ).copyWith(
      surface: const Color(0xFF12161B),
      surfaceContainerLowest: const Color(0xFF0D1014),
      surfaceContainerLow: const Color(0xFF161B21),
      surfaceContainer: const Color(0xFF1A2027),
      surfaceContainerHigh: const Color(0xFF212830),
      surfaceContainerHighest: const Color(0xFF29313A),
      onSurface: const Color(0xFFE6EDF3),
      onSurfaceVariant: const Color(0xFF9DA7B1),
      outline: const Color(0xFF6E7781),
      outlineVariant: const Color(0xFF2D343C),
    ),
    ReviewColors.dark,
  );

  static ThemeData _build(ColorScheme scheme, ReviewColors review) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      extensions: [review],
    );
    final text = base.textTheme;
    final label = text.labelLarge!.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
    );
    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      textTheme: text.copyWith(
        titleLarge: text.titleLarge?.copyWith(fontSize: 18),
        titleMedium: text.titleMedium?.copyWith(fontSize: 14.5),
        titleSmall: text.titleSmall?.copyWith(fontSize: 13),
        bodyLarge: text.bodyLarge?.copyWith(fontSize: 14),
        bodyMedium: text.bodyMedium?.copyWith(fontSize: 13),
        bodySmall: text.bodySmall?.copyWith(fontSize: 11.5),
        labelLarge: text.labelLarge?.copyWith(fontSize: 13),
        labelMedium: text.labelMedium?.copyWith(fontSize: 12),
        labelSmall: text.labelSmall?.copyWith(fontSize: 11),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        textStyle: text.bodySmall?.copyWith(
          fontSize: 12,
          color: scheme.onInverseSurface,
        ),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        isDense: true,
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        labelStyle: text.labelMedium?.copyWith(color: scheme.onSurface),
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      checkboxTheme: CheckboxThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        splashRadius: 12,
        side: BorderSide(color: scheme.outline, width: 1.25),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          visualDensity: VisualDensity.compact,
          iconSize: 18,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: label,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: label,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          textStyle: label,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.brightness == Brightness.dark
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        // The default scrim barely separates a dark dialog from a dark page.
        barrierColor: scheme.brightness == Brightness.dark
            ? const Color(0xB3000000)
            : const Color(0x73000000),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      scrollbarTheme: const ScrollbarThemeData(
        thickness: WidgetStatePropertyAll(8),
        radius: Radius.circular(4),
      ),
    );
  }
}
