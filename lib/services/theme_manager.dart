import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SonicThemeType { dark, vibrant, retro, gaming, oled, sunset }

class SonicThemePalette {
  final SonicThemeType type;
  final String name;
  final String tagline;
  final Color background;
  final Color surface;
  final Color card;
  final Color accent;
  final Color accentSecondary;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color dynamicSurface;
  final Color dynamicSecondary;
  final Color dynamicAccent;
  final double cardRadius;
  final double thumbRadius;
  final double borderWidth;

  const SonicThemePalette({
    required this.type,
    required this.name,
    required this.tagline,
    required this.background,
    required this.surface,
    required this.card,
    required this.accent,
    required this.accentSecondary,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.dynamicSurface,
    required this.dynamicSecondary,
    required this.dynamicAccent,
    required this.cardRadius,
    required this.thumbRadius,
    required this.borderWidth,
  });

  bool get isDark => type == SonicThemeType.dark;
  bool get isGaming => name == 'Cyber Gaming';
  bool get isRetro => type == SonicThemeType.retro;
  bool get isVibrant => type == SonicThemeType.vibrant;

  List<BoxShadow> get pixelShadow => isRetro
      ? const [
          BoxShadow(
            color: Color(0xFF050507),
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ]
      : const [];

  TextStyle heading(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w800,
    double? letterSpacing,
  }) {
    if (isRetro) {
      return GoogleFonts.silkscreen(
        fontSize: (size - 3.5).clamp(11.0, 28.0),
        color: color ?? textPrimary,
        fontWeight: FontWeight.w700,
        letterSpacing: letterSpacing ?? 0.2,
      );
    }
    return GoogleFonts.plusJakartaSans(
      fontSize: size,
      color: color ?? textPrimary,
      fontWeight: weight,
      letterSpacing: letterSpacing ?? -0.5,
    );
  }

  TextStyle body(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w500,
    double? height,
  }) {
    if (isRetro) {
      return GoogleFonts.spaceMono(
        fontSize: (size - 1.5).clamp(10.0, 22.0),
        color: color ?? textPrimary,
        fontWeight: weight,
        height: height,
      );
    }
    return GoogleFonts.plusJakartaSans(
      fontSize: size,
      color: color ?? textPrimary,
      fontWeight: weight,
      height: height,
    );
  }

  TextStyle label(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w700,
  }) {
    if (isRetro) {
      return GoogleFonts.silkscreen(
        fontSize: (size - 2).clamp(9.0, 18.0),
        color: color ?? textPrimary,
        fontWeight: FontWeight.w700,
      );
    }
    return GoogleFonts.plusJakartaSans(
      fontSize: size,
      color: color ?? textPrimary,
      fontWeight: weight,
    );
  }

  BoxDecoration box({
    Color? color,
    double? radius,
    bool highlightBorder = false,
    bool glass = false,
  }) {
    if (isRetro) {
      return BoxDecoration(
        color: color ?? card,
        borderRadius: BorderRadius.zero,
        border: Border(
          top: BorderSide(
            color: highlightBorder ? accent : const Color(0xFF5A5F70),
            width: borderWidth,
          ),
          left: BorderSide(
            color: highlightBorder ? accent : const Color(0xFF5A5F70),
            width: borderWidth,
          ),
          right: BorderSide(
            color: highlightBorder ? accent : border,
            width: borderWidth,
          ),
          bottom: BorderSide(
            color: highlightBorder ? accent : border,
            width: borderWidth,
          ),
        ),
        boxShadow: pixelShadow,
      );
    }

    if (isVibrant) {
      // Automatically swap milky translucent white overlays to crisp solid sapphire cards
      final bool isMilkyWhite = color != null &&
          color.r > 0.98 &&
          color.g > 0.98 &&
          color.b > 0.98 &&
          color.a < 0.30;
      final resolvedColor = (color == null || isMilkyWhite) ? card : color;

      return BoxDecoration(
        color: resolvedColor,
        borderRadius: BorderRadius.circular(radius ?? cardRadius),
        border: Border.all(
          color: highlightBorder
              ? accent.withValues(alpha: 0.90)
              : accentSecondary.withValues(alpha: 0.28),
          width: highlightBorder ? 1.5 : 1.0,
        ),
      );
    }

    // Pure OLED Dark
    return BoxDecoration(
      color: color ?? card,
      borderRadius: BorderRadius.circular(radius ?? cardRadius),
      border: Border.all(
        color: highlightBorder
            ? Colors.white.withValues(alpha: 0.45)
            : Colors.white.withValues(alpha: glass ? 0.08 : 0.05),
        width: 1.0,
      ),
    );
  }
}

