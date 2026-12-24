import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'format.dart';

/// "‹ December 2026 ›" switcher. Tapping the month opens a year page with 12 month buttons, so even
/// years of history stay quick to move around.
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
          IconButton(tooltip: 'Previous month', onPressed: i > 0 ? () => onChanged(months[i - 1]) : null, icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () async {
                final picked = await pickMonth(context, month, months);
                if (picked != null) onChanged(picked);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(monthLabel(month), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    const Icon(Icons.arrow_drop_down, size: 20),
                  ]),
                  if (total != null) Text('Month total ${money(total)}', style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
            ),
          ),
          IconButton(tooltip: 'Next month', onPressed: i >= 0 && i < months.length - 1 ? () => onChanged(months[i + 1]) : null, icon: const Icon(Icons.chevron_right)),
        ]),
      ),
    );
  }
}

/// A year page with 12 month buttons; months outside [allowed] are disabled.
Future<String?> pickMonth(BuildContext context, String current, List<String> allowed) {
  var year = int.parse(current.substring(0, 4));
  final years = allowed.map((m) => int.parse(m.substring(0, 4))).toSet();
  final minY = years.isEmpty ? year : years.reduce((a, b) => a < b ? a : b);
  final maxY = years.isEmpty ? year : years.reduce((a, b) => a > b ? a : b);
  return showDialog<String>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
    title: Row(children: [
      IconButton(onPressed: year > minY ? () => set(() => year--) : null, icon: const Icon(Icons.chevron_left)),
      Expanded(child: Text('$year', textAlign: TextAlign.center)),
      IconButton(onPressed: year < maxY ? () => set(() => year++) : null, icon: const Icon(Icons.chevron_right)),
    ]),
    content: SizedBox(
      width: 320,
      child: GridView.count(
        shrinkWrap: true,
        crossAxisCount: 3,
        childAspectRatio: 2.2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: [
          for (var m = 1; m <= 12; m++)
            Builder(builder: (_) {
              final ym = '$year-${m.toString().padLeft(2, '0')}';
              final enabled = allowed.contains(ym);
              final label = DateFormat('MMM').format(DateTime(year, m));
              return ym == current
                  ? FilledButton(onPressed: () => Navigator.pop(c, ym), child: Text(label))
                  : OutlinedButton(onPressed: enabled ? () => Navigator.pop(c, ym) : null, child: Text(label));
            }),
        ],
      ),
    ),
  )));
}
