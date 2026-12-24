import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/edit_sheet.dart';
import 'package:home_expenses/format.dart';

void main() {
  test('money uses Indian grouping and no decimals', () {
    expect(money(123456), '₹1,23,456');
    expect(money(25000), '₹25,000');
    expect(money(null), '–');
  });

  test('agreement months follow what the server sends', () {
    setAgreementMonths(['2026-12', '2027-01', '2027-02']);
    expect(agreementMonths(), ['2026-12', '2027-01', '2027-02']);
    expect(defaultMonth(['2020-01', '2020-02']), '2020-02'); // today is after → last month
    setAgreementMonths(const []);
  });

  test('month labels and ordinals', () {
    expect(monthLabel('2026-12'), 'December 2026');
    expect(shortMonth('2027-01'), 'Jan');
    expect([1, 2, 3, 4, 11, 12, 13, 21, 22, 23].map(ordinal).toList(),
        ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '23rd']);
    expect(dueDays.first, '1');
    expect(dueDays.last, '28');
  });
}
