import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// 通知采样探针（C-0）的 Dart 侧封装。
///
/// 只做两件事：读采样结果、开关采样。**不写账本**——探针阶段刻意不碰记账链路，
/// 以免在验证"通知里到底有没有金额"之前就把脏数据写进账。
///
/// 原生侧实现见 android/app/src/main/kotlin/com/tntlikely/beecount/NotificationProbe.kt
class NotificationProbeService {
  NotificationProbeService._();

  static const MethodChannel _channel =
      MethodChannel('com.inkbalance.watercount/notification_probe');

  static bool get isSupported => Platform.isAndroid;

  static Future<bool> isPermissionGranted() async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('isPermissionGranted') ?? false;
  }

  static Future<void> openPermissionSettings() async {
    if (!isSupported) return;
    await _channel.invokeMethod('openPermissionSettings');
  }

  /// 系统是否真的把监听服务绑上了。
  ///
  /// 权限开关打开 ≠ 服务已连接：进程被清理或服务崩溃都会导致没连上，
  /// 那种情况下所有通知都收不到，记录永远是 0。
  static Future<bool> isConnected() async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('isConnected') ?? false;
  }

  /// 自检：直接写一条记录，验证落盘 -> 读取链路本身是否正常。
  static Future<void> selfTest() async {
    if (!isSupported) return;
    await _channel.invokeMethod('selfTest');
  }

  static Future<bool> isEnabled() async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('isEnabled') ?? false;
  }

  static Future<void> setEnabled(bool enabled) async {
    if (!isSupported) return;
    await _channel.invokeMethod('setEnabled', {'enabled': enabled});
  }

  static Future<List<NotificationProbeRecord>> readRecords() async {
    if (!isSupported) return const [];
    final raw = await _channel.invokeMethod<List<dynamic>>('readRecords');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => NotificationProbeRecord.fromMap(e))
        .toList();
  }

  static Future<NotificationProbeStats> stats() async {
    if (!isSupported) return const NotificationProbeStats(0, 0, 0);
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('stats');
    int read(String key) => (raw?[key] as num?)?.toInt() ?? 0;
    return NotificationProbeStats(
        read('total'), read('accepted'), read('withAmount'));
  }

  static Future<String> exportText() async {
    if (!isSupported) return '';
    return await _channel.invokeMethod<String>('exportText') ?? '';
  }

  static Future<void> clear() async {
    if (!isSupported) return;
    await _channel.invokeMethod('clear');
  }
}

class NotificationProbeRecord {
  const NotificationProbeRecord({
    required this.packageName,
    required this.title,
    required this.text,
    required this.postedAt,
    required this.amountFound,
    required this.accepted,
  });

  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;
  final bool amountFound;

  /// 是否被判定为"疑似支付通知"。false 的记录仅用于观察误杀，不进任何后续流程。
  final bool accepted;

  factory NotificationProbeRecord.fromMap(Map<dynamic, dynamic> map) {
    final millis = (map['at'] as num?)?.toInt() ?? 0;
    return NotificationProbeRecord(
      packageName: '${map['pkg'] ?? ''}',
      title: '${map['title'] ?? ''}',
      text: '${map['text'] ?? ''}',
      postedAt: DateTime.fromMillisecondsSinceEpoch(millis),
      amountFound: map['amountFound'] == true,
      accepted: map['accepted'] == true,
    );
  }

  /// 用于界面展示的来源简称。
  String get sourceLabel => switch (packageName) {
        'com.tencent.mm' => '微信',
        'com.eg.android.AlipayGphone' => '支付宝',
        'self-test' => '自检',
        _ => packageName,
      };
}

class NotificationProbeStats {
  const NotificationProbeStats(this.total, this.accepted, this.withAmount);
  final int total;
  final int accepted;
  final int withAmount;
}
