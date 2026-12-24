import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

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

/// Status colours carried over from the sheet.
({Color bg, Color fg}) statusColors(String? status) {
  switch (status) {
    case 'PAID':
    case 'RECEIVED':
      return (bg: const Color(0xFFE2F0D9), fg: const Color(0xFF3B5E2B));
    case 'PARTIALLY PAID':
    case 'ALREADY HAVE':
      return (bg: const Color(0xFFD6E6F5), fg: const Color(0xFF2F5A8A));
    case 'ORDERED':
      return (bg: const Color(0xFFE4DDF4), fg: const Color(0xFF5B3F8C));
    case 'ADDED TO CART':
      return (bg: const Color(0xFFFFF2CC), fg: const Color(0xFF7F6000));
    default:
      return (bg: const Color(0xFFEEEEEE), fg: const Color(0xFF555555));
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String? status;
  @override
  Widget build(BuildContext context) {
    final c = statusColors(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(12)),
      child: Text(status ?? '', style: TextStyle(color: c.fg, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

/// Colour per expense type, used the same way in every chart.
const typeColors = {
  'setup': Color(0xFF257DE0),
  'rental': Color(0xFFF47230),
  'rent': Color(0xFFF47230),
  'bills': Color(0xFF00B894),
  'household': Color(0xFFF2A600),
  'helpers': Color(0xFFEE7FAC),
};

void showError(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
}
