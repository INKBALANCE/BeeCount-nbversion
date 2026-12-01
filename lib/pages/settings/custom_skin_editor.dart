import 'dart:io';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/custom_skin_providers.dart';
import '../../providers/theme_providers.dart';
import '../../services/skin/custom_skin_store.dart';
import '../../skins/premium_skins.dart';
import '../../styles/header_skins.dart' show kHeaderSkinNone;
import 'appearance/skin_editor.dart' show skinAdjustmentTitle;

/// 自定义皮肤的调节弹窗，骨架对齐内置皮肤的 [SkinEditor]：
/// 预览在上、滑杆在中、保存在下。
///
/// 可调项只有背景遮罩——卡片透明度/模糊是内置皮肤那套材质的参数，
/// 自定义皮肤的背景是图片/视频本身，靠遮罩保证文字可读。
Future<void> showCustomSkinEditor(
  BuildContext context,
  CustomSkinEntry entry, {
  required bool editingActive,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    backgroundColor: BeeCardTheme.of(context).overlay,
    constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .9, maxWidth: 560),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
    builder: (_) =>
        _CustomSkinEditor(entry: entry, editingActive: editingActive),
  );
}

class _CustomSkinEditor extends ConsumerStatefulWidget {
  const _CustomSkinEditor({required this.entry, required this.editingActive});

  final CustomSkinEntry entry;
  final bool editingActive;

  @override
  ConsumerState<_CustomSkinEditor> createState() => _CustomSkinEditorState();
}

class _CustomSkinEditorState extends ConsumerState<_CustomSkinEditor> {
  late int _mask = widget.entry.skin.mask;
  bool _working = false;

  Future<void> _save() async {
    if (_working) return;
    setState(() => _working = true);
    await CustomSkinStore.setMask(widget.entry.skin.id, _mask);
    ref.read(headerSkinProvider.notifier).state =
        customSkinIdOf(widget.entry.skin.id);
    ref.invalidate(customSkinEntriesProvider);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(skinText(ctx, '删除这块皮肤？', 'Delete this skin?')),
        content: Text(
            skinText(ctx, '文件会一并删除，无法恢复。', 'The file will be removed.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(skinText(ctx, '取消', 'Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(skinText(ctx, '删除', 'Delete'),
                  style: const TextStyle(color: Color(0xFFC62828)))),
        ],
      ),
    );
    if (confirmed != true) return;

    final inUse =
        ref.read(headerSkinProvider) == customSkinIdOf(widget.entry.skin.id);
    await CustomSkinStore.remove(widget.entry.skin.id);
    if (inUse) {
      ref.read(headerSkinProvider.notifier).state = kHeaderSkinNone;
    }
    ref.invalidate(customSkinEntriesProvider);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    final skin = widget.entry.skin;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
          child: Row(children: [
            Expanded(
                child: Text(skinAdjustmentTitle(context),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600))),
            IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, size: 20)),
          ]),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1.76,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Stack(fit: StackFit.expand, children: [
                      _preview(skin, widget.entry.path, hint),
                      if (_mask > 0)
                        ColoredBox(
                            color:
                                Colors.black.withValues(alpha: _mask / 100)),
                    ]),
                  ),
                ),
                const SizedBox(height: 14),
                BeeSliderField(
                  label: skinText(context, '背景遮罩', 'Backdrop mask'),
                  valueLabel: '$_mask%',
                  value: _mask.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  onChanged: (value) => setState(() => _mask = value.round()),
                ),
                Text(
                    skinText(context, '图片偏亮时调高，文字更清楚',
                        'Raise it if the photo is bright'),
                    style: hint),
                const SizedBox(height: 18),
                BeeButton(
                    label: _working
                        ? skinText(context, '保存中…', 'Saving…')
                        : widget.editingActive
                            ? skinText(context, '保存设置', 'Save settings')
                            : skinText(context, '使用这块皮肤', 'Use this skin'),
                    onPressed: _working ? null : _save),
                const SizedBox(height: 8),
                TextButton(
                    onPressed: _working ? null : _delete,
                    child: Text(skinText(context, '删除这块皮肤', 'Delete skin'),
                        style: const TextStyle(color: Color(0xFFC62828)))),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  /// 图片直接显示；视频不解码，用类型占位——逐张取首帧要额外开播放器，不值得。
  Widget _preview(CustomSkin skin, String path, TextStyle hint) {
    if (skin.kind == CustomSkinKind.video) {
      return ColoredBox(
        color: const Color(0xFF1A1712),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.movie_outlined, size: 28, color: Colors.white54),
            const SizedBox(height: 6),
            Text(skinText(context, '视频皮肤', 'Video skin'),
                style: const TextStyle(fontSize: 12, color: Colors.white54)),
          ]),
        ),
      );
    }
    return Image.file(File(path),
        fit: BoxFit.cover,
        cacheWidth: 720,
        errorBuilder: (_, __, ___) =>
            const ColoredBox(color: Color(0xFF1A1712)));
  }
}
