import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../edit_sheet.dart' show people;
import '../rentals.dart';
import '../live.dart';
import '../periods.dart';

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key});
  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  int _fyStart = 4; // from the server (app config); April
  late Period _period = periodFor(PeriodKind.month, DateTime.now(), _fyStart);

  void _setKind(PeriodKind k) {
    setState(() {
      if (k == PeriodKind.home) {
        _period = rentalPeriod(rentalById(currentRentalId) ?? const {}) ?? _period;
      } else {
        _period = periodFor(k, DateTime.now(), _fyStart);
      }
    });
  }

  void _shift(int dir) {
    setState(() {
      if (_period.kind != PeriodKind.home) {
        _period = shiftPeriod(_period, dir, _fyStart);
        return;
      }
      // rentals in date order; ‹ › moves between them
      final hs = rentals.map(rentalPeriod).whereType<Period>().toList()..sort((a, b) => a.start.compareTo(b.start));
      final i = hs.indexWhere((h) => h.homeId == _period.homeId);
      if (i + dir >= 0 && i + dir < hs.length) _period = hs[i + dir];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Live<Json>(
      key: ValueKey('${_period.from}..${_period.to}'),
      load: () async {
        final s = await api.get('/api/summary?from=${_period.from}&to=${_period.to}') as Json;
        final fy = (s['yearStartMonth'] as int?) ?? 4;
        appFyStart = fy;
        if (fy != _fyStart) {
          // the financial year starts in a different month than assumed: recompute the period
          WidgetsBinding.instance.addPostFrameCallback((_) => setState(() {
            _fyStart = fy;
            if (_period.kind != PeriodKind.month && _period.kind != PeriodKind.home) _period = periodFor(_period.kind, _period.start, fy);
          }));
        }
        return s;
      },
      builder: (context, s) {
        final p = s['period'] as Json?;
        final wide = MediaQuery.of(context).size.width > 900;
        final selector = _PeriodSelector(period: _period, onKind: _setKind, onShift: _shift, canShift: _period.kind != PeriodKind.home || rentals.length > 1);
        if (api.viewingFamily) {
          final mode = (s['family'] as Json?)?['splitMode'] == 'members' ? 'by member' : 'by home';
          return PageBody(maxWidth: 1200, children: [
            _Settlement(s, badShares: '⚠️ The family split must add up to 100% (Settings → Family)'),
            const SizedBox(height: 12),
            selector,
            const SizedBox(height: 12),
            _HomeCards(s, p),
            const SizedBox(height: 12),
            _PeriodByPerson(p),
            const SizedBox(height: 12),
            if (p != null && (p['byMonth'] as List).length > 1) ...[
              _Card(title: 'Family expenses month by month', child: _PeriodBars(p)),
              const SizedBox(height: 12),
            ],
            _FairTable(s, title: 'Family split $mode (all family expenses so far)'),
            const SizedBox(height: 12),
            _Card(title: 'Share vs fair share (running balance)', subtitle: "Dotted line = each person's fair-share limit · the part above it = over their share", child: _FairChart(s)),
          ]);
        }
        final charts = [
          _Card(title: 'Spent in this period, by type', child: _PeriodPie(p)),
          _Card(title: 'Share vs fair share (running balance)', subtitle: "Dotted line = each person's fair-share limit · the part above it = over their share", child: _FairChart(s)),
        ];
        return PageBody(maxWidth: 1200, children: [
          _DueCard(s),
          _Settlement(s),
          const SizedBox(height: 12),
          selector,
          const SizedBox(height: 12),
          _PeriodTotals(p),
          const SizedBox(height: 12),
          if (wide)
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: charts[0]), const SizedBox(width: 12), Expanded(child: charts[1]),
            ]))
          else ...[charts[0], const SizedBox(height: 12), charts[1]],
          const SizedBox(height: 12),
          if (p != null && (p['byMonth'] as List).length > 1) ...[
            _Card(title: 'Month by month', child: _PeriodBars(p)),
            const SizedBox(height: 12),
          ],
          _PeriodByPerson(p),
          const SizedBox(height: 12),
          if (p != null && (p['setupByCategory'] as List).isNotEmpty) ...[
            _Card(title: 'Setup bought in this period, by category', child: _CategoryBars((p['setupByCategory'] as List).cast<Json>())),
            const SizedBox(height: 12),
          ],
          _FairTable(s),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: const PageStorageKey('all-time'),
              title: const Text('All-time totals', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('Everything since you started · grand total ${money(asNum(s['grandTotal']))}'),
              childrenPadding: EdgeInsets.zero,
              children: [_Totals(s)],
            ),
          ),
        ]);
      },
    );
  }
}

