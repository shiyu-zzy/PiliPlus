import 'dart:io' show Platform;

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
/// - 在左侧 [edgeWidth]（默认 64pt）内起手才参与竞争；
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

  AnimationController? _controller;
  NavigatorState? _navigator;
  bool _active = false;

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
    if (_active) {
      _navigator?.didStopUserGesture();
      _active = false;
    }
    _recognizer.dispose();
    super.dispose();
  }

  void _onStart(DragStartDetails details) {
    _active = false;
    final route = ModalRoute.of(context);
    if (route is! PageRoute || route.isFirst) return;
    // ignore: invalid_use_of_protected_member
    final controller = route.controller;
    if (controller == null || controller.status == AnimationStatus.dismissed) {
      return;
    }
    _controller = controller;
    _navigator = Navigator.of(context);
    _active = true;
    controller.stop();
    _navigator!.didStartUserGesture();
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!_active) return;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final value = (_controller!.value - details.delta.dx / width)
        .clamp(0.0, 1.0);
    _controller!.value = value;
  }

  void _onEnd(DragEndDetails details) {
    if (!_active) return;
    final controller = _controller!;
    final navigator = _navigator!;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final velocity = width == 0 ? 0.0 : details.velocity.pixelsPerSecond.dx / width;

    // 向右甩（velocity > 0）= 返回；慢划则按页面已被拖走的比例判断。
    final bool cancel = velocity.abs() >= _minFlingVelocity
        ? velocity <= 0
        : controller.value > 0.5;

    if (cancel) {
      controller.animateTo(1.0, duration: _duration, curve: _curve);
    } else {
      navigator.pop();
      if (controller.isAnimating) {
        controller.animateBack(0.0, duration: _duration, curve: _curve);
      }
    }

    if (controller.isAnimating) {
      late AnimationStatusListener listener;
      listener = (status) {
        navigator.didStopUserGesture();
        controller.removeStatusListener(listener);
      };
      controller.addStatusListener(listener);
    } else {
      navigator.didStopUserGesture();
    }
    _active = false;
  }

  void _onCancel() {
    if (!_active) return;
    _onEnd(DragEndDetails());
  }

  @override
  Widget build(BuildContext context) {
    // Android 有系统返回手势，这里只补 iOS 缺的那一段。
    if (!Platform.isIOS) return widget.child;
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
