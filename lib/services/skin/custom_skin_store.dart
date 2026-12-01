import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../system/logger_service.dart';
import 'skin_thumbnail.dart';

/// 自定义皮肤在 `headerSkin` 里的 id 前缀（`custom:<id>`）。
/// 放在存储层：导出服务也要用，service 不能反向依赖 provider。
const String kCustomSkinPrefix = 'custom:';

/// 自定义皮肤类型。三种共用存储与选择逻辑，只在渲染层分叉。
enum CustomSkinKind {
  image('image'),
  kenBurns('kenBurns'),
  video('video');

  const CustomSkinKind(this.value);

  final String value;

  static CustomSkinKind fromString(String? raw) {
    for (final kind in CustomSkinKind.values) {
      if (kind.value == raw) return kind;
    }
    return CustomSkinKind.image;
  }

  /// 选择页「动态 / 静态」分组用。
  bool get isAnimated => this != CustomSkinKind.image;
}

/// 一条自定义皮肤。只记文件名不记绝对路径——容器路径在备份恢复后会变。
@immutable
class CustomSkin {
  const CustomSkin({
    required this.id,
    required this.kind,
    required this.fileName,
    required this.createdAt,
    this.mask = 0,
  });

  final String id;
  final CustomSkinKind kind;
  final String fileName;

  /// 遮罩强度 0–100，盖在背景之上、内容之下，保证文字可读。
  final int mask;

  final DateTime createdAt;

  CustomSkin copyWith({int? mask}) => CustomSkin(
        id: id,
        kind: kind,
        fileName: fileName,
        mask: mask ?? this.mask,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.value,
        'fileName': fileName,
        'mask': mask,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  static CustomSkin? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final fileName = raw['fileName'];
    if (id is! String || id.isEmpty || fileName is! String || fileName.isEmpty) {
      return null;
    }
    final ms = raw['createdAt'];
    return CustomSkin(
      id: id,
      kind: CustomSkinKind.fromString(raw['kind'] as String?),
      fileName: fileName,
      mask: (raw['mask'] is num ? (raw['mask'] as num).toInt() : 0).clamp(0, 100),
      createdAt: ms is num
          ? DateTime.fromMillisecondsSinceEpoch(ms.toInt())
          : DateTime.now(),
    );
  }
}

/// 添加自定义皮肤被拒绝的原因。
enum CustomSkinRejectReason {
  tooMany,
  imageTooLarge,
  videoTooLarge,
  videoTooLong,
  unsupportedFormat,
  copyFailed,
}

class CustomSkinException implements Exception {
  const CustomSkinException(this.reason);

  final CustomSkinRejectReason reason;

  @override
  String toString() => 'CustomSkinException($reason)';
}

/// 文件落在私有目录，元数据放 SharedPreferences。
/// 必须拷贝，不能引用相册原路径——用户删了原图背景就空了。
class CustomSkinStore {
  CustomSkinStore._();

  static const _tag = 'CustomSkinStore';
  static const _kList = 'custom_skins';

  /// 上限。超过后要求先删，避免私有目录无限膨胀。
  static const maxCount = 10;

  static const maxImageBytes = 20 * 1024 * 1024;
  static const maxVideoBytes = 100 * 1024 * 1024;
  static const maxVideoDuration = Duration(seconds: 30);

  static const _imageExts = {'jpg', 'jpeg', 'png', 'webp'};
  static const _videoExts = {'mp4', 'mov', 'm4v', 'mkv', 'webm'};

  /// 测试用：覆盖存储目录，避免依赖真实的 path_provider。
  @visibleForTesting
  static Directory? debugBaseDir;

