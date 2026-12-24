import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';
import '../month_bar.dart';

const billKinds = ['Electricity', 'Gas', 'WiFi / internet', 'Mobile recharge', 'Other'];
const _icons = {
  'Electricity': Icons.bolt,
  'Gas': Icons.local_fire_department_outlined,
  'WiFi / internet': Icons.wifi,
  'Mobile recharge': Icons.phone_android,
  'Other': Icons.receipt_long_outlined,
};

List<Field> get billFields => [
  Field('month', 'Month', FieldType.month, required: true),
  Field('kind', 'Bill', FieldType.choice, options: billKinds, required: true),
  Field('amount', 'Amount', FieldType.money, required: true),
  Field('paid_on', 'Paid on', FieldType.date),
  Field('paid_by', 'Paid by', FieldType.choice, options: people),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key});
  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  String _month = defaultMonth(agreementMonths());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'bills', title: 'bill', fields: billFields,
            initial: {'month': _month, 'paid_on': ymd(DateTime.now()), 'paid_by': api.userName}),
        icon: const Icon(Icons.add), label: const Text('Add bill'),
      ),
      body: Live<List<Json>>(
        key: ValueKey(_month),
        load: () async => (await api.get('/api/bills?month=$_month') as List).cast<Json>(),
        builder: (context, rows) => PageBody(children: [
          MonthBar(month: _month, onChanged: (m) => setState(() => _month = m), total: rows.fold<num>(0, (a, r) => a + (asNum(r['amount']) ?? 0))),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No bills entered for this month')),
              for (final r in rows)
                ListTile(
                  leading: Icon(_icons[r['kind']] ?? Icons.receipt_long_outlined),
                  title: Text(r['kind'] as String),
                  subtitle: Text([if (r['paid_by'] != null) 'Paid by ${r['paid_by']}', if (r['paid_on'] != null) dateLabel(r['paid_on']), if (r['notes'] != null) r['notes']].join(' · ')),
                  trailing: Text(money(asNum(r['amount'])), style: const TextStyle(fontWeight: FontWeight.w600)),
                  onTap: () => editRecord(context, resource: 'bills', title: 'bill', fields: billFields, record: r),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
