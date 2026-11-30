import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:intl/intl.dart';

import '../../services/platform/notification_probe_service.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';

/// C-0 探针：通知采样调试页。
///
/// 存在的唯一目的：在真实设备上看清微信/支付宝的支付通知里到底有没有金额与商户
/// 名，用真实样本决定「通知监听自动入账」这条路走不走得通。验证完这个页面会随
/// 功能一起移除或正式化。
///
/// 因此这里刻意不接入 l10n：文案只服务当前这一次验证，等方案定稿再国际化，
/// 避免为临时页面往 5 个语言包各加十几条 key。
class NotificationProbePage extends StatefulWidget {
  const NotificationProbePage({super.key});

  @override
  State<NotificationProbePage> createState() => _NotificationProbePageState();
}

class _NotificationProbePageState extends State<NotificationProbePage> {
  bool _loading = true;
  bool _granted = false;
  bool _enabled = false;
  List<NotificationProbeRecord> _records = const [];
  NotificationProbeStats _stats = const NotificationProbeStats(0, 0, 0);

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final granted = await NotificationProbeService.isPermissionGranted();
    final enabled = await NotificationProbeService.isEnabled();
    final records = await NotificationProbeService.readRecords();
    final stats = await NotificationProbeService.stats();
    if (!mounted) return;
    setState(() {
      _granted = granted;
      _enabled = enabled;
      _records = records;
      _stats = stats;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    if (value && !_granted) {
      // 没授权时开关开了也收不到任何东西，直接引导去授权
      await NotificationProbeService.openPermissionSettings();
      return;
    }
    await NotificationProbeService.setEnabled(value);
    await _reload();
  }

  Future<void> _copyAll() async {
    final text = await NotificationProbeService.exportText();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showBeeToast(context, text.isEmpty ? '暂无记录' : '已复制 ${text.length} 字符',
          tone: BeeTone.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    return V4PageScaffold(
        body: Column(children: [
      BeePageHeader(
          title: '通知采样探针',
          leading: const BackButton(),
          actions: [
            IconButton(
                onPressed: _loading ? null : _reload,
                icon: const Icon(Icons.refresh, size: 20))
          ]),
      Expanded(
          child: ListView(padding: const EdgeInsets.all(17), children: [
        Text(
          '用途：确认微信/支付宝的支付通知里有没有可解析的金额和商户名。'
          '本页只采样、不记账，数据仅存在本机，可随时清空。',
          style: hint,
        ),
        const SizedBox(height: 12),
        BeeSurface(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            BeeMenuRow(
              title: '通知使用权',
              subtitle: _granted ? '已授予' : '未授予，点击前往系统设置',
              leading: const BeeLineIcon('Bell', size: 20),
              onTap: () => NotificationProbeService.openPermissionSettings(),
            ),
            const BeeDivider(),
            BeeToggleRow(
              title: '开启采样',
              subtitle: _granted ? '只采集微信与支付宝的通知' : '需先授予通知使用权',
              value: _enabled,
              onChanged: _toggle,
            ),
          ]),
        ),
        const SizedBox(height: 12),
        BeeSurface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            _stat('总计', _stats.total),
            _stat('疑似支付', _stats.accepted),
            _stat('含金额', _stats.withAmount),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: BeeButton(
                  label: '复制全部记录',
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
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_records.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
                child: Text('还没有采样记录。开启采样后用微信/支付宝付一笔试试。',
                    style: hint, textAlign: TextAlign.center)),
          )
        else
          for (final record in _records) _recordCard(record),
        const SizedBox(height: 24),
        Text(
          '隐私说明：只处理白名单包名，其余通知（含短信验证码）在原生层直接丢弃，'
          '不解析、不落盘。正文截断 60 字，不保存图片与通知附件。',
          style: hint,
        ),
      ])),
    ]));
  }

  Widget _stat(String label, int value) => Expanded(
          child: Column(children: [
        Text('$value',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(label,
            style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
      ]));

  Widget _recordCard(NotificationProbeRecord record) {
    final muted = TextStyle(
        fontSize: 12, color: Theme.of(context).hintColor, height: 1.5);
    final time = DateFormat('MM-dd HH:mm:ss').format(record.postedAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: BeeSurface(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(record.sourceLabel,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Text(time, style: muted),
            const Spacer(),
            if (record.amountFound)
              _chip('含金额', const Color(0xFF2E7D32))
            else if (record.accepted)
              _chip('疑似支付', const Color(0xFF1565C0))
            else
              _chip('已丢弃', Theme.of(context).hintColor),
          ]),
          if (record.title.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(record.title,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600)),
          ],
          if (record.text.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(record.text,
                style: const TextStyle(fontSize: 13, height: 1.5)),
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
