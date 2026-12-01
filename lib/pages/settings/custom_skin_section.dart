import 'dart:io';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../providers/custom_skin_providers.dart';
import '../../providers/theme_providers.dart';
import '../../services/skin/custom_skin_store.dart';
import '../../skins/premium_skins.dart';
import '../../styles/header_skins.dart' show HeaderSkinFilter;
import 'custom_skin_editor.dart';

/// 皮肤选择页的「自定义」分组。添加入口常驻，没有已添加项时也要显示。
class CustomSkinSection extends ConsumerWidget {
  const CustomSkinSection({super.key, this.filter = HeaderSkinFilter.all});

  /// 跟随页面顶部的「全部/动态/静态」筛选；添加入口不受影响。
  final HeaderSkinFilter filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(customSkinEntriesProvider);
    final selectedId = ref.watch(headerSkinProvider);

    return entries.when(
      loading: () => const SizedBox(height: 60),
      error: (_, __) => const SizedBox(height: 60),
      data: (all) {
        final list = switch (filter) {
          HeaderSkinFilter.all => all,
          HeaderSkinFilter.animated =>
            all.where((e) => e.skin.kind.isAnimated).toList(),
          HeaderSkinFilter.static_ =>
            all.where((e) => !e.skin.kind.isAnimated).toList(),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BeeSectionLabel(skinText(context, '自定义', 'Custom')),
            if (list.isNotEmpty) ...[
              LayoutBuilder(builder: (_, bounds) {
                final width = (bounds.maxWidth - 10) / 2;
                return Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final entry in list)
                    SizedBox(
                      width: width,
                      child: _CustomSkinCard(
                        entry: entry,
                        selected: customSkinIdOf(entry.skin.id) == selectedId,
                        onTap: () => showCustomSkinEditor(context, entry,
                            editingActive:
                                customSkinIdOf(entry.skin.id) == selectedId),
                      ),
                    ),
                ]);
              }),
              const SizedBox(height: 10),
            ],
            BeeSurface(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(children: [
                BeeMenuRow(
                  title: skinText(context, '添加静态图片', 'Add still image'),
                  subtitle:
                      skinText(context, '选择图片，≤20MB', 'Pick an image, ≤20MB'),
                  leading: const BeeLineIcon('Image'),
                  onTap: () => _addImage(context, ref, CustomSkinKind.image),
                ),
                const BeeDivider(),
                BeeMenuRow(
                  title: skinText(context, '添加动态图片', 'Add motion image'),
                  subtitle: skinText(context, '图片动效', 'Image motion'),
                  leading: const BeeLineIcon('Sparkles'),
                  onTap: () =>
                      _addImage(context, ref, CustomSkinKind.kenBurns),
                ),
                const BeeDivider(),
                BeeMenuRow(
                  title: skinText(context, '添加视频', 'Add video'),
                  subtitle: skinText(context, '选择视频，≤100MB/30s',
                      'Pick a video, ≤100MB/30s'),
                  leading: const BeeLineIcon('Video'),
                  onTap: () => _addVideo(context, ref),
                ),
              ]),
            ),
          ],
        );
      },
    );
  }

  Future<void> _addImage(
      BuildContext context, WidgetRef ref, CustomSkinKind kind) async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    try {
      final skin = await CustomSkinStore.add(
          source: File(picked.path), kind: kind);
      ref.invalidate(customSkinEntriesProvider);
      ref.read(headerSkinProvider.notifier).state = customSkinIdOf(skin.id);
      if (context.mounted) {
        showBeeToast(context, skinText(context, '已添加并启用', 'Added and enabled'),
            tone: BeeTone.success);
      }
    } on CustomSkinException catch (e) {
      if (context.mounted) {
        showBeeToast(context, _reasonText(context, e.reason),
            tone: BeeTone.error);
      }
    } catch (_) {
      if (context.mounted) {
        showBeeToast(
            context, skinText(context, '添加失败，请重试', 'Failed, please retry'),
            tone: BeeTone.error);
      }
    }
  }

  Future<void> _addVideo(BuildContext context, WidgetRef ref) async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    final file = File(picked.path);

    // 先读时长再决定要不要拷：超时的视频可能是 100MB，白拷一次很浪费
    final probe = VideoPlayerController.file(file);
    Duration? duration;
    try {
      await probe.initialize();
      duration = probe.value.duration;
    } catch (_) {
      duration = null;
    } finally {
      await probe.dispose();
    }
    if (duration == null) {
      if (context.mounted) {
        showBeeToast(
            context, skinText(context, '无法读取这个视频', 'Cannot read this video'),
            tone: BeeTone.error);
      }
      return;
    }

    try {
      final skin = await CustomSkinStore.add(
          source: file, kind: CustomSkinKind.video, videoDuration: duration);
      ref.invalidate(customSkinEntriesProvider);
      ref.read(headerSkinProvider.notifier).state = customSkinIdOf(skin.id);
      if (context.mounted) {
        showBeeToast(context, skinText(context, '已添加并启用', 'Added and enabled'),
            tone: BeeTone.success);
      }
    } on CustomSkinException catch (e) {
      if (context.mounted) {
        showBeeToast(context, _reasonText(context, e.reason),
            tone: BeeTone.error);
      }
    } catch (_) {
      if (context.mounted) {
        showBeeToast(
            context, skinText(context, '添加失败，请重试', 'Failed, please retry'),
            tone: BeeTone.error);
      }
    }
  }

  String _reasonText(BuildContext context, CustomSkinRejectReason reason) =>
      switch (reason) {
        CustomSkinRejectReason.tooMany => skinText(
            context, '最多 10 张，先删一张再添加', 'Up to 10 skins, delete one first'),
        CustomSkinRejectReason.imageTooLarge =>
          skinText(context, '图片超过 20MB', 'Image exceeds 20MB'),
        CustomSkinRejectReason.videoTooLarge =>
          skinText(context, '视频超过 100MB', 'Video exceeds 100MB'),
        CustomSkinRejectReason.videoTooLong =>
          skinText(context, '视频超过 30 秒', 'Video exceeds 30s'),
        CustomSkinRejectReason.unsupportedFormat =>
          skinText(context, '不支持这种格式', 'Unsupported format'),
        CustomSkinRejectReason.copyFailed =>
          skinText(context, '保存失败，请检查存储空间', 'Save failed, check storage'),
      };
}

