import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';
import '../month_bar.dart';
import '../filters.dart';
import '../periods.dart';


List<Field> get householdFields => [
  Field('month', 'Month', FieldType.month, required: true),
  Field('item', 'Item', FieldType.text, required: true),
  Field('amount', 'Amount', FieldType.money),
  Field('category', 'Category', FieldType.choice, options: familyList('household_categories')),
  Field('date', 'Date', FieldType.date),
  Field('paid_by', 'Paid by', FieldType.choice, options: people),
  Field('details', 'Details', FieldType.text),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

/// What Household (and family expenses) can be filtered by.
final householdFacets = [
  Facet('category', 'Category', (r) => r['category'] as String?, blank: 'Other'),
  Facet('paid_by', 'Paid by', (r) => r['paid_by'] as String?),
];
const _sorts = {'newest': 'Newest first', 'oldest': 'Oldest first', 'amount': 'Amount: high → low'};
String _text(Json r) => '${r['item']} ${r['details'] ?? ''} ${r['category'] ?? ''} ${r['notes'] ?? ''} ${r['paid_by'] ?? ''}';
num _amt(Json r) => asNum(r['amount']) ?? 0;
String _when(Json r) => (r['date'] as String?) ?? '${r['month']}-00';

/// Month (default), a whole financial year, or everything ever logged.
enum _Range { month, year, all }

class HouseholdScreen extends StatefulWidget {
  const HouseholdScreen({super.key});
  @override
  State<HouseholdScreen> createState() => _HouseholdScreenState();
}

class _HouseholdScreenState extends State<HouseholdScreen> {
  String _month = defaultMonth(agreementMonths());
  _Range _range = _Range.month;
  late Period _year = periodFor(PeriodKind.year, DateTime.now(), appFyStart);
  final _filters = Filters();

  String get _loadKey => switch (_range) { _Range.month => _month, _Range.year => 'year', _Range.all => 'all' };

  Future<List<Json>> _load() async {
    if (_range == _Range.month) return (await api.get('/api/household_expenses?month=$_month') as List).cast<Json>();
    return (await api.get('/api/household_expenses') as List).cast<Json>();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: !api.canEdit ? null : FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'household_expenses', title: 'expense', fields: householdFields,
            initial: {'month': _range == _Range.month ? _month : ymd(DateTime.now()).substring(0, 7), 'date': ymd(DateTime.now()),
                'paid_by': api.userName, 'category': familyList('household_categories').firstOrNull}),
        icon: const Icon(Icons.add), label: const Text('Add expense'),
      ),
      body: Live<List<Json>>(
        key: ValueKey(_loadKey),
        load: _load,
        builder: (context, loaded) {
          // the financial year: months from its first to its last
          final rows = _range == _Range.year
              ? loaded.where((r) { final m = '${r['month']}'; return m.compareTo(_year.from.substring(0, 7)) >= 0 && m.compareTo(_year.to.substring(0, 7)) <= 0; }).toList()
              : loaded;
          final shown = _filters.apply(rows, householdFacets, _text);
          switch (_filters.sort ?? 'newest') {
            case 'oldest': shown.sort((a, b) => _when(a).compareTo(_when(b)));
            case 'amount': shown.sort((a, b) => _amt(b).compareTo(_amt(a)));
            default: shown.sort((a, b) => _when(b).compareTo(_when(a)));
          }
          // category totals for what's shown apart from the category filter; tap one to filter by it
          final byCat = <String, num>{};
          for (final r in _filters.apply(rows, householdFacets, _text, except: 'category')) {
            final c = householdFacets.first.of(r);
            byCat[c] = (byCat[c] ?? 0) + _amt(r);
          }
          final cats = byCat.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
          final total = shown.fold<num>(0, (a, r) => a + _amt(r));
          return PageBody(children: [
            Center(child: SegmentedButton<_Range>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Range.month, label: Text('Month')),
                ButtonSegment(value: _Range.year, label: Text('Year')),
                ButtonSegment(value: _Range.all, label: Text('All time')),
              ],
              selected: {_range},
              onSelectionChanged: (v) => setState(() => _range = v.first),
            )),
            const SizedBox(height: 8),
            if (_range == _Range.month)
              MonthBar(month: _month, onChanged: (m) => setState(() => _month = m), total: total)
            else
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(children: [
                    if (_range == _Range.year)
                      IconButton(tooltip: 'Previous year', onPressed: () => setState(() => _year = shiftPeriod(_year, -1, appFyStart)), icon: const Icon(Icons.chevron_left))
                    else const SizedBox(width: 48),
                    Expanded(child: Column(children: [
                      Text(_range == _Range.year ? _year.label : 'All time', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      Text('Total ${money(total)}', style: Theme.of(context).textTheme.bodySmall),
                    ])),
                    if (_range == _Range.year)
                      IconButton(tooltip: 'Next year', onPressed: () => setState(() => _year = shiftPeriod(_year, 1, appFyStart)), icon: const Icon(Icons.chevron_right))
                    else const SizedBox(width: 48),
                  ]),
                ),
              ),
            const SizedBox(height: 10),
            FilterBar(
              filters: _filters, facets: householdFacets, rows: rows, shown: shown, searchText: _text,
              hint: 'Search expenses', sorts: _sorts, total: (r) => r.fold<num>(0, (a, x) => a + _amt(x)),
              onChanged: () => setState(() {}),
            ),
            if (cats.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in cats)
                  FilterChip(
                    label: Text('${e.key} ${money(e.value)}'),
                    visualDensity: VisualDensity.compact,
                    selected: _filters.of('category').contains(e.key),
                    onSelected: (_) => setState(() => _filters.toggle('category', e.key)),
                  ),
              ]),
            ],
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                if (shown.isEmpty)
                  Padding(padding: const EdgeInsets.all(24), child: Column(children: [
                    Text(rows.isEmpty ? (_range == _Range.month ? 'Nothing logged this month yet' : 'Nothing logged yet') : 'No expenses match these filters'),
                    if (_filters.isActive) TextButton(onPressed: () => setState(_filters.clear), child: const Text('Clear filters')),
                  ])),
                for (final r in shown)
                  ListTile(
                    title: Text(r['item'] as String),
                    subtitle: Text([
                      r['category'], r['details'], if (r['paid_by'] != null) 'by ${r['paid_by']}',
                      if (r['date'] != null) dateLabel(r['date']) else if (_range != _Range.month) monthLabel('${r['month']}'),
                      r['notes'],
                    ].where((x) => x != null && '$x'.isNotEmpty).join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: Text(money(asNum(r['amount'])), style: const TextStyle(fontWeight: FontWeight.w600)),
                    onTap: () => editRecord(context, resource: 'household_expenses', title: 'expense', fields: householdFields, record: r),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}
