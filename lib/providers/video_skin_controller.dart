import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../services/system/logger_service.dart';

/// 视频皮肤共用的播放器。
///
/// **全局唯一的理由**：[CustomSkinLayer] 挂在 `V4PageScaffold` 里，而这个脚手架
/// 被 71 个页面使用。若在 widget 内部创建 controller，导航栈里每多一层页面就多
/// 一个解码器，内存和功耗都会失控。这里按文件路径缓存，同一时刻只有一个实例。
///
/// 静音 + 循环 + 本地文件：不解码音轨、不走网络。
final videoSkinControllerProvider =
    FutureProvider.autoDispose.family<VideoPlayerController?, String>(
        (ref, path) async {
  final file = File(path);
  if (!file.existsSync()) return null;

  final controller = VideoPlayerController.file(file);
  ref.onDispose(() {
    unawaited(controller.dispose());
  });

  try {
    await controller.initialize();
    await controller.setLooping(true);
    await controller.setVolume(0);
    return controller;
  } catch (e) {
    logger.warning('VideoSkin', '视频皮肤初始化失败: $path', e);
    unawaited(controller.dispose());
    return null;
  }
});
