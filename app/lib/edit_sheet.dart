import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';

enum FieldType { text, money, date, month, choice, bool }

class Field {
  const Field(this.name, this.label, this.type, {this.options = const [], this.required = false, this.multiline = false, this.help});
  final String name;
  final String label;
  /// Longer explanation shown under the field (keep [label] short so it fits on a phone).
  final String? help;
  final FieldType type;
  final List<String> options;
  final bool required;
  final bool multiline;
}

/// Names for "Paid by" / "Bought by": the current family's members (loaded by the app shell).
List<String> _people = const [];
List<String> get people => _people;
void setFamilyMembers(List<String> names) => _people = List.unmodifiable(names);

/// The family's own lists from the database (setup_categories, household_categories, bill_kinds,
/// setup_sources) – loaded by the app shell, edited in Settings → Lists.
Map<String, List<String>> _lists = const {};
List<String> familyList(String key) => _lists[key] ?? const [];
void setFamilyLists(Map<String, List<String>> lists) => _lists = Map.unmodifiable(lists);

/// Opens an add/edit form for one record. Returns true if something was saved or deleted.
Future<bool> editRecord(BuildContext context, {
  required String resource,
  required String title,
  required List<Field> fields,
  Json? record,
  Json initial = const {},
}) async {
  if (!api.canEdit && resource != 'homes') { // homes are managed in Settings (the server checks who may)
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Only the members of ${api.viewedHome?['name'] ?? 'this home'} can change this")));
    return false;
  }
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _EditSheet(resource: resource, title: title, fields: fields, record: record, initial: initial),
  );
  return saved ?? false;
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.resource, required this.title, required this.fields, this.record, required this.initial});
  final String resource;
  final String title;
  final List<Field> fields;
  final Json? record;
  final Json initial;
  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  final _form = GlobalKey<FormState>();
  late final Json _values = {...widget.initial, ...?widget.record};
  final _controllers = <String, TextEditingController>{};
  bool _busy = false;

  TextEditingController _ctl(Field f) => _controllers.putIfAbsent(f.name, () {
        final v = _values[f.name];
        return TextEditingController(text: v == null ? '' : (f.type == FieldType.money ? '${asNum(v)?.round() ?? ''}' : '$v'));
      });

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final missing = widget.fields.where((f) => f.type == FieldType.date && f.required && _values[f.name] == null).map((f) => f.label);
    if (missing.isNotEmpty) {
      showError(context, 'Please pick: ${missing.join(', ')}');
      return;
    }
    final body = <String, dynamic>{};
    for (final f in widget.fields) {
      if (f.type == FieldType.text || f.type == FieldType.money) {
        final t = _ctl(f).text.trim();
        body[f.name] = t.isEmpty ? null : (f.type == FieldType.money ? num.tryParse(t.replaceAll(',', '')) : t);
      } else {
        body[f.name] = _values[f.name];
      }
    }
    setState(() => _busy = true);
    try {
      if (widget.record == null) {
        await api.post('/api/${widget.resource}', body);
      } else {
        await api.put('/api/${widget.resource}/${widget.record!['id']}', body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
      setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this?'),
        content: const Text("This can't be undone."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await api.delete('/api/${widget.resource}/${widget.record!['id']}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
      setState(() => _busy = false);
    }
  }

  Future<void> _pickDate(Field f) async {
    final cur = DateTime.tryParse('${_values[f.name] ?? ''}') ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2025), lastDate: DateTime(2030));
    if (d != null) setState(() => _values[f.name] = ymd(d));
  }

  Widget _field(Field f) {
    final label = f.required ? '${f.label} *' : f.label;
    final help = f.help;
    switch (f.type) {
      case FieldType.text:
      case FieldType.money:
        return TextFormField(
          controller: _ctl(f),
          decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 3, prefixText: f.type == FieldType.money ? '₹ ' : null),
          keyboardType: f.type == FieldType.money ? TextInputType.number : (f.multiline ? TextInputType.multiline : TextInputType.text),
          maxLines: f.multiline ? 3 : 1,
          validator: (v) {
            if (f.required && (v == null || v.trim().isEmpty)) return 'Required';
            if (f.type == FieldType.money && v != null && v.trim().isNotEmpty && num.tryParse(v.replaceAll(',', '')) == null) return 'Enter a number';
            return null;
          },
        );
      case FieldType.choice:
      case FieldType.month:
        final opts = f.type == FieldType.month ? agreementMonths() : f.options;
        final cur = _values[f.name]?.toString();
        final items = [...opts, if (cur != null && !opts.contains(cur)) cur];
        return DropdownButtonFormField<String>(
          initialValue: cur,
          isExpanded: true,
          decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 3),
          items: [
            if (!f.required) const DropdownMenuItem<String>(value: null, child: Text('—')),
            for (final o in items) DropdownMenuItem(value: o, child: Text(f.type == FieldType.month ? monthLabel(o) : o, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _values[f.name] = v),
          validator: (v) => f.required && v == null ? 'Required' : null,
        );
      case FieldType.date:
        final v = _values[f.name] as String?;
        return InkWell(
          onTap: () => _pickDate(f),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              helperMaxLines: 3,
              suffixIcon: v == null
                  ? const Icon(Icons.calendar_today, size: 18)
                  : IconButton(icon: const Icon(Icons.clear, size: 18), onPressed: () => setState(() => _values[f.name] = null)),
            ),
            child: Text(v == null ? '' : dateLabel(v)),
          ),
        );
      case FieldType.bool:
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(f.label),
          subtitle: help == null ? null : Text(help),
          value: _values[f.name] == 1 || _values[f.name] == true,
          onChanged: (v) => setState(() => _values[f.name] = v ? 1 : 0),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, bottom: MediaQuery.of(context).viewInsets.bottom + 20),
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.record == null ? 'Add ${widget.title}' : 'Edit ${widget.title}', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final f in widget.fields) Padding(padding: const EdgeInsets.only(bottom: 12), child: _field(f)),
              const SizedBox(height: 4),
              Row(children: [
                if (widget.record != null)
                  TextButton.icon(onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_outline), label: const Text('Delete')),
                const Spacer(),
                TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton(onPressed: _busy ? null : _save, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Days 1–28 for "pay by" dropdowns (28 so it exists in every month).
final dueDays = [for (var d = 1; d <= 28; d++) '$d'];
String ordinal(int d) => '$d${(d % 100 >= 11 && d % 100 <= 13) ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[d % 10] ?? 'th'}';

/// A % box in a list of shares (home split, family split). Each one gets space above it, so its
/// floating label never runs into the box before it.
Widget pctField(TextEditingController ctl, String label) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: TextField(
        controller: ctl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, suffixText: '%', isDense: true),
      ),
    );