class ThemeManager extends ChangeNotifier {
  String get themeKey => currentType.name;

  void setThemeByKey(String key) {
    switch (key) {
      case 'dark':
        setTheme(SonicThemeType.dark);
        return;
      case 'vibrant':
        setTheme(SonicThemeType.vibrant);
        return;
      case 'retro':
        setTheme(SonicThemeType.retro);
        return;
      case 'gaming':
        setTheme(SonicThemeType.gaming);
        return;
      case 'oled':
        setTheme(SonicThemeType.oled);
        return;
      case 'sunset':
        setTheme(SonicThemeType.sunset);
        return;
      default:
        return;
    }
  }

  static final ThemeManager instance = ThemeManager._internal();
  ThemeManager._internal();

  static const String _prefKey = 'sonic_theme_v3';
  SonicThemeType _current = SonicThemeType.dark;

  // High-definition Electric Sapphire + Ocean Azure + Razor Cyan
  Color _extractedPrimary = const Color(0xFF12397A);
  Color _extractedSecondary = const Color(0xFF0284C7);
  Color _extractedAccent = const Color(0xFF00E5FF);

  final Map<String, ({Color primary, Color secondary, Color accent})>
      _colorCache = {};
  String? _lastUrl;

  SonicThemeType get currentType => _current;
  SonicThemePalette get palette => paletteFor(_current);

  SonicThemePalette paletteFor(SonicThemeType type) {
    switch (type) {
      case SonicThemeType.dark:
        return const SonicThemePalette(
          type: SonicThemeType.dark,
          name: 'Dark',
          tagline: 'Pure OLED pitch-black & crisp monochrome studio UI',
          background: Color(0xFF000000),
          surface: Color(0xFF101012),
          card: Color(0xFF18181B),
          accent: Color(0xFFFFFFFF),
          accentSecondary: Color(0xFFA1A1AA),
          textPrimary: Color(0xFFFFFFFF),
          textSecondary: Color(0xFF8E8E93),
          border: Color(0xFF27272A),
          dynamicSurface: Color(0xFF141416),
          dynamicSecondary: Color(0xFF0A0A0C),
          dynamicAccent: Color(0xFFFFFFFF),
          cardRadius: 14,
          thumbRadius: 10,
          borderWidth: 1.0,
        );
      case SonicThemeType.gaming:
        return const SonicThemePalette(
          type: SonicThemeType.dark,
          name: 'Cyber Gaming',
          tagline: 'Pure OLED pitch-black & crisp monochrome studio UI',
          background: const Color(0xFF06080D),
          surface: const Color(0xFF0E131F),
          card: const Color(0xFF141B2D),
          accent: const Color(0xFF00FF88),
          accentSecondary: const Color(0xFFFF2A85),
          textPrimary: const Color(0xFFF4F8FF),
          textSecondary: const Color(0xFF8EA2C8),
          border: const Color(0xFF00FF88),
          dynamicSurface: const Color(0xFF0D2822),
          dynamicSecondary: const Color(0xFF280D24),
          dynamicAccent: Color(0xFFFFFFFF),
          cardRadius: 14,
          thumbRadius: 10,
          borderWidth: 1.0,
        );
      case SonicThemeType.oled:
        return const SonicThemePalette(
          type: SonicThemeType.dark,
          name: 'Midnight OLED',
          tagline: 'Pure OLED pitch-black & crisp monochrome studio UI',
          background: const Color(0xFF000000),
          surface: const Color(0xFF0B0D10),
          card: const Color(0xFF12161C),
          accent: const Color(0xFF38BDF8),
          accentSecondary: const Color(0xFF818CF8),
          textPrimary: const Color(0xFFFFFFFF),
          textSecondary: const Color(0xFF8B98A9),
          border: const Color(0xFF1E293B),
          dynamicSurface: const Color(0xFF0A1929),
          dynamicSecondary: const Color(0xFF11132B),
          dynamicAccent: Color(0xFFFFFFFF),
          cardRadius: 14,
          thumbRadius: 10,
          borderWidth: 1.0,
        );
      case SonicThemeType.sunset:
        return const SonicThemePalette(
          type: SonicThemeType.dark,
          name: 'Sunset Lo-Fi',
          tagline: 'Pure OLED pitch-black & crisp monochrome studio UI',
          background: const Color(0xFF120B18),
          surface: const Color(0xFF1D1326),
          card: const Color(0xFF271934),
          accent: const Color(0xFFFFB74D),
          accentSecondary: const Color(0xFFFF6B8B),
          textPrimary: const Color(0xFFFFF8F2),
          textSecondary: const Color(0xFFC4A9CE),
          border: const Color(0xFF3E2852),
          dynamicSurface: const Color(0xFF351932),
          dynamicSecondary: const Color(0xFF3A2218),
          dynamicAccent: Color(0xFFFFFFFF),
          cardRadius: 14,
          thumbRadius: 10,
          borderWidth: 1.0,
        );
      case SonicThemeType.vibrant:
        return SonicThemePalette(
          type: SonicThemeType.vibrant,
          name: 'Vibrant',
          tagline: 'High-definition royal sapphire & electric cyan',
          background: const Color(0xFF061124),
          surface: const Color(0xFF0C1E3D),
          card: const Color(0xFF11284F),
          accent: _extractedAccent,
          accentSecondary: const Color(0xFF38BDF8),
          textPrimary: Colors.white,
          textSecondary: const Color(0xFF93C5FD),
          border: const Color(0x4738BDF8),
          dynamicSurface: _extractedPrimary,
          dynamicSecondary: _extractedSecondary,
          dynamicAccent: _extractedAccent,
          cardRadius: 16,
          thumbRadius: 11,
          borderWidth: 1.0,
        );
      case SonicThemeType.retro:
        return const SonicThemePalette(
          type: SonicThemeType.retro,
          name: 'Retro',
          tagline: '80s Hi-Fi deck, pixel UI, CRT scanlines & VU meters',
          background: Color(0xFF0E0F12),
          surface: Color(0xFF17191E),
          card: Color(0xFF20232A),
          accent: Color(0xFFFF9F1C),
          accentSecondary: Color(0xFF2EE59D),
          textPrimary: Color(0xFFF4F0E6),
          textSecondary: Color(0xFFA39E93),
          border: Color(0xFF3E424E),
          dynamicSurface: Color(0xFF20232A),
          dynamicSecondary: Color(0xFF14161B),
          dynamicAccent: Color(0xFFFF9F1C),
          cardRadius: 0,
          thumbRadius: 0,
          borderWidth: 2.0,
        );
    }
  }