/// Month · Quarter · Half-year · Year (financial year) · Home, with ‹ › to move.
class _PeriodSelector extends StatelessWidget {
  const _PeriodSelector({required this.period, required this.onKind, required this.onShift, required this.canShift});
  final Period period;
  final ValueChanged<PeriodKind> onKind;
  final ValueChanged<int> onShift;
  final bool canShift;
  @override
  Widget build(BuildContext context) {
    final kinds = PeriodKind.values.where((k) => k != PeriodKind.home || (!api.viewingFamily && rentals.any((h) => h['start'] != null))).toList();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          LayoutBuilder(builder: (context, box) {
            final narrow = box.maxWidth < 520;
            return SizedBox(
              width: narrow ? double.infinity : null,
              child: SegmentedButton<PeriodKind>(
                showSelectedIcon: false,
                style: narrow ? const ButtonStyle(visualDensity: VisualDensity.compact, padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 2))) : null,
                segments: [
                  for (final k in kinds)
                    ButtonSegment(value: k, label: FittedBox(fit: BoxFit.scaleDown, child: Text(periodNames[k]!, maxLines: 1, softWrap: false))),
                ],
                selected: {period.kind},
                onSelectionChanged: (v) => onKind(v.first),
              ),
            );
          }),
          const SizedBox(height: 6),
          Row(children: [
            IconButton(tooltip: 'Previous', onPressed: canShift ? () => onShift(-1) : null, icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text(period.label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
            IconButton(tooltip: 'Next', onPressed: canShift ? () => onShift(1) : null, icon: const Icon(Icons.chevron_right)),
          ]),
        ]),
      ),
    );
  }
}

const _periodKeys = ['setup', 'rent', 'bills', 'household', 'helpers'];
Color _periodColor(BuildContext context, String k) => typeColour(context, k);

/// Total spent in the period, split by type.
class _PeriodTotals extends StatelessWidget {
  const _PeriodTotals(this.p);
  final Json? p;
  @override
  Widget build(BuildContext context) {
    if (p == null) return const SizedBox.shrink();
    final owned = api.viewedHome?['ownership'] == 'owned';
    final rows = (p!['byType'] as List).cast<Json>().where((r) => !(owned && r['key'] == 'rent' && (asNum(r['amount']) ?? 0) == 0)).toList();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Spent in this period', style: Theme.of(context).textTheme.bodySmall),
          Text(money(asNum(p!['total'])), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: _periodColor(context, r['key'] as String), shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Expanded(child: Text(r['label'] as String)),
                Text(money(asNum(r['amount'])), style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _PeriodPie extends StatelessWidget {
  const _PeriodPie(this.p);
  final Json? p;
  @override
  Widget build(BuildContext context) {
    final rows = ((p?['byType'] as List?) ?? const []).cast<Json>().where((r) => (asNum(r['amount']) ?? 0) > 0).toList();
    final total = rows.fold<num>(0, (a, r) => a + asNum(r['amount'])!);
    if (total == 0) return const SizedBox(height: 120, child: Center(child: Text('Nothing spent in this period')));
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 480;
      final radius = narrow ? math.min(box.maxWidth / 2 - 8, 100.0) : 95.0;
      final pie = SizedBox(width: radius * 2 + 8, height: radius * 2 + 8, child: PieChart(PieChartData(sectionsSpace: 2, centerSpaceRadius: 0, sections: [
        for (final r in rows)
          PieChartSectionData(value: asNum(r['amount'])!.toDouble(), color: _periodColor(context, r['key'] as String), radius: radius,
              title: '${(asNum(r['amount'])! / total * 100).round()}%', titleStyle: TextStyle(color: chartLabelOn(context, _periodColor(context, r['key'] as String)), fontWeight: FontWeight.w700, fontSize: 12)),
      ])));
      final legend = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final r in rows) _Legend(color: _periodColor(context, r['key'] as String), label: '${r['label']}  ${money(asNum(r['amount']))}'),
      ]);
      return narrow ? Column(children: [Center(child: pie), const SizedBox(height: 12), legend])
          : Row(mainAxisAlignment: MainAxisAlignment.center, children: [pie, const SizedBox(width: 24), Flexible(child: legend)]);
    });
  }
}

