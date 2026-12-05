import 'dart:math';
import 'package:flutter/material.dart';
import '../services/theme_manager.dart';
import 'artwork_image.dart';

class SonicThemedArtworkStage extends StatelessWidget {
  final String themeKey;
  final String artworkUrl;
  final String title;
  final String artist;
  final bool isPlaying;
  final bool isDjMode;
  final SonicThemePalette palette;

  const SonicThemedArtworkStage({
    super.key,
    required this.themeKey,
    required this.artworkUrl,
    required this.title,
    required this.artist,
    required this.isPlaying,
    required this.isDjMode,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    switch (themeKey) {
      case 'gaming':
        return _GamingHudDeck(
          url: artworkUrl,
          isPlaying: isPlaying,
          isDjMode: isDjMode,
          p: palette,
        );
      case 'sunset':
        return _SunsetVinylDeck(
          url: artworkUrl,
          isPlaying: isPlaying,
          p: palette,
        );
      case 'oled':
        return _OledMinimalDeck(
          url: artworkUrl,
          isPlaying: isPlaying,
          p: palette,
        );
      case 'vibrant':
        return _VibrantAuroraDeck(url: artworkUrl, p: palette);
      default:
        return _StudioDarkDeck(url: artworkUrl, p: palette);
    }
  }
}

class _GamingHudDeck extends StatefulWidget {
  final String url;
  final bool isPlaying;
  final bool isDjMode;
  final SonicThemePalette p;

  const _GamingHudDeck({
    required this.url,
    required this.isPlaying,
    required this.isDjMode,
    required this.p,
  });

  @override
  State<_GamingHudDeck> createState() => _GamingHudDeckState();
}

class _GamingHudDeckState extends State<_GamingHudDeck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, _) {
        final glowAlpha =
            widget.isPlaying ? 0.28 + (0.28 * _pulseCtrl.value) : 0.14;
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.surface.withValues(alpha: 0.92),
            border: Border.all(
              color: p.accent.withValues(alpha: 0.65),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: p.accent.withValues(alpha: glowAlpha),
                blurRadius: 24,
                spreadRadius: 1,
              ),
              BoxShadow(
                color: p.accentSecondary.withValues(alpha: glowAlpha * 0.6),
                blurRadius: 28,
                offset: const Offset(6, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color:
                              widget.isPlaying ? p.accent : p.accentSecondary,
                          boxShadow: [
                            BoxShadow(
                              color: (widget.isPlaying
                                      ? p.accent
                                      : p.accentSecondary)
                                  .withValues(alpha: 0.8),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        widget.isDjMode ? 'AI-DJ // LOCKED' : 'HUD // ACTIVE',
                        style: p.label(9.5, color: p.accent),
                      ),
                    ],
                  ),
                  Text(
                    '144HZ • 320K',
                    style: p.label(9.5, color: p.accentSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipPath(
                        clipper: const _ChamferClipper(cut: 20),
                        child: ArtworkImage(url: widget.url, borderRadius: 0),
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _GamingReticlePainter(
                            primary: p.accent,
                            secondary: p.accentSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text('RGB-SYNC', style: p.label(9, color: p.textSecondary)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            p.accent,
                            const Color(0xFF00D4FF),
                            p.accentSecondary,
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.isPlaying ? 'ONLINE' : 'STANDBY',
                    style: p.label(
                      9,
                      color: widget.isPlaying ? p.accent : p.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChamferClipper extends CustomClipper<Path> {
  final double cut;
  const _ChamferClipper({this.cut = 18});

  @override
  Path getClip(Size s) {
    return Path()
      ..moveTo(cut, 0)
      ..lineTo(s.width - cut, 0)
      ..lineTo(s.width, cut)
      ..lineTo(s.width, s.height - cut)
      ..lineTo(s.width - cut, s.height)
      ..lineTo(cut, s.height)
      ..lineTo(0, s.height - cut)
      ..lineTo(0, cut)
      ..close();
  }

  @override
  bool shouldReclip(covariant _ChamferClipper old) => old.cut != cut;
}

class _GamingReticlePainter extends CustomPainter {
  final Color primary;
  final Color secondary;
  const _GamingReticlePainter({required this.primary, required this.secondary});

  @override
  void paint(Canvas canvas, Size s) {
    final paintA = Paint()
      ..color = primary
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke;
    final paintB = Paint()
      ..color = secondary
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke;

    const len = 18.0;
    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, 0)
        ..lineTo(len, 0),
      paintA,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s.width - len, s.height)
        ..lineTo(s.width, s.height)
        ..lineTo(s.width, s.height - len),
      paintA,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s.width - len, 0)
        ..lineTo(s.width, 0)
        ..lineTo(s.width, len),
      paintB,
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, s.height - len)
        ..lineTo(0, s.height)
        ..lineTo(len, s.height),
      paintB,
    );
  }

  @override
  bool shouldRepaint(covariant _GamingReticlePainter old) =>
      old.primary != primary || old.secondary != secondary;
}

class _SunsetVinylDeck extends StatefulWidget {
  final String url;
  final bool isPlaying;
  final SonicThemePalette p;

  const _SunsetVinylDeck({
    required this.url,
    required this.isPlaying,
    required this.p,
  });

  @override
  State<_SunsetVinylDeck> createState() => _SunsetVinylDeckState();
}

class _SunsetVinylDeckState extends State<_SunsetVinylDeck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    if (widget.isPlaying) _spinCtrl.repeat();
  }

  @override
  void didUpdateWidget(covariant _SunsetVinylDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_spinCtrl.isAnimating) {
      _spinCtrl.repeat();
    } else if (!widget.isPlaying && _spinCtrl.isAnimating) {
      _spinCtrl.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _spinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: AspectRatio(
            aspectRatio: 1,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  margin: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: p.accent.withValues(alpha: 0.28),
                        blurRadius: 42,
                        spreadRadius: 6,
                      ),
                      BoxShadow(
                        color: p.accentSecondary.withValues(alpha: 0.22),
                        blurRadius: 34,
                        offset: const Offset(10, 12),
                      ),
                    ],
                  ),
                ),
                RotationTransition(
                  turns: _spinCtrl,
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        colors: [
                          Color(0xFF281D32),
                          Color(0xFF0E0913),
                          Color(0xFF1E1528),
                          Color(0xFF0A060E),
                        ],
                        stops: [0.0, 0.58, 0.78, 1.0],
                      ),
                      border: Border.all(
                        color: p.accent.withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        for (final inset in const [4.0, 11.0])
                          Positioned.fill(
                            child: Container(
                              margin: EdgeInsets.all(inset),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.07),
                                  width: 1,
                                ),
                              ),
                            ),
                          ),
                        ClipOval(
                          child: ArtworkImage(
                            url: widget.url,
                            borderRadius: 999,
                          ),
                        ),
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: p.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.accent, width: 2.2),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 12,
                  child: AnimatedRotation(
                    turns: widget.isPlaying ? 0.04 : -0.05,
                    duration: const Duration(milliseconds: 450),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: Column(
                      children: [
                        Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: p.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black, width: 2),
                          ),
                        ),
                        Transform.rotate(
                          angle: pi / 14,
                          child: Container(
                            width: 3.5,
                            height: 54,
                            decoration: BoxDecoration(
                              color: p.accent.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: p.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: p.accent.withValues(alpha: 0.35)),
          ),
          child: Text(
            widget.isPlaying ? '33 RPM • WARM ANALOG' : 'TURNTABLE • PAUSED',
            style: p.label(9.5, color: p.accent),
          ),
        ),
      ],
    );
  }
}

