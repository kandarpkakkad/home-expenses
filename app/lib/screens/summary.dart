import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../live.dart';

class SummaryScreen extends StatelessWidget {
  const SummaryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Live<Json>(
      load: () async => await api.get('/api/summary') as Json,
      builder: (context, s) {
        final wide = MediaQuery.of(context).size.width > 900;
        final charts = [
          _Card(title: 'Spent so far, by expense type', child: _SpentPie(s)),
          _Card(title: 'Share vs fair share', subtitle: 'Dotted line = each person\'s fair-share limit · red = over their share', child: _FairChart(s)),
        ];
        return PageBody(maxWidth: 1200, children: [
          _DueCard(s),
          _Settlement(s),
          const SizedBox(height: 12),
          _Totals(s),
          const SizedBox(height: 12),
          if (wide)
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: charts[0]), const SizedBox(width: 12), Expanded(child: charts[1]),
            ]))
          else ...[charts[0], const SizedBox(height: 12), charts[1]],
          const SizedBox(height: 12),
          _FairTable(s),
          const SizedBox(height: 12),
          _Card(title: 'Monthly running costs (paid)', child: _MonthlyChart(s)),
          const SizedBox(height: 12),
          _PaidByTable(s),
          const SizedBox(height: 12),
          _Card(title: 'Setup cost by category', child: _CategoryBars(s)),
        ]);
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, this.subtitle, required this.child});
  final String title;
  final String? subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            child,
          ]),
        ),
      );
}

class _Settlement extends StatelessWidget {
  const _Settlement(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final st = (s['fairSplit'] as Json)['settlement'] as Json;
    final settled = st['status'] == 'settled';
    // older servers send a single from/to/amount; newer ones a list of transfers
    final transfers = ((st['transfers'] as List?) ?? (st['status'] == 'owes' ? [st] : const [])).cast<Json>();
    final lines = switch (st['status']) {
      'settled' => ['✅ You are all settled up'],
      'owes' => [for (final t in transfers) '${t['from']} owes ${t['to']} ${money(asNum(t['amount']))}'],
      _ => ['⚠️ Income shares must add up to 100% (Settings)'],
    };
    final over = {for (final t in transfers) t['to'] as String}.toList();
    final colour = settled ? const Color(0xFF3B5E2B) : const Color(0xFF7F4F1F);
    return Card(
      margin: EdgeInsets.zero,
      color: settled ? const Color(0xFFE2F0D9) : const Color(0xFFFCE5CD),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
        child: Column(children: [
          for (final l in lines)
            Text(l, textAlign: TextAlign.center, style: TextStyle(fontSize: lines.length > 1 ? 18 : 20, fontWeight: FontWeight.w700, color: colour)),
          if (over.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${over.join(' and ')} ${over.length > 1 ? 'have' : 'has'} gone over their share of the total (excl. refundable deposit)',
                  textAlign: TextAlign.center, style: TextStyle(color: colour)),
            ),
        ]),
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final rows = (s['expenses'] as List).cast<Json>();
    TableRow row(List<String> cells, {bool bold = false, bool head = false, Color? dot}) => TableRow(
          decoration: head ? BoxDecoration(color: Theme.of(context).colorScheme.primary) : null,
          children: [
            for (var i = 0; i < cells.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                child: Row(mainAxisAlignment: i == 0 ? MainAxisAlignment.start : MainAxisAlignment.end, children: [
                  if (i == 0 && dot != null) ...[Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)), const SizedBox(width: 8)],
                  Flexible(child: i == 0
                      ? Text(cells[i], style: TextStyle(fontWeight: bold || head ? FontWeight.w700 : null, color: head ? Colors.white : null))
                      : FittedBox(fit: BoxFit.scaleDown, child: Text(cells[i], maxLines: 1, style: TextStyle(fontWeight: bold || head ? FontWeight.w700 : null, color: head ? Colors.white : null)))),
                ]),
              ),
          ],
        );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Table(columnWidths: {0: FlexColumnWidth(MediaQuery.of(context).size.width < 600 ? 1.5 : 2.2)}, children: [
          row(['Expense', 'Total', 'Paid', 'To pay'], head: true),
          for (final r in rows) row([r['label'], money(asNum(r['total'])), money(asNum(r['paid'])), money(asNum(r['toPay']))], dot: typeColors[r['key']]),
          row(['Grand total', money(asNum(s['grandTotal'])), money(asNum(s['grandPaid'])), money(asNum(s['grandToPay']))], bold: true),
        ]),
        const Divider(height: 1),
        if ((asNum(s['refundableDeposit']) ?? 0) > 0)
          ListTile(dense: true, title: Text('Refundable deposit (comes back${(s['agreement'] as Json?)?['end'] != null ? ' ${dateLabel((s['agreement'] as Json)['end'] as String)}' : ' at the end'}, minus any deduction)'),
              trailing: Text(money(asNum(s['refundableDeposit'])))),
        ListTile(dense: true, title: const Text('Actual cost excl. refundable deposit', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: Text(money(asNum(s['costExclDeposit'])), style: const TextStyle(fontWeight: FontWeight.w700))),
      ]),
    );
  }
}

