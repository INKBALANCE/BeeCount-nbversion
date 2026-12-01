import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../providers/custom_skin_providers.dart';
import '../../../../services/skin/custom_skin_store.dart';

/// 自定义皮肤的背景层，铺满整页（挂在 Scaffold 之前，与内置皮肤同层）。
///
/// 遮罩盖在图片之上、内容之下：整屏照片上首页标题和余额基本看不清，
/// 0–100 的强度让用户自己找平衡。
///
/// 按 [CustomSkinKind] 分三种渲染：静态图、Ken Burns（缓慢缩放）、视频。
/// 视频在后续提交接入，当前先按静态图显示，不会露出黑块。
class CustomSkinLayer extends StatelessWidget {
  const CustomSkinLayer({super.key, required this.entry});

  final CustomSkinEntry entry;

  @override
  Widget build(BuildContext context) {
    final skin = entry.skin;
    final media = MediaQuery.of(context);
    // 按屏幕物理宽度解码，避免把 4000px 的原图整张读进内存
    final cacheWidth = (media.size.width * media.devicePixelRatio).round();

    final Widget background = switch (skin.kind) {
      CustomSkinKind.kenBurns =>
        _KenBurnsImage(path: entry.path, cacheWidth: cacheWidth),
      _ => Image.file(
          File(entry.path),
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) =>
              const ColoredBox(color: Color(0xFF1A1712)),
        ),
    };

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          background,
          if (skin.mask > 0)
            ColoredBox(color: Colors.black.withValues(alpha: skin.mask / 100)),
        ],
      ),
    );
  }
}

/// 静态图做缓慢缩放平移（Ken Burns）。
///
/// 用 Transform 而不是逐帧重绘图片：child 只构建一次，每帧只更新变换矩阵，
/// 走合成器而不是重新解码/光栅化整张图。
///
/// 尊重系统「减弱动态效果」：开启时停在构图完整的一帧。
class _KenBurnsImage extends StatefulWidget {
  const _KenBurnsImage({required this.path, required this.cacheWidth});

  final String path;
  final int cacheWidth;

  @override
  State<_KenBurnsImage> createState() => _KenBurnsImageState();
}

class _KenBurnsImageState extends State<_KenBurnsImage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 20),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
      _controller.value = .5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.file(
      File(widget.path),
      fit: BoxFit.cover,
      cacheWidth: widget.cacheWidth,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) =>
          const ColoredBox(color: Color(0xFF1A1712)),
    );

    return ClipRect(
      child: AnimatedBuilder(
        animation: _controller,
        child: image,
        builder: (context, child) {
          final t = _controller.value;
          // 放大基数 1.06：留出平移余量，否则边缘会露底
          return Transform.translate(
            offset: Offset(10 * (t - .5), 6 * (t - .5)),
            child: Transform.scale(
              scale: 1.06 + .06 * t,
              alignment: Alignment.center,
              child: child,
            ),
          );
        },
      ),
    );
  }
}