/// Stacked bars per month of the period (3 for a quarter, 12 for a year…).
class _PeriodBars extends StatelessWidget {
  const _PeriodBars(this.p);
  final Json p;
  static const names = {'setup': 'Setup', 'rent': 'Rent', 'bills': 'Bills', 'household': 'Household', 'helpers': 'Helpers'};
  @override
  Widget build(BuildContext context) {
    final months = (p['byMonth'] as List).cast<Json>();
    final maxY = months.fold<double>(0, (a, m) => math.max(a, asNum(m['total'])!.toDouble()));
    return Column(children: [
      SizedBox(
        height: 220,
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
            getTooltipColor: (_) => context.colour('chart.tooltip.bg'),
            getTooltipItem: (g, gi, rod, ri) {
              final m = months[gi];
              final lines = [monthLabel(m['month'] as String), for (final k in _periodKeys) if ((asNum(m[k]) ?? 0) > 0) '${names[k]} ${money(asNum(m[k]))}', 'Total ${money(asNum(m['total']))}'];
              return BarTooltipItem(lines.join('\n'), TextStyle(color: context.colour('chart.tooltip.fg'), fontSize: 11));
            },
          )),
          barGroups: [
            for (var i = 0; i < months.length; i++)
              () {
                var y = 0.0;
                final stack = <BarChartRodStackItem>[];
                for (final k in _periodKeys) {
                  final v = asNum(months[i][k])!.toDouble();
                  if (v > 0) stack.add(BarChartRodStackItem(y, y + v, _periodColor(context, k)));
                  y += v;
                }
                return BarChartGroupData(x: i, barRods: [BarChartRodData(toY: y, width: months.length <= 6 ? 32 : 16, rodStackItems: stack, color: Colors.transparent, borderRadius: BorderRadius.circular(3))]);
              }(),
          ],
        )),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 16, children: [for (final k in _periodKeys) _Legend(color: _periodColor(context, k), label: names[k]!)]),
    ]);
  }
}

/// Who paid what in the period.
class _PeriodByPerson extends StatelessWidget {
  const _PeriodByPerson(this.p);
  final Json? p;
  @override
  Widget build(BuildContext context) {
    final rows = ((p?['byPerson'] as List?) ?? const []).cast<Json>().where((r) => (asNum(r['total']) ?? 0) > 0).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    // family view: only family expenses; owned home: no rent column
    final owned = api.viewedHome?['ownership'] == 'owned';
    final all = [('Setup', 'setup'), ('Rent', 'rent'), ('Bills', 'bills'), ('Household', 'household'), ('Helpers', 'helpers'), ('Total', 'total')];
    final shown = api.viewingFamily ? [('Paid', 'total')] : all.where((c) => !(owned && c.$2 == 'rent')).toList();
    final heads = [for (final c in shown) c.$1];
    final cols = [for (final c in shown) c.$2];
    const bold = TextStyle(fontWeight: FontWeight.w700);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Paid in this period, by person', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18, headingRowHeight: 36, dataRowMinHeight: 32, dataRowMaxHeight: 36,
              columns: [const DataColumn(label: Text('')), for (final h in heads) DataColumn(numeric: true, label: Text(h, style: bold))],
              rows: [for (final r in rows) DataRow(cells: [DataCell(Text(r['name'] as String)), for (final c in cols) DataCell(Text(money(asNum(r[c])), style: c == 'total' ? bold : null))])],
            ),
          ),
        ]),
      ),
    );
  }
}

