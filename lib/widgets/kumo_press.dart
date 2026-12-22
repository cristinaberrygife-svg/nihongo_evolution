import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 轻量触感按压包装：统一 iOS/Web 的按压缩放与高亮反馈
class KumoPress extends StatefulWidget {
  const KumoPress({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = 12,
    this.pressedScale = 0.965,
    this.haptic = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double borderRadius;
  final double pressedScale;
  final bool haptic;

  @override
  State<KumoPress> createState() => _KumoPressState();
}

class _KumoPressState extends State<KumoPress> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (widget.onTap == null || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        _setPressed(true);
        if (widget.haptic && widget.onTap != null) {
          HapticFeedback.selectionClick();
        }
      },
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            onTap: widget.onTap,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
