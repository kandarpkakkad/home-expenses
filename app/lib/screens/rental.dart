import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../rentals.dart';
import '../live.dart';

const payStatuses = ['TO PAY', 'PARTIALLY PAID', 'PAID'];

List<Field> get rentalFields => [
  Field('item', 'Item', FieldType.text, required: true),
  Field('type', 'Type', FieldType.choice, options: ['One-time', 'Rent'], required: true),
  Field('refundable', 'Refundable deposit', FieldType.bool, help: 'Left out of the fair split'),
  Field('from_date', 'From', FieldType.date),
  Field('to_date', 'To', FieldType.date),
  Field('amount', 'Amount', FieldType.money),
  Field('amount_paid', 'Amount paid', FieldType.money),
  Field('status', 'Status', FieldType.choice, options: payStatuses, required: true),
  Field('paid_on', 'Paid on', FieldType.date),
  Field('paid_by', 'Paid by', FieldType.choice, options: people),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

final termFields = [
  const Field('start_date', 'From', FieldType.date, required: true),
  const Field('end_date', 'To (last day)', FieldType.date, required: true),
  const Field('monthly_rent', 'Monthly rent', FieldType.money, required: true),
  Field('due_day', 'Pay-by day', FieldType.choice, options: dueDays, required: true, help: 'Day of the NEXT month (e.g. Dec rent by 5 Jan). Daily reminders until paid.'),
  const Field('notes', 'Notes', FieldType.text, multiline: true),
];

/// Rent: one rented place (rental cycle) at a time – the current one by default; previous rentals are a tap away.
class RentalScreen extends StatefulWidget {
  const RentalScreen({super.key});
  @override
  State<RentalScreen> createState() => _RentalScreenState();
}

class _RentalScreenState extends State<RentalScreen> {
  int? _homeId; // null = the current home

  int? get _selected => rentalById(_homeId)?['id'] as int? ?? currentRentalId;

  Future<(List<Json>, List<Json>)> _load() async {
    final h = _selected;
    if (h == null) return (const <Json>[], const <Json>[]);
    final r = await Future.wait([api.get('/api/rental_payments?rental=$h'), api.get('/api/rent_terms?rental=$h')]);
    return ((r[0] as List).cast<Json>(), (r[1] as List).cast<Json>());
  }

  Future<void> _newHome() async {
    final before = rentals.map((h) => h['id']).toSet();
    final saved = await editRecord(context, resource: 'rentals', title: 'new address', fields: placeFields);
    if (!saved) return;
    await Future<void>.delayed(const Duration(milliseconds: 600)); // the shell reloads the rentals list
    final added = rentals.where((h) => !before.contains(h['id'])).firstOrNull;
    if (added != null && mounted) {
      setState(() => _homeId = added['id'] as int);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Address added – now add its rent agreement')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = rentalById(_selected);
    return Scaffold(
      floatingActionButton: home == null || !api.canEdit ? null : FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'rental_payments', title: 'rental payment', fields: rentalFields,
            initial: {'rental_id': home['id'], 'type': 'One-time', 'status': 'TO PAY', 'refundable': 0}),
        icon: const Icon(Icons.add), label: const Text('Add'),
      ),
      body: home == null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.home_outlined, size: 48),
              const SizedBox(height: 8),
              const Text('No rental details yet', style: TextStyle(fontSize: 18)),
              const Text('Add the address and landlord of the home you rent, then its rent agreement – for rent, deposit and reminders.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _newHome, icon: const Icon(Icons.add_home_outlined), label: const Text('Add rental details')),
            ])))
          : Live<(List<Json>, List<Json>)>(
              key: ValueKey(home['id']),
              load: _load,
              builder: (context, data) {
                final (rows, terms) = data;
                final total = rows.fold<num>(0, (a, r) => a + (asNum(r['amount']) ?? 0));
                final paid = rows.fold<num>(0, (a, r) => a + (asNum(r['amount_paid']) ?? 0));
                final others = rentals.where((h) => h['id'] != home['id']).toList();
                return PageBody(children: [
                  _HomeCard(home: home, isCurrent: home['id'] == currentRentalId, hasHistory: rentals.length > 1),
                  _AgreementCard(home: home, terms: terms),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Wrap(spacing: 24, runSpacing: 8, children: [
                        _stat(context, 'Total for this rental', money(total)),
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
                      if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No payments yet – add a rent period above')),
                      for (final r in rows)
                        Container(
                          color: r['status'] == 'TO PAY' ? null : statusColors(context, r['status'] as String?).bg.withValues(alpha: 0.5),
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
                  const SizedBox(height: 10),
                  Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      if (others.isNotEmpty)
                        ExpansionTile(
                          key: const PageStorageKey('other-homes'),
                          leading: const Icon(Icons.history),
                          title: Text(home['id'] == currentRentalId ? 'Previous addresses (${others.length})' : 'Other addresses (${others.length})'),
                          children: [
                            for (final h in others)
                              ListTile(
                                leading: Icon(h['id'] == currentRentalId ? Icons.home : Icons.home_outlined),
                                title: Text('${placeName(h)}${h['id'] == currentRentalId ? ' (current)' : ''}'),
                                subtitle: Text(rentalCycle(h)),
                                onTap: () => setState(() => _homeId = h['id'] as int),
                              ),
                          ],
                        ),
                      if (api.canEdit) ListTile(leading: const Icon(Icons.add_home_outlined), title: const Text('Moving? Add the new address'),
                          subtitle: const Text('Starts a new rental agreement; this address stays under "Previous addresses"'), onTap: _newHome),
                    ]),
                  ),
                ]);
              },
            ),
    );
  }
}

