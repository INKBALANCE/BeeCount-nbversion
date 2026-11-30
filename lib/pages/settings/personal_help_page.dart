import 'dart:convert';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../l10n/app_localizations.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';

/// 内置帮助中心（个人分支专用）。
///
/// 上游的帮助页是把用户送进官方文档站（count.beejz.com），那套文档讲的是云同步、
/// AI 对话、共享账本这些本分支已经摘掉的功能，而且依赖外网。这里改为读取随包
/// 发布的 assets/personal/help_center.json，离线可用，内容只描述本应用实际能力。
///
/// 文案与代码分离：改文案不必动 l10n 体系，编辑 JSON 即可。语言按 locale 取，
/// 没有对应语言时回落到中文（再退到英文）。
class PersonalHelpPage extends StatefulWidget {
  const PersonalHelpPage({super.key});

  @override
  State<PersonalHelpPage> createState() => _PersonalHelpPageState();
}

class _PersonalHelpPageState extends State<PersonalHelpPage> {
  static const String _assetPath = 'assets/personal/help_center.json';

  Map<String, dynamic>? _root;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString(_assetPath);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('help_center.json 根节点不是对象');
      }
      if (mounted) setState(() => _root = decoded);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, dynamic>? _section(String localeCode) {
    final root = _root;
    if (root == null) return null;
    final lang = localeCode.split(RegExp(r'[-_]')).first;
    for (final key in [lang, 'zh', 'en']) {
      final value = root[key];
      if (value is Map<String, dynamic>) return value;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final data = _section(locale);

    return V4PageScaffold(
        body: Column(children: [
      BeePageHeader(
          title: data?['title'] as String? ?? l.mineHelp,
          leading: const BackButton()),
      Expanded(child: _body(context, data)),
    ]));
  }

  Widget _body(BuildContext context, Map<String, dynamic>? data) {
    final l = AppLocalizations.of(context);
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('${l.commonError}: $_error', textAlign: TextAlign.center),
        ),
      );
    }
    if (data == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final sections = data['sections'];
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          data['subtitle'] as String? ?? '',
          style:
              TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
        ),
      ),
    ];

    if (sections is List) {
      for (final section in sections) {
        if (section is! Map) continue;
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8, left: 4),
          child: Text(
            '${section['title'] ?? ''}',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).hintColor),
          ),
        ));
        children.add(BeeSurface(
          padding: EdgeInsets.zero,
          child: _itemsColumn(section['items']),
        ));
        children.add(const SizedBox(height: 4));
      }
    }

    final footer = data['footer'];
    if (footer is String && footer.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8, left: 4, right: 4),
        child: Text(footer,
            style:
                TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
      ));
    }

    return ListView(padding: const EdgeInsets.all(17), children: children);
  }

  /// 一节的条目：折叠面板，避免长文案一次铺满屏幕。
  Widget _itemsColumn(dynamic items) {
    if (items is! List) return const SizedBox.shrink();
    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! Map) continue;
      if (i > 0) {
        children.add(const Divider(height: 1, indent: 16, endIndent: 16));
      }
      final body = '${item['body'] ?? ''}';
      children.add(ExpansionTile(
        title: Text('${item['title'] ?? ''}', style: const TextStyle(fontSize: 15)),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: const Border(),
        collapsedShape: const Border(),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final paragraph in body.split('\n\n'))
            if (paragraph.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(paragraph,
                    style: const TextStyle(fontSize: 13, height: 1.7)),
              ),
        ],
      ));
    }
    return Column(children: children);
  }
}