/// 已添加皮肤的缩略图卡片。点击进入调节弹窗。
class _CustomSkinCard extends StatelessWidget {
  const _CustomSkinCard({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final CustomSkinEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final isVideo = entry.skin.kind == CustomSkinKind.video;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 96,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: selected ? primary : Colors.transparent,
              width: selected ? 2 : 0),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.expand, children: [
          // 视频不解码取首帧：逐张开播放器成本太高，用类型占位
          if (isVideo)
            const ColoredBox(
              color: Color(0xFF1A1712),
              child: Center(
                child: Icon(Icons.movie_outlined,
                    size: 22, color: Colors.white38),
              ),
            )
          else
            Image.file(File(entry.path),
                fit: BoxFit.cover,
                cacheWidth: 320,
                errorBuilder: (_, __, ___) =>
                    const ColoredBox(color: Color(0xFF1A1712))),
          if (entry.skin.mask > 0)
            ColoredBox(
                color: Colors.black.withValues(alpha: entry.skin.mask / 100)),
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                switch (entry.skin.kind) {
                  CustomSkinKind.image => skinText(context, '图片', 'Image'),
                  CustomSkinKind.kenBurns => skinText(context, '动态', 'Motion'),
                  CustomSkinKind.video => skinText(context, '视频', 'Video'),
                },
                style: const TextStyle(fontSize: 10, color: Colors.white),
              ),
            ),
          ),
          if (selected)
            Positioned(
              right: 6,
              top: 6,
              child: Icon(Icons.check_circle, size: 18, color: primary),
            ),
        ]),
      ),
    );
  }
}
