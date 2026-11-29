import 'dart:io' show Platform;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 视频页的宽边缘右滑返回。
///
/// iOS 的系统返回手势只在屏幕左缘 20pt 内起手才识别（Flutter 的
/// `_kBackGestureWidth`），而本仓库在原生层关掉了 UIKit 的
/// `interactivePopGestureRecognizer`（`SceneDelegate.swift:532`：只有一个
/// 视图控制器，返回由 Flutter 处理）。Duo 合上外屏单手操作时，起手点
/// 通常落在 20pt 之外，于是「右滑返回」经常没有反应。
///
/// 这里在页面层补一个更宽（默认 64pt）的边缘识别器：
///
/// - 只在左侧条带内起手才参与竞争；
/// - 横向移动 6pt 就认领，抢在播放器的 Pan（默认 18pt）之前，
///   避免右滑被当成快进；
/// - 纵向滑动不认领，音量/亮度手势不受影响；
/// - 松手时右移超过 [popDistance] 才返回，误触不会乱跳。
class EdgeBackGesture extends StatefulWidget {
  const EdgeBackGesture({
    super.key,
    required this.child,
    this.edgeWidth = 64,
    this.popDistance = 64,
  });

  final Widget child;

  /// 左侧条带宽度（逻辑像素）。合上外屏约 390pt 宽，64pt 已足够宽。
  final double edgeWidth;

  /// 松手时判定为返回所需的最小右移距离。
  final double popDistance;

  @override
  State<EdgeBackGesture> createState() => _EdgeBackGestureState();
}

class _EdgeBackGestureState extends State<EdgeBackGesture> {
  late final _EdgeDragRecognizer _recognizer;
  double _moved = 0;

  @override
  void initState() {
    super.initState();
    _recognizer = _EdgeDragRecognizer(edgeWidth: widget.edgeWidth)
      ..onStart = ((_) => _moved = 0)
      ..onUpdate = ((details) => _moved += details.delta.dx)
      ..onEnd = ((_) {
        if (_moved >= widget.popDistance) {
          _moved = 0;
          Navigator.of(context).maybePop();
        }
      })
      ..onCancel = (() => _moved = 0);
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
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
