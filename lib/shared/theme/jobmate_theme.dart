import 'package:material_ui/material_ui.dart';

/// Shared visual tokens. Feature-specific status meanings stay in their widgets.
abstract final class JobMateTheme {
  // Keep established aliases so feature widgets share one evolving palette.
  static const primary = Color(0xFF176B55);
  static const darkTeal = primary;
  static const teal50 = Color(0xFFF0F8F5);
  static const teal100 = Color(0xFFDDEFE8);
  static const teal200 = Color(0xFFC5E5D8);
  static const teal300 = Color(0xFF9DCDBB);
  static const teal400 = Color(0xFF63A993);
  static const teal800 = Color(0xFF115540);
  static const teal900 = Color(0xFF0F4335);
  static const teal = primary;
  static const background = Color(0xFFF4F6F8);
  static const heading = Color(0xFF19232D);
  static const secondary = Color(0xFF475569);
  static const navigation = Color(0xFF172B3A);
  static const onNavigation = Color(0xFFF5F8FB);
  static const navigationMuted = Color(0xFFAFBEC9);
  static const navigationHover = Color(0xFF243D4B);
  static const navigationControlBorder = Color(0xFF47606D);
  static const navigationDivider = Color(0xFF344955);
  static const highlight = Color(0xFFCFEBE0);
  static const surface = Color(0xFFFFFFFF);
  static const body = Color(0xFF58687A);
  static const border = Color(0xFF8593A0);
  static const divider = Color(0xFFDCE3EA);
  static const focus = Color(0xFF12644F);
  static const disabled = Color(0xFF59697A);
  static const disabledSurface = Color(0xFFE8EDF2);
  static const success = Color(0xFF176B55);
  static const warning = Color(0xFF854A10);
  static const error = Color(0xFFB42334);
  static const information = Color(0xFF285983);
  static const applicantNotification = Color(0xFFC6273C);
  static const controlRadius = 8.0;
  static const cardRadius = 12.0;
  static const dialogRadius = 16.0;
  static const sidebarWidth = 240.0;
  static const compactSidebarWidth = 72.0;
  static const workspaceHeaderHeight = 64.0;
  static const workspaceMotion = Duration(milliseconds: 180);
  static const contentMaxWidth = 1280.0;
  static const formMaxWidth = 640.0;
  static const space4 = 4.0;
  static const space8 = 8.0;
  static const space12 = 12.0;
  static const space16 = 16.0;
  static const space20 = 20.0;
  static const space24 = 24.0;
  static const space32 = 32.0;
  static const space48 = 48.0;
  static const actionHeight = 48.0;
  static const actionGap = space8;
  static const fieldGap = space16;

