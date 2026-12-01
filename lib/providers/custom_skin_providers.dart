import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/theme_providers.dart';
import '../services/skin/custom_skin_store.dart';

// 前缀常量定义在存储层（导出服务也要用），这里转出去给界面层直接用。
export '../services/skin/custom_skin_store.dart' show kCustomSkinPrefix;

String customSkinIdOf(String id) => '$kCustomSkinPrefix$id';

/// 一颗已加载的自定义皮肤：元数据 + 文件绝对路径。
class CustomSkinEntry {
  const CustomSkinEntry(
      {required this.skin, required this.path, this.thumbPath});

  final CustomSkin skin;
  final String path;

  /// 卡片预览图；视频是抽出来的首帧，图片直接就是原图，null 表示暂无。
  final String? thumbPath;
}

/// 已安装的自定义皮肤。文件缺失的条目直接过滤，避免渲染成空白背景。
final customSkinEntriesProvider =
    FutureProvider<List<CustomSkinEntry>>((ref) async {
  final list = await CustomSkinStore.load();
  final out = <CustomSkinEntry>[];
  for (final skin in list) {
    try {
      final file = await CustomSkinStore.fileOf(skin);
      if (file == null) continue;
      String? thumb = file.path;
      if (skin.kind == CustomSkinKind.video) {
        // 旧数据没有缩略图，这里补一次；失败就退回图标，不影响皮肤使用
        await CustomSkinStore.ensureThumbnail(skin);
        thumb = (await CustomSkinStore.thumbOf(skin))?.path;
      }
      out.add(CustomSkinEntry(
          skin: skin, path: file.path, thumbPath: thumb));
    } catch (_) {
      // 目录不可用时只跳过这一条，别让整个列表变成 error 状态——
      // 那样皮肤会全部消失且界面没有任何提示。
    }
  }
  return out;
});

/// 当前生效的自定义皮肤；未选中或文件缺失时为 null。
final activeCustomSkinProvider = Provider<CustomSkinEntry?>((ref) {
  final id = ref.watch(displayHeaderSkinProvider);
  if (!id.startsWith(kCustomSkinPrefix)) return null;
  final entries = ref.watch(customSkinEntriesProvider).valueOrNull;
  if (entries == null) return null;
  for (final entry in entries) {
    if (customSkinIdOf(entry.skin.id) == id) return entry;
  }
  return null;
});

