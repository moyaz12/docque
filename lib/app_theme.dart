import 'package:flutter/material.dart';
import 'app_motion.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

// Black system chrome is limited to the launch intro.
final ValueNotifier<bool> launchIntroActive = ValueNotifier<bool>(true);

/// One palette for patient screens, staff screens and system chrome.
abstract final class AppColors {
  static const brand = Color(0xFF78CDE2);
  static const brandInk = Color(0xFF17647A);
  static const ink = Color(0xFF153544);
  static const muted = Color(0xFF546E7A);
  static const canvas = Color(0xFFF5FAFC);
  static const tint = Color(0xFFE7F5FA);
  static const border = Color(0xFFDCEAF0);
  static const night = Color(0xFF101E27);
  static const nightSurface = Color(0xFF192D39);
  static const chrome = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
  );
}

ThemeData docQueTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.brand,
    brightness: brightness,
  ).copyWith(
    primary: dark ? AppColors.brand : AppColors.brandInk,
    onPrimary: dark ? AppColors.ink : Colors.white,
    primaryContainer: AppColors.brand,
    onPrimaryContainer: AppColors.ink,
    secondary: dark ? AppColors.brand : AppColors.brandInk,
    surface: dark ? AppColors.nightSurface : Colors.white,
    onSurface: dark ? const Color(0xFFE6F1F6) : AppColors.ink,
    onSurfaceVariant: dark ? const Color(0xFFADC2CE) : AppColors.muted,
    outlineVariant: dark ? const Color(0xFF304956) : AppColors.border,
  );
  final text = GoogleFonts.dmSansTextTheme(ThemeData(brightness: brightness).textTheme)
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  final rounded = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  return ThemeData(
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      ...(const PageTransitionsTheme()).builders,
      TargetPlatform.android: const DocQuePageTransitions(),
      TargetPlatform.windows: const DocQuePageTransitions(),
      TargetPlatform.linux: const DocQuePageTransitions(),
      TargetPlatform.fuchsia: const DocQuePageTransitions(),
    }),
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? AppColors.night : AppColors.canvas,
    cardColor: scheme.surface,
    cardTheme: CardThemeData(color: scheme.surface, surfaceTintColor: Colors.transparent,
      elevation: 0, margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant))),
    listTileTheme: ListTileThemeData(iconColor: scheme.primary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6)),
    chipTheme: ChipThemeData(backgroundColor: dark ? AppColors.nightSurface : AppColors.tint,
      selectedColor: AppColors.brand.withValues(alpha: dark ? .28 : .5),
      side: BorderSide.none, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      labelStyle: TextStyle(fontSize: 12, color: scheme.onSurface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    textTheme: text.copyWith(
      headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.6),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 15, height: 1.45),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, height: 1.45),
      bodySmall: text.bodySmall?.copyWith(fontSize: 12, height: 1.4),
    ),
    appBarTheme: AppBarTheme(
      toolbarHeight: 60,
      titleTextStyle: GoogleFonts.dmSans(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink),
      backgroundColor: AppColors.brand,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: AppColors.chrome,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ElevatedButton.styleFrom(
      backgroundColor: AppColors.brand, foregroundColor: AppColors.ink,
      disabledForegroundColor: dark ? const Color(0xFFADC2CE) : AppColors.muted,
      disabledBackgroundColor: dark ? const Color(0xFF304956) : AppColors.border,
      elevation: 0, minimumSize: const Size(48, 52),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      textStyle: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700),
      shape: rounded,
    )),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      backgroundColor: AppColors.brand, foregroundColor: AppColors.ink,
      minimumSize: const Size(48, 52), shape: rounded,
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      foregroundColor: scheme.primary, side: BorderSide(color: scheme.outlineVariant),
      minimumSize: const Size(48, 50), shape: rounded,
    )),
    inputDecorationTheme: InputDecorationTheme(
      hintStyle: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
      filled: true, fillColor: dark ? AppColors.nightSurface : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.primary, width: 1.5)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface, showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating, backgroundColor: AppColors.ink,
      contentTextStyle: GoogleFonts.dmSans(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.brandInk),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? AppColors.ink : null),
      trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? AppColors.brand : null),
    ),
  );
}

/// Paint behind the OS status icons, including on Android edge-to-edge layouts.
/// This does not change safe-area padding or intercept touches.
class DocQueChrome extends StatelessWidget {
  final Widget child;
  const DocQueChrome({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.viewPaddingOf(context).top;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<bool>(valueListenable: launchIntroActive,
      builder: (context, intro, _) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: intro ? const SystemUiOverlayStyle(
          statusBarColor: Colors.black, statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark, systemNavigationBarColor: Colors.black,
          systemNavigationBarIconBrightness: Brightness.light)
          : AppColors.chrome.copyWith(systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark),
        child: Stack(fit: StackFit.expand, children: [
          child,
          if (top > 0) Positioned(top: 0, left: 0, right: 0, height: top,
            child: IgnorePointer(child: ColoredBox(color: intro ? Colors.black : AppColors.brand))),
        ]),
      ),
    );
  }
}