/// The home's details on the Rent tab: its name, address, landlord and map pin. After a move the old
/// address shows here (marked "Previous address") when picked from the list below.
class _HomeCard extends StatelessWidget {
  const _HomeCard({required this.home, required this.isCurrent, required this.hasHistory});
  final Json home; // the rented place (address / landlord / pin)
  final bool isCurrent;
  final bool hasHistory;

  @override
  Widget build(BuildContext context) {
    final address = placeAddress(home);
    final landlord = (home['landlord_name'] as String?)?.trim();
    final phone = (home['landlord_phone'] as String?)?.trim();
    final map = home['map_url'] as String?;
    final edit = api.canEdit ? () => editRecord(context, resource: 'rentals', title: 'home details', fields: placeFields, record: home) : null;
    final muted = Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget line(IconData icon, Widget child) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(child: child),
          ]),
        );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.home, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text('${api.viewedHome?['name'] ?? 'Home'}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600))),
            Chip(label: Text(hasHistory ? (isCurrent ? 'Current address' : 'Previous address') : 'Rented'), visualDensity: VisualDensity.compact),
            if (edit != null) IconButton(tooltip: 'Edit home details', icon: const Icon(Icons.edit_outlined), onPressed: edit),
          ]),
          line(Icons.place_outlined, address.isNotEmpty
              ? Text(address)
              : InkWell(onTap: edit, child: Text('Add the address', style: muted?.copyWith(decoration: edit != null ? TextDecoration.underline : null)))),
          line(Icons.person_outline, landlord != null && landlord.isNotEmpty || phone != null && phone.isNotEmpty
              ? Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                  Text('Landlord: ${landlord?.isNotEmpty == true ? landlord : '–'}'),
                  if (phone != null && phone.isNotEmpty)
                    ActionChip(avatar: const Icon(Icons.call_outlined, size: 18), label: Text(phone), visualDensity: VisualDensity.compact,
                        onPressed: () => callNumber(context, phone)),
                ])
              : InkWell(onTap: edit, child: Text('Add landlord name and phone', style: muted?.copyWith(decoration: edit != null ? TextDecoration.underline : null)))),
          line(Icons.event_outlined, Text('Rented ${rentalCycle(home)}', style: muted)),
          const SizedBox(height: 4),
          Wrap(spacing: 4, runSpacing: 0, children: [
            if (map != null)
              TextButton.icon(onPressed: () => openLink(context, map), icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Open in Maps')),
            if (api.canEdit && isCurrent)
              TextButton.icon(onPressed: () => pinMyLocation(context, home), icon: const Icon(Icons.my_location, size: 18),
                  label: Text(map == null ? 'Set map pin to my location' : 'Move pin to my location')),
          ]),
        ]),
      ),
    );
  }
}

/// This home's rent periods (extensions / rent changes).
class _AgreementCard extends StatelessWidget {
  const _AgreementCard({required this.home, required this.terms});
  final Json home;
  final List<Json> terms;

  @override
  Widget build(BuildContext context) {
    final last = terms.isEmpty ? null : terms.last;
    Map<String, dynamic> nextTerm() {
      if (last == null) {
        final now = DateTime.now();
        return {'rental_id': home['id'], 'start_date': ymd(now), 'end_date': ymd(DateTime(now.year + 1, now.month, now.day).subtract(const Duration(days: 1))), 'due_day': 5};
      }
      final end = DateTime.parse(last['end_date'] as String);
      final start = end.add(const Duration(days: 1));
      return {
        'rental_id': home['id'],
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
              title: Text('${money(asNum(t['monthly_rent']))}/month', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${dateLabel(t['start_date'] as String)} – ${dateLabel(t['end_date'] as String)}\n'
                  'Paid by the ${ordinal(t['due_day'] as int)} of the next month${t['notes'] != null ? ' · ${t['notes']}' : ''}'),
              isThreeLine: true,
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () => editRecord(context, resource: 'rent_terms', title: 'rent period', fields: termFields, record: t),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Rent months follow these periods. A month split across two rents is charged by days. '
                'Months already paid are never changed.', style: TextStyle(fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

Widget _stat(BuildContext context, String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
    ]);
