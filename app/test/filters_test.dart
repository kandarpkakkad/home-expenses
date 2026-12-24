import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/filters.dart';
import 'package:home_expenses/screens/setup.dart' show setupFacets;

final items = <Map<String, dynamic>>[
  {'item': 'Sofa', 'status': 'ORDERED', 'category': 'Furniture', 'priority': 'Must have', 'bought_by': 'Asha', 'cost': 30000},
  {'item': 'Kettle', 'status': 'TO ORDER', 'category': 'Kitchen', 'priority': 'Must have', 'bought_by': null, 'cost': 1500},
  {'item': 'Lamp', 'status': 'TO ORDER', 'category': 'Furniture', 'priority': 'Optional', 'bought_by': 'Ravi', 'cost': null},
  {'item': 'Pressure cooker', 'status': 'RECEIVED', 'category': null, 'priority': null, 'bought_by': 'Asha', 'cost': 2500},
];
String text(Map<String, dynamic> i) => '${i['item']} ${i['category'] ?? ''}';

void main() {
  test('no filters: everything', () {
    expect(Filters().apply(items, setupFacets, text).length, 4);
  });

  test('values within a facet are OR, facets are AND', () {
    final f = Filters()..toggle('status', 'TO ORDER')..toggle('status', 'ORDERED');
    expect(f.apply(items, setupFacets, text).map((i) => i['item']), ['Sofa', 'Kettle', 'Lamp']);
    f.toggle('category', 'Furniture');
    expect(f.apply(items, setupFacets, text).map((i) => i['item']), ['Sofa', 'Lamp']);
    f.toggle('status', 'ORDERED'); // unselect
    expect(f.apply(items, setupFacets, text).map((i) => i['item']), ['Lamp']);
  });

  test('blank values can be filtered as "Not set"', () {
    final f = Filters()..toggle('category', 'Not set');
    expect(f.apply(items, setupFacets, text).map((i) => i['item']), ['Pressure cooker']);
    final g = Filters()..toggle('price', 'No price yet');
    expect(g.apply(items, setupFacets, text).map((i) => i['item']), ['Lamp']);
  });

  test('search combines with filters, case-insensitive', () {
    final f = Filters()..query = 'KETTLE';
    expect(f.apply(items, setupFacets, text).map((i) => i['item']), ['Kettle']);
    f.toggle('status', 'ORDERED');
    expect(f.apply(items, setupFacets, text), isEmpty);
    f.clear();
    expect(f.isActive, isFalse);
  });

  test('counts per value ignore that facet but respect the others', () {
    final f = Filters()..toggle('category', 'Furniture')..toggle('status', 'ORDERED');
    final status = setupFacets.firstWhere((x) => x.key == 'status');
    final values = facetValues(status, items, f.apply(items, setupFacets, text, except: 'status'));
    // furniture items: Sofa (ORDERED), Lamp (TO ORDER); workflow order kept
    expect(values, [('TO ORDER', 1), ('ORDERED', 1), ('RECEIVED', 0)]);
  });

  for (final size in const [Size(360, 740), Size(1280, 900)]) {
    testWidgets('filter bar and sheet fit at ${size.width.toInt()} px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = Filters()..toggle('category', 'Furniture')..toggle('bought_by', 'Asha');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(builder: (c, set) => Padding(
        padding: const EdgeInsets.all(16),
        child: FilterBar(filters: f, facets: setupFacets, rows: items, shown: f.apply(items, setupFacets, text), searchText: text,
            sorts: const {'a': 'Name A–Z', 'b': 'Cost: high → low'}, total: (r) => r.length, onChanged: () => set(() {})),
      )))));
      expect(find.text('Category: Furniture'), findsOneWidget);
      expect(find.textContaining('Showing 1 of 4'), findsOneWidget);
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Sort by'), findsOneWidget);
      await tester.ensureVisible(find.text('Kitchen (0)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kitchen (0)'));
      await tester.pumpAndSettle();
      expect(f.of('category'), {'Furniture', 'Kitchen'});
      await tester.scrollUntilVisible(find.text('Clear'), -100, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(f.count, 0);
    });
  }
}
