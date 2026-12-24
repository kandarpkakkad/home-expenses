import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';

const payStatuses = ['TO PAY', 'PARTIALLY PAID', 'PAID'];

List<Field> get rentalFields => [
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
      body: Live<(List<Json>, List<Json>)>(
        load: () async {
          final r = await Future.wait([api.get('/api/rental_payments'), api.get('/api/rent_terms')]);
          return ((r[0] as List).cast<Json>(), (r[1] as List).cast<Json>());
        },
        builder: (context, data) {
          final (rows, terms) = data;
          final total = rows.fold<num>(0, (a, r) => a + (asNum(r['amount']) ?? 0));
          final paid = rows.fold<num>(0, (a, r) => a + (asNum(r['amount_paid']) ?? 0));
          return PageBody(children: [
            _AgreementCard(terms),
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

final termFields = [
  const Field('start_date', 'From', FieldType.date, required: true),
  const Field('end_date', 'To (last day)', FieldType.date, required: true),
  const Field('monthly_rent', 'Monthly rent', FieldType.money, required: true),
  Field('due_day', 'Pay by (day of the NEXT month, e.g. Dec rent by 5 Jan) – daily reminders until paid', FieldType.choice, options: dueDays, required: true),
  const Field('notes', 'Notes', FieldType.text, multiline: true),
];

/// The rental agreement: one or more rent periods (extensions / rent changes).
class _AgreementCard extends StatelessWidget {
  const _AgreementCard(this.terms);
  final List<Json> terms;

  @override
  Widget build(BuildContext context) {
    final last = terms.isEmpty ? null : terms.last;
    Map<String, dynamic> nextTerm() {
      if (last == null) {
        final now = DateTime.now();
        return {'start_date': ymd(now), 'end_date': ymd(DateTime(now.year + 1, now.month, now.day).subtract(const Duration(days: 1))), 'due_day': 5};
      }
      final end = DateTime.parse(last['end_date'] as String);
      final start = end.add(const Duration(days: 1));
      return {
        'start_date': ymd(start),
        'end_date': ymd(DateTime(start.year + 1, start.month, start.day).subtract(const Duration(days: 1))),
        'monthly_rent': last['monthly_rent'],
        'due_day': last['due_day'],
      };
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(child: Text(terms.isEmpty ? 'No rent agreement yet' : 'Rent agreement', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
              TextButton.icon(
                onPressed: () => editRecord(context, resource: 'rent_terms', title: 'rent period', fields: termFields, initial: nextTerm()),
                icon: const Icon(Icons.add, size: 18),
                label: Text(terms.isEmpty ? 'Set up rent' : 'Extend / change rent'),
              ),
            ]),
          ),
          for (final t in terms)
            ListTile(
              leading: const Icon(Icons.event_note_outlined),
              title: Text('${dateLabel(t['start_date'] as String)} – ${dateLabel(t['end_date'] as String)}'),
              subtitle: Text('Each month\'s rent is paid by the ${ordinal(t['due_day'] as int)} of the next month${t['notes'] != null ? ' · ${t['notes']}' : ''}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${money(asNum(t['monthly_rent']))}/month', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 6),
                const Icon(Icons.edit_outlined, size: 18),
              ]),
              onTap: () => editRecord(context, resource: 'rent_terms', title: 'rent period', fields: termFields, record: t),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Rent months below follow these periods. A month split across two rents is charged by days. '
                'Months already paid are never changed.', style: TextStyle(fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}
