import 'dart:convert';
import 'dart:io';

import 'package:beecount/services/skin/custom_skin_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempRoot = Directory.systemTemp.createTempSync('skin_test_');
    CustomSkinStore.debugBaseDir = tempRoot;
  });

  tearDown(() {
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    CustomSkinStore.debugBaseDir = null;
  });

  File makeFile(String name, {int bytes = 1024}) {
    final file = File(p.join(tempRoot.path, name));
    file.writeAsBytesSync(List<int>.filled(bytes, 7));
    return file;
  }

  group('体积校验', () {
    test('图片 19MB 通过，21MB 拒绝', () {
      expect(
          CustomSkinStore.validateSize(19 * 1024 * 1024, CustomSkinKind.image),
          isNull);
      expect(
          CustomSkinStore.validateSize(21 * 1024 * 1024, CustomSkinKind.image),
          CustomSkinRejectReason.imageTooLarge);
    });

    test('视频 99MB 通过，101MB 拒绝', () {
      expect(
          CustomSkinStore.validateSize(99 * 1024 * 1024, CustomSkinKind.video),
          isNull);
      expect(
          CustomSkinStore.validateSize(101 * 1024 * 1024, CustomSkinKind.video),
          CustomSkinRejectReason.videoTooLarge);
    });

    test('图片上限独立于视频上限', () {
      // 50MB 对图片超限，对视频仍合法
      expect(CustomSkinStore.validateSize(50 * 1024 * 1024, CustomSkinKind.image),
          CustomSkinRejectReason.imageTooLarge);
      expect(CustomSkinStore.validateSize(50 * 1024 * 1024, CustomSkinKind.video),
          isNull);
    });
  });

  group('时长校验', () {
    test('29.9 秒通过，31 秒拒绝', () {
      expect(CustomSkinStore.validateDuration(const Duration(milliseconds: 29900)),
          isNull);
      expect(CustomSkinStore.validateDuration(const Duration(seconds: 31)),
          CustomSkinRejectReason.videoTooLong);
    });

    test('恰好 30 秒通过（边界取闭区间）', () {
      expect(CustomSkinStore.validateDuration(const Duration(seconds: 30)),
          isNull);
    });
  });

  group('序列化', () {
    test('往返保持字段', () {
      final skin = CustomSkin(
        id: 'a1',
        kind: CustomSkinKind.video,
        fileName: 'a1.mp4',
        mask: 42,
        createdAt: DateTime(2026, 12, 1, 12),
      );
      final back = CustomSkin.fromJson(jsonDecode(jsonEncode(skin.toJson())));
      expect(back!.id, 'a1');
      expect(back.kind, CustomSkinKind.video);
      expect(back.fileName, 'a1.mp4');
      expect(back.mask, 42);
      expect(back.createdAt, skin.createdAt);
    });

    test('缺字段或脏数据返回 null', () {
      expect(CustomSkin.fromJson(null), isNull);
      expect(CustomSkin.fromJson({'id': 'a1'}), isNull);
      expect(CustomSkin.fromJson({'id': '', 'fileName': 'x.png'}), isNull);
    });

    test('遮罩越界被裁剪到 0-100', () {
      final skin = CustomSkin.fromJson({
        'id': 'a1',
        'fileName': 'a1.png',
        'kind': 'image',
        'mask': 180,
        'createdAt': 0,
      });
      expect(skin!.mask, 100);
    });

    test('未知类型回落为静态图片', () {
      final skin = CustomSkin.fromJson({
        'id': 'a1',
        'fileName': 'a1.png',
        'kind': 'unknown',
      });
      expect(skin!.kind, CustomSkinKind.image);
    });
  });

  group('添加与删除', () {
    test('图片拷贝进私有目录并登记', () async {
      final src = makeFile('photo.png');
      final skin = await CustomSkinStore.add(
          source: src, kind: CustomSkinKind.image);

      final list = await CustomSkinStore.load();
      expect(list.length, 1);
      expect(list.first.kind, CustomSkinKind.image);
      expect(list.first.mask, 0, reason: '遮罩默认 0');

      final file = await CustomSkinStore.fileOf(skin);
      expect(file, isNotNull);
      expect(file!.existsSync(), isTrue);
      expect(file.path, isNot(src.path), reason: '必须是拷贝，不能引用原路径');
    });

    test('添加后删除，文件一并清掉', () async {
      final src = makeFile('photo.png');
      final skin = await CustomSkinStore.add(
          source: src, kind: CustomSkinKind.image);
      final file = await CustomSkinStore.fileOf(skin);

      await CustomSkinStore.remove(skin.id);
      expect(await CustomSkinStore.load(), isEmpty);
      expect(file!.existsSync(), isFalse);
    });

    test('不支持的扩展名被拒', () async {
      final src = makeFile('note.txt');
      expect(
          () => CustomSkinStore.add(source: src, kind: CustomSkinKind.image),
          throwsA(isA<CustomSkinException>().having(
              (e) => e.reason, 'reason',
              CustomSkinRejectReason.unsupportedFormat)));
    });

    test('视频超 30 秒被拒', () async {
      final src = makeFile('clip.mp4');
      expect(
          () => CustomSkinStore.add(
                source: src,
                kind: CustomSkinKind.video,
                videoDuration: const Duration(seconds: 45),
              ),
          throwsA(isA<CustomSkinException>().having(
              (e) => e.reason, 'reason',
              CustomSkinRejectReason.videoTooLong)));
      expect(await CustomSkinStore.load(), isEmpty, reason: '被拒时不应留下记录');
    });

    test('超过 10 条上限被拒', () async {
      for (var i = 0; i < CustomSkinStore.maxCount; i++) {
        await CustomSkinStore.add(
            source: makeFile('p$i.png'), kind: CustomSkinKind.image);
      }
      expect(
          () => CustomSkinStore.add(
              source: makeFile('p_extra.png'), kind: CustomSkinKind.image),
          throwsA(isA<CustomSkinException>().having(
              (e) => e.reason, 'reason', CustomSkinRejectReason.tooMany)));
      expect((await CustomSkinStore.load()).length, CustomSkinStore.maxCount);
    });

    test('遮罩写入后可按 id 读回', () async {
      final skin = await CustomSkinStore.add(
          source: makeFile('photo.png'), kind: CustomSkinKind.image);
      await CustomSkinStore.setMask(skin.id, 65);
      final list = await CustomSkinStore.load();
      expect(list.single.mask, 65);
    });

    test('文件被外部删掉时 fileOf 返回 null', () async {
      final skin = await CustomSkinStore.add(
          source: makeFile('photo.png'), kind: CustomSkinKind.image);
      final file = await CustomSkinStore.fileOf(skin);
      file!.deleteSync();
      expect(await CustomSkinStore.fileOf(skin), isNull);
    });
  });
}
