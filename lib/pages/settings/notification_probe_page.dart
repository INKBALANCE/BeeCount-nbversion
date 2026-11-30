import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:intl/intl.dart';

import '../../services/platform/notification_probe_service.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';
import 'notification_probe_apps_page.dart';

/// C-0 探针：通知采样调试页。
///
/// 存在的唯一目的：在真实设备上看清微信/支付宝的支付通知里到底有没有金额与商户
/// 名，用真实样本决定「通知监听自动入账」这条路走不走得通。
///
/// 三个状态必须分开显示，否则"没记录"无法定位：
///   ① 通知使用权 —— 系统设置里是否勾选了本应用
///   ② 监听服务   —— 系统是否真的把服务绑上了（勾选权限不等于已连接）
///   ③ 开启采样   —— 本模块自己的开关，关着时一条都不记
///
/// 因此这里刻意不接 l10n：文案只服务当前这一次验证，方案定稿再国际化。
class NotificationProbePage extends StatefulWidget {
  const NotificationProbePage({super.key});

  @override
  State<NotificationProbePage> createState() => _NotificationProbePageState();
}

class _NotificationProbePageState extends State<NotificationProbePage>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _granted = false;
  bool _connected = false;
  bool _enabled = false;
  List<NotificationProbeRecord> _records = const [];
  NotificationProbeStats _stats = const NotificationProbeStats(0, 0, 0);
  Set<String> _allowed = <String>{};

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

  /// 从微信/支付宝切回来时自动刷新，否则看到的是离开前的旧列表。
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
    final records = await NotificationProbeService.readRecords();
    final stats = await NotificationProbeService.stats();
    final allowed = await NotificationProbeService.allowedPackages();
    if (!mounted) return;
    setState(() {
      _granted = granted;
      _connected = connected;
      _enabled = enabled;
      _records = records;
      _stats = stats;
      _allowed = allowed;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    if (value && !_granted) {
      await NotificationProbeService.openPermissionSettings();
      return;
    }
    await NotificationProbeService.setEnabled(value);
    await _reload();
  }

  /// 权限已授予但服务没连上时，重新请求系统绑定。
  Future<void> _reconnect() async {
    if (!_granted) {
      await NotificationProbeService.openPermissionSettings();
      return;
    }
    await NotificationProbeService.setEnabled(true);
    await Future<void>.delayed(const Duration(milliseconds: 800));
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
              title: '① 通知使用权',
              subtitle: _granted ? '已授予' : '未授予，点击前往系统设置',
              leading: const BeeLineIcon('Bell', size: 20),
              onTap: () => NotificationProbeService.openPermissionSettings(),
            ),
            const BeeDivider(),
            BeeMenuRow(
              title: '② 监听服务',
              subtitle: _connected ? '已连接' : '未连接，点击重新绑定',
              leading: const BeeLineIcon('Zap', size: 20),
              onTap: _reconnect,
            ),
            const BeeDivider(),
            BeeToggleRow(
              title: '③ 开启采样',
              subtitle:
                  _enabled ? '只采集微信与支付宝的通知' : '未开启时一条都不会记录',
              value: _enabled,
              onChanged: _toggle,
            ),
            const BeeDivider(),
            BeeMenuRow(
              title: '④ 允许监听的 App',
              subtitle: _allowed.isEmpty
                  ? '未选择，不会记录任何通知'
                  : '已选 ${_allowed.length} 个（含银行 App 需自行添加）',
              leading: const BeeLineIcon('Sparkles', size: 20),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const NotificationProbeAppsPage()));
                await _reload();
              },
            ),
          ]),
        ),
        if (_enabled && !_connected) ...[
          const SizedBox(height: 10),
          BeeStatus(
              label: '采样已开启，但系统没有把监听服务绑上，这个状态下收不到通知。'
                  '点上面的「② 监听服务」重新绑定，或重启手机再试。',
              tone: BeeTone.warning),
        ],
        if (!_enabled) ...[
          const SizedBox(height: 10),
          BeeStatus(
              label: '采样开关处于关闭状态，此时不会记录任何通知。',
              tone: BeeTone.warning),
        ],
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
        const SizedBox(height: 8),
        BeeButton(
            label: '写入一条自检记录（验证落盘链路）',
            kind: BeeButtonKind.secondary,
            onPressed: _loading
                ? null
                : () async {
                    await NotificationProbeService.selfTest();
                    await _reload();
                  }),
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
            if (record.channel.isNotEmpty) ...[
              const SizedBox(width: 6),
              Flexible(
                  child: Text(record.channel,
                      style: muted, overflow: TextOverflow.ellipsis)),
            ],
            const Spacer(),
            if (record.isParsed)
              _chip('已解析', const Color(0xFF2E7D32))
            else if (record.empty)
              _chip('无正文', const Color(0xFFC62828))
            else if (record.accepted)
              _chip('待人工', const Color(0xFFF9A825))
            else
              _chip('已丢弃', Theme.of(context).hintColor),
          ]),
          const SizedBox(height: 8),
          _parsedLine(record, muted),
          if (record.empty) ...[
            const SizedBox(height: 6),
            Text('收到了通知，但 App 没有下发正文（可能被系统隐藏或只发了占位文案）',
                style: muted),
          ],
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

  /// 把解析结果摊开显示：金额 / 方向 / 卡尾号 / 渠道。
  /// 这一行是判断"解析准不准"的唯一依据，也是后续自动入账的输入预览。
  Widget _parsedLine(NotificationProbeRecord record, TextStyle muted) {
    final amount = record.amount;
    if (amount == null) {
      return Row(children: [
        _chip('无法解析', const Color(0xFFC62828)),
        const SizedBox(width: 8),
        Expanded(
            child: Text('没有可识别的金额，这类通知只能手动记',
                style: muted, overflow: TextOverflow.ellipsis)),
      ]);
    }
    final sign = record.isIncome
        ? '+'
        : record.isExpense
            ? '-'
            : '';
    final color = record.isIncome
        ? const Color(0xFFC62828) // 收入红（国内习惯：红涨）
        : record.isExpense
            ? const Color(0xFF2E7D32)
            : Theme.of(context).hintColor;
    final extras = <String>[
      if (record.cardTail.isNotEmpty) '卡${record.cardTail}',
      if (record.channelHint.isNotEmpty) record.channelHint,
      if (record.folded > 1) '折叠${record.folded}条(前${record.folded - 1}条已丢失)',
    ];
    return Row(children: [
      Text('$sign¥${amount.toStringAsFixed(2)}',
          style: TextStyle(
              fontSize: 16, fontWeight: FontWeight.w600, color: color)),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          extras.isEmpty ? (record.isIncome ? '收入' : '支出') : extras.join(' · '),
          style: muted,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ]);
  }

  Widget _chip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: TextStyle(fontSize: 11, color: color)),
      );
}
