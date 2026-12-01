import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widget_data_service.dart' show DailyWidgetActivity;
import 'widget_view_style.dart';

/// 小号「记账连续水迹」小组件：以 28 枚水滴格呈现最近记录，并强调当前
/// 连续记账天数而不是消费金额。
class BeeTrailView extends StatelessWidget {
  final List<DailyWidgetActivity> activity;
  final Color themeColor;
  final bool dark;
  final String titleLabel;
  final String streakSuffix;
  final String completionLabel;
  final String emptyLabel;
  final double width;
  final double height;

  const BeeTrailView({
    super.key,
    required this.activity,
    required this.themeColor,
    required this.dark,
    required this.titleLabel,
    required this.streakSuffix,
    required this.completionLabel,
    required this.emptyLabel,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final recent = activity.length > 28
        ? activity.sublist(activity.length - 28)
        : activity;
    final recorded = recent.where((day) => day.hasRecord).length;
    final streak = _currentStreak(recent);
    final dots = <bool>[for (final day in recent) day.hasRecord];
    while (dots.length < 28) {
      dots.insert(0, false);
    }

    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: widgetCardBackground(dark),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titleLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: widgetTextSecondary(dark),
                  fontSize: 11,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          if (recorded == 0)
            Expanded(
              child: Center(
                child: Text(emptyLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: widgetTextTertiary(dark), fontSize: 11)),
              ),
            )
          else ...[
            Text('$streak $streakSuffix',
                style: TextStyle(
                    color: widgetTextPrimary(dark),
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.0)),
            const SizedBox(height: 4),
            Expanded(
              // home_widget 的离屏树会给 Column 子节点松散的横向约束。
              // CustomPaint 没有 child 时默认宽度为 0，必须显式撑满，否则
              // PNG 里只会留下标题和完成率，看不到点阵。
              child: SizedBox.expand(
                child: CustomPaint(
                  painter: _DropletPainter(dots, themeColor, dark),
                ),
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(completionLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: widgetTextTertiary(dark), fontSize: 9)),
                ),
                Text('${(recorded / recent.length * 100).round()}%',
                    style: TextStyle(
                        color: widgetTextSecondary(dark),
                        fontSize: 10,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  int _currentStreak(List<DailyWidgetActivity> days) {
    var count = 0;
    for (final day in days.reversed) {
      if (!day.hasRecord) break;
      count++;
    }
    return count;
  }
}

class _DropletPainter extends CustomPainter {
  final List<bool> dots;
  final Color color;
  final bool dark;

  const _DropletPainter(this.dots, this.color, this.dark);

  @override
  void paint(Canvas canvas, Size size) {
    const rows = 4;
    const columns = 7;
    final cellWidth = size.width / (columns + 0.5);
    final rowHeight = size.height / rows;
    // 水滴比原来的六边形细长，按行高再收一道，避免相邻行尖角顶到上一行
    final radius = math.min(cellWidth * 0.40, rowHeight * 0.36);
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final index = row * columns + column;
        final center = Offset(
          cellWidth * (column + 0.5 + (row.isOdd ? 0.5 : 0)),
          rowHeight * (row + 0.5),
        );
        canvas.drawPath(
            _droplet(center, radius),
            Paint()
              ..color = dots[index]
                  ? color.withValues(alpha: 0.90)
                  : (dark
                      ? Colors.white.withValues(alpha: 0.09)
                      : const Color(0xFFF1F1F1)));
      }
    }
  }

  /// 水滴轮廓：上端收成尖角，下半部为半圆，与品牌图形的造型一致。
  static Path _droplet(Offset center, double r) {
    final topY = center.dy - r * 1.15;
    final midY = center.dy + r * 0.45;
    return Path()
      ..moveTo(center.dx, topY)
      ..cubicTo(center.dx + r * 0.55, topY + r * 0.62, center.dx + r,
          midY - r * 0.55, center.dx + r, midY)
      ..arcToPoint(Offset(center.dx - r, midY),
          radius: Radius.circular(r), clockwise: true)
      ..cubicTo(center.dx - r, midY - r * 0.55, center.dx - r * 0.55,
          topY + r * 0.62, center.dx, topY)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _DropletPainter oldDelegate) =>
      oldDelegate.dots != dots ||
      oldDelegate.color != color ||
      oldDelegate.dark != dark;
}
