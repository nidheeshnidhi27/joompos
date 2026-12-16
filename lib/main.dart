import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'login_screen.dart';
import 'screens/pay_screen.dart';

const AssetImage kLogoAsset = AssetImage('assets/logo/joopay_logo.png');
const int kLogoCacheHeight = 1200;

class AppColors {
  static const Color bgDarkStart = Color(0xFF0B081A);
  static const Color bgDarkMid = Color(0xFF150E30);
  static const Color bgDarkEnd = Color(0xFF1A0F2E);

  static const Color surfaceCard = Color(0xFF1A1635);
  static const Color surfaceCardAlt = Color(0xFF221B45);
  static const Color surfaceElevated = Color(0xFF2A2255);

  static const Color primaryPurple = Color(0xFF9333EA);
  static const Color primaryPurpleDark = Color(0xFF7C3AED);
  static const Color primaryPurpleDarker = Color(0xFF6D28D9);
  static const Color accentOrange = Color(0xFFFB923C);
  static const Color accentPink = Color(0xFFEC4899);

  static const Color successGreen = Color(0xFF22C55E);
  static const Color warningYellow = Color(0xFFF59E0B);
  static const Color dangerRed = Color(0xFFEF4444);
  static const Color infoBlue = Color(0xFF3B82F6);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFE2E8F0);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color textDim = Color(0xFF64748B);

  static const Color borderPurple = Color(0xFF4C1D95);
  static const Color borderLight = Color(0xFF4B5563);

  static const Color keypadLight = Color(0xFF2D2658);
  static const Color keypadAlt = Color(0xFF251E4A);

  static const List<Color> primaryGradient = [
    Color(0xFF9333EA),
    Color(0xFFA855F7),
    Color(0xFFEC4899),
    Color(0xFFFB923C),
  ];

  static const List<Color> bgGradient = [
    Color(0xFF0B081A),
    Color(0xFF120C2A),
    Color(0xFF1A0F2E),
    Color(0xFF1A0C20),
  ];

  static const List<Color> cardGradient = [
    Color(0xFF1A1635),
    Color(0xFF221B45),
  ];

  static const List<Color> menuButtonGradient = [
    Color(0xFF2D1B69),
    Color(0xFF4C1D95),
    Color(0xFF5B21B6),
  ];
}

class AppGradients {
  static const LinearGradient backgroundGradient = LinearGradient(
    colors: AppColors.bgGradient,
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient primaryButtonGradient = LinearGradient(
    colors: AppColors.primaryGradient,
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient cardSurfaceGradient = LinearGradient(
    colors: AppColors.cardGradient,
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient menuButtonGradient = LinearGradient(
    colors: AppColors.menuButtonGradient,
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const RadialGradient purpleGlowGradient = RadialGradient(
    center: Alignment.topLeft,
    radius: 0.8,
    colors: [Color(0x409333EA), Color(0x009333EA)],
  );
}

class AppTheme {
  static ThemeData buildDarkTheme() {
    const primary = AppColors.primaryPurple;
    const secondary = AppColors.accentOrange;
    const surface = AppColors.surfaceCard;

    final base = ThemeData.dark(useMaterial3: true);
    final colorScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.dark,
      primary: primary,
      onPrimary: Colors.white,
      secondary: secondary,
      onSecondary: Colors.white,
      surface: surface,
      onSurface: AppColors.textPrimary,
      error: AppColors.dangerRed,
      onError: Colors.white,
    );

    return base.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.bgDarkStart,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: AppColors.textPrimary,
        centerTitle: true,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
      ),
      cardTheme: const CardThemeData(
        color: AppColors.surfaceCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
          side: BorderSide(color: AppColors.borderPurple, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceCardAlt,
        labelStyle: const TextStyle(color: AppColors.textMuted),
        hintStyle: const TextStyle(color: AppColors.textDim),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.borderPurple),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.borderPurple, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: AppColors.primaryPurple,
            width: 2,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppColors.dangerRed, width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          side: const BorderSide(color: AppColors.borderPurple, width: 1),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.primaryPurple),
      ),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w800,
        ),
        headlineMedium: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w800,
        ),
        headlineSmall: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w700,
        ),
        titleLarge: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w700,
        ),
        titleMedium: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        titleSmall: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: TextStyle(color: AppColors.textSecondary),
        bodyMedium: TextStyle(color: AppColors.textSecondary),
        bodySmall: TextStyle(color: AppColors.textMuted),
        labelLarge: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.borderPurple,
        thickness: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surfaceElevated,
        contentTextStyle: const TextStyle(color: AppColors.textPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
          side: BorderSide(color: AppColors.borderPurple),
        ),
        titleTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 20,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surfaceCardAlt,
        selectedColor: AppColors.primaryPurple,
        labelStyle: const TextStyle(color: AppColors.textPrimary),
        secondaryLabelStyle: const TextStyle(color: AppColors.textPrimary),
        disabledColor: AppColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppColors.borderPurple),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.primaryPurple,
        linearTrackColor: AppColors.surfaceCardAlt,
        circularTrackColor: AppColors.surfaceCardAlt,
      ),
      iconTheme: const IconThemeData(color: AppColors.textSecondary),
    );
  }
}

