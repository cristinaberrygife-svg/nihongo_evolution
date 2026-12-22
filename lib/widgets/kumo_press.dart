import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 物理微缩回弹按压容器：补足 iOS Web 缺少震动反馈时的按压质感
class KumoPress extends StatefulWidget {
  const KumoPress({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = 12,
    this.pressedScale = 0.955,
    this.haptic = true,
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
    final cs = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.translucent,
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
        duration: Duration(milliseconds: _pressed ? 75 : 140),
        curve: _pressed ? Curves.easeOutQuad : Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: _pressed ? 0.86 : 1.0,
          duration: const Duration(milliseconds: 75),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(widget.borderRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              splashColor: cs.primary.withValues(alpha: 0.10),
              highlightColor: cs.primary.withValues(alpha: 0.05),
              onTap: widget.onTap,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 带圆角底座、细描边与播放态高亮的质感图标按钮
class KumoIconButton extends StatelessWidget {
  const KumoIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.active = false,
    this.size = 36,
    this.iconSize = 18,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool active;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final button = KumoPress(
      onTap: onTap,
      borderRadius: 10,
      pressedScale: 0.90,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active
              ? cs.primaryContainer
              : cs.surfaceContainerHighest.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? cs.primary.withValues(alpha: 0.45)
                : cs.outlineVariant.withValues(alpha: 0.55),
            width: 0.8,
          ),
        ),
        child: Icon(
          icon,
          size: iconSize,
          color: active ? cs.onPrimaryContainer : cs.primary,
        ),
      ),
    );

    if (tooltip == null || tooltip!.isEmpty) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