class _CategoryBars extends StatelessWidget {
  const _CategoryBars(this.cats);
  final List<Json> cats;
  @override
  Widget build(BuildContext context) {
    final maxV = asNum(cats.first['cost'])!.toDouble();
    return Column(children: [
      for (final c in cats)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(width: 130, child: Text(c['category'] as String, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
            Expanded(child: LayoutBuilder(builder: (context, box) => Align(alignment: Alignment.centerLeft, child: Container(
              height: 14, width: math.max(2, box.maxWidth * asNum(c['cost'])!.toDouble() / (maxV == 0 ? 1 : maxV)),
              decoration: BoxDecoration(color: typeColour(context, 'setup'), borderRadius: const BorderRadius.horizontal(right: Radius.circular(4))),
            )))),
            SizedBox(width: 90, child: Text(money(asNum(c['cost'])), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
          ]),
        ),
    ]);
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
  const _Settlement(this.s, {this.badShares = "⚠️ This home's shares must add up to 100% (Settings)"});
  final Json s;
  final String badShares;
  @override
  Widget build(BuildContext context) {
    final st = (s['fairSplit'] as Json)['settlement'] as Json;
    final settled = st['status'] == 'settled';
    // older servers send a single from/to/amount; newer ones a list of transfers
    final transfers = ((st['transfers'] as List?) ?? (st['status'] == 'owes' ? [st] : const [])).cast<Json>();
    final lines = switch (st['status']) {
      'settled' => ['✅ You are all settled up'],
      'owes' => [for (final t in transfers) '${t['from']} owes ${t['to']} ${money(asNum(t['amount']))}'],
      _ => [badShares],
    };
    final over = {for (final t in transfers) t['to'] as String}.toList();
    final colour = context.colour(settled ? 'settle.done.fg' : 'settle.owing.fg');
    return Card(
      margin: EdgeInsets.zero,
      color: context.colour(settled ? 'settle.done.bg' : 'settle.owing.bg'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
        child: Column(children: [
          for (final l in lines)
            Text(l, textAlign: TextAlign.center, style: TextStyle(fontSize: lines.length > 1 ? 18 : 20, fontWeight: FontWeight.w700, color: colour)),
          if (over.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${over.join(' and ')} ${over.length > 1 ? 'have' : 'has'} gone over their share of the total${api.viewingFamily ? '' : ' (excl. refundable deposit)'}',
                  textAlign: TextAlign.center, style: TextStyle(color: colour)),
            ),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
            if (transfers.isNotEmpty && api.canEdit)
              FilledButton.icon(onPressed: () => _settleUp(context, transfers.first), icon: const Icon(Icons.handshake_outlined, size: 18), label: const Text('Settle up')),
            TextButton(onPressed: () => _settleHistory(context), child: const Text('Settle-up history')),
          ]),
          if (s['lastSettlement'] != null)
            Text('Last settled ${dateLabel((s['lastSettlement'] as Json)['date'] as String)}: ${(s['lastSettlement'] as Json)['from_name']} paid '
                '${(s['lastSettlement'] as Json)['to_name']} ${money(asNum((s['lastSettlement'] as Json)['amount']))}',
                style: TextStyle(fontSize: 12, color: colour)),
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
                      ? Text(cells[i], style: TextStyle(fontWeight: bold || head ? FontWeight.w700 : null, color: head ? Theme.of(context).colorScheme.onPrimary : null))
                      : FittedBox(fit: BoxFit.scaleDown, child: Text(cells[i], maxLines: 1, style: TextStyle(fontWeight: bold || head ? FontWeight.w700 : null, color: head ? Theme.of(context).colorScheme.onPrimary : null)))),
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
          for (final r in rows) row([r['label'], money(asNum(r['total'])), money(asNum(r['paid'])), money(asNum(r['toPay']))], dot: typeColour(context, r['key'] as String?)),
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


  @override
  Widget build(BuildContext context) {
    final people = ((s['fairSplit'] as Json)['people'] as List).cast<Json>();
    final maxY = people.fold<double>(1, (a, p) => math.max(a, math.max(asNum(p['committed'])!.toDouble(), asNum(p['fairShare'])!.toDouble()))) * 1.2;
    // fair.within / fair.over / fair.room and one colour per person (person.1…3) in assets/theme.txt
    final within = context.colour('fair.within'), over = context.colour('fair.over'), room = context.colour('fair.room');
    Color colorOf(int i) => context.colour('person.${i % 3 + 1}');

    BarChartRodData rod(Json p) {
      final c = asNum(p['committed'])!.toDouble(), f = asNum(p['fairShare'])!.toDouble();
      return BarChartRodData(
        toY: math.max(c, f),
        width: 64,
        color: Colors.transparent,
        borderRadius: BorderRadius.zero,
        rodStackItems: [
          BarChartRodStackItem(0, math.min(c, f), within),
          if (c > f) BarChartRodStackItem(f, c, over) else BarChartRodStackItem(c, f, room),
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
            getTooltipColor: (_) => context.colour('chart.tooltip.bg'),
            getTooltipItem: (g, gi, r, ri) {
              final p = people[gi];
              final over = asNum(p['over'])!;
              return BarTooltipItem(
                  '${p['name']}\nPaid + to pay ${money(asNum(p['committed']))}\nFair-share limit ${money(asNum(p['fairShare']))}\n'
                  '${over >= 0 ? 'Over by ${money(over)}' : 'Room left ${money(-over)}'}',
                  TextStyle(color: context.colour('chart.tooltip.fg'), fontSize: 11));
            },
          )),
          barGroups: [for (var i = 0; i < people.length; i++) BarChartGroupData(x: i, barRods: [rod(people[i])])],
        )),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 14, runSpacing: 4, alignment: WrapAlignment.center, children: [
        _Legend(color: within, label: 'Within share'),
        _Legend(color: over, label: 'Over share'),
        _Legend(color: room, label: 'Share not used yet'),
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
  const _FairTable(this.s, {this.title});
  final Json s;
  final String? title;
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
          Text(title ?? 'Fair split excl. deposit (${people.map((p) => '${p['name']} ${((asNum(p['share']) ?? 0) * 100).round()}%').join(' : ')})',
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
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('Not assigned to anyone yet: ${money(asNum(f['unassigned']))}', style: TextStyle(color: context.colour('warn.text')))),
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


/// Record one person paying another back; the running balance starts fresh from there.
Future<void> _settleUp(BuildContext context, Json t) async {
  String from = t['from'] as String, to = t['to'] as String;
  final amount = TextEditingController(text: '${asNum(t['amount'])?.round() ?? ''}');
  final note = TextEditingController();
  DateTime date = DateTime.now();
  final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
    title: const Text('Settle up'),
    content: SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, children: [
      DropdownButtonFormField<String>(initialValue: from, decoration: const InputDecoration(labelText: 'Who paid back'),
          items: [for (final n in people) DropdownMenuItem(value: n, child: Text(n))], onChanged: (v) => set(() => from = v!)),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: to, decoration: const InputDecoration(labelText: 'To'),
          items: [for (final n in people) DropdownMenuItem(value: n, child: Text(n))], onChanged: (v) => set(() => to = v!)),
      const SizedBox(height: 12),
      TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ ')),
      const SizedBox(height: 12),
      InkWell(
        onTap: () async {
          final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime.now());
          if (d != null) set(() => date = d);
        },
        child: InputDecorator(decoration: const InputDecoration(labelText: 'Date', suffixIcon: Icon(Icons.calendar_today, size: 18)), child: Text(dateLabel(ymd(date)))),
      ),
      const SizedBox(height: 12),
      TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (e.g. UPI, cash)')),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
    ],
  )));
  if (ok != true || !context.mounted) return;
  try {
    await api.post('/api/settlements', {'from_name': from, 'to_name': to, 'amount': num.tryParse(amount.text.replaceAll(',', '')), 'date': ymd(date), 'notes': note.text});
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Settle-up saved')));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> _settleHistory(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (c) => SizedBox(
        height: MediaQuery.of(c).size.height * 0.6,
        child: Live<List<Json>>(
          load: () async => (await api.get('/api/settlements') as List).cast<Json>(),
          builder: (c, rows) => ListView(children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Settle-ups', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
            if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No settle-ups yet')),
            for (final r in rows)
              ListTile(
                leading: const Icon(Icons.handshake_outlined),
                title: Text('${r['from_name']} paid ${r['to_name']} ${money(asNum(r['amount']))}'),
                subtitle: Text([dateLabel(r['date'] as String), if (r['notes'] != null) r['notes'] as String].join(' · ')),
                trailing: !api.canEdit ? null : IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () async {
                  try { await api.delete('/api/settlements/${r['id']}'); } catch (e) { if (c.mounted) showError(c, e); }
                }),
              ),
          ]),
        ),
      ),
    );


