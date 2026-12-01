import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../providers/custom_skin_providers.dart';

/// 自定义皮肤的背景层，铺满整页（挂在 Scaffold 之前，与内置皮肤同层）。
///
/// 遮罩盖在图片之上、内容之下：整屏照片上首页标题和余额基本看不清，
/// 0–100 的强度让用户自己找平衡。
///
/// Ken Burns 与视频在后续提交里补齐，当前先按静态图渲染——视频文件走
/// Image 会解码失败，errorBuilder 兜一层，避免那一帧露出黑色块。
class CustomSkinLayer extends StatelessWidget {
  const CustomSkinLayer({super.key, required this.entry});

  final CustomSkinEntry entry;

  @override
  Widget build(BuildContext context) {
    final skin = entry.skin;
    final media = MediaQuery.of(context);
    // 按屏幕物理宽度解码，避免把 4000px 的原图整张读进内存
    final cacheWidth = (media.size.width * media.devicePixelRatio).round();

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(entry.path),
            fit: BoxFit.cover,
            cacheWidth: cacheWidth,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) =>
                const ColoredBox(color: Color(0xFF1A1712)),
          ),
          if (skin.mask > 0)
            ColoredBox(
                color: Colors.black.withValues(alpha: skin.mask / 100)),
        ],
      ),
    );
  }
}
