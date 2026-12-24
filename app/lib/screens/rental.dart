import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';

const payStatuses = ['TO PAY', 'PARTIALLY PAID', 'PAID'];

const rentalFields = [
  Field('item', 'Item', FieldType.text, required: true),
  Field('type', 'Type', FieldType.choice, options: ['One-time', 'Rent'], required: true),
  Field('refundable', 'Refundable deposit (left out of the fair split)', FieldType.bool),
  Field('from_date', 'From', FieldType.date),
  Field('to_date', 'To', FieldType.date),
  Field('amount', 'Amount', FieldType.money),
  Field('amount_paid', 'Amount paid', FieldType.money),
  Field('status', 'Status', FieldType.choice, options: payStatuses, required: true),
  Field('paid_on', 'Paid on', FieldType.date),
  Field('paid_by', 'Paid by', FieldType.choice, options: people),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

class RentalScreen extends StatelessWidget {
  const RentalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'rental_payments', title: 'rental payment', fields: rentalFields, initial: const {'type': 'One-time', 'status': 'TO PAY', 'refundable': 0}),
        icon: const Icon(Icons.add), label: const Text('Add'),
      ),
      body: Live<List<Json>>(
        load: () async => (await api.get('/api/rental_payments') as List).cast<Json>(),
        builder: (context, rows) {
          final total = rows.fold<num>(0, (a, r) => a + (asNum(r['amount']) ?? 0));
          final paid = rows.fold<num>(0, (a, r) => a + (asNum(r['amount_paid']) ?? 0));
          return PageBody(children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(spacing: 24, runSpacing: 8, children: [
                  _stat(context, 'Total for the agreement', money(total)),
                  _stat(context, 'Paid so far', money(paid)),
                  _stat(context, 'Still to pay', money(total - paid)),
                ]),
              ),
            ),
            const SizedBox(height: 10),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final r in rows)
                  Container(
                    color: r['status'] == 'TO PAY' ? null : statusColors(r['status'] as String?).bg.withValues(alpha: 0.5),
                    child: ListTile(
                      title: Text(r['item'] as String),
                      subtitle: Text([
                        if (r['from_date'] != null) r['to_date'] != null ? '${dateLabel(r['from_date'])} – ${dateLabel(r['to_date'])}' : dateLabel(r['from_date']),
                        if (r['paid_by'] != null) 'Paid by ${r['paid_by']}',
                        if (asNum(r['amount_paid']) != null && r['status'] != 'PAID') 'paid ${money(asNum(r['amount_paid']))}',
                        if (r['refundable'] == 1) 'refundable',
                      ].join(' · ')),
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(money(asNum(r['amount'])), style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        StatusChip(r['status'] as String?),
                      ]),
                      onTap: () => editRecord(context, resource: 'rental_payments', title: 'rental payment', fields: rentalFields, record: r),
                    ),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

Widget _stat(BuildContext context, String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
    ]);
