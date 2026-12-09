import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/audio_manager.dart';
import '../services/sonic_dj_engine.dart';
import '../services/theme_manager.dart';
import 'retro_widgets.dart';

/// Full-screen background atmosphere unique to each theme (placed in MainShell & PlayerScreen)
class SonicThemeAtmosphereOverlay extends StatelessWidget {
  final String themeKey;
  final SonicThemePalette p;

  const SonicThemeAtmosphereOverlay({
    super.key,
    required this.themeKey,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    switch (themeKey) {
      case 'retro':
        return const RetroScanlinesOverlay(opacity: 0.09);

      case 'gaming':
        return IgnorePointer(
          child: CustomPaint(
            painter: _CyberGridHudPainter(
              primary: p.accent,
              secondary: p.accentSecondary,
            ),
            size: Size.infinite,
          ),
        );

      case 'sunset':
        return IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.75, -0.82),
                    radius: 1.15,
                    colors: [
                      p.accent.withValues(alpha: 0.16),
                      p.accentSecondary.withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.42, 1.0],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      p.accentSecondary.withValues(alpha: 0.06),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

      case 'vibrant':
        return IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                top: -80,
                left: -60,
                child: Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        p.accent.withValues(alpha: 0.24),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 90,
                right: -70,
                child: Container(
                  width: 280,
                  height: 280,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        p.accentSecondary.withValues(alpha: 0.22),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case 'oled':
        return IgnorePointer(
          child: Align(
            alignment: Alignment.topCenter,
            child: Container(
              height: 1.2,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    p.accent.withValues(alpha: 0.55),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        );

      default:
        return const SizedBox.shrink();
    }
  }
}

class _CyberGridHudPainter extends CustomPainter {
  final Color primary;
  final Color secondary;

  const _CyberGridHudPainter({required this.primary, required this.secondary});

  @override
  void paint(Canvas canvas, Size s) {
    final gridPaint = Paint()
      ..color = primary.withValues(alpha: 0.045)
      ..strokeWidth = 0.8;

    const step = 36.0;
    for (double x = 0; x < s.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, s.height), gridPaint);
    }
    for (double y = 0; y < s.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(s.width, y), gridPaint);
    }

    // Subtle RGB corner HUD accents
    final cornerA = Paint()
      ..color = primary.withValues(alpha: 0.45)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;
    final cornerB = Paint()
      ..color = secondary.withValues(alpha: 0.45)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;

    const pad = 10.0;
    const len = 18.0;
    canvas.drawPath(
      Path()
        ..moveTo(pad, pad + len)
        ..lineTo(pad, pad)
        ..lineTo(pad + len, pad),
      cornerA,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s.width - pad - len, pad)
        ..lineTo(s.width - pad, pad)
        ..lineTo(s.width - pad, pad + len),
      cornerB,
    );
  }

  @override
  bool shouldRepaint(covariant _CyberGridHudPainter old) =>
      old.primary != primary || old.secondary != secondary;
}

/// Structurally unique Home Hero Deck for each non-retro theme
class SonicThemeHomeDeck extends StatefulWidget {
  final String themeKey;
  final SonicThemePalette p;

  const SonicThemeHomeDeck({
    super.key,
    required this.themeKey,
    required this.p,
  });

  static String headerTag(String themeKey, String fallbackGreeting) {
    switch (themeKey) {
      case 'retro':
        return 'HI-FI DECK // CH-01';
      case 'gaming':
        return 'HUD // 144HZ ESPORTS';
      case 'sunset':
        return 'SIDE A • LO-FI LOUNGE';
      case 'oled':
        return 'SONIC // PURE AMOLED';
      case 'vibrant':
        return 'AURORA STAGE';
      default:
        return fallbackGreeting;
    }
  }

  @override
  State<SonicThemeHomeDeck> createState() => _SonicThemeHomeDeckState();
}

