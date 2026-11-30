import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../services/theme_manager.dart';

/// Smooth Spotify-style slide-up modal transition for Player & Podcast Deck
Route<T> sonicPlayerRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 230),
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

/// Spring-physics swipe row: Right = Add to Queue, Left = Remove from Queue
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
    this.rightLabel = 'Add to Queue',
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
  static const double _triggerThreshold = 60.0;
  static const double _maxExtent = 108.0;

  late final AnimationController _snapCtrl;
  double _offset = 0.0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        setState(() => _offset = _snapCtrl.value);
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack([double velocity = 0.0]) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 380.0, damping: 28.0),
      _offset,
      0.0,
      velocity.clamp(-1200.0, 1200.0),
    );
    _snapCtrl.animateWith(sim);
    _armed = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    if (_snapCtrl.isAnimating) _snapCtrl.stop();

    final damping = _offset.abs() >= _triggerThreshold ? 0.28 : 0.94;
    final next = (_offset + details.delta.dx * damping)
        .clamp(-_maxExtent, _maxExtent);
    final nowArmed = next.abs() >= _triggerThreshold;

    if (nowArmed && !_armed) {
      HapticFeedback.selectionClick();
    }
    _armed = nowArmed;
    _snapCtrl.value = next;
    setState(() => _offset = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    final vx = details.primaryVelocity ?? 0.0;

    if (_offset >= _triggerThreshold || (vx > 520 && _offset > 18)) {
      HapticFeedback.mediumImpact();
      widget.onRightSwipe();
    } else if (_offset <= -_triggerThreshold || (vx < -520 && _offset < -18)) {
      HapticFeedback.mediumImpact();
      widget.onLeftSwipe();
    }
    _springBack(vx * 0.15);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    final p = ThemeManager.instance.palette;
    final progress = (_offset.abs() / _triggerThreshold).clamp(0.0, 1.0);
    final isRight = _offset > 0;
    final removeAccent = widget.leftColor ?? const Color(0xFFFF5A6E);
    final activeColor = isRight ? p.accent : removeAccent;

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
                  color: activeColor.withValues(
                    alpha: 0.14 + (0.24 * progress),
                  ),
                  borderRadius: BorderRadius.circular(p.isRetro ? 0 : 14),
                ),
                alignment:
                    isRight ? Alignment.centerLeft : Alignment.centerRight,
                child: Opacity(
                  opacity: (progress * 1.25).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.84 + (0.22 * progress),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: isRight
                          ? [
                              Icon(
                                widget.rightIcon,
                                color: activeColor,
                                size: 21,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                widget.rightLabel,
                                style: p.label(11.5, color: activeColor),
                              ),
                            ]
                          : [
                              Text(
                                widget.leftLabel,
                                style: p.label(11.5, color: activeColor),
                              ),
                              const SizedBox(width: 7),
                              Icon(
                                widget.leftIcon,
                                color: activeColor,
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

/// Live 1:1 finger-tracking vertical swipe-to-dismiss wrapper with spring snap-back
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
  double _dragY = 0.0;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        setState(() => _dragY = max(0.0, _snapCtrl.value));
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  void _springBack([double velocity = 0.0]) {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1.0, stiffness: 360.0, damping: 30.0),
      _dragY,
      0.0,
      velocity.clamp(-1000.0, 1000.0),
    );
    _snapCtrl.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final progress = (_dragY / (screenH * 0.45)).clamp(0.0, 1.0);
    final scale = 1.0 - (0.055 * progress);
    final cornerRadius = 28.0 * progress;

    return GestureDetector(
      onVerticalDragUpdate: (details) {
        if (_snapCtrl.isAnimating) _snapCtrl.stop();
        final next = max(0.0, _dragY + details.delta.dy);
        _snapCtrl.value = next;
        setState(() => _dragY = next);
      },
      onVerticalDragEnd: (details) {
        final vy = details.primaryVelocity ?? 0.0;
        if (_dragY > 110 || vy > 480) {
          HapticFeedback.lightImpact();
          Navigator.pop(context);
        } else if (vy < -480 && _dragY < 12 && widget.onSwipeUp != null) {
          HapticFeedback.selectionClick();
          widget.onSwipeUp!();
          _springBack();
        } else {
          _springBack(vy * 0.12);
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
