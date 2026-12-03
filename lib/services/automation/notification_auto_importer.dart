import 'package:shared_preferences/shared_preferences.dart';

import '../../data/repositories/base_repository.dart';
import '../platform/notification_probe_service.dart';
import '../system/logger_service.dart';

/// 通知自动记账的配置。存在 SharedPreferences，Dart 侧读写（原生不参与）。
class NotificationAutoImportConfig {
  const NotificationAutoImportConfig({
    this.enabled = false,
    this.expenseCategoryId,
    this.incomeCategoryId,
  });

  final bool enabled;
  final int? expenseCategoryId;
  final int? incomeCategoryId;

  static const _kEnabled = 'notification_auto_import_enabled';
  static const _kExpense = 'notification_auto_import_expense_category';
  static const _kIncome = 'notification_auto_import_income_category';

  static Future<NotificationAutoImportConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return NotificationAutoImportConfig(
      enabled: prefs.getBool(_kEnabled) ?? false,
      expenseCategoryId: prefs.getInt(_kExpense),
      incomeCategoryId: prefs.getInt(_kIncome),
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, enabled);
    if (expenseCategoryId == null) {
      await prefs.remove(_kExpense);
    } else {
      await prefs.setInt(_kExpense, expenseCategoryId!);
    }
    if (incomeCategoryId == null) {
      await prefs.remove(_kIncome);
    } else {
      await prefs.setInt(_kIncome, incomeCategoryId!);
    }
  }

  NotificationAutoImportConfig copyWith({
    bool? enabled,
    int? expenseCategoryId,
    int? incomeCategoryId,
    bool clearExpense = false,
    bool clearIncome = false,
  }) =>
      NotificationAutoImportConfig(
        enabled: enabled ?? this.enabled,
        expenseCategoryId:
            clearExpense ? null : (expenseCategoryId ?? this.expenseCategoryId),
        incomeCategoryId:
            clearIncome ? null : (incomeCategoryId ?? this.incomeCategoryId),
      );
}

class NotificationAutoImportReport {
  const NotificationAutoImportReport({
    this.imported = 0,
    this.duplicated = 0,
    this.pending = 0,
  });

  /// 已写入账本的条数
  final int imported;

  /// 判定为重复（3 分钟内同额同向）而丢弃的条数
  final int duplicated;

  /// 解析成功但缺分类等原因未入账，仍留在日志里的条数
  final int pending;

  bool get isEmpty => imported == 0 && duplicated == 0 && pending == 0;
}

/// 把通知日志里"解析成功"的记录写进账本。
///
/// 触发时机：启动、回到前台、或用户在日志页手动点。原生侧不直接写库——
/// 账本由 Drift 管理（schema、同步表、统计缓存都在 Dart 层），跨语言直写风险太高。
class NotificationAutoImporter {
  NotificationAutoImporter._();

  static const _tag = 'NotificationAutoImport';

  /// 去重时间窗。真实样本里银行通知比支付晚 0–50 秒，留 3 倍余量。
  static const Duration _window = Duration(minutes: 3);

  static Future<NotificationAutoImportReport> run({
    required BaseRepository repo,
    required int ledgerId,
    NotificationAutoImportConfig? config,
  }) async {
    final cfg = config ?? await NotificationAutoImportConfig.load();
    if (!cfg.enabled) {
      logger.info(_tag, '自动入账开关关闭，跳过');
      return const NotificationAutoImportReport();
    }

    final records = await NotificationProbeService.readRecords();
    // 只处理解析出金额且方向明确的；占位通知、折叠丢失的都不动，留在日志里
    final eligible = records
        .where((r) => r.amount != null && r.direction != 'unknown')
        .toList()
      ..sort((a, b) => a.postedAt.compareTo(b.postedAt));
    logger.info(
        _tag,
        '读取通知日志 ${records.length} 条，可入账 ${eligible.length} 条'
        '（支出分类=${cfg.expenseCategoryId ?? "未配"}，'
        '收入分类=${cfg.incomeCategoryId ?? "未配"}）');
    if (eligible.isEmpty) return const NotificationAutoImportReport();

    // 一次性取回窗口内的已有交易，避免逐条查库
    final from = eligible.first.postedAt.subtract(_window);
    final to = eligible.last.postedAt.add(_window);
    final pool = <_Seen>[];
    try {
      final existing = await repo.getTransactionsByLedgerInRange(
          ledgerId: ledgerId, start: from, end: to);
      for (final t in existing) {
        pool.add(_Seen(t.happenedAt, t.type, t.amount));
      }
    } catch (e) {
      logger.warning(_tag, '查询已有交易失败，本次不查重', e);
    }

    var imported = 0, duplicated = 0, pending = 0;
    final consumed = <String>[];

    for (final r in eligible) {
      final isIncome = r.isIncome;
      final categoryId =
          isIncome ? cfg.incomeCategoryId : cfg.expenseCategoryId;
      // 没配分类就不入账：宁可留着让你配好再处理，也不要记到错的分类里
      if (categoryId == null) {
        logger.debug(_tag, '未配${isIncome ? "收入" : "支出"}分类，暂不入账：${r.sourceLabel}');
        pending++;
        continue;
      }
      final type = isIncome ? 'income' : 'expense';
      final amount = r.amount!;

      if (_takeMatch(pool, r.postedAt, type, amount)) {
        logger.debug(_tag,
            '判重复跳过：${r.sourceLabel} $type $amount @${r.postedAt}');
        duplicated++;
        if (r.id.isNotEmpty) consumed.add(r.id);
        continue;
      }

      try {
        await repo.addTransaction(
          ledgerId: ledgerId,
          type: type,
          amount: amount,
          categoryId: categoryId,
          happenedAt: r.postedAt,
          note: '[自动] ${r.sourceLabel}',
        );
        pool.add(_Seen(r.postedAt, type, amount));
        imported++;
        if (r.id.isNotEmpty) consumed.add(r.id);
      } catch (e) {
        logger.warning(_tag, '写入失败 ${r.sourceLabel} ${r.amount}', e);
        pending++;
      }
    }

    if (consumed.isNotEmpty) {
      await NotificationProbeService.removeRecords(consumed);
    }

    final report = NotificationAutoImportReport(
        imported: imported, duplicated: duplicated, pending: pending);
    logger.info(
        _tag,
        '通知入账结束：新增 $imported，重复 $duplicated，待处理 $pending，'
        '已从队列移除 ${consumed.length} 条');
    return report;
  }

  /// 从池中取一条"同方向 + 同金额 + 时间差在窗口内"的记录并消费掉。
  /// 一对一消费，避免两笔真实消费被同一条已有记录抵掉。
  static bool _takeMatch(
      List<_Seen> pool, DateTime at, String type, double amount) {
    for (var i = 0; i < pool.length; i++) {
      final s = pool[i];
      if (s.type != type) continue;
      if ((s.amount - amount).abs() > 0.005) continue;
      if (s.at.difference(at).abs() > _window) continue;
      pool.removeAt(i);
      return true;
    }
    return false;
  }
}

class _Seen {
  const _Seen(this.at, this.type, this.amount);
  final DateTime at;
  final String type;
  final double amount;
}
