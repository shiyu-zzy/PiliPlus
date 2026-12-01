import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 视频页的宽边缘右滑返回，转场跟手。
///
/// 背景：iOS 的系统返回手势只在左缘 20pt 内起手才识别（Flutter
/// `_kBackGestureWidth`），而本仓库在原生层关掉了 UIKit 的
/// `interactivePopGestureRecognizer`（`SceneDelegate.swift:532`：只有一个
/// 视图控制器，返回由 Flutter 处理）。Duo 合上外屏单手操作时起手点常落在
/// 20pt 之外，右滑经常没有反应。
///
/// 做法与 Flutter 内置的 Cupertino 返回手势一致：
///
/// - 在左侧 [edgeWidth]（默认 48pt）内起手才参与竞争；
/// - 横向移动 6pt 就认领，抢在播放器的 Pan（默认 18pt）之前；
/// - 认领后直接驱动当前路由的 [AnimationController]，
///   页面与下层页面都跟着手指移动，而不是松手才跳；
/// - 松手时按速度与位置决定完成返回还是弹回（同 `_CupertinoBackGestureController`）；
/// - 纵向滑动不认领，音量/亮度手势不受影响。
class EdgeBackGesture extends StatefulWidget {
  const EdgeBackGesture({
    super.key,
    required this.child,
    this.edgeWidth = 48,
  });

  final Widget child;

  /// 左侧条带宽度（逻辑像素）。合上外屏约 390pt 宽，48pt 约占 12%。
  final double edgeWidth;

  @override
  State<EdgeBackGesture> createState() => _EdgeBackGestureState();
}

class _EdgeBackGestureState extends State<EdgeBackGesture> {
  static const _minFlingVelocity = 1.0; // screens / second
  static const _curve = Curves.fastEaseInToSlowEaseOut;
  static const _duration = Duration(milliseconds: 350);

  late final _EdgeDragRecognizer _recognizer;

  /// 正在跟手的这次返回；没认领、松手、取消或页面被销毁时为空
  _EdgeBackDrag? _drag;

  @override
  void initState() {
    super.initState();
    _recognizer = _EdgeDragRecognizer(edgeWidth: widget.edgeWidth)
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = _onCancel;
  }

  @override
  void dispose() {
    final drag = _drag;
    _drag = null;
    if (drag != null) {
      // 拖动中页面被移除：这时还在导航的手势里，和 Flutter 内置的
      // Cupertino 手势一样延后到下一帧再结束，避免在构建/销毁过程中改导航状态
      final navigator = drag.navigator;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) navigator.didStopUserGesture();
      });
    }
    _recognizer.dispose();
    super.dispose();
  }

  void _onStart(DragStartDetails details) {
    _drag = null;
    final route = ModalRoute.of(context);
    if (route is! PageRoute || route.isFirst) {
      return;
    }
    // 上层还有页面时不要动这个页：页面滑入的那一小段时间里，左缘那一下其实
    // 落在下面这一页上（入场中的页整体右移，点不到），拖它只会让两页乱动。
    if (!route.isCurrent) {
      return;
    }
    // 和 Flutter 内置的返回手势同一套前提：入场动画已经走完、没有被 PopScope
    // 拦下。少了这个判断，入场动画没走完时右滑会把入场停住（页面停在半路跟手），
    // PopScope 不允许返回时页面会被拖走却不返回。
    if (!route.popGestureEnabled) {
      return;
    }
    // ignore: invalid_use_of_protected_member
    final controller = route.controller;
    if (controller == null || controller.status == AnimationStatus.dismissed) {
      return;
    }
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    if (width <= 0) {
      return;
    }
    final navigator = Navigator.of(context);
    controller.stop();
    navigator.didStartUserGesture();
    _drag = _EdgeBackDrag(
      route: route,
      navigator: navigator,
      controller: controller,
      width: width,
    );
  }

  void _onUpdate(DragUpdateDetails details) {
    final drag = _drag;
    final delta = details.primaryDelta;
    if (drag == null || delta == null) {
      return;
    }
    drag.controller.value = (drag.controller.value - delta / drag.width).clamp(
      0.0,
      1.0,
    );
  }

  void _onEnd(DragEndDetails details) {
    final drag = _drag;
    _drag = null;
    if (drag == null) {
      return;
    }
    drag.end(details.velocity.pixelsPerSecond.dx / drag.width);
  }

  void _onCancel() {
    final drag = _drag;
    _drag = null;
    drag?.end(0);
  }

  @override
  Widget build(BuildContext context) {
    // 只在 iOS 上补这段：Android 有系统返回手势。用 defaultTargetPlatform
    // 而不是 Platform.isIOS，测试里可以按 iOS 跑。
    if (defaultTargetPlatform != TargetPlatform.iOS) return widget.child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _EdgeDragRecognizer: GestureRecognizerFactoryWithHandlers<
            _EdgeDragRecognizer>(() => _recognizer, (_) {}),
      },
      child: widget.child,
    );
  }
}

/// 一次跟手的返回：驱动路由的动画，松手时决定完成返回还是弹回。
class _EdgeBackDrag {
  _EdgeBackDrag({
    required this.route,
    required this.navigator,
    required this.controller,
    required this.width,
  });

  final PageRoute<dynamic> route;
  final NavigatorState navigator;
  final AnimationController controller;

  /// 起手时页面的宽度，拖动过程中不会再变
  final double width;

  /// [velocity] 是每秒多少个页面宽度
  void end(double velocity) {
    const curve = _EdgeBackGestureState._curve;
    const duration = _EdgeBackGestureState._duration;

    // 拖动中途页面已经不是最上层（例如代码里把它 pop 了、或压上了新页面）：
    // 按它还在不在导航栈里决定往哪边收，不能只看手指的位置
    final bool animateForward;
    if (!route.isCurrent) {
      animateForward = route.isActive;
    } else if (velocity.abs() >= _EdgeBackGestureState._minFlingVelocity) {
      // 向右甩 = 返回；向左甩 = 弹回
      animateForward = velocity <= 0;
    } else {
      animateForward = controller.value > 0.5;
    }

    if (animateForward) {
      controller.animateTo(1.0, duration: duration, curve: curve);
    } else {
      if (route.isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        controller.animateBack(0.0, duration: duration, curve: curve);
      }
    }

    if (controller.isAnimating) {
      // 收起/弹回的动画走完再结束手势：CupertinoPageTransition 在
      // userGestureInProgress 期间用线性曲线，提前结束会让页面跳一下
      late AnimationStatusListener listener;
      listener = (status) {
        navigator.didStopUserGesture();
        controller.removeStatusListener(listener);
      };
      controller.addStatusListener(listener);
    } else {
      navigator.didStopUserGesture();
    }
  }
}

class _EdgeDragRecognizer extends HorizontalDragGestureRecognizer {
  _EdgeDragRecognizer({required this.edgeWidth});

  final double edgeWidth;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent && event.position.dx > edgeWidth) {
      return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    // 默认要 18pt（与播放器的 Pan 相同，先到先得），这里提前认领，
    // 保证从边缘开始的斜向滑动也算返回。
    return globalDistanceMoved.abs() > 6;
  }
}
