import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';

import '../../services/platform/notification_probe_service.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';

/// 选择允许监听的 App。
///
/// 为什么不让代码硬编码银行包名：各银行包名不统一、随版本变化，猜错了就是"加了
/// 银行却收不到"。让用户从已安装应用里勾选，既准确又把隐私边界交回用户手里。
class NotificationProbeAppsPage extends StatefulWidget {
  const NotificationProbeAppsPage({super.key});

  @override
  State<NotificationProbeAppsPage> createState() =>
      _NotificationProbeAppsPageState();
}

class _NotificationProbeAppsPageState extends State<NotificationProbeAppsPage> {
  final _search = TextEditingController();
  bool _loading = true;
  String _query = '';
  List<InstalledApp> _apps = const [];
  Set<String> _allowed = <String>{};

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      setState(() => _query = _search.text.trim().toLowerCase());
    });
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final apps = await NotificationProbeService.installedApps();
    final allowed = await NotificationProbeService.allowedPackages();
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _allowed = allowed;
      _loading = false;
    });
  }

  Future<void> _toggle(InstalledApp app, bool value) async {
    final next = Set<String>.from(_allowed);
    if (value) {
      next.add(app.packageName);
    } else {
      next.remove(app.packageName);
    }
    setState(() => _allowed = next);
    await NotificationProbeService.setAllowedPackages(next);
  }

  List<InstalledApp> get _filtered {
    if (_query.isEmpty) return _apps;
    return _apps
        .where((a) =>
            a.label.toLowerCase().contains(_query) ||
            a.packageName.toLowerCase().contains(_query))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    final list = _filtered;
    return V4PageScaffold(
        body: Column(children: [
      BeePageHeader(title: '允许监听的 App', leading: const BackButton()),
      Padding(
        padding: const EdgeInsets.fromLTRB(17, 17, 17, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '只处理勾选 App 的通知，其余一律丢弃。默认已勾选微信与支付宝，'
            '银行 App 需要你自己加进来（建行、工行、中行、农行、招行等）。',
            style: hint,
          ),
          const SizedBox(height: 10),
          BeeField(
            label: '搜索应用名或包名',
            controller: _search,
            enabled: !_loading,
          ),
          const SizedBox(height: 8),
          Row(children: [
            Text('已勾选 ${_allowed.length} 个', style: hint),
            const Spacer(),
            TextButton(
              onPressed: _loading
                  ? null
                  : () async {
                      await NotificationProbeService.resetAllowedPackages();
                      await _load();
                    },
              child: const Text('恢复默认（仅微信/支付宝）'),
            ),
          ]),
        ]),
      ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 17),
                itemCount: list.length,
                itemBuilder: (context, index) {
                  final app = list[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: BeeSurface(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: CheckboxListTile(
                        value: _allowed.contains(app.packageName),
                        onChanged: (v) => _toggle(app, v ?? false),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.trailing,
                        title: Text(app.label,
                            style: const TextStyle(fontSize: 15)),
                        subtitle: Text(
                          app.packageName +
                              (app.isSystem ? ' · 系统应用' : ''),
                          style: hint,
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    ]));
  }
}
