import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../services/system/logger_service.dart';

/// 视频皮肤共用的播放器。必须全局唯一：CustomSkinLayer 挂在被 71 个页面复用的
/// 脚手架上，widget 内建 controller 会让导航栈每深一层多一个解码器。
final videoSkinControllerProvider =
    FutureProvider.autoDispose.family<VideoPlayerController?, String>(
        (ref, path) async {
  final file = File(path);
  if (!file.existsSync()) return null;

  final controller = VideoPlayerController.file(
    file,
    // 不抢音频焦点：默认 handleAudioFocus=true，初始化即请求焦点，
    // 会把用户正在播放的音乐/视频暂停。静音不代表不占焦点。
    videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
  );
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
