import 'package:material_ui/material_ui.dart';

/// The authenticated workspace shares a palette and control hierarchy across
/// the register, work forms, inbox, account and Sync Hub.
ThemeData operationsWorkspaceTheme(ThemeData base) {
  final dark = base.brightness == Brightness.dark;
  final colors = dark
      ? base.colorScheme.copyWith(
          surface: const Color(0xFF14191F),
          surfaceContainerLowest: const Color(0xFF1B222A),
          surfaceContainerLow: const Color(0xFF202832),
          surfaceContainer: const Color(0xFF252E38),
          surfaceContainerHigh: const Color(0xFF303A46),
          surfaceContainerHighest: const Color(0xFF3C4856),
          onSurface: const Color(0xFFF1F4F8),
          onSurfaceVariant: const Color(0xFFBEC9D6),
          outline: const Color(0xFF8795A6),
          outlineVariant: const Color(0xFF465260),
          tertiary: const Color(0xFFF2C371),
          tertiaryContainer: const Color(0xFF3D2F18),
          onTertiaryContainer: const Color(0xFFFFD896),
        )
      : base.colorScheme.copyWith(
          surface: const Color(0xFFF2F4F7),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFF8F9FB),
          surfaceContainer: const Color(0xFFEAF0F5),
          surfaceContainerHigh: const Color(0xFFE3E9F0),
          surfaceContainerHighest: const Color(0xFFDBE3EC),
          onSurface: const Color(0xFF162232),
          onSurfaceVariant: const Color(0xFF465568),
          outline: const Color(0xFF64748A),
          outlineVariant: const Color(0xFFCFD9E4),
          tertiary: const Color(0xFF80500B),
          tertiaryContainer: const Color(0xFFFFEBC8),
          onTertiaryContainer: const Color(0xFF60380A),
        );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: colors.outline),
  );

  return base.copyWith(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    dividerTheme: DividerThemeData(color: colors.outlineVariant),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: colors.surfaceContainerLowest,
      foregroundColor: colors.onSurface,
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      height: 64,
      backgroundColor: colors.surfaceContainerLowest,
      indicatorColor: colors.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => base.textTheme.labelMedium?.copyWith(
          color: states.contains(WidgetState.selected)
              ? colors.onSurface
              : colors.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      indicatorColor: colors.primaryContainer,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: colors.surfaceContainerLowest,
      shape: shape.copyWith(side: BorderSide(color: colors.outlineVariant)),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: colors.surfaceContainerLowest,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        disabledBackgroundColor: colors.surfaceContainerHigh,
        disabledForegroundColor: colors.onSurfaceVariant,
        minimumSize: const Size(64, 48),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: shape,
        side: BorderSide(color: colors.outline),
      ),
    ),
  );
}