class _SpentPie extends StatelessWidget {
  const _SpentPie(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final rows = (s['expenses'] as List).cast<Json>().where((r) => (asNum(r['paid']) ?? 0) > 0).toList();
    final total = rows.fold<num>(0, (a, r) => a + asNum(r['paid'])!);
    if (total == 0) return const SizedBox(height: 120, child: Center(child: Text('Nothing paid yet')));
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 480;
      final radius = narrow ? math.min(box.maxWidth / 2 - 8, 100.0) : 95.0;
      final pie = SizedBox(
        width: radius * 2 + 8,
        height: radius * 2 + 8,
        child: PieChart(PieChartData(sectionsSpace: 2, centerSpaceRadius: 0, sections: [
          for (final r in rows)
            PieChartSectionData(
              value: asNum(r['paid'])!.toDouble(),
              color: typeColors[r['key']],
              radius: radius,
              title: '${(asNum(r['paid'])! / total * 100).round()}%',
              titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
            ),
        ])),
      );
      final legend = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final r in rows) _Legend(color: typeColors[r['key']]!, label: '${r['label']}  ${money(asNum(r['paid']))}'),
      ]);
      return narrow
          ? Column(children: [Center(child: pie), const SizedBox(height: 12), legend])
          : Row(mainAxisAlignment: MainAxisAlignment.center, children: [pie, const SizedBox(width: 24), Flexible(child: legend)]);
    });
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

class _FairChart extends StatelessWidget {
  const _FairChart(this.s);
  final Json s;

  static const _within = Color(0xFF257DE0); // paid + to pay, inside the fair share
  static const _over = Color(0xFFD9534F);   // the part above the fair share
  static const _room = Color(0xFFE3E3E3);   // fair share not used yet
  /// One colour per person for their dotted limit line (and their name).
  static const personColors = [Color(0xFF6A3FB5), Color(0xFF00897B), Color(0xFFB8860B)];

  @override
  Widget build(BuildContext context) {
    final people = ((s['fairSplit'] as Json)['people'] as List).cast<Json>();
    final maxY = people.fold<double>(1, (a, p) => math.max(a, math.max(asNum(p['committed'])!.toDouble(), asNum(p['fairShare'])!.toDouble()))) * 1.2;
    Color colorOf(int i) => personColors[i % personColors.length];

    BarChartRodData rod(Json p) {
      final c = asNum(p['committed'])!.toDouble(), f = asNum(p['fairShare'])!.toDouble();
      return BarChartRodData(
        toY: math.max(c, f),
        width: 64,
        color: Colors.transparent,
        borderRadius: BorderRadius.zero,
        rodStackItems: [
          BarChartRodStackItem(0, math.min(c, f), _within),
          if (c > f) BarChartRodStackItem(f, c, _over) else BarChartRodStackItem(c, f, _room),
        ],
      );
    }

    return Column(children: [
      SizedBox(
        height: 230,
        child: BarChart(BarChartData(
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          // Each person's fair-share threshold: a dotted line in their colour, drawn over the bars.
          extraLinesData: ExtraLinesData(extraLinesOnTop: true, horizontalLines: [
            for (var i = 0; i < people.length; i++)
              HorizontalLine(
                y: asNum(people[i]['fairShare'])!.toDouble(),
                color: colorOf(i),
                strokeWidth: 2,
                dashArray: const [6, 4],
              ),
          ]),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(), rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 56, getTitlesWidget: (v, m) => Text(_k(v), style: const TextStyle(fontSize: 10)))),
            bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, m) => Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(people[v.toInt()]['name'] as String, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: colorOf(v.toInt()))),
            ))),
          ),
          barTouchData: BarTouchData(touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => Colors.black87,
            getTooltipItem: (g, gi, r, ri) {
              final p = people[gi];
              final over = asNum(p['over'])!;
              return BarTooltipItem(
                  '${p['name']}\nPaid + to pay ${money(asNum(p['committed']))}\nFair-share limit ${money(asNum(p['fairShare']))}\n'
                  '${over >= 0 ? 'Over by ${money(over)}' : 'Room left ${money(-over)}'}',
                  const TextStyle(color: Colors.white, fontSize: 11));
            },
          )),
          barGroups: [for (var i = 0; i < people.length; i++) BarChartGroupData(x: i, barRods: [rod(people[i])])],
        )),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 14, runSpacing: 4, alignment: WrapAlignment.center, children: [
        const _Legend(color: _within, label: 'Within share'),
        const _Legend(color: _over, label: 'Over share'),
        const _Legend(color: _room, label: 'Share not used yet'),
        for (var i = 0; i < people.length; i++)
          _DashLegend(color: colorOf(i), label: "${people[i]['name']}'s limit ${money(asNum(people[i]['fairShare']))} (${((asNum(people[i]['share']) ?? 0) * 100).round()}%)"),
      ]),
    ]);
  }
}

