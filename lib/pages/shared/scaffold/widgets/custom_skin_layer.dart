import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../../providers/custom_skin_providers.dart';
import '../../../../providers/video_skin_controller.dart';
import '../../../../services/skin/custom_skin_store.dart';
import '../../../../services/system/logger_service.dart';

/// 自定义皮肤背景层，铺满整页。遮罩压在背景之上、内容之下，保证文字可读。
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

/// 静态图缓慢缩放平移（Ken Burns）。用 Transform 而非逐帧重绘：child 只构建
/// 一次，每帧走合成器；系统开启「减弱动态效果」时停在静止帧。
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

/// 视频背景。只让当前路由挂 VideoPlayer、退后台即暂停、开启「减弱动态效果」时不播。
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
    if (visible && !noMotion) {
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

  Future<void> _playIfAllowed() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!mounted || !_routeVisible || _noMotion) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    if (controller.value.isPlaying) return;
    try {
      await controller.play();
    } catch (e) {
      // ExoPlayer 在频繁 pause/play 后可能停在 IDLE/ENDED，直接 play 会抛，
      // 而异常会被 AppLifecycleListener 静默吞掉、不会重试 —— 表现就是背景
      // 从此变成一块纯色。这里回退到起点重播，仍失败就重建播放器。
      logger.warning('VideoSkin', '恢复播放失败，尝试回到起点重播', e);
      try {
        await controller.seekTo(Duration.zero);
        await controller.play();
      } catch (e2) {
        logger.warning('VideoSkin', '重播仍失败，重建播放器', e2);
        ref.invalidate(videoSkinControllerProvider(widget.path));
      }
    }
  }

  Future<void> _pause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      if (controller.value.isPlaying) await controller.pause();
    } catch (_) {
      // 暂停失败无需处理，下次 play 前会走恢复逻辑
    }
  }

  @override
  Widget build(BuildContext context) {
    // 必须 watch 而不是 read：autoDispose 的 provider 一旦没有监听者就会
    // 立即回收，ref.onDispose 里把 controller 释放掉，画面永远是纯色。
    final controller =
        ref.watch(videoSkinControllerProvider(widget.path)).valueOrNull;
    _controller = controller;

    if (controller == null ||
        !controller.value.isInitialized ||
        !_routeVisible) {
      return const ColoredBox(color: Color(0xFF1A1712));
    }
    // build 期间不能直接调 play，挪到帧后
    WidgetsBinding.instance.addPostFrameCallback((_) => _playIfAllowed());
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
