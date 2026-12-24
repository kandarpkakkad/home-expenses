import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../live.dart';
import '../password_field.dart';
import '../push.dart';
import '../version.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _pushStatus;

  Future<List<Json>> _load() async => (await api.get('/api/people') as List).cast<Json>();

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

  Future<void> _changePassword() async {
    final cur = TextEditingController(), next = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Change password'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        PasswordField(controller: cur, label: 'Current password', textInputAction: TextInputAction.next),
        const SizedBox(height: 12),
        PasswordField(controller: next, label: 'New password (8+ characters)'),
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
      body: Live<List<Json>>(load: _load, builder: (context, people) {
        return PageBody(maxWidth: 640, children: [
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.pie_chart_outline),
              title: const Text('Income shares (fair split)'),
              subtitle: Text(people.map((p) => '${p['name']} ${((asNum(p['share']) ?? 0) * 100).round()}%').join(' · ')),
              onTap: () => _editShares(people),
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
            const ListTile(leading: Icon(Icons.info_outline), title: Text('Version $kAppVersion (build $kAppBuild)')),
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
