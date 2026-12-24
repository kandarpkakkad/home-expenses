import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'theme.dart';

/// Screens get `context.colour(name)` with the formatting helpers.
export 'theme.dart' show PaletteOf;

final _rupee = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

/// ₹1,23,456 (Indian grouping). Null shows as a dash.
String money(num? v) => v == null ? '–' : _rupee.format(v);

num? asNum(dynamic v) => v is num ? v : (v == null ? null : num.tryParse(v.toString()));

String monthLabel(String? ym) {
  if (ym == null || ym.length < 7) return ym ?? '';
  final d = DateTime(int.parse(ym.substring(0, 4)), int.parse(ym.substring(5, 7)));
  return DateFormat('MMMM yyyy').format(d);
}

String shortMonth(String ym) => DateFormat('MMM').format(DateTime(int.parse(ym.substring(0, 4)), int.parse(ym.substring(5, 7))));

String dateLabel(String? ymd) {
  if (ymd == null || ymd.length < 10) return ymd ?? '';
  return DateFormat('d MMM yyyy').format(DateTime.parse(ymd));
}

String ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String ym(DateTime d) => DateFormat('yyyy-MM').format(d);

/// Months of the rental agreement, loaded from /api/agreement by the app shell.
List<String> _agreementMonths = const [];
void setAgreementMonths(List<String> months) => _agreementMonths = months;

List<String> agreementMonths() => _agreementMonths.isNotEmpty ? _agreementMonths : _monthsBetween('2026-12', '2027-11');

List<String> _monthsBetween(String start, String end) {
  final out = <String>[];
  var d = DateTime(int.parse(start.substring(0, 4)), int.parse(start.substring(5, 7)));
  final last = DateTime(int.parse(end.substring(0, 4)), int.parse(end.substring(5, 7)));
  while (!d.isAfter(last)) {
    out.add(ym(d));
    d = DateTime(d.year, d.month + 1);
  }
  return out;
}

/// The month to open by default: this month if it's inside the agreement, else the nearest end.
String defaultMonth(List<String> months) {
  final now = ym(DateTime.now());
  if (months.isEmpty) return now;
  if (months.contains(now)) return now;
  return now.compareTo(months.first) < 0 ? months.first : months.last;
}

/// Status colours (carried over from the sheet; light and dark values are in assets/theme.txt).
({Color bg, Color fg}) statusColors(BuildContext context, String? status) {
  final k = switch (status) {
    'PAID' || 'RECEIVED' => 'done',
    'PARTIALLY PAID' || 'ALREADY HAVE' => 'partial',
    'ORDERED' => 'ordered',
    'ADDED TO CART' => 'cart',
    _ => 'other',
  };
  return (bg: context.colour('status.$k.bg'), fg: context.colour('status.$k.fg'));
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String? status;
  @override
  Widget build(BuildContext context) {
    final c = statusColors(context, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(12)),
      child: Text(status ?? '', style: TextStyle(color: c.fg, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

/// Colour per expense type, used the same way in every chart (chart.TYPE in assets/theme.txt).
const chartTypes = {'setup', 'rental', 'rent', 'bills', 'household', 'helpers'};
Color typeColour(BuildContext context, String? type) => context.colour(chartTypes.contains(type) ? 'chart.$type' : 'chart.other');

/// Text on a chart colour: the theme's light or dark label colour, whichever reads better on it.
Color chartLabelOn(BuildContext context, Color fill) {
  final light = context.colour('chart.label.on-dark'), dark = context.colour('chart.label.on-light');
  return contrastRatio(light, fill) >= contrastRatio(dark, fill) ? light : dark;
}

void showError(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
}