class _SonicThemeHomeDeckState extends State<SonicThemeHomeDeck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
  }

  @override
  void dispose() {
    _spinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AudioManager.instance,
        SonicDjEngine.instance,
      ]),
      builder: (context, _) {
        final audio = AudioManager.instance;
        final dj = SonicDjEngine.instance;
        final p = widget.p;

        switch (widget.themeKey) {
          case 'gaming':
            return _buildGamingCockpit(audio, dj, p);
          case 'sunset':
            return _buildSunsetTurntableCard(audio, dj, p);
          case 'oled':
            return _buildOledHairlineStrip(audio, dj, p);
          case 'vibrant':
            return _buildVibrantAuroraCard(audio, dj, p);
          default:
            return const SizedBox.shrink();
        }
      },
    );
  }

  /// CYBER GAMING: Chamfered RGB Esports Audio Cockpit
  Widget _buildGamingCockpit(
    AudioManager audio,
    SonicDjEngine dj,
    SonicThemePalette p,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surface.withValues(alpha: 0.94),
          border: Border.all(color: p.accent, width: 1.6),
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: 0.18),
              blurRadius: 18,
            ),
            BoxShadow(
              color: p.accentSecondary.withValues(alpha: 0.14),
              blurRadius: 22,
              offset: const Offset(5, 5),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  color: audio.player.playing ? p.accent : p.accentSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  audio.player.playing ? 'COMBAT AUDIO // LIVE' : 'HUD // STANDBY',
                  style: p.label(10, color: p.accent),
                ),
                const Spacer(),
                Text(
                  '320K • LOW LATENCY',
                  style: p.label(9.5, color: p.accentSecondary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 2.5,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [p.accent, const Color(0xFF00D4FF), p.accentSecondary],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      audio.startPersonalizedDj(moodId: 'gaming');
                    },
                    child: Container(
                      height: 42,
                      decoration: BoxDecoration(
                        color: p.accent,
                        border: Border.all(color: Colors.white, width: 1),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.bolt_rounded, color: Colors.black, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            'CLUTCH DJ',
                            style: p.label(11.5, color: Colors.black),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      audio.setCrossfadeSeconds(audio.crossfadeSeconds > 0 ? 0 : 5);
                    },
                    child: Container(
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        border: Border.all(color: p.accentSecondary, width: 1.4),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.tune_rounded, color: p.accentSecondary, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            audio.crossfadeSeconds > 0
                                ? 'MIX ${audio.crossfadeSeconds}S ON'
                                : 'MIX DECK OFF',
                            style: p.label(11, color: p.accentSecondary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// SUNSET LO-FI: Spinning Vinyl Lounge Showcase
  Widget _buildSunsetTurntableCard(
    AudioManager audio,
    SonicDjEngine dj,
    SonicThemePalette p,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              p.accent.withValues(alpha: 0.22),
              p.surface,
              p.accentSecondary.withValues(alpha: 0.20),
            ],
          ),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: p.accent.withValues(alpha: 0.42), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: p.accentSecondary.withValues(alpha: 0.16),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            RotationTransition(
              turns: _spinCtrl,
              child: Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    colors: [
                      Color(0xFF332140),
                      Color(0xFF0E0814),
                      Color(0xFF23162E),
                      Color(0xFF09050D),
                    ],
                  ),
                  border: Border.all(color: p.accent, width: 1.8),
                ),
                child: Center(
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: p.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.background, width: 4),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('33⅓ RPM • GOLDEN HOUR', style: p.label(9.5, color: p.accent)),
                  const SizedBox(height: 3),
                  Text(
                    'Spin a Late Night Vinyl Mix',
                    style: p.heading(16, color: p.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      for (final item in const [('chill', 'Chill'), ('drive', 'Drive'), ('personal', 'My Mix')])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              audio.startPersonalizedDj(moodId: item.$1);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: audio.isDjMode && dj.activeMoodId == item.$1
                                    ? p.accent
                                    : p.card,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                item.$2,
                                style: p.label(
                                  10,
                                  color: audio.isDjMode && dj.activeMoodId == item.$1
                                      ? Colors.black
                                      : p.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// MIDNIGHT OLED: Pure #000000 Zero-Fill Hairline Strip
  Widget _buildOledHairlineStrip(
    AudioManager audio,
    SonicDjEngine dj,
    SonicThemePalette p,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border(
            top: BorderSide(color: Colors.white.withValues(alpha: 0.20), width: 0.8),
            bottom: BorderSide(color: Colors.white.withValues(alpha: 0.20), width: 0.8),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PURE BLACK • ZERO GLARE', style: p.label(9.5, color: p.accent)),
                  const SizedBox(height: 4),
                  Text(
                    dj.currentReason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: p.body(13, color: Colors.white),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                audio.startPersonalizedDj(moodId: 'personal');
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.accent, width: 1.2),
                ),
                child: Text('PLAY DJ', style: p.label(11, color: p.accent)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// DYNAMIC VIBRANT: Frosted Translucent Aurora Glass Card
  Widget _buildVibrantAuroraCard(
    AudioManager audio,
    SonicDjEngine dj,
    SonicThemePalette p,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.24), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: 0.24),
              blurRadius: 28,
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [p.accent, p.accentSecondary]),
              ),
              child: const Icon(Icons.auto_awesome_rounded, color: Colors.black, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('AURORA PERSONAL MIX', style: p.label(10, color: p.accent)),
                  const SizedBox(height: 2),
                  Text(
                    dj.currentReason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: p.body(13.5, color: Colors.white, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              onTap: () {
                HapticFeedback.mediumImpact();
                audio.startPersonalizedDj(moodId: 'personal');
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [p.accent, p.accentSecondary]),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('MIX', style: p.label(11.5, color: Colors.black)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Theme-distinct top bar label for PlayerScreen
class SonicThemedPlayerHeader extends StatelessWidget {
  final String themeKey;
  final String subtitle;
  final bool isDjMode;
  final SonicThemePalette p;

  const SonicThemedPlayerHeader({
    super.key,
    required this.themeKey,
    required this.subtitle,
    required this.isDjMode,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    switch (themeKey) {
      case 'gaming':
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: 0.14),
                border: Border.all(color: p.accent.withValues(alpha: 0.7)),
              ),
              child: Text(
                isDjMode ? 'AI-DJ // COMBAT MIX' : 'HUD // 144HZ AUDIO',
                style: p.label(9.5, color: p.accent),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: p.body(11, color: p.textSecondary, weight: FontWeight.w700),
            ),
          ],
        );

      case 'sunset':
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isDjMode ? 'VINYL DJ • WARM MIX' : 'SIDE A  •  33⅓ RPM',
              style: p.label(10, color: p.accent),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: p.body(12.5, color: p.textPrimary, weight: FontWeight.w600),
            ),
          ],
        );

      case 'oled':
        return Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: p.label(11, color: p.textSecondary),
        );

      case 'vibrant':
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
          ),
          child: Text(
            isDjMode ? 'AURORA DJ • $subtitle' : subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: p.label(10.5, color: p.textPrimary),
          ),
        );

      default:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isDjMode ? 'SONIC PERSONAL DJ' : 'NOW PLAYING',
              style: p.label(9.5, color: p.textSecondary),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: p.body(12, color: p.textPrimary, weight: FontWeight.w600),
            ),
          ],
        );
    }
  }
}

