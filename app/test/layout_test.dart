// Every add / edit form and the % share lists, laid out at phone and desktop sizes: nothing may
// overflow (Flutter reports that as an error, failing the test) and fields must not overlap or touch.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/edit_sheet.dart';
import 'package:home_expenses/rentals.dart';
import 'package:home_expenses/screens/bills.dart';
import 'package:home_expenses/screens/helpers.dart';
import 'package:home_expenses/screens/household.dart';
import 'package:home_expenses/screens/rental.dart';
import 'package:home_expenses/screens/setup.dart';

const sizes = {'phone': Size(360, 740), 'desktop': Size(1280, 900)};

/// Fails if two field boxes overlap or sit too close: a field's floating label is drawn on its top
/// border, so fields stacked with less than [minGap] between them have the label run into the box above.
const minGap = 8.0;
void expectNoOverlap(WidgetTester tester, String what) {
  final boxes = tester.widgetList(find.byType(InputDecorator)).map((w) => tester.getRect(find.byWidget(w))).toList();
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final a = boxes[i], b = boxes[j];
      final sideBySide = a.right <= b.left + 1 || b.right <= a.left + 1;
      if (sideBySide) continue;
      final gap = a.top < b.top ? b.top - a.bottom : a.top - b.bottom;
      expect(gap >= minGap, isTrue, reason: '$what: fields $i $a and $j $b are ${gap.toStringAsFixed(1)} px apart (need $minGap)');
    }
  }
}

Future<void> setSize(WidgetTester tester, Size s) async {
  tester.view.physicalSize = s;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  setFamilyMembers(['Asha', 'Ravi']);
  setFamilyLists({'setup_categories': ['Kitchen'], 'household_categories': ['Groceries'], 'bill_kinds': ['Electricity'], 'setup_sources': []});

  final forms = <String, List<Field>>{
    'setup item': setupFields,
    'rental payment': rentalFields,
    'rent period': termFields,
    'rented place': placeFields,
    'home': homeFields,
    'bill': billFields,
    'household expense': householdFields,
    'helper': helperFields,
    'helper payment': paymentFields(['Cook', 'Car cleaner']),
  };

  for (final size in sizes.entries) {
    for (final form in forms.entries) {
      testWidgets('${form.key} form fits on ${size.key}', (tester) async {
        await setSize(tester, size.value);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(useMaterial3: true, inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder())),
          home: Builder(builder: (context) => Scaffold(body: Center(child: TextButton(
            onPressed: () => editRecord(context, resource: 'x', title: form.key, fields: form.value),
            child: const Text('open'),
          )))),
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Add ${form.key}'), findsOneWidget);
        expectNoOverlap(tester, '${form.key} (${size.key})');
      });
    }

    testWidgets('share lists (home / family split) fit on ${size.key}', (tester) async {
      await setSize(tester, size.value);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder())),
        home: Scaffold(body: AlertDialog(
          title: const Text('Family split'),
          content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final n in ['Asha · Bengaluru home', 'Ravi · Bengaluru home', 'Meera · Parents\' home', 'Dev · Parents\' home'])
              pctField(TextEditingController(text: '25'), n),
          ])),
        )),
      ));
      await tester.pumpAndSettle();
      expectNoOverlap(tester, 'share list (${size.key})');
    });
  }
}
