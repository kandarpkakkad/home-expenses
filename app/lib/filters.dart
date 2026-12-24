import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';

/// One thing a list can be filtered by (category, status, paid by…). [valueOf] reads it from a row;
/// rows without a value count as [blank].
class Facet {
  const Facet(this.key, this.label, this.valueOf, {this.order = const [], this.blank = 'Not set'});
  final String key;
  final String label;
  final String? Function(Json row) valueOf;
  /// Preferred order of values (e.g. statuses in workflow order); others follow A–Z.
  final List<String> order;
  final String blank;

  String of(Json row) {
    final v = valueOf(row);
    return v == null || v.trim().isEmpty ? blank : v;
  }
}

/// Selected values per facet, a search text and a sort. Lives in the screen's state (not saved:
/// a refresh starts clean).
class Filters {
  final Map<String, Set<String>> selected = {};
  String query = '';
  String? sort;

  bool get isActive => query.trim().isNotEmpty || selected.values.any((s) => s.isNotEmpty);
  int get count => selected.values.fold(0, (a, s) => a + s.length);
  Set<String> of(String key) => selected[key] ?? const {};
  void toggle(String key, String value) {
    final s = selected.putIfAbsent(key, () => {});
    if (!s.remove(value)) s.add(value);
  }
  void clear() {
    selected.clear();
    query = '';
  }

  /// Rows matching every facet (any of its selected values) and the search text.
  /// [except] leaves one facet out – used to count what each of its values would show.
  List<Json> apply(List<Json> rows, List<Facet> facets, String Function(Json) searchText, {String? except}) {
    final q = query.trim().toLowerCase();
    return rows.where((r) {
      for (final f in facets) {
        if (f.key == except) continue;
        final sel = of(f.key);
        if (sel.isNotEmpty && !sel.contains(f.of(r))) return false;
      }
      return q.isEmpty || searchText(r).toLowerCase().contains(q);
    }).toList();
  }
}

/// The values a facet has in [rows], in its preferred order, with how many rows each would show.
List<(String, int)> facetValues(Facet f, List<Json> rows, List<Json> countIn) {
  final all = <String>{for (final r in rows) f.of(r)};
  final ordered = [
    for (final o in f.order) if (all.contains(o)) o,
    ...(all.where((v) => !f.order.contains(v) && v != f.blank).toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()))),
    if (all.contains(f.blank) && !f.order.contains(f.blank)) f.blank,
  ];
  return [for (final v in ordered) (v, countIn.where((r) => f.of(r) == v).length)];
}

/// Search box + "Filters" button + the active filters as removable chips + how many rows are shown.
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.filters,
    required this.facets,
    required this.rows,
    required this.shown,
    required this.searchText,
    required this.onChanged,
    this.hint = 'Search',
    this.sorts = const {},
    this.total,
  });
  final Filters filters;
  final List<Facet> facets;
  final List<Json> rows;       // everything loaded
  final List<Json> shown;      // after filtering
  final String Function(Json) searchText;
  final VoidCallback onChanged;
  final String hint;
  final Map<String, String> sorts; // key → label
  final num Function(List<Json>)? total;

  @override
  Widget build(BuildContext context) {
    final active = [
      for (final f in facets)
        for (final v in filters.of(f.key)) (f, v),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: TextFormField(
            key: const ValueKey('filter-search'),
            initialValue: filters.query,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: hint, isDense: true, border: const OutlineInputBorder()),
            onChanged: (v) { filters.query = v; onChanged(); },
          ),
        ),
        const SizedBox(width: 8),
        Badge(
          isLabelVisible: filters.count > 0,
          label: Text('${filters.count}'),
          child: OutlinedButton.icon(
            onPressed: () => _openSheet(context),
            icon: const Icon(Icons.tune, size: 18),
            label: const Text('Filters'),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14)),
          ),
        ),
      ]),
      if (active.isNotEmpty || filters.isActive) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final (f, v) in active)
            InputChip(
              label: Text('${f.label}: $v'),
              visualDensity: VisualDensity.compact,
              onDeleted: () { filters.toggle(f.key, v); onChanged(); },
            ),
          Text('Showing ${shown.length} of ${rows.length}${total != null ? ' · ${money(total!(shown))}' : ''}',
              style: Theme.of(context).textTheme.bodySmall),
          TextButton(onPressed: () { filters.clear(); onChanged(); }, child: const Text('Clear all')),
        ]),
      ],
    ]);
  }

  Future<void> _openSheet(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (c) => StatefulBuilder(builder: (c, set) {
          void change(VoidCallback f) { f(); set(() {}); onChanged(); }
          final matching = filters.apply(rows, facets, searchText);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            maxChildSize: 0.95,
            builder: (c, scroll) => Column(children: [
              Expanded(child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              Row(children: [
                Expanded(child: Text('Filters', style: Theme.of(c).textTheme.titleLarge)),
                TextButton(onPressed: () => change(() => filters.selected.clear()), child: const Text('Clear')),
              ]),
              if (sorts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Sort by', style: Theme.of(c).textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final e in sorts.entries)
                    ChoiceChip(label: Text(e.value), selected: (filters.sort ?? sorts.keys.first) == e.key, onSelected: (_) => change(() => filters.sort = e.key)),
                ]),
              ],
              for (final f in facets)
                Builder(builder: (c) {
                  // counts show what each value would leave, given the other filters
                  final values = facetValues(f, rows, filters.apply(rows, facets, searchText, except: f.key));
                  if (values.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(f.label, style: Theme.of(c).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final (v, n) in values)
                          FilterChip(
                            label: Text('$v ($n)'),
                            selected: filters.of(f.key).contains(v),
                            onSelected: (_) => change(() => filters.toggle(f.key, v)),
                          ),
                      ]),
                    ]),
                  );
                }),
              ])),
              // always in reach, however long the list of choices
              SafeArea(top: false, child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: SizedBox(width: double.infinity, child: FilledButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text('Show ${matching.length} ${matching.length == 1 ? 'result' : 'results'}'),
                )),
              )),
            ]),
          );
        }),
      );
}
