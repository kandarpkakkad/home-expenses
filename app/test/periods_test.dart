import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/periods.dart';

void main() {
  const fy = 4; // financial year starts in April

  test('month', () {
    final p = periodFor(PeriodKind.month, DateTime(2026, 12, 24), fy);
    expect([p.from, p.to, p.label], ['2026-12-01', '2026-12-31', 'December 2026']);
  });

  test('financial-year quarters', () {
    expect(periodFor(PeriodKind.quarter, DateTime(2026, 5, 10), fy).from, '2026-04-01'); // Q1 = Apr–Jun
    final q3 = periodFor(PeriodKind.quarter, DateTime(2026, 12, 24), fy);
    expect([q3.from, q3.to], ['2026-10-01', '2026-12-31']);
    expect(q3.label, startsWith('Q3 FY 2026-27'));
    final q4 = periodFor(PeriodKind.quarter, DateTime(2027, 2, 1), fy);                    // Jan–Mar belongs to the FY that began the April before
    expect([q4.from, q4.to, q4.label.split(' · ').first], ['2027-01-01', '2027-03-31', 'Q4 FY 2026-27']);
  });

  test('halves and years', () {
    final h2 = periodFor(PeriodKind.half, DateTime(2027, 1, 15), fy);
    expect([h2.from, h2.to, h2.label.split(' · ').first], ['2026-10-01', '2027-03-31', 'H2 FY 2026-27']);
    final y = periodFor(PeriodKind.year, DateTime(2026, 12, 24), fy);
    expect([y.from, y.to, y.monthCount], ['2026-04-01', '2027-03-31', 12]);
    expect(y.label, 'FY 2026-27 · Apr 2026 – Mar 2027');
  });

  test('moving back and forward', () {
    final q = periodFor(PeriodKind.quarter, DateTime(2027, 2, 1), fy);
    expect(shiftPeriod(q, 1, fy).from, '2027-04-01');   // into the next FY
    expect(shiftPeriod(q, -1, fy).from, '2026-10-01');
    expect(shiftPeriod(periodFor(PeriodKind.year, DateTime(2026, 6, 1), fy), -1, fy).label.split(' · ').first, 'FY 2025-26');
  });

  test('calendar year also works (start month 1)', () {
    final q = periodFor(PeriodKind.quarter, DateTime(2026, 12, 24), 1);
    expect([q.from, q.to, q.label.split(' · ').first], ['2026-10-01', '2026-12-31', 'Q4 2026']);
  });

  test('home cycle', () {
    final p = rentalPeriod({'id': 3, 'nickname': 'Lake View flat', 'start': '2026-12-25', 'end': '2027-11-24'})!;
    expect([p.from, p.to, p.homeId], ['2026-12-25', '2027-11-24', 3]);
    expect(rentalPeriod({'id': 4, 'nickname': 'x', 'start': null, 'end': null}), isNull);
  });
}
