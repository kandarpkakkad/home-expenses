import 'package:intl/intl.dart';

import 'format.dart';

/// Summary periods. Quarters / halves / years follow the financial year, which starts in
/// [fyStart] (4 = April, from the server's app config).
enum PeriodKind { month, quarter, half, year, home }

const periodNames = {
  PeriodKind.month: 'Month',
  PeriodKind.quarter: 'Quarter',
  PeriodKind.half: 'Half-year',
  PeriodKind.year: 'Year',
  PeriodKind.home: 'Rental',
};

/// Month the financial year starts in (from the server's app config; April until the summary has loaded).
int appFyStart = 4;

class Period {
  const Period(this.kind, this.start, this.end, this.label, {this.homeId});
  final PeriodKind kind;
  final DateTime start, end; // inclusive
  final String label;
  final int? homeId;
  String get from => ymd(start);
  String get to => ymd(end);
  int get monthCount => (end.year - start.year) * 12 + end.month - start.month + 1;
}

/// "FY 2026-27" for a financial year; just "2026" when years start in January.
String _fy(int startYear, int fyStart) => fyStart == 1 ? '$startYear' : 'FY $startYear-${(startYear + 1).toString().substring(2)}';
final _mon = DateFormat('MMM');
final _monYear = DateFormat('MMM yyyy');

/// The period of [kind] that contains [anchor].
Period periodFor(PeriodKind kind, DateTime anchor, int fyStart) {
  final y = anchor.year, m = anchor.month;
  if (kind == PeriodKind.month) {
    final s = DateTime(y, m), e = DateTime(y, m + 1, 0);
    return Period(kind, s, e, DateFormat('MMMM yyyy').format(s));
  }
  final span = switch (kind) { PeriodKind.quarter => 3, PeriodKind.half => 6, _ => 12 };
  final fyYear = m >= fyStart ? y : y - 1;               // year in which this financial year started
  final offset = (m - fyStart + 12) % 12;                // months since the FY started
  final idx = offset ~/ span;
  final s = DateTime(fyYear, fyStart + idx * span);
  final e = DateTime(s.year, s.month + span, 0);
  final range = '${s.year == e.year ? _mon.format(s) : _monYear.format(s)} – ${_monYear.format(e)}';
  final name = switch (kind) {
    PeriodKind.quarter => 'Q${idx + 1} ${_fy(fyYear, fyStart)}',
    PeriodKind.half => 'H${idx + 1} ${_fy(fyYear, fyStart)}',
    _ => _fy(fyYear, fyStart),
  };
  return Period(kind, s, e, '$name · $range');
}

/// The same kind of period before (-1) or after (+1).
Period shiftPeriod(Period p, int dir, int fyStart) {
  final span = switch (p.kind) { PeriodKind.month => 1, PeriodKind.quarter => 3, PeriodKind.half => 6, _ => 12 };
  return periodFor(p.kind, DateTime(p.start.year, p.start.month + span * dir), fyStart);
}

/// A home's rental cycle as a period (null if it has no rent periods yet).
Period? rentalPeriod(Map<String, dynamic> home) {
  if (home['start'] == null || home['end'] == null) return null;
  final s = DateTime.parse(home['start'] as String), e = DateTime.parse(home['end'] as String);
  return Period(PeriodKind.home, s, e, '${_placeLabel(home)} · ${_monYear.format(s)} – ${_monYear.format(e)}', homeId: home['id'] as int?);
}

String _placeLabel(Map<String, dynamic> r) {
  final a = [r['address_line'], r['area']].where((x) => x != null && '$x'.trim().isNotEmpty).join(', ');
  if (a.isNotEmpty) return a;
  final n = (r['nickname'] as String?) ?? '';
  return n.isEmpty || n == 'Current home' || n == 'Rented place' ? 'Rental' : n;
}
