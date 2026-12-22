import 'package:material_ui/material_ui.dart';

/// 轻量丝滑转场：减少 iOS Safari / Flutter Web 整页位移动画的掉帧
class KumoPageTransitionsBuilder extends PageTransitionsBuilder {
  const KumoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (route.isFirst) return child;

    final fade = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    final slide = animation.drive(
      Tween<Offset>(
        begin: const Offset(0.03, 0),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
    );

    return FadeTransition(
      opacity: fade,
      child: SlideTransition(position: slide, child: child),
    );
  }
}

const PageTransitionsTheme kumoPageTransitionsTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.iOS: KumoPageTransitionsBuilder(),
    TargetPlatform.android: KumoPageTransitionsBuilder(),
    TargetPlatform.macOS: KumoPageTransitionsBuilder(),
    TargetPlatform.windows: KumoPageTransitionsBuilder(),
    TargetPlatform.linux: KumoPageTransitionsBuilder(),
  },
);