/// Family view: the family's own expenses in the period, then every home's spending; tap a home to open it.
class _HomeCards extends StatelessWidget {
  const _HomeCards(this.s, this.p);
  final Json s;
  final Json? p;
  @override
  Widget build(BuildContext context) {
    final cards = ((s['homeCards'] as List?) ?? const []).cast<Json>();
    final famTotal = asNum(p?['total']) ?? 0;
    final all = cards.fold<num>(famTotal, (a, c) => a + (asNum(c['total']) ?? 0));
    Widget tile(IconData icon, String title, String sub, num amount, VoidCallback? onTap) => Card(
          margin: EdgeInsets.zero,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Icon(icon),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (sub.isNotEmpty) Text(sub, style: Theme.of(context).textTheme.bodySmall),
                ])),
                Text(money(amount), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                if (onTap != null) const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Whole family in this period', style: Theme.of(context).textTheme.bodySmall),
            Text(money(all), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
            Text('Family expenses ${money(famTotal)} + ${cards.length} home${cards.length == 1 ? '' : 's'}', style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      tile(Icons.diversity_3_outlined, 'Family expenses', 'Functions and other shared costs', famTotal, null),
      for (final c in cards) ...[
        const SizedBox(height: 8),
        tile(Icons.home_outlined, '${c['name']}', ((c['members'] as List?) ?? const []).join(', '), asNum(c['total']) ?? 0, () => api.view('${c['id']}')),
      ],
    ]);
  }
}
