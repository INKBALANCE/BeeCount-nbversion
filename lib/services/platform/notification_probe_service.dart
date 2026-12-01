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

  /// 主动请求系统重新绑定监听服务。返回是否调用成功（不代表立即连上）。
  static Future<bool> rebind() async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('rebind') ?? false;
  }

  /// 打开应用的系统设置页（用于引导开启自启动 / 电池优化白名单）。
  static Future<void> openAppSettings() async {
    if (!isSupported) return;
    await const MethodChannel('notification_channel')
        .invokeMethod('openAppSettings');
  }

  /// 诊断信息：连接/权限/开关/最近事件时间。
  static Future<Map<String, dynamic>> diagnostics() async {
    if (!isSupported) return const {};
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('diagnostics');
    return raw?.map((k, v) => MapEntry('$k', v)) ?? const {};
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

  /// 当前允许监听的包名。从未设置过时原生侧返回默认的微信/支付宝。
  static Future<Set<String>> allowedPackages() async {
    if (!isSupported) return const {};
    final raw = await _channel.invokeMethod<List<dynamic>>('allowedPackages');
    return (raw ?? const []).map((e) => '$e').toSet();
  }

  static Future<void> setAllowedPackages(Set<String> packages) async {
    if (!isSupported) return;
    await _channel
        .invokeMethod('setAllowedPackages', {'packages': packages.toList()});
  }

  static Future<void> resetAllowedPackages() async {
    if (!isSupported) return;
    await _channel.invokeMethod('resetAllowedPackages');
  }

  /// 已安装应用（有启动图标的），供用户勾选允许监听的 App。
  static Future<List<InstalledApp>> installedApps() async {
    if (!isSupported) return const [];
    final raw = await _channel.invokeMethod<List<dynamic>>('installedApps');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => InstalledApp(
              packageName: '${e['packageName'] ?? ''}',
              label: '${e['label'] ?? ''}',
              isSystem: e['system'] == true,
              allowed: e['allowed'] == true,
            ))
        .where((e) => e.packageName.isNotEmpty)
        .toList();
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

  /// 删除指定记录（入账成功后调用），其余保留。
  static Future<void> removeRecords(List<String> ids) async {
    if (!isSupported || ids.isEmpty) return;
    await _channel.invokeMethod('removeRecords', {'ids': ids});
  }
}

class NotificationProbeRecord {
  const NotificationProbeRecord({
    this.id = '',
    this.appLabel = '',
    required this.packageName,
    required this.title,
    required this.text,
    required this.postedAt,
    required this.amountFound,
    required this.accepted,
    this.channel = '',
    this.empty = false,
    this.amount,
    this.direction = 'unknown',
    this.cardTail = '',
    this.channelHint = '',
    this.folded = 0,
    this.cleaned = '',
  });

  /// 记录唯一 id，入账成功后按 id 从日志删除。
  final String id;

  /// 应用名（原生侧取 PackageManager 标签，如"中国银行"）。
  final String appLabel;
  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;
  final bool amountFound;

  /// 是否被判定为"疑似支付通知"。false 的记录仅用于观察误杀，不进任何后续流程。
  final bool accepted;

  /// 通知渠道 id。银行 App 常把「交易提醒」和「营销推送」放在不同渠道，靠它区分。
  final String channel;

  /// 收到了通知但正文为空（App 只发了占位文案）。这种情况无法解析金额，需要人工补。
  final bool empty;

  /// 解析出的金额，null = 无法确定（如"您有1条消息"这类占位通知）。
  final double? amount;

  /// income / expense / unknown
  final String direction;

  /// 银行卡尾号（4 位），可用于自动匹配账户。
  final String cardTail;

  /// 渠道提示（财付通 / 支付宝 / 云闪付…），用于判断分类。
  final String channelHint;

  /// 微信折叠了几条。>1 表示前面还有 N-1 条内容拿不到，会漏账。
  final int folded;

  /// 剥掉折叠前缀后的正文。
  final String cleaned;

  bool get isIncome => direction == 'income';
  bool get isExpense => direction == 'expense';

  /// 是否解析成功（拿到金额且方向明确）。
  bool get isParsed => amount != null && direction != 'unknown';

  factory NotificationProbeRecord.fromMap(Map<dynamic, dynamic> map) {
    final millis = (map['at'] as num?)?.toInt() ?? 0;
    return NotificationProbeRecord(
      id: '${map['id'] ?? ''}',
      appLabel: '${map['appLabel'] ?? ''}',
      packageName: '${map['pkg'] ?? ''}',
      title: '${map['title'] ?? ''}',
      text: '${map['text'] ?? ''}',
      postedAt: DateTime.fromMillisecondsSinceEpoch(millis),
      amountFound: map['amountFound'] == true,
      accepted: map['accepted'] == true,
      channel: '${map['channel'] ?? ''}',
      empty: map['empty'] == true,
      amount: (map['amount'] as num?)?.toDouble(),
      direction: '${map['direction'] ?? 'unknown'}',
      cardTail: '${map['cardTail'] ?? ''}',
      channelHint: '${map['channelHint'] ?? ''}',
      folded: (map['folded'] as num?)?.toInt() ?? 0,
      cleaned: '${map['cleaned'] ?? ''}',
    );
  }

  /// 用于界面展示的来源简称。
  String get sourceLabel {
    if (appLabel.isNotEmpty) return appLabel;
    return switch (packageName) {
      'com.tencent.mm' => '微信',
      'com.eg.android.AlipayGphone' => '支付宝',
      'self-test' => '自检',
      _ => packageName,
    };
  }
}

class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.label,
    required this.isSystem,
    required this.allowed,
  });

  final String packageName;
  final String label;
  final bool isSystem;
  final bool allowed;
}

class NotificationProbeStats {
  const NotificationProbeStats(this.total, this.accepted, this.withAmount);
  final int total;
  final int accepted;
  final int withAmount;
}
