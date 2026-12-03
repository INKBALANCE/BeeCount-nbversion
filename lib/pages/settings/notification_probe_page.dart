import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/db.dart';
import '../../providers.dart';
import '../../services/automation/notification_auto_importer.dart';
import '../../services/platform/notification_probe_service.dart';
import '../../services/system/logger_service.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';
import 'notification_probe_apps_page.dart';

/// 通知自动记账 + 通知日志。
///
/// 上半部分配置（开关与兜底分类），下半部分日志（解析结果与未入账原因）。
/// 原生侧只采样与解析，入账在 Dart 侧完成——账本由 Drift 管理，跨语言直写风险高。
class NotificationProbePage extends ConsumerStatefulWidget {
  const NotificationProbePage({super.key});

  @override
  ConsumerState<NotificationProbePage> createState() =>
      _NotificationProbePageState();
}

class _NotificationProbePageState
    extends ConsumerState<NotificationProbePage> with WidgetsBindingObserver {
  bool _loading = true;
  bool _running = false;
  bool _granted = false;
  bool _connected = false;

  /// 只认 onListenerConnected 回调；_connected 还包含"最近有通知"的兜底。
  bool _callbackConnected = false;
  bool _enabled = false;
  Set<String> _allowed = <String>{};
  DateTime? _lastEventAt;
  List<NotificationProbeRecord> _records = const [];
  NotificationProbeStats _stats = const NotificationProbeStats(0, 0, 0);
  NotificationAutoImportConfig _config = const NotificationAutoImportConfig();
  List<Category> _categories = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final granted = await NotificationProbeService.isPermissionGranted();
    final connected = await NotificationProbeService.isConnected();
    final enabled = await NotificationProbeService.isEnabled();
    final allowed = await NotificationProbeService.allowedPackages();
    final records = await NotificationProbeService.readRecords();
    final stats = await NotificationProbeService.stats();
    final diagnostics = await NotificationProbeService.diagnostics();
    final callbackConnected = diagnostics['callbackConnected'] == true;
    final lastEventMs = (diagnostics['lastEventAt'] as num?)?.toInt() ?? 0;
    final config = await NotificationAutoImportConfig.load();
    List<Category> categories = const [];
    try {
      categories =
          await ref.read(repositoryProvider).getAllCategoriesIncludingShared();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _granted = granted;
      _connected = connected;
      _callbackConnected = callbackConnected;
      _enabled = enabled;
      _allowed = allowed;
      _records = records;
      _stats = stats;
      _lastEventAt = lastEventMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(lastEventMs)
          : null;
      _config = config;
      _categories = categories;
      _loading = false;
    });
  }

  Future<void> _toggleSampling(bool value) async {
    if (value && !_granted) {
      await NotificationProbeService.openPermissionSettings();
      return;
    }
    await NotificationProbeService.setEnabled(value);
    await _reload();
  }

  /// 重连：请求系统重绑 -> 轮询确认 -> 仍不通就给出可执行的引导。
  ///
  /// 不再自动跳设置页：用户已经主动点过重试，再被强行跳走只会更困惑。
  Future<void> _reconnect() async {
    if (!_granted) {
      await NotificationProbeService.openPermissionSettings();
      return;
    }
    await NotificationProbeService.setEnabled(true);
    final ok = await NotificationProbeService.rebind();
    logger.info('Listener', '手动重绑请求，系统应答=$ok');
    for (final wait in const [300, 800, 1500, 3000]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      await _reload();
      if (_callbackConnected) {
        logger.info('Listener', '手动重绑成功');
        return;
      }
    }
    if (!mounted) return;
    logger.warning('Listener', '手动重绑未恢复，回调仍未触发');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('监听服务仍未连上'),
        content: const Text(
            '系统侧可能还挂着上一次的绑定。请到「通知使用权」里把本应用的开关'
            '关掉、再重新打开，等几秒后回来看。\n\n'
            '如果反复如此，把本应用加入「应用启动管理」的自启动白名单，'
            '否则后台会被系统清理。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await NotificationProbeService.openPermissionSettings();
              },
              child: const Text('去设置')),
        ],
      ),
    );
  }

  /// 一键复制当前状态，排查时直接贴出来，不用逐项念。
  Future<void> _copyDiagnostics() async {
    String ago(DateTime at) {
      final diff = DateTime.now().difference(at);
      if (diff.inMinutes < 1) return '刚刚';
      if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
      if (diff.inHours < 24) return '${diff.inHours} 小时前';
      return '${diff.inDays} 天前';
    }

    final text = [
      '权限: ${_granted ? "已授予" : "未授予"}',
      '服务回调: ${_callbackConnected ? "已连接" : "未触发"}',
      '兜底判定: ${_connected ? "认为已连接" : "未连接"}',
      '最近通知: ${_lastEventAt == null ? "无记录" : ago(_lastEventAt!)}',
      '采样开关: ${_enabled ? "开" : "关"}',
      '允许的 App: ${_allowed.length} 个',
      '队列: ${_stats.total} 条（疑似支付 ${_stats.accepted}，含金额 ${_stats.withAmount}）',
      '自动入账: ${_config.enabled ? "开" : "关"}，'
          '支出分类=${_config.expenseCategoryId ?? "未配"}，'
          '收入分类=${_config.incomeCategoryId ?? "未配"}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showBeeToast(context, '诊断信息已复制', tone: BeeTone.success);
    }
  }

  Future<void> _saveConfig(NotificationAutoImportConfig next) async {
    await next.save();
    if (mounted) setState(() => _config = next);
  }

  Future<void> _pickCategory({required bool income}) async {
    final list = _categories
        .where((c) => c.kind == (income ? 'income' : 'expense'))
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final byId = {for (final c in _categories) c.id: c};
    final picked = await showBeeSheet<int>(
      context,
      title: income ? '收入分类' : '支出分类',
      child: SizedBox(
        height: 360,
        child: ListView.builder(
          itemCount: list.length,
          itemBuilder: (context, i) {
            final c = list[i];
            final parent = c.parentId == null ? null : byId[c.parentId];
            final selected = income
                ? _config.incomeCategoryId == c.id
                : _config.expenseCategoryId == c.id;
            return ListTile(
              title: Text(parent == null ? c.name : '${parent.name} · ${c.name}'),
              trailing: selected ? const Icon(Icons.check, size: 18) : null,
              onTap: () => Navigator.pop(context, c.id),
            );
          },
        ),
      ),
    );
    if (picked == null) return;
    await _saveConfig(income
        ? _config.copyWith(incomeCategoryId: picked)
        : _config.copyWith(expenseCategoryId: picked));
  }

  Future<void> _runImport() async {
    setState(() => _running = true);
    try {
      final report = await NotificationAutoImporter.run(
        repo: ref.read(repositoryProvider),
        ledgerId: ref.read(currentLedgerIdProvider),
        config: _config,
      );
      if (!mounted) return;
      if (report.isEmpty) {
        showBeeToast(context, '没有可入账的记录', tone: BeeTone.neutral);
      } else {
        showBeeToast(
            context,
            '入账 ${report.imported} · 重复 ${report.duplicated} · 待处理 ${report.pending}',
            tone: BeeTone.success);
        ref.read(statsRefreshProvider.notifier).state++;
      }
    } finally {
      if (mounted) setState(() => _running = false);
      await _reload();
    }
  }

  Future<void> _copyAll() async {
    final text = await NotificationProbeService.exportText();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showBeeToast(context, text.isEmpty ? '暂无记录' : '已复制', tone: BeeTone.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    final byId = {for (final c in _categories) c.id: c};
    String nameOf(int? id) {
      if (id == null) return '未设置';
      final c = byId[id];
      if (c == null) return '已删除';
      final parent = c.parentId == null ? null : byId[c.parentId];
      return parent == null ? c.name : '${parent.name} · ${c.name}';
    }

    return V4PageScaffold(
        body: Column(children: [
      BeePageHeader(
          title: '通知记账',
          leading: const BackButton(),
          actions: [
            IconButton(
                onPressed: _loading ? null : _reload,
                icon: const Icon(Icons.refresh, size: 20))
          ]),
      Expanded(
          child: ListView(padding: const EdgeInsets.all(17), children: [
        _statusCard(hint, nameOf),
        if (!_enabled || !_connected) ...[
          const SizedBox(height: 10),
          _warn(),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => NotificationProbeService.openAppSettings(),
            child: const Text('鸿蒙需在「应用启动管理」允许自启动，否则服务会被清理'),
          ),
        ),
        const SizedBox(height: 12),
        _configCard(nameOf),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: BeeButton(
                  label: _running ? '处理中…' : '立即入账',
                  kind: BeeButtonKind.primary,
                  onPressed: _loading || _running ? null : _runImport)),
          const SizedBox(width: 12),
          Expanded(
              child: BeeButton(
                  label: '复制',
                  kind: BeeButtonKind.secondary,
                  onPressed: _loading ? null : _copyAll)),
          const SizedBox(width: 12),
          Expanded(
              child: BeeButton(
                  label: '清空',
                  kind: BeeButtonKind.secondary,
                  onPressed: _loading
                      ? null
                      : () async {
                          await NotificationProbeService.clear();
                          await _reload();
                        })),
        ]),
        const SizedBox(height: 16),
        Text('日志 ${_stats.total} 条', style: hint),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_records.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(child: Text('暂无记录', style: hint)),
          )
        else
          for (final record in _records) _recordCard(record, hint),
        const SizedBox(height: 24),
        Text('只处理白名单 App 的通知；短信、聊天等不采集。', style: hint),
      ])),
    ]));
  }

  String _ago(DateTime at) {
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    return '${diff.inDays} 天前';
  }

  Widget _statusCard(TextStyle hint, String Function(int?) nameOf) => BeeSurface(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(children: [
          BeeMenuRow(
            title: '通知使用权',
            subtitle: _granted ? '已授予' : '未授予，点此设置',
            leading: const BeeLineIcon('Bell', size: 20),
            onTap: () => NotificationProbeService.openPermissionSettings(),
          ),
          const BeeDivider(),
          BeeMenuRow(
            title: '监听服务',
            // 三态：回调确认 / 仅靠最近通知推断 / 真的断了。
            // 中间态很关键——服务被系统解绑后回调不会再触发，但队列里还有
            // 近期记录，只报"已连接"会让用户以为一切正常。
            subtitle: _callbackConnected
                ? (_lastEventAt == null
                    ? '已连接'
                    : '已连接 · 最近 ${_ago(_lastEventAt!)}')
                : _connected
                    ? '回调未触发（${_lastEventAt == null ? "无记录" : "${_ago(_lastEventAt!)}有通知"}），点此重绑'
                    : '未连接，点此重绑',
            leading: const BeeLineIcon('Zap', size: 20),
            onTap: _reconnect,
          ),
          const BeeDivider(),
          BeeMenuRow(
            title: '复制诊断信息',
            subtitle: '权限 / 连接 / 队列 / 开关一次带走',
            leading: const BeeLineIcon('Copy', size: 20),
            onTap: _copyDiagnostics,
          ),
          const BeeDivider(),
          BeeMenuRow(
            title: '监听的 App',
            subtitle: _allowed.isEmpty ? '未选择' : '已选 ${_allowed.length} 个',
            leading: const BeeLineIcon('Sparkles', size: 20),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const NotificationProbeAppsPage()));
              await _reload();
            },
          ),
          const BeeDivider(),
          BeeToggleRow(
            title: '采集通知',
            subtitle: _enabled ? '开' : '关',
            value: _enabled,
            onChanged: _toggleSampling,
          ),
        ]),
      );

  Widget _warn() => BeeStatus(
      label: '采集未开启或服务未连接，此时收不到通知',
      tone: BeeTone.warning);

  Widget _configCard(String Function(int?) nameOf) => BeeSurface(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(children: [
          BeeToggleRow(
            title: '自动入账',
            subtitle: _config.enabled ? '解析成功后直接写入账本' : '关闭',
            value: _config.enabled,
            onChanged: (v) => _saveConfig(_config.copyWith(enabled: v)),
          ),
          const BeeDivider(),
          BeeMenuRow(
            title: '支出分类',
            subtitle: nameOf(_config.expenseCategoryId),
            leading: const BeeLineIcon('Shapes', size: 20),
            onTap: () => _pickCategory(income: false),
          ),
          const BeeDivider(),
          BeeMenuRow(
            title: '收入分类',
            subtitle: nameOf(_config.incomeCategoryId),
            leading: const BeeLineIcon('Coins', size: 20),
            onTap: () => _pickCategory(income: true),
          ),
        ]),
      );

  Widget _recordCard(NotificationProbeRecord record, TextStyle hint) {
    final time = DateFormat('MM-dd HH:mm:ss').format(record.postedAt);
    final amount = record.amount;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: BeeSurface(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(record.sourceLabel,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Text(time, style: hint),
            const Spacer(),
            if (record.isParsed)
              _chip('可入账', const Color(0xFF2E7D32))
            else if (record.empty)
              _chip('无正文', const Color(0xFFC62828))
            else
              _chip('待人工', const Color(0xFFF9A825)),
          ]),
          const SizedBox(height: 6),
          if (amount == null)
            Text('无金额', style: hint)
          else
            Row(children: [
              Text('${record.isIncome ? '+' : '-'}¥${amount.toStringAsFixed(2)}',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: record.isIncome
                          ? const Color(0xFFC62828)
                          : const Color(0xFF2E7D32))),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    if (record.cardTail.isNotEmpty) '卡${record.cardTail}',
                    if (record.channelHint.isNotEmpty) record.channelHint,
                    if (record.folded > 1) '折叠${record.folded}条',
                  ].join(' · '),
                  style: hint,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          if (record.cleaned.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(record.cleaned,
                style: const TextStyle(fontSize: 12, height: 1.4)),
          ],
        ]),
      ),
    );
  }

  Widget _chip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: TextStyle(fontSize: 11, color: color)),
      );
}
