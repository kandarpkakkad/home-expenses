import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';
import '../month_bar.dart';

const householdCategories = ['Groceries', 'Fruits & vegetables', 'Milk & dairy', 'Kitchen supplies', 'Cleaning supplies',
  'Toiletries', 'Pest control', 'Medicines', 'Pooja', 'Repairs & maintenance', 'Other'];

List<Field> get householdFields => [
  Field('month', 'Month', FieldType.month, required: true),
  Field('item', 'Item', FieldType.text, required: true),
  Field('amount', 'Amount', FieldType.money),
  Field('category', 'Category', FieldType.choice, options: householdCategories),
  Field('date', 'Date', FieldType.date),
  Field('paid_by', 'Paid by', FieldType.choice, options: people),
  Field('details', 'Details', FieldType.text),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

class HouseholdScreen extends StatefulWidget {
  const HouseholdScreen({super.key});
  @override
  State<HouseholdScreen> createState() => _HouseholdScreenState();
}

class _HouseholdScreenState extends State<HouseholdScreen> {
  String _month = defaultMonth(agreementMonths());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'household_expenses', title: 'expense', fields: householdFields,
            initial: {'month': _month, 'date': ymd(DateTime.now()), 'paid_by': api.userName, 'category': 'Groceries'}),
        icon: const Icon(Icons.add), label: const Text('Add expense'),
      ),
      body: Live<List<Json>>(
        key: ValueKey(_month),
        load: () async => (await api.get('/api/household_expenses?month=$_month') as List).cast<Json>(),
        builder: (context, rows) {
          final byCat = <String, num>{};
          for (final r in rows) {
            final c = (r['category'] as String?) ?? 'Other';
            byCat[c] = (byCat[c] ?? 0) + (asNum(r['amount']) ?? 0);
          }
          final cats = byCat.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
          return PageBody(children: [
            MonthBar(month: _month, onChanged: (m) => setState(() => _month = m), total: rows.fold<num>(0, (a, r) => a + (asNum(r['amount']) ?? 0))),
            if (cats.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final e in cats) Chip(label: Text('${e.key} ${money(e.value)}'), visualDensity: VisualDensity.compact)]),
            ],
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing logged this month yet')),
                for (final r in rows)
                  ListTile(
                    title: Text(r['item'] as String),
                    subtitle: Text([r['category'], r['details'], if (r['paid_by'] != null) 'by ${r['paid_by']}', if (r['date'] != null) dateLabel(r['date']), r['notes']]
                        .where((x) => x != null && '$x'.isNotEmpty).join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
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
