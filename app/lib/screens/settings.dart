import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../live.dart';
import '../push.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _pushStatus;

  Future<(List<Json>, Json)> _load() async {
    final r = await Future.wait([api.get('/api/people'), api.get('/api/settings')]);
    return ((r[0] as List).cast<Json>(), r[1] as Json);
  }

  Future<void> _editShares(List<Json> people) async {
    final ctls = {for (final p in people) p['name'] as String: TextEditingController(text: '${((asNum(p['share']) ?? 0) * 100).round()}')};
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Income shares'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Expenses are split in this ratio. Must add up to 100%.'),
        for (final e in ctls.entries)
          TextField(controller: e.value, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: e.key, suffixText: '%')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
      ],
    ));
    if (ok != true) return;
    try {
      await api.put('/api/people', {for (final e in ctls.entries) e.key: (num.tryParse(e.value.text) ?? 0) / 100});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _editRent(Json settings) async {
    final ctl = TextEditingController(text: settings['monthly_rent'] as String? ?? '');
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Monthly rent'),
      content: TextField(controller: ctl, keyboardType: TextInputType.number, decoration: const InputDecoration(prefixText: '₹ ')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
      ],
    ));
    if (ok == true) {
      try {
        await api.put('/api/settings', {'monthly_rent': ctl.text.trim()});
      } catch (e) {
        if (mounted) showError(context, e);
      }
    }
  }

  Future<void> _changePassword() async {
    final cur = TextEditingController(), next = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Change password'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: cur, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
        TextField(controller: next, obscureText: true, decoration: const InputDecoration(labelText: 'New password (8+ characters)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Change')),
      ],
    ));
    if (ok != true) return;
    try {
      await api.postQuiet('/api/me/password', {'current': cur.text, 'new': next.text});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password changed')));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Live<(List<Json>, Json)>(load: _load, builder: (context, data) {
        final (people, settings) = data;
        return PageBody(maxWidth: 640, children: [
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.pie_chart_outline),
              title: const Text('Income shares (fair split)'),
              subtitle: Text(people.map((p) => '${p['name']} ${((asNum(p['share']) ?? 0) * 100).round()}%').join(' · ')),
              onTap: () => _editShares(people),
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('Monthly rent'),
              subtitle: Text(money(asNum(settings['monthly_rent']))),
              onTap: () => _editRent(settings),
            ),
          ])),
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Turn on notifications'),
              subtitle: Text(_pushStatus ?? (pushConfigured ? "Get told when the other person adds or changes something" : 'Not set up in this build yet')),
              onTap: pushConfigured
                  ? () async {
                      final s = await startPush();
                      if (mounted) setState(() => _pushStatus = s);
                    }
                  : null,
            ),
          ])),
          Card(child: Column(children: [
            ListTile(leading: const Icon(Icons.person_outline), title: Text('Signed in as ${api.userName ?? ''}')),
            ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Change password'), onTap: _changePassword),
            ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), onTap: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              api.logout();
            }),
          ])),
        ]);
      }),
    );
  }
}
