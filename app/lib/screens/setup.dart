import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../format.dart';
import '../rentals.dart';
import '../live.dart';

const setupStatuses = ['TO ORDER', 'ADDED TO CART', 'ORDERED', 'RECEIVED', 'ALREADY HAVE'];

List<Field> get setupFields => [
  Field('item', 'Item', FieldType.text, required: true),
  Field('status', 'Status', FieldType.choice, options: setupStatuses, required: true),
  Field('cost', 'Cost', FieldType.money),
  Field('details', 'Size / details', FieldType.text),
  Field('category', 'Category', FieldType.choice, options: familyList('setup_categories')),
  Field('priority', 'Priority', FieldType.choice, options: ['Must have', 'Optional']),
  Field('bought_by', 'Bought by', FieldType.choice, options: [...people, ...familyList('setup_sources')]),
  Field('notes', 'Notes', FieldType.text, multiline: true),
];

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  String? _status;
  String _home = 'current'; // 'current', a home id, 'all' or 'none'

  /// The home whose setup list is shown ('current' follows whichever home is current).
  String get _homeParam => _home == 'current' ? (currentRentalId == null ? 'all' : '$currentRentalId') : _home;
  String _query = '';

  Future<List<Json>> _load() async {
    final h = _homeParam;
    return (await api.get(h == 'all' ? '/api/setup_items' : '/api/setup_items?rental=$h') as List).cast<Json>();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: !api.canEdit ? null : FloatingActionButton.extended(
        onPressed: () => editRecord(context, resource: 'setup_items', title: 'setup item', fields: setupFields,
            initial: {'status': 'TO ORDER', 'priority': 'Must have', if (int.tryParse(_homeParam) != null) 'rental_id': int.parse(_homeParam)}),
        icon: const Icon(Icons.add), label: const Text('Add item'),
      ),
      body: Live<List<Json>>(key: ValueKey(_homeParam), load: _load, builder: (context, items) {
        final got = items.where((i) => ['ORDERED', 'RECEIVED', 'ALREADY HAVE'].contains(i['status'])).length;
        final total = items.fold<num>(0, (a, i) => a + (asNum(i['cost']) ?? 0));
        final spent = items.where((i) => ['ORDERED', 'RECEIVED'].contains(i['status'])).fold<num>(0, (a, i) => a + (asNum(i['cost']) ?? 0));
        final shown = items.where((i) =>
            (_status == null || i['status'] == _status) &&
            (_query.isEmpty || '${i['item']} ${i['details'] ?? ''} ${i['category'] ?? ''}'.toLowerCase().contains(_query.toLowerCase()))).toList();
        return PageBody(children: [
          if (rentals.length > 1 || _home != 'current')
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: DropdownButtonFormField<String>(
                initialValue: _home,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Rented place', prefixIcon: Icon(Icons.place_outlined)),
                items: [
                  DropdownMenuItem(value: 'current', child: Text('Current place${rentalById(currentRentalId) != null ? ' – ${rentalById(currentRentalId)!['nickname']}' : ''}')),
                  for (final h in rentals.where((h) => h['id'] != currentRentalId)) DropdownMenuItem(value: '${h['id']}', child: Text('${h['nickname']}')),
                  const DropdownMenuItem(value: 'all', child: Text('All places')),
                  const DropdownMenuItem(value: 'none', child: Text('Not tied to a place')),
                ],
                onChanged: (v) => setState(() => _home = v ?? 'current'),
              ),
            ),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(spacing: 24, runSpacing: 8, children: [
                _Stat('Got so far', '$got of ${items.length}'),
                _Stat('Total cost', money(total)),
                _Stat('Spent', money(spent)),
                _Stat('Still to buy', money(total - spent)),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search items', isDense: true, border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(label: Text('All (${items.length})'), selected: _status == null, onSelected: (_) => setState(() => _status = null))),
              for (final s in setupStatuses)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('$s (${items.where((i) => i['status'] == s).length})'),
                    selected: _status == s,
                    selectedColor: statusColors(s).bg,
                    onSelected: (_) => setState(() => _status = _status == s ? null : s),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          if (shown.isEmpty) const Card(margin: EdgeInsets.zero, child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Nothing here')))),
          // Must have first, then Optional, then anything without a priority; A–Z inside each group.
          for (final (label, group) in _byPriority(shown))
            Card(
              margin: const EdgeInsets.only(top: 10),
              clipBehavior: Clip.antiAlias,
              // tap the header to collapse / expand; remembered while the app is open
              child: ExpansionTile(
                key: PageStorageKey('setup-group-$label'),
                initiallyExpanded: true,
                maintainState: true,
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text('$label (${group.length})', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('Total ${money(group.fold<num>(0, (a, i) => a + (asNum(i['cost']) ?? 0)))}'
                    ' · spent ${money(group.where((i) => ['ORDERED', 'RECEIVED'].contains(i['status'])).fold<num>(0, (a, i) => a + (asNum(i['cost']) ?? 0)))}'),
                childrenPadding: EdgeInsets.zero,
                children: [
                  for (final i in group)
                    Container(
                      color: i['status'] == 'TO ORDER' ? null : statusColors(i['status'] as String?).bg.withValues(alpha: 0.45),
                      child: ListTile(
                        title: Text(i['item'] as String),
                        subtitle: Text([i['details'], i['category'], i['bought_by']].where((x) => x != null && '$x'.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(money(asNum(i['cost'])), style: const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          StatusChip(i['status'] as String?),
                        ]),
                        onTap: () => editRecord(context, resource: 'setup_items', title: 'setup item', fields: setupFields, record: i),
                      ),
                    ),
                ],
              ),
            ),
        ]);
      }),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      ]);
}

/// Groups items by priority – Must have, Optional, then no priority – each sorted by name.
List<(String, List<Json>)> _byPriority(List<Json> items) {
  int cmp(Json a, Json b) => (a['item'] as String).toLowerCase().compareTo((b['item'] as String).toLowerCase());
  final out = <(String, List<Json>)>[];
  for (final (label, match) in <(String, bool Function(Json))>[
    ('Must have', (i) => i['priority'] == 'Must have'),
    ('Optional', (i) => i['priority'] == 'Optional'),
    ('No priority set', (i) => i['priority'] != 'Must have' && i['priority'] != 'Optional'),
  ]) {
    final g = items.where(match).toList()..sort(cmp);
    if (g.isNotEmpty) out.add((label, g));
  }
  return out;
}
