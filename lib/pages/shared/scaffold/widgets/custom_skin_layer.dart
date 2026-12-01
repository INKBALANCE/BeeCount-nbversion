import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../../providers/custom_skin_providers.dart';
import '../../../../providers/video_skin_controller.dart';
import '../../../../services/skin/custom_skin_store.dart';

/// 自定义皮肤的背景层，铺满整页（挂在 Scaffold 之前，与内置皮肤同层）。
///
/// 遮罩盖在图片之上、内容之下：整屏照片上首页标题和余额基本看不清，
/// 0–100 的强度让用户自己找平衡。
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
      CustomSkinKind.video => _VideoSkinBackground(path: entry.path),
      CustomSkinKind.image => Image.file(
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

/// 视频背景。
///
/// 三条省电与正确性约束，缺一不可：
/// 1. 只有 **当前可见的路由** 才挂载 `VideoPlayer`，被 push 覆盖的页面渲染纯色，
///    否则同一个纹理会被多层合成；
/// 2. App 退到后台立即暂停，回到前台恢复——否则后台仍在解码；
/// 3. 系统开启「减弱动态效果」时不播，停在首帧。
class _VideoSkinBackground extends ConsumerStatefulWidget {
  const _VideoSkinBackground({required this.path});

  final String path;

  @override
  ConsumerState<_VideoSkinBackground> createState() =>
      _VideoSkinBackgroundState();
}

class _VideoSkinBackgroundState extends ConsumerState<_VideoSkinBackground> {
  VideoPlayerController? _controller;
  bool _routeVisible = true;
  bool _noMotion = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: _pause,
      onPause: _pause,
      onResume: _playIfAllowed,
    );
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    final noMotion = MediaQuery.disableAnimationsOf(context);
    final changed = visible != _routeVisible || noMotion != _noMotion;
    _routeVisible = visible;
    _noMotion = noMotion;
    if (!changed) return;
    if (_routeVisible && !_noMotion) {
      _playIfAllowed();
    } else {
      _pause();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final controller =
        await ref.read(videoSkinControllerProvider(widget.path).future);
    if (!mounted) return;
    setState(() => _controller = controller);
    _playIfAllowed();
  }

  Future<void> _playIfAllowed() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!mounted || !_routeVisible || _noMotion) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    await controller.play();
  }

  Future<void> _pause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) await controller.pause();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        !_routeVisible) {
      // 未就绪或被覆盖时给纯色：这一层要么看不见，要么很快被首帧替换，
      // 不值得为它解码任何东西。
      return const ColoredBox(color: Color(0xFF1A1712));
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: controller.value.size.width,
        height: controller.value.size.height,
        child: VideoPlayer(controller),
      ),
    );
  }
}
