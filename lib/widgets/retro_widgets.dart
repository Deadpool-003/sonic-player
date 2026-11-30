import 'dart:math';
import 'package:flutter/material.dart';

class RetroScanlinesOverlay extends StatelessWidget {
  final double opacity;

  const RetroScanlinesOverlay({super.key, this.opacity = 0.09});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _ScanlinePainter(opacity: opacity),
        size: Size.infinite,
      ),
    );
  }
}

class _ScanlinePainter extends CustomPainter {
  final double opacity;
  _ScanlinePainter({required this.opacity});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withValues(alpha: opacity)
      ..strokeWidth = 1.0;

    for (double y = 0; y < size.height; y += 3.5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ScanlinePainter oldDelegate) =>
      oldDelegate.opacity != opacity;
}

class RetroEqualizerBars extends StatefulWidget {
  final bool isPlaying;
  final int barCount;
  final double height;
  final double barWidth;
  final Color baseColor;
  final Color peakColor;

  const RetroEqualizerBars({
    super.key,
    required this.isPlaying,
    this.barCount = 6,
    this.height = 18,
    this.barWidth = 4,
    this.baseColor = const Color(0xFF2EE59D),
    this.peakColor = const Color(0xFFFF4D94),
  });

  @override
  State<RetroEqualizerBars> createState() => _RetroEqualizerBarsState();
}

class _RetroEqualizerBarsState extends State<RetroEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant RetroEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const int segments = 5;
    final segHeight =
        ((widget.height - (segments - 1) * 1.5) / segments).clamp(2.0, 6.0);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * 2 * pi;
        return SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(widget.barCount, (barIdx) {
              int litSegments = 1;
              if (widget.isPlaying) {
                final wave = 0.5 +
                    0.35 * sin(t * (1.2 + (barIdx % 3) * 0.4) + barIdx * 1.3) +
                    0.15 * cos(t * 2.1 + barIdx * 2.7);
                litSegments = (wave * segments).round().clamp(1, segments);
              }

              return Padding(
                padding: EdgeInsets.only(
                  right: barIdx == widget.barCount - 1 ? 0 : 2.5,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: List.generate(segments, (segIdx) {
                    final levelFromBottom = segments - segIdx;
                    final isLit = levelFromBottom <= litSegments;
                    final color = levelFromBottom >= segments - 1
                        ? widget.peakColor
                        : widget.baseColor;

                    return Container(
                      width: widget.barWidth,
                      height: segHeight,
                      margin: EdgeInsets.only(
                        bottom: segIdx == segments - 1 ? 0 : 1.5,
                      ),
                      color: isLit ? color : Colors.white.withValues(alpha: 0.10),
                    );
                  }),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

class RetroBlockProgressBar extends StatelessWidget {
  final double progress;
  final int blockCount;
  final double height;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double>? onSeek;

  const RetroBlockProgressBar({
    super.key,
    required this.progress,
    this.blockCount = 24,
    this.height = 10,
    this.activeColor = const Color(0xFFFF4D94),
    this.inactiveColor = const Color(0xFF2D313B),
    this.onSeek,
  });

  void _handleTouch(Offset localPosition, double maxWidth) {
    if (onSeek == null || maxWidth <= 0) return;
    final frac = (localPosition.dx / maxWidth).clamp(0.0, 1.0);
    onSeek!(frac);
  }

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    final litCount = (clamped * blockCount).round();

    return LayoutBuilder(
      builder: (context, constraints) {
        final bar = SizedBox(
          height: height,
          child: Row(
            children: List.generate(blockCount, (i) {
              final isLit = i < litCount;
              return Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: i == blockCount - 1 ? 0 : 2),
                  color: isLit ? activeColor : inactiveColor,
                ),
              );
            }),
          ),
        );

        if (onSeek == null) return bar;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _handleTouch(d.localPosition, constraints.maxWidth),
          onHorizontalDragUpdate: (d) =>
              _handleTouch(d.localPosition, constraints.maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: bar,
          ),
        );
      },
    );
  }
}

