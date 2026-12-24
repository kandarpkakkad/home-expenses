import 'package:flutter/material.dart';

import 'format.dart';

/// "‹ December 2026 ›" switcher over the agreement months, with the month total.
class MonthBar extends StatelessWidget {
  const MonthBar({super.key, required this.month, required this.onChanged, this.total});
  final String month;
  final ValueChanged<String> onChanged;
  final num? total;

  @override
  Widget build(BuildContext context) {
    final months = agreementMonths();
    final i = months.indexOf(month);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(children: [
          IconButton(onPressed: i > 0 ? () => onChanged(months[i - 1]) : null, icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: PopupMenuButton<String>(
              onSelected: onChanged,
              itemBuilder: (_) => [for (final m in months) PopupMenuItem(value: m, child: Text(monthLabel(m)))],
              child: Column(children: [
                Text(monthLabel(month), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (total != null) Text('Month total ${money(total)}', style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ),
          IconButton(onPressed: i < months.length - 1 ? () => onChanged(months[i + 1]) : null, icon: const Icon(Icons.chevron_right)),
        ]),
      ),
    );
  }
}
