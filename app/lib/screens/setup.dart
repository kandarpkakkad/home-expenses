import 'package:flutter/material.dart';

import '../api.dart';
import '../edit_sheet.dart';
import '../filters.dart';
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

/// What Setup can be filtered by.
final setupFacets = [
  Facet('status', 'Status', (i) => i['status'] as String?, order: setupStatuses),
  Facet('category', 'Category', (i) => i['category'] as String?),
  Facet('priority', 'Priority', (i) => i['priority'] as String?, order: const ['Must have', 'Optional']),
  Facet('bought_by', 'Bought by', (i) => i['bought_by'] as String?),
  Facet('price', 'Price', (i) => (asNum(i['cost']) ?? 0) > 0 ? 'Has a price' : 'No price yet', order: const ['Has a price', 'No price yet']),
];
const _setupSorts = {'priority': 'Priority groups', 'name': 'Name A–Z', 'cost_desc': 'Cost: high → low', 'cost_asc': 'Cost: low → high'};
String _setupText(Json i) => '${i['item']} ${i['details'] ?? ''} ${i['category'] ?? ''} ${i['notes'] ?? ''} ${i['bought_by'] ?? ''}';
num _cost(Json i) => asNum(i['cost']) ?? 0;

class _SetupScreenState extends State<SetupScreen> {
  final _filters = Filters();
  String _home = 'current'; // 'current', a home id, 'all' or 'none'

  /// The home whose setup list is shown ('current' follows whichever home is current).
  String get _homeParam => _home == 'current' ? (currentRentalId == null ? 'all' : '$currentRentalId') : _home;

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
        final shown = _filters.apply(items, setupFacets, _setupText);
        final sort = _filters.sort ?? 'priority';
        if (sort == 'name') shown.sort((a, b) => '${a['item']}'.toLowerCase().compareTo('${b['item']}'.toLowerCase()));
        if (sort == 'cost_desc') shown.sort((a, b) => _cost(b).compareTo(_cost(a)));
        if (sort == 'cost_asc') shown.sort((a, b) => _cost(a).compareTo(_cost(b)));
        // quick status chips count what each status would show with the other filters
        final forStatus = _filters.apply(items, setupFacets, _setupText, except: 'status');
        return PageBody(children: [
          if (rentals.length > 1 || _home != 'current')
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: DropdownButtonFormField<String>(
                initialValue: _home,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Address', prefixIcon: Icon(Icons.place_outlined)),
                items: [
                  DropdownMenuItem(value: 'current', child: Text(rentalById(currentRentalId) != null ? 'Current address – ${placeName(rentalById(currentRentalId)!)}' : 'Current address', overflow: TextOverflow.ellipsis)),
                  for (final h in rentals.where((h) => h['id'] != currentRentalId)) DropdownMenuItem(value: '${h['id']}', child: Text(placeName(h), overflow: TextOverflow.ellipsis)),
                  const DropdownMenuItem(value: 'all', child: Text('All addresses')),
                  const DropdownMenuItem(value: 'none', child: Text('Not tied to an address')),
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
          FilterBar(
            filters: _filters, facets: setupFacets, rows: items, shown: shown, searchText: _setupText,
            hint: 'Search items', sorts: _setupSorts, total: (r) => r.fold<num>(0, (a, i) => a + _cost(i)),
            onChanged: () => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
              ChoiceChip(label: Text('All (${forStatus.length})'), selected: _filters.of('status').isEmpty,
                  onSelected: (_) => setState(() => _filters.selected.remove('status'))),
              for (final s in setupStatuses)
                FilterChip(
                  label: Text('$s (${forStatus.where((i) => i['status'] == s).length})'),
                  selected: _filters.of('status').contains(s),
                  selectedColor: statusColors(context, s).bg,
                  onSelected: (_) => setState(() => _filters.toggle('status', s)),
                ),
          ]),
          const SizedBox(height: 8),
          if (shown.isEmpty)
            Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(24), child: Center(child: Column(children: [
              Text(items.isEmpty ? 'Nothing here yet' : 'No items match these filters'),
              if (_filters.isActive) TextButton(onPressed: () => setState(_filters.clear), child: const Text('Clear filters')),
            ])))),
          // Must have first, then Optional, then anything without a priority; A–Z inside each group.
          // Any other sort shows one list in that order.
          for (final (label, group) in sort == 'priority' ? _byPriority(shown) : [if (shown.isNotEmpty) (_setupSorts[sort]!, shown)])
            Card(
              margin: const EdgeInsets.only(top: 10),
              clipBehavior: Clip.antiAlias,
              // tap the header to collapse / expand; remembered while the app is open
              child: ExpansionTile(
                key: PageStorageKey('setup-group-$sort-$label'),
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
                      color: i['status'] == 'TO ORDER' ? null : statusColors(context, i['status'] as String?).bg.withValues(alpha: 0.45),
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