  ThemeData get materialTheme {
    final p = palette;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: p.background,
      colorScheme: ColorScheme.dark(
        primary: p.accent,
        secondary: p.accentSecondary,
        surface: p.surface,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: p.textPrimary,
        elevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.surface,
        contentTextStyle: p.body(13, color: p.textPrimary),
      ),
    );
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefKey);
    if (saved != null) {
      for (final t in SonicThemeType.values) {
        if (t.name == saved) {
          _current = t;
          break;
        }
      }
    }
    notifyListeners();
  }

  Future<void> setTheme(SonicThemeType type) async {
    if (_current == type) return;
    _current = type;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, type.name);
  }

  /// Subtle cool-spectrum tinting (192° cyan -> 228° cobalt) so Vibrant always stays crisp & HD
  Future<void> updateArtworkColor(String imageUrl) async {
    if (imageUrl.isEmpty || imageUrl == _lastUrl) return;
    _lastUrl = imageUrl;

    final cached = _colorCache[imageUrl];
    if (cached != null) {
      _extractedPrimary = cached.primary;
      _extractedSecondary = cached.secondary;
      _extractedAccent = cached.accent;
      notifyListeners();
      return;
    }

    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: CachedNetworkImageProvider(imageUrl),
        brightness: Brightness.dark,
      ).timeout(const Duration(seconds: 4));

      final hsl = HSLColor.fromColor(scheme.primary);
      // Map any cover smoothly into crisp royal-blue / ocean-cyan range (196°..228°)
      final coolHue = (hsl.hue >= 185 && hsl.hue <= 235)
          ? hsl.hue
          : 212.0 + ((hsl.hue % 36.0) - 18.0) * 0.5;
      final secondaryHue = (coolHue - 14.0).clamp(188.0, 220.0);

      final richPrimary =
          HSLColor.fromAHSL(1.0, coolHue, 0.78, 0.27).toColor();
      final richSecondary =
          HSLColor.fromAHSL(1.0, secondaryHue, 0.90, 0.39).toColor();
      final brightAccent =
          HSLColor.fromAHSL(1.0, (secondaryHue - 10.0).clamp(182.0, 200.0), 1.0, 0.54)
              .toColor();

      _colorCache[imageUrl] = (
        primary: richPrimary,
        secondary: richSecondary,
        accent: brightAccent,
      );

      if (_lastUrl == imageUrl) {
        _extractedPrimary = richPrimary;
        _extractedSecondary = richSecondary;
        _extractedAccent = brightAccent;
        notifyListeners();
      }
    } catch (_) {}
  }
}
