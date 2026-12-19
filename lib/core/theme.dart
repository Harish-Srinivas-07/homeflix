import 'package:flutter/material.dart';

abstract final class HomeflixColors {
  // Primary & Accent (Netflix Design System)
  static const Color accent = Color(0xFFE50914);
  static const Color redDark = Color(0xFF831010);
  static const Color redMuted = Color(0xFFB20710);

  // Neutral Scale
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFBCBCBC);
  static const Color textMuted = Color(0xFF808080);

  // Surface & Borders
  static const Color background = Color(0xFF141414);
  static const Color surface = Color(0xFF1F1F1F);
  static const Color surfaceElevated = Color(0xFF2D2D2D);
  static const Color moreInfoFill = Color(0xB36D6D6E);
  static const Color inputFill = Color(0xFF333333);
  static const Color inputBorder = Color(0xFF8C8C8C);
  static const Color divider = Color(0x29FFFFFF);

  // Player Tracks
  static const Color bufferTrack = Color(0x73FFFFFF);
  static const Color emptyTrack = Color(0x3DFFFFFF);

  // Semantic / Status
  static const Color matchGreen = Color(0xFF46D369);
  static const Color newBadge = Color(0xFF54B9C5);
  static const Color warning = Color(0xFFF59E0B);
}

abstract final class HomeflixTheme {
  static ThemeData dark({bool isTv = false}) {
    const colorScheme = ColorScheme.dark(
      primary: HomeflixColors.accent,
      onPrimary: HomeflixColors.textPrimary,
      secondary: HomeflixColors.accent,
      onSecondary: HomeflixColors.textPrimary,
      surface: HomeflixColors.surface,
      onSurface: HomeflixColors.textPrimary,
      error: HomeflixColors.accent,
      onError: HomeflixColors.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Manrope',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: HomeflixColors.background,
      cardColor: HomeflixColors.surface,
      dividerColor: HomeflixColors.divider,
      appBarTheme: const AppBarTheme(
        backgroundColor: HomeflixColors.background,
        foregroundColor: HomeflixColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: HomeflixColors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: HomeflixColors.background,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: 'Manrope',
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? HomeflixColors.textPrimary
                : HomeflixColors.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? HomeflixColors.textPrimary
                : HomeflixColors.textMuted,
            size: 23,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: HomeflixColors.inputFill,
        labelStyle: const TextStyle(
          color: HomeflixColors.textSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: const TextStyle(
          color: HomeflixColors.textMuted,
          fontSize: 15,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: HomeflixColors.inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: HomeflixColors.inputBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(
            color: HomeflixColors.textPrimary,
            width: 1.5,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: HomeflixColors.accent,
          foregroundColor: HomeflixColors.textPrimary,
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 24 : 20,
            vertical: isTv ? 14 : 13,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Manrope',
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: HomeflixColors.textPrimary,
          side: const BorderSide(color: HomeflixColors.inputBorder),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Manrope',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textTheme: TextTheme(
        displayLarge: TextStyle(
          fontSize: isTv ? 52 : 34,
          fontWeight: FontWeight.w700,
          height: 1.1,
          letterSpacing: -0.5,
          color: HomeflixColors.textPrimary,
        ),
        headlineLarge: TextStyle(
          fontSize: isTv ? 36 : 28,
          fontWeight: FontWeight.w700,
          height: 1.2,
          color: HomeflixColors.textPrimary,
        ),
        headlineMedium: TextStyle(
          fontSize: isTv ? 24 : 20,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: HomeflixColors.textPrimary,
        ),
        titleLarge: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: HomeflixColors.textPrimary,
        ),
        titleMedium: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          height: 1.4,
          color: HomeflixColors.textPrimary,
        ),
        bodyLarge: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w400,
          height: 1.5,
          color: HomeflixColors.textPrimary,
        ),
        bodyMedium: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.45,
          color: HomeflixColors.textSecondary,
        ),
        labelLarge: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          height: 1.3,
          letterSpacing: 0.28,
          color: HomeflixColors.textPrimary,
        ),
        bodySmall: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          height: 1.4,
          color: HomeflixColors.textSecondary,
        ),
      ),
    );
  }
}

class HomeflixMonogram extends StatelessWidget {
  const HomeflixMonogram({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(
        'assets/images/homeflix_logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

class HomeflixSplashView extends StatelessWidget {
  const HomeflixSplashView({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HomeflixMonogram(size: 112),
            SizedBox(height: 18),
            Text(
              'HomeFlix',
              style: TextStyle(
                fontFamily: 'Manrope',
                fontSize: 28,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: HomeflixColors.accent,
              ),
            ),
            SizedBox(height: 24),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: HomeflixColors.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeflixWordmark extends StatelessWidget {
  const HomeflixWordmark({
    super.key,
    this.fontSize = 24,
    this.suffix,
    this.compact = false,
  });

  final double fontSize;
  final String? suffix;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HomeflixMonogram(size: fontSize * 0.95),
        if (!compact) ...[
          const SizedBox(width: 8),
          Text(
            'HomeFlix',
            style: TextStyle(
              fontFamily: 'Manrope',
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: HomeflixColors.accent,
            ),
          ),
        ],
        if (suffix != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: HomeflixColors.surfaceElevated,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              suffix!,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: HomeflixColors.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
