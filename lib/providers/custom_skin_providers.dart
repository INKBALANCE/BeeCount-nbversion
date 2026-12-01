import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/theme_providers.dart';
import '../services/skin/custom_skin_store.dart';

/// 自定义皮肤在 `headerSkin` 里的 id 前缀，形如 `custom:1759..._0`。
///
/// 用前缀而不是单独字段：现有 `headerSkin` 就是一个字符串，皮肤选择页、
/// 配置导入导出、皮肤启用开关全都围着它转，加前缀的兼容成本最低。
const String kCustomSkinPrefix = 'custom:';

String customSkinIdOf(String id) => '$kCustomSkinPrefix$id';

/// 一颗已加载的自定义皮肤：元数据 + 文件绝对路径。
class CustomSkinEntry {
  const CustomSkinEntry({required this.skin, required this.path});

  final CustomSkin skin;
  final String path;
}

/// 已安装的自定义皮肤。
///
/// 文件缺失的条目会被过滤掉：用户可能用清理工具删了私有目录，或换了设备还
/// 导入了旧配置。与其渲染出一个空白背景，不如当作没有这块皮肤。
final customSkinEntriesProvider =
    FutureProvider<List<CustomSkinEntry>>((ref) async {
  final list = await CustomSkinStore.load();
  final out = <CustomSkinEntry>[];
  for (final skin in list) {
    final file = await CustomSkinStore.fileOf(skin);
    if (file != null) out.add(CustomSkinEntry(skin: skin, path: file.path));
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

/// 当前 `headerSkin` 是否指向自定义皮肤（即便文件已经缺失）。
///
/// 页面脚手架用它决定「要不要按有皮肤处理」，与 [activeCustomSkinProvider]
/// 的差别在于后者还要求文件真的存在。
final customSkinSelectedProvider = Provider<bool>((ref) =>
    ref.watch(displayHeaderSkinProvider).startsWith(kCustomSkinPrefix));