class GradientText extends StatelessWidget {
  final String text;
  final List<Color> colors;
  final TextStyle? style;
  final Gradient gradient;
  final TextAlign? textAlign;

  const GradientText(
    this.text, {
    Key? key,
    this.colors = AppColors.primaryGradient,
    this.style,
    Gradient? gradient,
    this.textAlign,
  }) : gradient =
           gradient ??
           const LinearGradient(
             colors: AppColors.primaryGradient,
             begin: Alignment.topLeft,
             end: Alignment.bottomRight,
           ),
       super(key: key);

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (bounds) => gradient.createShader(bounds),
      child: Text(
        text,
        style: (style ?? const TextStyle()).copyWith(color: Colors.white),
        textAlign: textAlign,
      ),
    );
  }
}

class GradientElevatedButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final Gradient gradient;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final List<BoxShadow>? boxShadow;

  const GradientElevatedButton({
    Key? key,
    required this.onPressed,
    required this.child,
    this.gradient = AppGradients.primaryButtonGradient,
    this.borderRadius = 16,
    this.padding,
    this.width,
    this.height,
    this.boxShadow,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDisabled = onPressed == null;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: isDisabled
            ? LinearGradient(
                colors: [
                  AppColors.surfaceElevated.withOpacity(0.5),
                  AppColors.surfaceCardAlt.withOpacity(0.5),
                ],
              )
            : gradient,
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: isDisabled
            ? null
            : (boxShadow ??
                  [
                    BoxShadow(
                      color: AppColors.primaryPurple.withOpacity(0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ]),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(borderRadius),
          onTap: onPressed,
          child: Padding(
            padding:
                padding ??
                const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Center(
              widthFactor: width == null ? 1 : null,
              heightFactor: height == null ? 1 : null,
              child: DefaultTextStyle(
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GradientBackground extends StatelessWidget {
  final Widget? child;
  final bool showGlow;

  const GradientBackground({Key? key, this.child, this.showGlow = true})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: AppGradients.backgroundGradient,
      ),
      child: Stack(
        children: [
          if (showGlow)
            Positioned(
              top: -100,
              left: -100,
              child: Container(
                width: 400,
                height: 400,
                decoration: const BoxDecoration(
                  gradient: AppGradients.purpleGlowGradient,
                ),
              ),
            ),
          if (showGlow)
            Positioned(
              bottom: -100,
              right: -80,
              child: Container(
                width: 360,
                height: 360,
                decoration: const RadialGradient(
                  center: Alignment.bottomRight,
                  radius: 0.9,
                  colors: [Color(0x30FB923C), Color(0x00FB923C)],
                ).boxDecoration(),
              ),
            ),
          if (child != null) Positioned.fill(child: child!),
        ],
      ),
    );
  }
}

extension GradientToBoxDecoration on Gradient {
  BoxDecoration boxDecoration() => BoxDecoration(gradient: this);
}

void main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final token = prefs.getString('access_token') ?? '';
  runApp(ProviderScope(child: MyApp(startToken: token)));
}

class MyApp extends StatelessWidget {
  final String startToken;
  const MyApp({Key? key, required this.startToken}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JOOMPOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.buildDarkTheme(),
      darkTheme: AppTheme.buildDarkTheme(),
      themeMode: ThemeMode.dark,
      home: startToken.isNotEmpty
          ? PayScreen(token: startToken)
          : const LoginScreen(),
    );
  }
}
