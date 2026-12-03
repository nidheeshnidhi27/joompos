import 'package:flutter/material.dart';

/// JOOPAY dark midnight-indigo & electric violet-to-coral design system,
/// optimized for Sunmi / PAX Android terminals and tablets.
class AppTheme {
  // Core Midnight Indigo Surfaces
  static const Color surfaceBg = Color(0xFF120E24); // Deep midnight background
  static const Color primaryNavy = Color(0xFF1A1434); // AppBar / elevated header
  static const Color cardWhite = Color(0xFF211B3F); // Card / keypad / amount box
  static const Color surfaceElevated = Color(0xFF2B2452); // Active key / elevated surface
  static const Color borderColor = Color(0xFF473A7A); // Subtle glowing purple outline

  // Brand Accents (JOOPAY Violet -> Pink -> Coral gradient)
  static const Color primaryBlue = Color(0xFF8B5CF6); // Electric violet primary CTA
  static const Color accentViolet = Color(0xFF9B5CFF);
  static const Color accentPink = Color(0xFFEC4899);
  static const Color accentCoral = Color(0xFFFF7A59);

  // Semantic Accents (tuned for dark contrast)
  static const Color accentTeal = Color(0xFF2DD4BF); // Success / Cash / Synced
  static const Color accentAmber = Color(0xFFFBBF24); // Warning / KOT / Default star
  static const Color dangerRed = Color(0xFFFF5C7C); // Error / Delete / Clear text
  static const Color dangerSurface = Color(0xFF4A1E30); // Clear (C) key fill
  static const Color dangerBorder = Color(0xFF9E3B56); // Clear (C) key border

  // Typography
  static const Color textPrimary = Color(0xFFF8F7FF); // Crisp near-white
  static const Color textSecondary = Color(0xFFA39EC2); // Muted lavender-slate

  /// Signature JOOPAY gradient (violet -> pink -> coral) matching the amount display.
  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [accentViolet, accentPink, accentCoral],
  );

  /// Subtle midnight violet-indigo surface gradient for hero cards & banners.
  static const LinearGradient heroCardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF261E4A), Color(0xFF191335)],
  );

  /// Subtle app background gradient with a faint warm plum glow at bottom-right.
  static const LinearGradient scaffoldGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomRight,
    colors: [Color(0xFF100C21), Color(0xFF16112D), Color(0xFF23152E)],
  );

  /// Renders text with the signature JOOPAY violet-pink-coral gradient.
  static Widget gradientText(
    String text, {
    required TextStyle style,
    TextAlign? textAlign,
  }) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => accentGradient.createShader(
        Rect.fromLTWH(0, 0, bounds.width, bounds.height),
      ),
      child: Text(
        text,
        textAlign: textAlign,
        style: style.copyWith(color: Colors.white),
      ),
    );
  }

  static ThemeData get darkTheme {
    final colorScheme = const ColorScheme.dark(
      primary: primaryBlue,
      onPrimary: Colors.white,
      secondary: accentTeal,
      onSecondary: Color(0xFF0A1F1C),
      tertiary: accentCoral,
      error: dangerRed,
      onError: Colors.white,
      surface: cardWhite,
      onSurface: textPrimary,
      surfaceContainerHighest: surfaceElevated,
      outline: borderColor,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: surfaceBg,
      appBarTheme: const AppBarTheme(
        backgroundColor: primaryNavy,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
        iconTheme: IconThemeData(color: textPrimary),
      ),
      cardTheme: CardThemeData(
        color: cardWhite,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderColor, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF1E183B),
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: borderColor, width: 1),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: primaryNavy,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderColor),
        ),
        textStyle: const TextStyle(color: textPrimary, fontSize: 14),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceElevated,
        contentTextStyle: const TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderColor),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryBlue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: surfaceElevated.withValues(alpha: 0.6),
          disabledForegroundColor: textSecondary,
          minimumSize: const Size(48, 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          backgroundColor: cardWhite,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: const BorderSide(color: borderColor, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentViolet,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return primaryBlue;
            return cardWhite;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return Colors.white;
            return textSecondary;
          }),
          side: WidgetStateProperty.all(
            const BorderSide(color: borderColor, width: 1.1),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF191432),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: accentViolet, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: dangerRed),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: dangerRed, width: 1.8),
        ),
        labelStyle: const TextStyle(color: textSecondary, fontSize: 14),
        hintStyle: TextStyle(
          color: textSecondary.withValues(alpha: 0.65),
          fontSize: 14,
        ),
        prefixIconColor: textSecondary,
        suffixIconColor: textSecondary,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cardWhite,
        selectedColor: primaryBlue,
        secondarySelectedColor: primaryBlue,
        labelStyle: const TextStyle(
          color: textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        side: const BorderSide(color: borderColor),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return primaryBlue;
          return surfaceElevated;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return primaryBlue;
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(Colors.white),
        side: const BorderSide(color: borderColor, width: 1.5),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(surfaceElevated),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: borderColor,
        thickness: 1,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: textPrimary,
        iconColor: textSecondary,
      ),
    );
  }

  /// Kept as an alias so any existing callers using `AppTheme.lightTheme` inherit the JOOPAY theme.
  static ThemeData get lightTheme => darkTheme;
}

const List<int> kCategoryColorPalette = [
  0xFF9B5CFF, // Electric Violet
  0xFFEC4899, // Hot Pink
  0xFFFF7A59, // Warm Coral
  0xFF2DD4BF, // Mint Teal
  0xFF38BDF8, // Sky Blue
  0xFFFBBF24, // Amber Gold
  0xFFFF5C7C, // Rose Crimson
  0xFF6366F1, // Indigo
];

const Map<String, IconData> kCategoryIcons = {
  'category': Icons.category_rounded,
  'restaurant': Icons.restaurant_rounded,
  'local_cafe': Icons.local_cafe_rounded,
  'bakery_dining': Icons.bakery_dining_rounded,
  'shopping_basket': Icons.shopping_basket_rounded,
  'local_drink': Icons.local_drink_rounded,
  'shopping_bag': Icons.shopping_bag_rounded,
  'storefront': Icons.storefront_rounded,
  'devices': Icons.devices_rounded,
  'checkroom': Icons.checkroom_rounded,
};

IconData iconForName(String name) =>
    kCategoryIcons[name] ?? Icons.category_rounded;