  /// Semantic roles shared by the theme and numeric presentation widgets.
  static const pageHeading = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 28,
    fontWeight: FontWeight.w600,
    height: 36 / 28,
    color: heading,
  );
  static const sectionHeading = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w600,
    color: heading,
  );
  static const cardTitle = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w600,
    color: heading,
  );
  static const bodyText = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 14,
    height: 20 / 14,
    color: heading,
  );
  static const controlText = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
  );
  static const metadata = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 12,
    height: 16 / 12,
    color: body,
  );
  static const numberText = TextStyle(
    fontFamily: 'DM Mono',
    fontFamilyFallback: ['Consolas', 'monospace'],
    fontSize: 24,
    height: 32 / 24,
    fontWeight: FontWeight.w500,
    color: heading,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Layer on the inherited button geometry and retain its disabled state.
  static ButtonStyle destructiveActionStyle(BuildContext context) =>
      TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.error,
      );

  static ButtonStyle destructiveFilledActionStyle(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: colors.error,
      foregroundColor: colors.onError,
    );
  }

  static ThemeData light() => apply(ThemeData(useMaterial3: true));

  /// Preserve inherited platform, typography and accessibility configuration.
  static ThemeData apply(ThemeData base) {
    OutlineInputBorder outline(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(controlRadius),
          borderSide: BorderSide(color: color, width: width),
        );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(controlRadius),
    );
    final focusOutline = WidgetStateProperty.resolveWith<BorderSide?>((states) {
      if (states.contains(WidgetState.disabled)) {
        return const BorderSide(color: divider);
      }
      return BorderSide(
        color: states.contains(WidgetState.focused) ? focus : border,
        width: states.contains(WidgetState.focused) ? 2 : 1,
      );
    });
    return base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        primary: darkTeal,
        onPrimary: Colors.white,
        surface: Colors.white,
        onSurface: heading,
        onSurfaceVariant: secondary,
        outline: body,
        outlineVariant: divider,
        error: error,
      ),
      scaffoldBackgroundColor: background,
      dataTableTheme: DataTableThemeData(
        headingRowColor: const WidgetStatePropertyAll(background),
        headingTextStyle: controlText.copyWith(color: secondary),
        dataTextStyle: bodyText,
        dividerThickness: 1,
        horizontalMargin: space20,
        columnSpacing: space24,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        textStyle: bodyText,
      ),
      textTheme: base.textTheme
          .apply(
            fontFamily: 'Outfit',
            fontFamilyFallback: const ['Arial', 'sans-serif'],
            bodyColor: heading,
            displayColor: heading,
          )
          .copyWith(
            headlineLarge: pageHeading,
            headlineMedium: pageHeading.copyWith(fontSize: 20, height: 1.4),
            headlineSmall: pageHeading.copyWith(fontSize: 20, height: 1.4),
            titleLarge: sectionHeading,
            titleMedium: cardTitle,
            titleSmall: controlText.copyWith(
              color: heading,
              fontWeight: FontWeight.w600,
            ),
            bodyLarge: bodyText,
            bodyMedium: bodyText,
            bodySmall: metadata,
            labelLarge: controlText.copyWith(color: heading),
            labelMedium: metadata.copyWith(fontWeight: FontWeight.w500),
            labelSmall: metadata,
            displaySmall: numberText,
          ),
      cardColor: Colors.white,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      focusColor: focus.withValues(alpha: .16),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: teal100,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
            color: states.contains(WidgetState.selected) ? darkTeal : heading,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: body,
        textColor: heading,
        minVerticalPadding: 12,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: darkTeal,
        circularTrackColor: teal100,
        strokeWidth: 3,
        linearTrackColor: teal100,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: background,
        selectedColor: teal100,
        side: const BorderSide(color: divider),
        labelStyle: const TextStyle(
          fontFamily: 'Outfit',
          fontFamilyFallback: ['Arial'],
          fontSize: 12,
          color: heading,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: darkTeal,
        unselectedLabelColor: body,
        indicatorColor: darkTeal,
        dividerColor: divider,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: const BorderSide(color: divider),
        ),
      ),
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        backgroundColor: Colors.white,
        foregroundColor: heading,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        // Keep maxLength enforcement while removing Flutter's default
        // trailing character counter from inputs throughout the app.
        counterStyle: const TextStyle(fontSize: 0, height: 0),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: space12,
          vertical: 12,
        ),
        labelStyle: bodyText.copyWith(color: secondary),
        hintStyle: bodyText.copyWith(color: body),
        helperStyle: metadata,
        errorStyle: metadata.copyWith(color: error),
        helperMaxLines: 3,
        errorMaxLines: 3,
        border: outline(border),
        enabledBorder: outline(border),
        disabledBorder: outline(divider),
        focusedBorder: outline(focus, 2),
        errorBorder: outline(error),
        focusedErrorBorder: outline(error, 2),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            FilledButton.styleFrom(
              backgroundColor: darkTeal,
              foregroundColor: Colors.white,
              disabledForegroundColor: disabled,
              disabledBackgroundColor: disabledSurface,
              minimumSize: const Size(actionHeight, actionHeight),
              padding: const EdgeInsets.symmetric(
                horizontal: space20,
                vertical: space12,
              ),
              textStyle: controlText,
              shape: shape,
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) &&
                        !states.contains(WidgetState.disabled)
                    ? const BorderSide(color: teal900, width: 2)
                    : BorderSide.none,
              ),
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.disabled)) {
                  return disabledSurface;
                }
                if (states.contains(WidgetState.pressed)) return teal800;
                return states.contains(WidgetState.hovered)
                    ? teal800
                    : darkTeal;
              }),
            ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: darkTeal,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(
            horizontal: space20,
            vertical: space12,
          ),
          textStyle: controlText,
          shape: shape,
        ).copyWith(side: focusOutline),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(
              foregroundColor: darkTeal,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(
                horizontal: space16,
                vertical: space12,
              ),
              textStyle: controlText,
              shape: shape,
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.focused) &&
                        !states.contains(WidgetState.disabled)
                    ? const BorderSide(color: darkTeal, width: 2)
                    : BorderSide.none,
              ),
            ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(dialogRadius),
        ),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(dialogRadius),
          ),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      dividerTheme: const DividerThemeData(color: divider, thickness: 1),
    );
  }
}