/// Theme-distinct Play / Pause trigger button
class SonicThemedPlayButton extends StatelessWidget {
  final String themeKey;
  final bool isPlaying;
  final bool isLoading;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const SonicThemedPlayButton({
    super.key,
    required this.themeKey,
    required this.isPlaying,
    required this.isLoading,
    required this.p,
    required this.onTap,
  });

  Widget _icon(Color color, double size) {
    if (isLoading) {
      return SizedBox(
        width: size * 0.62,
        height: size * 0.62,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: color),
      );
    }
    return Icon(
      isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      color: color,
      size: size,
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (themeKey) {
      case 'gaming':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: SizedBox(
            width: 72,
            height: 72,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Transform.rotate(
                  angle: pi / 4,
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [p.accent, const Color(0xFF00D4FF)],
                      ),
                      border: Border.all(color: Colors.white, width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: p.accent.withValues(alpha: 0.55),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                        BoxShadow(
                          color: p.accentSecondary.withValues(alpha: 0.45),
                          blurRadius: 18,
                          offset: const Offset(4, 4),
                        ),
                      ],
                    ),
                  ),
                ),
                _icon(Colors.black, 34),
              ],
            ),
          ),
        );

      case 'sunset':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 96,
            height: 60,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [p.accent, p.accentSecondary]),
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.38),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Center(child: _icon(Colors.black, 36)),
          ),
        );

      case 'oled':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: Colors.black,
              shape: BoxShape.circle,
              border: Border.all(
                color: isPlaying ? p.accent : Colors.white,
                width: 1.8,
              ),
            ),
            child: Center(child: _icon(isPlaying ? p.accent : Colors.white, 34)),
          ),
        );

      case 'vibrant':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  Colors.white.withValues(alpha: 0.95),
                  p.accent.withValues(alpha: 0.85),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.5),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.55),
                  blurRadius: 26,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Center(child: _icon(Colors.black, 36)),
          ),
        );

      case 'retro':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(
              color: p.accent,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [
                BoxShadow(color: p.accent.withValues(alpha: 0.35), blurRadius: 12),
              ],
            ),
            child: Center(child: _icon(Colors.black, 34)),
          ),
        );

      default:
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 68,
            height: 68,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Center(child: _icon(Colors.black, 36)),
          ),
        );
    }
  }
}

