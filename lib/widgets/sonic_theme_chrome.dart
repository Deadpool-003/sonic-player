import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/theme_manager.dart';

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
        // Angled Tactical RGB Diamond Trigger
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
        // Wide Warm Analog Capsule Button
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: 96,
            height: 60,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [p.accent, p.accentSecondary],
              ),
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
        // Pure-Black Hollow Hairline Ring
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
            child: Center(
              child: _icon(isPlaying ? p.accent : Colors.white, 34),
            ),
          ),
        );

      case 'vibrant':
        // Frosted Aurora Glass Orb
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
        // Hardware Amber Square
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
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.35),
                  blurRadius: 12,
                ),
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

/// Theme-distinct Progress Slider (OLED Razor, Sunset Warm Pill, Gaming Laser, Vibrant Glow)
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
            border: Border(
              top: BorderSide(color: p.accent, width: 1.8),
            ),
            boxShadow: [
              BoxShadow(
                color: p.accent.withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: child,
        );

      case 'sunset':
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Container(
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: p.accent.withValues(alpha: 0.45),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: p.accentSecondary.withValues(alpha: 0.22),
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
                color: Colors.white.withValues(alpha: 0.14),
                width: 0.7,
              ),
            ),
          ),
          child: child,
        );

      case 'vibrant':
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Container(
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
              ),
              boxShadow: [
                BoxShadow(
                  color: p.accent.withValues(alpha: 0.22),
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