class _DashLegend extends StatelessWidget {
  const _DashLegend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var k = 0; k < 3; k++) Container(width: 5, height: 2, margin: const EdgeInsets.only(right: 2), color: color),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

String _k(double v) => v >= 100000 ? '₹${(v / 100000).toStringAsFixed(1)}L' : v >= 1000 ? '₹${(v / 1000).round()}k' : '₹${v.round()}';

class _FairTable extends StatelessWidget {
  const _FairTable(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final f = s['fairSplit'] as Json;
    final people = (f['people'] as List).cast<Json>();
    final bold = const TextStyle(fontWeight: FontWeight.w700);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Fair split excl. deposit (${people.map((p) => '${p['name']} ${((asNum(p['share']) ?? 0) * 10).round()}').join(' : ')})',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Table(columnWidths: const {0: FlexColumnWidth(1.4)}, children: [
            TableRow(children: [for (final h in ['', 'Share', 'Fair share', 'Paid + to pay', 'Over / (under)']) _cell(h, bold, h.isEmpty)]),
            for (final p in people)
              TableRow(children: [
                _cell(p['name'] as String, null, true),
                _cell('${((asNum(p['share']) ?? 0) * 100).round()}%'),
                _cell(money(asNum(p['fairShare']))),
                _cell(money(asNum(p['committed']))),
                _cell(_signed(asNum(p['over']) ?? 0)),
              ]),
          ]),
          if ((asNum(f['unassigned']) ?? 0).abs() >= 1)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Not assigned to anyone yet: ${money(asNum(f['unassigned']))}', style: const TextStyle(color: Color(0xFF7F4F1F)))),
        ]),
      ),
    );
  }
}

String _signed(num v) => v < 0 ? '(${money(-v)})' : money(v);
Widget _cell(String t, [TextStyle? style, bool left = false]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Align(
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(t, maxLines: 1, style: style)),
      ),
    );

class _MonthlyChart extends StatefulWidget {
  const _MonthlyChart(this.s);
  final Json s;
  @override
  State<_MonthlyChart> createState() => _MonthlyChartState();
}