class _OledMinimalDeck extends StatelessWidget {
  final String url;
  final bool isPlaying;
  final SonicThemePalette p;

  const _OledMinimalDeck({
    required this.url,
    required this.isPlaying,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: isPlaying
                ? p.accent.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.14),
            width: 1.1,
          ),
        ),
        child: ArtworkImage(url: url, borderRadius: 20),
      ),
    );
  }
}

class _VibrantAuroraDeck extends StatelessWidget {
  final String url;
  final SonicThemePalette p;

  const _VibrantAuroraDeck({required this.url, required this.p});

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.24),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: p.dynamicSecondary.withValues(alpha: 0.55),
              blurRadius: 38,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: ArtworkImage(url: url, borderRadius: 18),
      ),
    );
  }
}

class _StudioDarkDeck extends StatelessWidget {
  final String url;
  final SonicThemePalette p;

  const _StudioDarkDeck({required this.url, required this.p});

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 30,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ArtworkImage(url: url, borderRadius: 18),
      ),
    );
  }
}

class GamingLaserSlider extends StatelessWidget {
  final double value;
  final double max;
  final Color activeColor;
  final Color secondaryColor;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const GamingLaserSlider({
    super.key,
    required this.value,
    required this.max,
    required this.activeColor,
    required this.secondaryColor,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 6,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        activeTrackColor: activeColor,
        inactiveTrackColor: secondaryColor.withValues(alpha: 0.22),
        thumbColor: Colors.white,
        overlayColor: activeColor.withValues(alpha: 0.25),
      ),
      child: Slider(
        value: value.clamp(0.0, max > 0 ? max : 1.0),
        max: max > 0 ? max : 1.0,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}
