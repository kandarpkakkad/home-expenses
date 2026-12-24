import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../live.dart';
import '../month_bar.dart';
import 'rental.dart' show payStatuses;

final helperFields = [
  Field('role', 'Role', FieldType.text, required: true),
  Field('name', 'Name', FieldType.text),
  Field('monthly_pay', 'Monthly pay', FieldType.money),
  Field('due_day', 'Pay by (day of the month) – daily reminders from the 1st until paid', FieldType.choice, options: dueDays),
  Field('start_date', 'Start date', FieldType.date),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

List<Field> paymentFields(List<String> roles) => [
      const Field('month', 'Month', FieldType.month, required: true),
      Field('role', 'Helper', FieldType.choice, options: roles, required: true),
      const Field('amount_due', 'Amount due (blank = their monthly pay)', FieldType.money),
      const Field('amount_paid', 'Amount paid', FieldType.money),
      const Field('status', 'Status', FieldType.choice, options: payStatuses, required: true),
      const Field('paid_on', 'Paid on', FieldType.date),
      const Field('paid_by', 'Paid by', FieldType.choice, options: people),
      const Field('notes', 'Notes', FieldType.text, multiline: true),
    ];

class HelpersScreen extends StatefulWidget {
  const HelpersScreen({super.key});
  @override
  State<HelpersScreen> createState() => _HelpersScreenState();
}

class _HelpersScreenState extends State<HelpersScreen> {
  // Helpers start in January (no 25–31 Dec)
  late String _month = () {
    final m = defaultMonth(agreementMonths());
    return m == '2026-12' ? '2027-01' : m;
  }();

  Future<(List<Json>, List<Json>)> _load() async {
    final r = await Future.wait([api.get('/api/helpers'), api.get('/api/helper_payments?month=$_month')]);
    return ((r[0] as List).cast<Json>(), (r[1] as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) {
    return Live<(List<Json>, List<Json>)>(
      key: ValueKey(_month),
      load: _load,
      builder: (context, data) {
        final (helpers, payments) = data;
        final pay = {for (final h in helpers) h['role'] as String: asNum(h['monthly_pay'])};
        final roles = helpers.map((h) => h['role'] as String).toList();
        num due(Json p) => asNum(p['amount_due']) ?? pay[p['role']] ?? 0;
        return PageBody(children: [
          SectionTitle('Helpers', trailing: TextButton.icon(
            onPressed: () => editRecord(context, resource: 'helpers', title: 'helper', fields: helperFields),
            icon: const Icon(Icons.person_add_alt), label: const Text('Add helper'))),
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final h in helpers)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(h['role'] as String),
                  subtitle: Text([h['name'], h['due_day'] == null ? 'pay-by day not set' : 'pay by the ${ordinal(h['due_day'] as int)}', if (h['start_date'] != null) 'since ${dateLabel(h['start_date'])}'].where((x) => x != null).join(' · ')),
                  trailing: Text(h['monthly_pay'] == null ? 'Set pay' : '${money(asNum(h['monthly_pay']))}/month',
                      style: TextStyle(fontWeight: FontWeight.w600, color: h['monthly_pay'] == null ? Theme.of(context).colorScheme.error : null)),
                  onTap: () => editRecord(context, resource: 'helpers', title: 'helper', fields: helperFields, record: h),
                ),
            ]),
          ),
          const SizedBox(height: 16),
          MonthBar(month: _month, onChanged: (m) => setState(() => _month = m),
              total: payments.fold<num>(0, (a, p) => a + (asNum(p['amount_paid']) ?? 0))),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              if (payments.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No helper payments for this month')),
              for (final p in payments)
                Container(
                  color: p['status'] == 'TO PAY' ? null : statusColors(p['status'] as String?).bg.withValues(alpha: 0.5),
                  child: ListTile(
                    title: Text(p['role'] as String),
                    subtitle: Text([
                      'Due ${money(due(p))}',
                      if (asNum(p['amount_paid']) != null) 'paid ${money(asNum(p['amount_paid']))}',
                      if (p['paid_by'] != null) 'by ${p['paid_by']}',
                      if (p['paid_on'] != null) dateLabel(p['paid_on']),
                    ].join(' · ')),
                    trailing: StatusChip(p['status'] as String?),
                    onTap: () => editRecord(context, resource: 'helper_payments', title: 'helper payment', fields: paymentFields(roles), record: p),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Add a payment'),
                onTap: () => editRecord(context, resource: 'helper_payments', title: 'helper payment', fields: paymentFields(roles),
                    initial: {'month': _month, 'status': 'TO PAY', 'paid_by': api.userName}),
              ),
            ]),
          ),
        ]);
      },
    );
  }
}
