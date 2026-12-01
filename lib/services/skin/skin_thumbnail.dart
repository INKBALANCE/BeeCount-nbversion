import 'dart:io';

import 'package:flutter/services.dart';

/// 视频皮肤缩略图：走系统 MediaMetadataRetriever 抽首帧。
///
/// 不在 Flutter 侧渲染首帧——那样每张卡片都要开一个播放器，列表里几个视频就
/// 几个解码器。抽一次存成 jpg，之后只是普通图片。
class SkinThumbnail {
  SkinThumbnail._();

  static const _channel =
      MethodChannel('com.inkbalance.watercount/skin_thumbnail');

  static Future<bool> fromVideo({
    required String source,
    required String output,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>(
              'videoThumbnail', {'source': source, 'output': output}) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
