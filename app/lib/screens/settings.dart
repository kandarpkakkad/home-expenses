import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../edit_sheet.dart' show familyList;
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

  Future<(List<Json>, Json)> _load() async {
    final r = await Future.wait([api.get('/api/family/members'), api.get('/api/me')]);
    return ((r[0] as List).cast<Json>(), r[1] as Json);
  }

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    try {
      await f();
      if (done != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<String?> _ask(String title, {String? initial, String? label, TextInputType? type}) {
    final ctl = TextEditingController(text: initial ?? '');
    return showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, autofocus: true, keyboardType: type, decoration: InputDecoration(labelText: label)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Save')),
      ],
    ));
  }

  Future<bool> _confirm(String title, String text, String action) async => await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: Text(title), content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      )) == true;

  /// A link + code someone can copy and send on WhatsApp etc.
  Future<void> _showShare({required String title, required String text, required String link, String? code}) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text),
            if (code != null) ...[
              const SizedBox(height: 16),
              Center(child: SelectableText(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 4))),
            ],
            const SizedBox(height: 12),
            SelectableText(link, style: const TextStyle(fontSize: 12)),
          ]),
          actions: [
            if (code != null) TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: code)), child: const Text('Copy code')),
            FilledButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link));
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied – paste it in WhatsApp or a message')));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy link'),
            ),
          ],
        ),
      );

  Future<void> _invite() => _run(() async {
        final r = await api.post('/api/invites', const {}) as Json;
        await _showShare(
          title: 'Invite to ${r['familyName']}',
          text: 'Send this link (or the code) to the person you want to add. It works for 7 days, for up to 5 people.',
          link: r['link'] as String, code: r['code'] as String,
        );
      });

  Future<void> _memberAction(Json m, String action) async {
    final name = m['name'] as String;
    switch (action) {
      case 'owner':
        if (await _confirm('Make $name the owner?', 'They can invite and remove people. You become a member.', 'Make owner')) {
          await _run(() async => api.applySession(await api.put('/api/family/members/${m['userId']}', {'role': 'owner'}) as Json));
        }
      case 'reset':
        await _run(() async {
          final r = await api.post('/api/family/members/${m['userId']}/reset-link', const {}) as Json;
          await _showShare(title: 'Password reset link for $name',
              text: 'Send this to $name. Opening it lets them set a new password. It works once, for 24 hours.', link: r['link'] as String);
        });
      case 'remove':
        if (await _confirm('Remove $name?', "They'll lose access to this family. Their past entries stay.", 'Remove')) {
          await _run(() async => api.delete('/api/family/members/${m['userId']}'), '$name removed');
        }
    }
  }

  static const _listNames = {
    'setup_categories': 'Setup categories',
    'household_categories': 'Household categories',
    'bill_kinds': 'Bill types',
    'setup_sources': 'Other "Bought by" choices',
  };

  Future<void> _requestChoice() async {
    String list = 'household_categories';
    final name = TextEditingController(), note = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: const Text('Ask for a new choice'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(
          initialValue: list,
          decoration: const InputDecoration(labelText: 'For'),
          items: [for (final e in _listNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => set(() => list = v!),
        ),
        const SizedBox(height: 12),
        TextField(controller: name, autofocus: true, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Name')),
        const SizedBox(height: 12),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'Why (optional)')),
        const SizedBox(height: 8),
        const Text('The admin approves it for your family or for everyone. You\'ll be notified.', style: TextStyle(fontSize: 12)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Send request')),
      ],
    )));
    if (ok != true) return;
    await _run(() async => api.postQuiet('/api/category-requests', {'list': list, 'name': name.text, 'note': note.text}), 'Request sent to the admin');
    setState(() {});
  }

  Future<void> _leave() async {
    final fam = api.family?['name'];
    if (!await _confirm('Leave $fam?', "You'll lose access to this family's expenses. Your past entries stay.", 'Leave')) return;
    await _run(() async {
      await api.applySession(await api.delete('/api/family/members/me') as Json);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    });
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
      body: Live<(List<Json>, Json)>(load: _load, builder: (context, data) {
        final (members, me) = data;
        final owner = api.isOwner;
        final myId = members.firstWhere((m) => m['username'] == me['username'], orElse: () => const {})['userId'];
        return PageBody(maxWidth: 640, children: [
          SectionTitle(api.family?['name'] as String? ?? 'Family',
              trailing: owner ? IconButton(tooltip: 'Rename family', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () async {
                final n = await _ask('Family name', initial: api.family?['name'] as String?, label: 'Family name');
                if (n != null && n.isNotEmpty) await _run(() async => api.applySession(await api.put('/api/family', {'name': n}) as Json));
              }) : null),
          Card(child: Column(children: [
            for (final m in members)
              ListTile(
                leading: CircleAvatar(child: Text((m['name'] as String).characters.first.toUpperCase())),
                title: Text('${m['name']}${m['userId'] == myId ? ' (you)' : ''}'),
                subtitle: Text('@${m['username']} · ${m['role']} · ${((asNum(m['share']) ?? 0) * 100).round()}% share'),
                trailing: owner && m['userId'] != myId
                    ? PopupMenuButton<String>(
                        onSelected: (a) => _memberAction(m, a),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'reset', child: Text('Password reset link')),
                          PopupMenuItem(value: 'owner', child: Text('Make owner')),
                          PopupMenuItem(value: 'remove', child: Text('Remove from family')),
                        ],
                      )
                    : null,
              ),
            if (owner) ListTile(leading: const Icon(Icons.person_add_alt), title: const Text('Invite someone'), onTap: _invite),
            ListTile(
              leading: const Icon(Icons.pie_chart_outline),
              title: const Text('Income shares (fair split)'),
              subtitle: Text(members.map((p) => '${p['name']} ${((asNum(p['share']) ?? 0) * 100).round()}%').join(' · ')),
              onTap: () => _editShares(members),
            ),
            ListTile(leading: const Icon(Icons.logout), title: const Text('Leave this family'), onTap: _leave),
          ])),
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Turn on notifications'),
              subtitle: Text(_pushStatus ?? (pushConfigured ? "Get told when someone in your family adds or changes something" : 'Not set up in this build yet')),
              onTap: pushConfigured
                  ? () async {
                      final s = await startPush();
                      if (mounted) setState(() => _pushStatus = s);
                    }
                  : null,
            ),
          ])),
          SectionTitle('Lists', trailing: TextButton.icon(onPressed: _requestChoice, icon: const Icon(Icons.add, size: 18), label: const Text('Ask for a new one'))),
          Card(child: Column(children: [
            for (final e in _listNames.entries)
              ListTile(
                leading: const Icon(Icons.list_alt_outlined),
                title: Text(e.value),
                subtitle: Text(familyList(e.key).join(' · '), maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            FutureBuilder<dynamic>(
              future: api.get('/api/category-requests'),
              builder: (context, snap) {
                final reqs = ((snap.data as List?) ?? const []).cast<Json>();
                if (reqs.isEmpty) return const SizedBox.shrink();
                return ExpansionTile(
                  leading: const Icon(Icons.outbox_outlined),
                  title: Text('Your requests (${reqs.where((r) => r['status'] == 'pending').length} waiting)'),
                  children: [
                    for (final r in reqs)
                      ListTile(
                        dense: true,
                        title: Text('${r['name']} – ${_listNames[r['list']] ?? r['list']}'),
                        subtitle: Text([
                          switch (r['status']) { 'approved' => r['scope'] == 'global' ? 'Approved for everyone' : 'Approved for your family', 'rejected' => 'Not approved', _ => 'Waiting for the admin' },
                          if (r['adminNote'] != null) '“${r['adminNote']}”',
                        ].join(' · ')),
                        trailing: Icon(switch (r['status']) { 'approved' => Icons.check_circle, 'rejected' => Icons.cancel, _ => Icons.hourglass_empty },
                            color: switch (r['status']) { 'approved' => Colors.green, 'rejected' => Colors.redAccent, _ => Colors.grey }, size: 20),
                      ),
                  ],
                );
              },
            ),
          ])),
          const SectionTitle('Your account'),
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(me['name'] as String? ?? ''),
              subtitle: Text('@${me['username']} · tap to change your name'),
              onTap: () async {
                final n = await _ask('Your name', initial: me['name'] as String?, label: 'Shown to your family');
                if (n != null && n.isNotEmpty) await _run(() async => api.applySession(await api.put('/api/me', {'displayName': n}) as Json), 'Name updated');
              },
            ),
            ListTile(
              leading: const Icon(Icons.alternate_email),
              title: Text(me['email'] as String? ?? 'Add your email'),
              subtitle: const Text('Used only to reset your password'),
              onTap: () async {
                final e = await _ask('Email', initial: me['email'] as String?, label: 'Email', type: TextInputType.emailAddress);
                if (e != null && e.isNotEmpty) await _run(() async => api.applySession(await api.put('/api/me', {'email': e}) as Json), 'Email updated');
              },
            ),
            ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Change password'), onTap: _changePassword),
            const ListTile(leading: Icon(Icons.info_outline), title: Text('Version $kAppVersion (build $kAppBuild)')),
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