  static Future<Directory> _dir() async {
    final base = debugBaseDir ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'custom_skins'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// 读取已保存的列表。损坏的条目直接丢弃，不让单条脏数据拖垮整个皮肤系统。
  static Future<List<CustomSkin>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kList);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <CustomSkin>[];
      for (final item in decoded) {
        final skin = CustomSkin.fromJson(item);
        if (skin != null) out.add(skin);
      }
      return out;
    } catch (e) {
      logger.warning(_tag, '自定义皮肤列表解析失败，按空处理', e);
      return const [];
    }
  }

  static Future<void> _save(List<CustomSkin> skins) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kList, jsonEncode([for (final s in skins) s.toJson()]));
  }

  /// 校验文件大小。返回 null 表示通过。
  static CustomSkinRejectReason? validateSize(
      int bytes, CustomSkinKind kind) {
    if (kind == CustomSkinKind.video) {
      return bytes > maxVideoBytes ? CustomSkinRejectReason.videoTooLarge : null;
    }
    return bytes > maxImageBytes ? CustomSkinRejectReason.imageTooLarge : null;
  }

  /// 校验视频时长。只在 [CustomSkinKind.video] 下有意义。
  static CustomSkinRejectReason? validateDuration(Duration duration) =>
      duration > maxVideoDuration ? CustomSkinRejectReason.videoTooLong : null;

  static bool _checkExt(String ext, CustomSkinKind kind) {
    final normalized = ext.toLowerCase().replaceFirst('.', '');
    return kind == CustomSkinKind.video
        ? _videoExts.contains(normalized)
        : _imageExts.contains(normalized);
  }

  /// 拷进私有目录并登记。[videoDuration] 由调用方读好传入，本类不碰平台通道。
  static Future<CustomSkin> add({
    required File source,
    required CustomSkinKind kind,
    Duration? videoDuration,
    DateTime? now,
  }) async {
    final existing = await load();
    if (existing.length >= maxCount) {
      throw const CustomSkinException(CustomSkinRejectReason.tooMany);
    }

    final ext = p.extension(source.path);
    if (!_checkExt(ext, kind)) {
      throw const CustomSkinException(CustomSkinRejectReason.unsupportedFormat);
    }

    final int bytes;
    try {
      bytes = await source.length();
    } catch (e) {
      logger.warning(_tag, '读取文件大小失败', e);
      throw const CustomSkinException(CustomSkinRejectReason.copyFailed);
    }
    final sizeError = validateSize(bytes, kind);
    if (sizeError != null) throw CustomSkinException(sizeError);

    if (kind == CustomSkinKind.video) {
      final durationError =
          videoDuration == null ? null : validateDuration(videoDuration);
      if (durationError != null) throw CustomSkinException(durationError);
    }

    final id = _newId();
    final fileName = '$id${ext.toLowerCase()}';
    final dir = await _dir();
    try {
      await source.copy(p.join(dir.path, fileName));
    } catch (e) {
      logger.warning(_tag, '拷贝皮肤文件失败', e);
      throw const CustomSkinException(CustomSkinRejectReason.copyFailed);
    }

    final skin = CustomSkin(
      id: id,
      kind: kind,
      fileName: fileName,
      createdAt: now ?? DateTime.now(),
    );
    await _save([...existing, skin]);
    logger.info(_tag, '自定义皮肤已添加: $id (${kind.value}, ${bytes}B)');
    return skin;
  }

  /// 更新遮罩强度（0–100）。
  static Future<List<CustomSkin>> setMask(String id, int mask) async {
    final list = await load();
    final next = [
      for (final s in list) s.id == id ? s.copyWith(mask: mask.clamp(0, 100)) : s
    ];
    await _save(next);
    return next;
  }

  /// 删除一条皮肤及其文件。文件删失败也照样移除条目，避免留下死记录。
  static Future<List<CustomSkin>> remove(String id) async {
    final list = await load();
    CustomSkin? target;
    for (final s in list) {
      if (s.id == id) {
        target = s;
        break;
      }
    }
    final next = list.where((s) => s.id != id).toList();
    await _save(next);
    if (target != null) {
      try {
        final dir = await _dir();
        final file = File(p.join(dir.path, target.fileName));
        if (file.existsSync()) await file.delete();
        final thumb = File(p.join(dir.path, '${target.id}_thumb.jpg'));
        if (thumb.existsSync()) await thumb.delete();
      } catch (e) {
        logger.warning(_tag, '删除皮肤文件失败（条目已移除）', e);
      }
    }
    return next;
  }

  /// 皮肤对应的文件；文件不存在时返回 null，调用方据此回退到「无皮肤」。
  /// 缩略图路径（约定为 `<id>_thumb.jpg`，与媒体同目录）。
  static Future<String> thumbPathFor(CustomSkin skin) async {
    final dir = await _dir();
    return p.join(dir.path, '${skin.id}_thumb.jpg');
  }

  /// 已存在的缩略图；没有则返回 null，界面退回类型图标。
  static Future<File?> thumbOf(CustomSkin skin) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, '${skin.id}_thumb.jpg'));
    return file.existsSync() ? file : null;
  }

  /// 抽首帧并落盘。失败返回 false，不影响皮肤本身可用。
  static Future<bool> ensureThumbnail(CustomSkin skin) async {
    if (skin.kind != CustomSkinKind.video) return false;
    try {
      if (await thumbOf(skin) != null) return true;
      final media = await fileOf(skin);
      if (media == null) return false;
      final output = await thumbPathFor(skin);
      return await SkinThumbnail.fromVideo(
          source: media.path, output: output);
    } catch (e) {
      logger.warning(_tag, '生成缩略图失败: ${skin.id}', e);
      return false;
    }
  }

  static Future<File?> fileOf(CustomSkin skin) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, skin.fileName));
    return file.existsSync() ? file : null;
  }

  /// 自增序号：同一微秒内连续添加也不会撞 id（测试里会连加多条）。
  static int _seq = 0;

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
}