/// Draggable 80s stereo console fader slider with notched rectangular knob & stepped rail
class RetroFaderSlider extends StatelessWidget {
  final double value;
  final double max;
  final Color activeColor;
  final Color inactiveColor;
  final Color notchColor;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  const RetroFaderSlider({
    super.key,
    required this.value,
    required this.max,
    required this.activeColor,
    this.inactiveColor = const Color(0xFF282B34),
    required this.notchColor,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final safeMax = max > 0 ? max : 1.0;
    final safeVal = value.clamp(0.0, safeMax);

    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 7,
        activeTrackColor: activeColor,
        inactiveTrackColor: inactiveColor,
        thumbColor: const Color(0xFFF4F0F2),
        overlayColor: activeColor.withValues(alpha: 0.20),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        trackShape: const _RetroConsoleTrackShape(),
        thumbShape: _RetroFaderThumbShape(
          accentColor: activeColor,
          notchColor: notchColor,
        ),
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

class _RetroConsoleTrackShape extends SliderTrackShape {
  const _RetroConsoleTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final double trackHeight = sliderTheme.trackHeight ?? 7;
    const double horizontalInset = 8.0;
    final double trackLeft = offset.dx + horizontalInset;
    final double trackTop =
        offset.dy + (parentBox.size.height - trackHeight) / 2;
    final double trackWidth =
        (parentBox.size.width - horizontalInset * 2).clamp(0.0, double.infinity);
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.width <= 0) return;

    final canvas = context.canvas;
    final activePaint = Paint()
      ..color = sliderTheme.activeTrackColor ?? const Color(0xFFFF4D94);
    final inactivePaint = Paint()
      ..color = sliderTheme.inactiveTrackColor ?? const Color(0xFF282B34);
    final borderPaint = Paint()
      ..color = const Color(0xFF4A4F5E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final clampedThumbX = thumbCenter.dx.clamp(rect.left, rect.right);

    // Draw inactive and active rails
    canvas.drawRect(rect, inactivePaint);
    if (clampedThumbX > rect.left) {
      canvas.drawRect(
        Rect.fromLTRB(rect.left, rect.top, clampedThumbX, rect.bottom),
        activePaint,
      );
    }

    // Subtle console tick cuts across the track for a stepped retro feel
    final cutPaint = Paint()
      ..color = const Color(0xFF0E0F12)
      ..strokeWidth = 1.8;
    const int segments = 20;
    for (int i = 1; i < segments; i++) {
      final x = rect.left + (rect.width * i / segments);
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), cutPaint);
    }

    // Outer recessed console bevel
    canvas.drawRect(rect, borderPaint);
  }
}

class _RetroFaderThumbShape extends SliderComponentShape {
  final Color accentColor;
  final Color notchColor;

  const _RetroFaderThumbShape({
    required this.accentColor,
    required this.notchColor,
  });

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(14, 22);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    const double w = 14.0;
    const double h = 22.0;
    final rect = Rect.fromCenter(center: center, width: w, height: h);

    // Hard 8-bit drop shadow
    canvas.drawRect(
      rect.shift(const Offset(2.5, 2.5)),
      Paint()..color = const Color(0xFF050507),
    );

    // Metallic fader cap body
    canvas.drawRect(rect, Paint()..color = const Color(0xFF23262F));

    // Crisp outer border
    canvas.drawRect(
      rect,
      Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Bright center indicator stripe
    canvas.drawLine(
      Offset(center.dx, rect.top + 4),
      Offset(center.dx, rect.bottom - 4),
      Paint()
        ..color = notchColor
        ..strokeWidth = 2.2,
    );
  }
}

class RetroLedBadge extends StatelessWidget {
  final String label;
  final Color ledColor;
  final TextStyle textStyle;

  const RetroLedBadge({
    super.key,
    required this.label,
    required this.ledColor,
    required this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0B0E),
        border: Border.all(color: const Color(0xFF434754), width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: ledColor,
              boxShadow: [
                BoxShadow(
                  color: ledColor.withValues(alpha: 0.75),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: textStyle),
        ],
      ),
    );
  }
}

class SonicThemeBackdrop extends StatelessWidget {
  final Color background;
  final Color primaryGlow;
  final Color secondaryGlow;
  final bool isVibrant;
  final Widget child;

  const SonicThemeBackdrop({
    super.key,
    required this.background,
    required this.primaryGlow,
    required this.secondaryGlow,
    required this.isVibrant,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!isVibrant) {
      return ColoredBox(color: background, child: child);
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(primaryGlow, secondaryGlow, 0.28)!,
            Color.lerp(primaryGlow, background, 0.55)!,
            background,
          ],
          stops: const [0.0, 0.36, 0.85],
        ),
      ),
      child: child,
    );
  }
}
