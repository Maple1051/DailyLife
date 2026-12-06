import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ledger/ledger_entry.dart';
import 'daily_spending.dart';

class SpendingChart extends StatefulWidget {
  const SpendingChart({super.key, required this.month, required this.days});
  final int month;
  final List<SpendingDay> days;

  @override
  State<SpendingChart> createState() => _SpendingChartState();
}

class _SpendingChartState extends State<SpendingChart> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = widget.days;
    if (days.isEmpty) return const SizedBox.shrink();
    final highest = days.fold(0, (value, day) => math.max(value, day.net));
    final lowest = days.fold(0, (value, day) => math.min(value, day.net));
    final upper = highest == 0 && lowest == 0 ? 100 : highest;
    const height = 108.0;
    final scale = height / (upper - lowest);
    final zero = upper * scale;
    final active = selected != null && selected! <= days.length
        ? days[selected! - 1]
        : null;
    final tickStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final labelHeight = MediaQuery.textScalerOf(context).scale(12) + 8;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            active == null
                ? '每日净支出 · 点击日期查看'
                : '${widget.month}月${active.day}日 · 净支出 ${money(active.net)}',
            key: const ValueKey('chart.selection'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 86),
                child: SizedBox(
                  height: height,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        upper == 0 ? '¥0' : money(upper),
                        style: tickStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        lowest == 0 ? '¥0' : money(lowest),
                        style: tickStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final width = math.max(36.0, bounds.maxWidth / days.length);
                    final barWidth = math.min(24.0, width * .48);
                    final barInset = (width - barWidth) / 2;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: width * days.length,
                        height: height + labelHeight,
                        child: Stack(
                          children: [
                            for (final y in {
                              0.0,
                              (zero - .5).clamp(0.0, height - 1),
                              height - 1,
                            })
                              Positioned(
                                top: y,
                                left: 0,
                                right: 0,
                                child: Divider(
                                  height: 1,
                                  color: colors.outlineVariant,
                                ),
                              ),
                            Row(
                              children: [
                                for (final day in days)
                                  Semantics(
                                    button: true,
                                    selected: active == day,
                                    onTap: () =>
                                        setState(() => selected = day.day),
                                    label: '${day.day}日 净支出 ${money(day.net)}',
                                    child: ExcludeSemantics(
                                      child: InkWell(
                                        key: ValueKey('chart.day.${day.day}'),
                                        onTap: () =>
                                            setState(() => selected = day.day),
                                        child: SizedBox(
                                          width: width,
                                          child: Stack(
                                            children: [
                                              Positioned(
                                                top: day.net == 0
                                                    ? (zero - 1).clamp(
                                                        0.0,
                                                        height - 2,
                                                      )
                                                    : day.net > 0
                                                    ? zero - day.net * scale
                                                    : zero,
                                                height: day.net == 0
                                                    ? 2
                                                    : day.net.abs() * scale,
                                                left: barInset,
                                                right: barInset,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: active == day
                                                        ? colors
                                                              .onPrimaryContainer
                                                        : day.net < 0
                                                        ? colors.tertiary
                                                        : day.net > 0
                                                        ? colors.primary
                                                        : colors.outline,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          3,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              Positioned(
                                                top: height + 3,
                                                left: 0,
                                                right: 0,
                                                child: Text(
                                                  '${day.day}',
                                                  textAlign: TextAlign.center,
                                                  style: tickStyle,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.clip,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