/// Theme-distinct Progress Slider
class SonicThemedProgressSlider extends StatelessWidget {
  final String themeKey;
  final double value;
  final double max;
  final SonicThemePalette p;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const SonicThemedProgressSlider({
    super.key,
    required this.themeKey,
    required this.value,
    required this.max,
    required this.p,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final safeMax = max > 0 ? max : 1.0;
    final safeVal = value.clamp(0.0, safeMax);

    switch (themeKey) {
      case 'gaming':
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 6,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: p.accent,
            inactiveTrackColor: p.accentSecondary.withValues(alpha: 0.24),
            thumbColor: Colors.white,
            overlayColor: p.accent.withValues(alpha: 0.25),
          ),
          child: Slider(
            value: safeVal,
            max: safeMax,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        );

      case 'oled':
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 1.8,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: p.accent,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: safeVal,
            max: safeMax,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        );

      case 'sunset':
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 5.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
            activeTrackColor: p.accent,
            inactiveTrackColor: p.accentSecondary.withValues(alpha: 0.22),
            thumbColor: p.accentSecondary,
          ),
          child: Slider(
            value: safeVal,
            max: safeMax,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        );

      default:
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
            activeTrackColor: p.accent,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.2),
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: safeVal,
            max: safeMax,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        );
    }
  }
}

/// Theme-distinct Bottom Navigation Dock wrapper for MainShell
class SonicThemedNavContainer extends StatelessWidget {
  final String themeKey;
  final SonicThemePalette p;
  final Widget child;

  const SonicThemedNavContainer({
    super.key,
    required this.themeKey,
    required this.p,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    switch (themeKey) {
      case 'gaming':
        return Container(
          decoration: BoxDecoration(
            color: p.background,
            border: Border(top: BorderSide(color: p.accent, width: 2.0)),
            boxShadow: [
              BoxShadow(
                color: p.accent.withValues(alpha: 0.26),
                blurRadius: 18,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: child,
        );

      case 'sunset':
        return Container(
          color: p.background,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: p.accent.withValues(alpha: 0.50),
                width: 1.3,
              ),
              boxShadow: [
                BoxShadow(
                  color: p.accentSecondary.withValues(alpha: 0.24),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: child,
            ),
          ),
        );

      case 'oled':
        return Container(
          decoration: BoxDecoration(
            color: Colors.black,
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.16),
                width: 0.7,
              ),
            ),
          ),
          child: child,
        );

      case 'vibrant':
        return Container(
          color: Colors.transparent,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Container(
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
              boxShadow: [
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.26),
                  blurRadius: 22,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: child,
            ),
          ),
        );

      default:
        return child;
    }
  }
}