class _MonthlyChartState extends State<_MonthlyChart> {
  static const keys = ['rent', 'bills', 'household', 'helpers'];
  static const names = {'rent': 'Rent', 'bills': 'Bills', 'household': 'Household', 'helpers': 'Helpers'};
  int? _start; // index of the first month shown
  @override
  Widget build(BuildContext context) {
    final all = (widget.s['monthly'] as List).cast<Json>();
    final size = math.min(MediaQuery.of(context).size.width < 700 ? 3 : 6, math.max(all.length, 1));
    final lastStart = math.max(0, all.length - size);
    // open on the window that contains this month
    _start ??= () {
      final i = all.indexWhere((m) => m['month'] == ym(DateTime.now()));
      return (i < 0 ? 0 : i - (i % size)).clamp(0, lastStart);
    }();
    final start = _start!.clamp(0, lastStart);
    final months = all.sublist(start, math.min(start + size, all.length));
    final maxY = all.fold<double>(0, (a, m) => math.max(a, asNum(m['total'])!.toDouble())); // same scale on every page
    if (all.isEmpty) return const Text('No months in the agreement');
    return Column(children: [
      Row(children: [
        IconButton(onPressed: start > 0 ? () => setState(() => _start = math.max(0, start - size)) : null, icon: const Icon(Icons.chevron_left)),
        Expanded(child: Text(
          '${monthLabel(months.first['month'] as String)} – ${monthLabel(months.last['month'] as String)}',
          textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600))),
        IconButton(onPressed: start < lastStart ? () => setState(() => _start = math.min(lastStart, start + size)) : null, icon: const Icon(Icons.chevron_right)),
      ]),
      SizedBox(
        height: 240,
        child: BarChart(BarChartData(
          maxY: maxY == 0 ? 1000 : maxY * 1.15,
          minY: 0,
          gridData: const FlGridData(drawVerticalLine: false),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(), rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 52, getTitlesWidget: (v, m) => Text(_k(v), style: const TextStyle(fontSize: 10)))),
            bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, m) =>
                Text(shortMonth(months[v.toInt()]['month'] as String), style: const TextStyle(fontSize: 10)))),
          ),
          barTouchData: BarTouchData(touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => Colors.black87,
            getTooltipItem: (g, gi, rod, ri) {
              final m = months[gi];
              final lines = [monthLabel(m['month'] as String), for (final k in keys) if ((asNum(m[k]) ?? 0) > 0) '${names[k]} ${money(asNum(m[k]))}', 'Total ${money(asNum(m['total']))}'];
              return BarTooltipItem(lines.join('\n'), const TextStyle(color: Colors.white, fontSize: 11));
            },
          )),
          barGroups: [
            for (var i = 0; i < months.length; i++)
              () {
                var y = 0.0;
                final stack = <BarChartRodStackItem>[];
                for (final k in keys) {
                  final v = asNum(months[i][k])!.toDouble();
                  if (v > 0) stack.add(BarChartRodStackItem(y, y + v, typeColors[k]!));
                  y += v;
                }
                return BarChartGroupData(x: i, barRods: [BarChartRodData(toY: y, width: size <= 3 ? 40 : 24, rodStackItems: stack, color: Colors.transparent, borderRadius: BorderRadius.circular(3))]);
              }(),
          ],
        )),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 16, children: [for (final k in keys) _Legend(color: typeColors[k]!, label: names[k]!)]),
    ]);
  }
}

class _PaidByTable extends StatelessWidget {
  const _PaidByTable(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final rows = (s['paidBy'] as List).cast<Json>();
    const cols = ['setup', 'rental', 'bills', 'household', 'helpers', 'total'];
    const heads = ['Setup', 'Rental', 'Bills', 'Household', 'Helpers', 'Total'];
    final bold = const TextStyle(fontWeight: FontWeight.w700);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Paid so far, by person', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 36,
              columns: [const DataColumn(label: Text('')), for (final h in heads) DataColumn(numeric: true, label: Text(h, style: bold))],
              rows: [
                for (final r in rows)
                  DataRow(cells: [DataCell(Text(r['name'] as String)), for (final c in cols) DataCell(Text(money(asNum(r[c])), style: c == 'total' ? bold : null))]),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

class _CategoryBars extends StatelessWidget {
  const _CategoryBars(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final cats = (s['setupByCategory'] as List).cast<Json>();
    if (cats.isEmpty) return const Text('No priced setup items yet');
    final maxV = asNum(cats.first['cost'])!.toDouble();
    return Column(children: [
      for (final c in cats)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 130, child: Text(c['category'] as String, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
            Expanded(
              child: LayoutBuilder(builder: (context, box) => Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  height: 14,
                  width: math.max(2, box.maxWidth * asNum(c['cost'])!.toDouble() / maxV),
                  decoration: BoxDecoration(color: typeColors['setup'], borderRadius: const BorderRadius.horizontal(right: Radius.circular(4))),
                ),
              )),
            ),
            SizedBox(width: 90, child: Text(money(asNum(c['cost'])), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
          ]),
        ),
    ]);
  }
}

/// Unpaid rent / helper pay for this month, with due dates (reminders go out daily until paid).
class _DueCard extends StatelessWidget {
  const _DueCard(this.s);
  final Json s;
  @override
  Widget build(BuildContext context) {
    final due = ((s['due'] as List?) ?? const []).cast<Json>();
    if (due.isEmpty) return const SizedBox.shrink();
    final today = ymd(DateTime.now());
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Due this month', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          for (final d in due)
            Builder(builder: (context) {
              final overdue = (d['due'] as String).compareTo(today) < 0;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(d['kind'] == 'rent' ? Icons.home_outlined : Icons.person_outline, color: overdue ? Theme.of(context).colorScheme.error : null),
                title: Text(d['label'] as String),
                subtitle: Text('${overdue ? 'Overdue – was due' : 'Due by'} ${dateLabel(d['due'] as String)}${d['status'] == 'PARTIALLY PAID' ? ' · partly paid' : ''}',
                    style: TextStyle(color: overdue ? Theme.of(context).colorScheme.error : null)),
                trailing: Text(money(asNum(d['amount'])), style: const TextStyle(fontWeight: FontWeight.w700)),
              );
            }),
        ]),
      ),
    );
  }
}
