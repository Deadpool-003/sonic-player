import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/theme_manager.dart';

/// Smooth Spotify-style slide-up modal transition for Player & Podcast Deck
Route<T> sonicPlayerRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 290),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, animation, _, child) {
      final slide = Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(
        CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      );
      return SlideTransition(position: slide, child: child);
    },
  );
}

/// Seamless rubber-band swipe row: Right = Add to Queue, Left = Remove
class SonicSwipeTrackRow extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final VoidCallback onRightSwipe;
  final VoidCallback onLeftSwipe;
  final String rightLabel;
  final IconData rightIcon;
  final String leftLabel;
  final IconData leftIcon;
  final Color? leftColor;

  const SonicSwipeTrackRow({
    super.key,
    required this.child,
    this.enabled = true,
    required this.onRightSwipe,
    required this.onLeftSwipe,
    this.rightLabel = 'Queue',
    this.rightIcon = Icons.queue_music_rounded,
    this.leftLabel = 'Remove',
    this.leftIcon = Icons.remove_circle_outline_rounded,
    this.leftColor,
  });

  @override
  State<SonicSwipeTrackRow> createState() => _SonicSwipeTrackRowState();
}

class _SonicSwipeTrackRowState extends State<SonicSwipeTrackRow>
    with SingleTickerProviderStateMixin {
  static const double _triggerThreshold = 68.0;
  static const double _maxExtent = 104.0;

  late final AnimationController _snapCtrl;
  Animation<double>? _snapAnim;

  double _offset = 0.0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addListener(() {
        if (_snapAnim != null) {
          setState(() => _offset = _snapAnim!.value);
        }
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack() {
    _snapAnim = Tween<double>(begin: _offset, end: 0.0).animate(
      CurvedAnimation(parent: _snapCtrl, curve: Curves.easeOutBack),
    );
    _snapCtrl.forward(from: 0.0);
    _armed = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    if (_snapCtrl.isAnimating) _snapCtrl.stop();

    // Rubber-band resistance once past trigger threshold
    final delta = details.delta.dx;
    final damping = _offset.abs() >= _triggerThreshold ? 0.35 : 0.92;
    final next = (_offset + delta * damping).clamp(-_maxExtent, _maxExtent);
    final nowArmed = next.abs() >= _triggerThreshold;

    if (nowArmed && !_armed) {
      HapticFeedback.selectionClick();
    }
    _armed = nowArmed;
    setState(() => _offset = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    final vx = details.primaryVelocity ?? 0;

    if (_offset >= _triggerThreshold || (vx > 650 && _offset > 24)) {
      HapticFeedback.mediumImpact();
      widget.onRightSwipe();
    } else if (_offset <= -_triggerThreshold || (vx < -650 && _offset < -24)) {
      HapticFeedback.mediumImpact();
      widget.onLeftSwipe();
    }
    _springBack();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final p = ThemeManager.instance.palette;
    final progress = (_offset.abs() / _triggerThreshold).clamp(0.0, 1.0);
    final isRight = _offset > 0;
    final isLeft = _offset < 0;
    final removeAccent = widget.leftColor ?? const Color(0xFFFF5A6E);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _springBack,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_offset.abs() > 1.5)
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: (isRight ? p.accent : removeAccent).withValues(
                    alpha: 0.14 + (0.20 * progress),
                  ),
                  borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
                ),
                alignment:
                    isRight ? Alignment.centerLeft : Alignment.centerRight,
                child: Opacity(
                  opacity: (progress * 1.15).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.82 + (0.24 * progress),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: isRight
                          ? [
                              Icon(
                                widget.rightIcon,
                                color: p.accent,
                                size: 21,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                widget.rightLabel,
                                style: p.label(11.5, color: p.accent),
                              ),
                            ]
                          : [
                              Text(
                                widget.leftLabel,
                                style: p.label(11.5, color: removeAccent),
                              ),
                              const SizedBox(width: 7),
                              Icon(
                                widget.leftIcon,
                                color: removeAccent,
                                size: 21,
                              ),
                            ],
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// Live finger-tracking vertical swipe-to-dismiss wrapper for full-screen players
class SonicDismissiblePlayer extends StatefulWidget {
  final Widget child;
  final VoidCallback? onSwipeUp;

  const SonicDismissiblePlayer({
    super.key,
    required this.child,
    this.onSwipeUp,
  });

  @override
  State<SonicDismissiblePlayer> createState() => _SonicDismissiblePlayerState();
}

class _SonicDismissiblePlayerState extends State<SonicDismissiblePlayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapCtrl;
  Animation<double>? _snapAnim;
  double _dragY = 0.0;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        if (_snapAnim != null) {
          setState(() => _dragY = _snapAnim!.value);
        }
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack() {
    _snapAnim = Tween<double>(begin: _dragY, end: 0.0).animate(
      CurvedAnimation(parent: _snapCtrl, curve: Curves.easeOutCubic),
    );
    _snapCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final progress = (_dragY / (screenH * 0.45)).clamp(0.0, 1.0);
    final scale = 1.0 - (0.05 * progress);
    final cornerRadius = 28.0 * progress;

    return GestureDetector(
      onVerticalDragUpdate: (details) {
        if (_snapCtrl.isAnimating) _snapCtrl.stop();
        final next = _dragY + details.delta.dy;
        setState(() {
          _dragY = max(0.0, next);
        });
      },
      onVerticalDragEnd: (details) {
        final vy = details.primaryVelocity ?? 0;
        if (_dragY > 115 || vy > 520) {
          HapticFeedback.lightImpact();
          Navigator.pop(context);
        } else if (vy < -520 && _dragY < 10 && widget.onSwipeUp != null) {
          HapticFeedback.selectionClick();
          widget.onSwipeUp!();
          _springBack();
        } else {
          _springBack();
        }
      },
      onVerticalDragCancel: _springBack,
      child: Transform.translate(
        offset: Offset(0, _dragY),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topCenter,
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(cornerRadius),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
