import 'dart:io';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../shared/scaffold/widgets/page_scaffold.dart';

/// 视频皮肤兼容性探针（临时页）。
///
/// 只回答一个问题：video_player 在目标设备上能否初始化并渲染本地视频。
/// 能播再接入皮肤系统；不能播就改走 Ken Burns（静态图 + 缓慢缩放），
/// 避免在不可用的方案上继续投入。
///
/// 验证完删除本页与 pubspec 里的 video_player 即可完全回退。
class VideoSkinProbePage extends StatefulWidget {
  const VideoSkinProbePage({super.key});

  @override
  State<VideoSkinProbePage> createState() => _VideoSkinProbePageState();
}

class _VideoSkinProbePageState extends State<VideoSkinProbePage> {
  VideoPlayerController? _controller;
  String? _fileName;
  int _bytes = 0;
  int _initMs = 0;
  String? _error;
  bool _loading = false;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    final file = File(picked.path);
    final size = await file.length();

    await _controller?.dispose();
    _controller = null;

    final controller = VideoPlayerController.file(file);
    final watch = Stopwatch()..start();
    setState(() {
      _loading = true;
      _error = null;
      _fileName = picked.name;
      _bytes = size;
      _initMs = 0;
    });

    try {
      await controller.initialize();
      watch.stop();
      // 静音 + 循环，与将来皮肤的实际用法一致
      await controller.setVolume(0);
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _initMs = watch.elapsedMilliseconds;
        _loading = false;
      });
    } catch (e) {
      watch.stop();
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    final c = _controller;

    return V4PageScaffold(
        body: Column(children: [
      const BeePageHeader(title: '视频皮肤测试', leading: BackButton()),
      Expanded(
          child: ListView(padding: const EdgeInsets.all(17), children: [
        BeeSurface(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _loading
                      ? const Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2)))
                      : c != null && c.value.isInitialized
                          ? FittedBox(
                              fit: BoxFit.cover,
                              clipBehavior: Clip.hardEdge,
                              child: SizedBox(
                                width: c.value.size.width,
                                height: c.value.size.height,
                                child: VideoPlayer(c),
                              ),
                            )
                          : Center(
                              child: Text('未选择视频',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.white54))),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                BeeButton(
                    label: _loading ? '选择中…' : '选择视频',
                    onPressed: _loading ? null : _pick),
                BeeButton(
                    label: c != null && c.value.isPlaying ? '暂停' : '播放',
                    kind: BeeButtonKind.secondary,
                    onPressed: c == null ? null : _togglePlay),
                BeeButton(
                    label: '释放',
                    kind: BeeButtonKind.secondary,
                    onPressed: c == null
                        ? null
                        : () async {
                            await c.pause();
                            await c.dispose();
                            if (!mounted) return;
                            setState(() {
                              _controller = null;
                              _fileName = null;
                              _bytes = 0;
                              _initMs = 0;
                            });
                          }),
              ]),
            ])),
        const SizedBox(height: 12),
        BeeSurface(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row('文件', _fileName ?? '—', hint),
            _row('大小', _bytes == 0 ? '—' : '${(_bytes / 1048576).toStringAsFixed(1)} MB', hint),
            _row('分辨率',
                c == null ? '—' : '${c.value.size.width.toInt()} × ${c.value.size.height.toInt()}', hint),
            _row('时长',
                c == null ? '—' : '${(c.value.duration.inMilliseconds / 1000).toStringAsFixed(1)} 秒', hint),
            _row('初始化耗时', _initMs == 0 ? '—' : '$_initMs ms', hint),
            _row('状态',
                c == null ? '未初始化' : '${c.value.isInitialized ? "已就绪" : "未就绪"}${_error == null ? "" : " / 有错误"}',
                hint),
          ],
        )),
        if (_error != null) ...[
          const SizedBox(height: 12),
          BeeSurface(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BeeStatus(
                  label: '初始化失败', icon: BeeLineIcon('CircleAlert'),
                  tone: BeeTone.error),
              const SizedBox(height: 8),
              SelectableText(_error!,
                  style: const TextStyle(fontSize: 12, height: 1.5)),
              const SizedBox(height: 8),
              Text('把这段文字发我，就能判断是解码器不支持还是文件格式问题。',
                  style: hint),
            ],
          )),
        ],
        const SizedBox(height: 12),
        Text(
            '这一步只验证能不能播。确认可用后才会接入皮肤系统（含后台暂停、'
            '路由可见性、多皮肤管理等）。',
            style: hint),
      ])),
    ]));
  }

  Widget _row(String label, String value, TextStyle hint) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 84, child: Text(label, style: hint)),
          Expanded(
              child: Text(value,
                  style: const TextStyle(fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis)),
        ]),
      );
}
