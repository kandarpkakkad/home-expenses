import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../edit_sheet.dart' show editRecord, familyList, pctField;
import '../format.dart';
import '../live.dart';
import '../password_field.dart';
import '../push.dart';
import '../rentals.dart';
import '../theme.dart' show ThemeModePicker;
import '../version.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _pushStatus;

  Future<(List<Json>, Json, List<Json>, Json)> _load() async {
    final r = await Future.wait([api.get('/api/family/members'), api.get('/api/me'), api.get('/api/homes'), api.get('/api/family')]);
    return ((r[0] as List).cast<Json>(), r[1] as Json, (r[2] as List).cast<Json>(), r[3] as Json);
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

  Future<void> _invite(Json home) => _run(() async {
        final r = await api.postQuiet('/api/invites', {'homeId': home['id']}) as Json;
        await _showShare(
          title: 'Invite to ${r['homeName']}',
          text: 'Send this link (or the code) to the person you want to add to ${r['homeName']} (${r['familyName']}). '
              'It works for ${r['expiresInDays']} days, for up to ${r['maxUses']} people.',
          link: r['link'] as String, code: r['code'] as String,
        );
      });

  Future<void> _memberAction(Json m, String action) async {
    final name = m['name'] as String;
    switch (action) {
      case 'owner':
        if (await _confirm('Make $name the head of the family?', 'They can add homes, invite, move and remove people, and set the family split. You become a member.', 'Make head')) {
          await _run(() async => api.applySession(await api.put('/api/family/members/${m['userId']}', {'role': 'owner'}) as Json));
        }
      case 'reset':
        await _run(() async {
          final r = await api.post('/api/family/members/${m['userId']}/reset-link', const {}) as Json;
          await _showShare(title: 'Password reset link for $name',
              text: 'Send this to $name. Opening it lets them set a new password. It works once, for 24 hours.', link: r['link'] as String);
        });
      case 'move':
        final homes = (await api.get('/api/homes') as List).cast<Json>().where((h) => h['id'] != m['homeId']).toList();
        if (!mounted) return;
        if (homes.isEmpty) { showError(context, 'Add another home first'); return; }
        final to = await showDialog<int>(context: context, builder: (c) => SimpleDialog(
          title: Text('Move $name to…'),
          children: [for (final h in homes) SimpleDialogOption(onPressed: () => Navigator.pop(c, h['id'] as int), child: Text(h['name'] as String))],
        ));
        if (to != null) {
          await _run(() async => api.applySession(await api.put('/api/family/members/${m['userId']}', {'homeId': to}) as Json),
              "$name moved. Check both homes' splits add up to 100%.");
        }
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

  Future<void> _editShares(Json home, List<Json> people) async {
    final ctls = {for (final p in people) p['name'] as String: TextEditingController(text: '${((asNum(p['share']) ?? 0) * 100).round()}')};
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text('${home['name']} split'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text("This home's expenses are split between its members in this ratio. Must add up to 100%."),
        for (final e in ctls.entries)
          pctField(e.value, e.key),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
      ],
    ));
    if (ok != true) return;
    try {
      await api.put('/api/people?home=${home['id']}', {for (final e in ctls.entries) e.key: (num.tryParse(e.value.text) ?? 0) / 100});
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// How family expenses (functions etc.) are split: between homes (then inside each home by its split) or between people.
  Future<void> _editFamilySplit(String mode, List<Json> homes, List<Json> members) async {
    var m = mode;
    final homeCtl = {for (final h in homes) h['id'] as int: TextEditingController(text: '${((asNum(h['family_share']) ?? 0) * 100).round()}')};
    final memberCtl = {for (final p in members) p['userId'] as int: TextEditingController(text: '${((asNum(p['familyShare']) ?? 0) * 100).round()}')};
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: const Text('Family split'),
      content: SizedBox(width: 380, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('How family expenses (functions and other shared costs) are shared. Must add up to 100%.'),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'homes', label: Text('By home')), ButtonSegment(value: 'members', label: Text('By member'))],
          selected: {m},
          onSelectionChanged: (v) => set(() => m = v.first),
        ),
        const SizedBox(height: 8),
        Text(m == 'homes' ? "Each home's part is then split between its members using that home's own split."
            : 'Each person pays their own % of family expenses, whichever home they live in.', style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        if (m == 'homes')
          for (final h in homes)
            pctField(homeCtl[h['id']]!, h['name'] as String)
        else
          for (final p in members)
            pctField(memberCtl[p['userId']]!, '${p['name']}${homes.length > 1 && p['homeName'] != null ? ' · ${p['homeName']}' : ''}'),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
      ],
    )));
    if (ok != true) return;
    double pct(TextEditingController t) => (num.tryParse(t.text) ?? 0) / 100;
    await _run(() async {
      await api.applySession(await api.put('/api/family', {
        'splitMode': m,
        if (m == 'homes') 'homeShares': {for (final e in homeCtl.entries) '${e.key}': pct(e.value)},
        if (m == 'members') 'memberShares': {for (final e in memberCtl.entries) '${e.key}': pct(e.value)},
      }) as Json);
      if (mounted) setState(() {});
    }, 'Family split saved');
  }

  Future<void> _addHome() async {
    if (await editRecord(context, resource: 'homes', title: 'home', fields: homeFields, initial: const {'ownership': 'rented'})) {
      await _run(api.refreshSession);
      if (mounted) setState(() {});
    }
  }

  Future<void> _deleteHome(Json h) async {
    if (!await _confirm('Delete ${h['name']}?', 'Only an empty home (no members, no expenses) can be deleted.', 'Delete')) return;
    await _run(() async { await api.delete('/api/homes/${h['id']}'); await api.refreshSession(); }, 'Home deleted');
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
      body: Live<(List<Json>, Json, List<Json>, Json)>(load: _load, builder: (context, data) {
        final (members, me, homes, fam) = data;
        final owner = api.isOwner;
        final myId = members.firstWhere((m) => m['username'] == me['username'], orElse: () => const {})['userId'];
        final myHome = api.home?['id'];
        final splitMode = fam['splitMode'] as String? ?? 'homes';
        String pct(Object? v) => '${((asNum(v) ?? 0) * 100).round()}%';
        Widget memberTile(Json m) => ListTile(
              dense: true,
              leading: CircleAvatar(radius: 16, child: Text((m['name'] as String).characters.first.toUpperCase())),
              title: Text('${m['name']}${m['userId'] == myId ? ' (you)' : ''}'),
              subtitle: Text('@${m['username']}${m['role'] == 'owner' ? ' · head of the family' : ''} · ${pct(m['share'])} of this home'),
              trailing: owner && m['userId'] != myId
                  ? PopupMenuButton<String>(
                      onSelected: (a) => _memberAction(m, a),
                      itemBuilder: (_) => [
                        if (homes.length > 1) const PopupMenuItem(value: 'move', child: Text('Move to another home')),
                        const PopupMenuItem(value: 'reset', child: Text('Password reset link')),
                        const PopupMenuItem(value: 'owner', child: Text('Make head of the family')),
                        const PopupMenuItem(value: 'remove', child: Text('Remove from family')),
                      ],
                    )
                  : null,
            );
        return PageBody(maxWidth: 640, children: [
          SectionTitle(api.family?['name'] as String? ?? 'Family',
              trailing: owner ? IconButton(tooltip: 'Rename family', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () async {
                final n = await _ask('Family name', initial: api.family?['name'] as String?, label: 'Family name');
                if (n != null && n.isNotEmpty) await _run(() async => api.applySession(await api.put('/api/family', {'name': n}) as Json));
              }) : null),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Head of the family: ${api.headOfFamily ?? '–'} · ${homes.length} home${homes.length == 1 ? '' : 's'} · ${members.length} people',
                style: Theme.of(context).textTheme.bodySmall),
          ),
          for (final h in homes)
            Builder(builder: (context) {
              final inHome = members.where((m) => m['homeId'] == h['id']).toList();
              final mine = h['id'] == myHome;
              final canChange = owner || mine;
              // one address + map pin per home; a rented home's landlord comes from its rental details
              final rented = h['ownership'] != 'owned';
              final Json place = rented ? ((h['rental'] as Json?) ?? const {}) : const {};
              final address = placeAddress(h);
              final landlord = rented ? [place['landlord_name'], place['landlord_phone']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' · ') : '';
              final mapUrl = h['map_url'] as String?;
              final shareSum = inHome.fold<num>(0, (a, m) => a + (asNum(m['share']) ?? 0));
              return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ListTile(
                  leading: Icon(h['ownership'] == 'owned' ? Icons.house_outlined : Icons.apartment_outlined),
                  title: Text('${h['name']}${mine ? ' (your home)' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text([
                    rented ? 'Rented' : 'Owned',
                    if (address.isNotEmpty) address else 'no address yet',
                    if (rented) landlord.isNotEmpty ? 'Landlord: $landlord' : 'no landlord details yet',
                  ].join(' · ')),
                  trailing: canChange ? PopupMenuButton<String>(
                    onSelected: (a) async {
                      switch (a) {
                        case 'edit':
                          if (await editRecord(context, resource: 'homes', title: 'home', fields: homeFields, record: h)) {
                            await _run(api.refreshSession);
                            if (mounted) setState(() {});
                          }
                        case 'pin': if (context.mounted) await pinMyLocation(context, h, resource: 'homes');
                        case 'view': await api.view('${h['id']}'); if (context.mounted) Navigator.of(context).pop();
                        case 'invite': await _invite(h);
                        case 'delete': await _deleteHome(h);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit home (name, address, map pin)')),
                      const PopupMenuItem(value: 'pin', child: Text('Set map pin to my location')),
                      const PopupMenuItem(value: 'view', child: Text('Open this home')),
                      if (owner) const PopupMenuItem(value: 'invite', child: Text('Invite someone to this home')),
                      if (owner && inHome.isEmpty) const PopupMenuItem(value: 'delete', child: Text('Delete (empty home)')),
                    ],
                  ) : IconButton(tooltip: 'Open this home', icon: const Icon(Icons.open_in_new, size: 20), onPressed: () async {
                    await api.view('${h['id']}');
                    if (context.mounted) Navigator.of(context).pop();
                  }),
                ),
                if (mapUrl != null || (rented && place['landlord_phone'] != null))
                  Padding(
                    padding: const EdgeInsets.only(left: 56),
                    child: Wrap(spacing: 4, children: [
                      if (mapUrl != null)
                        TextButton.icon(onPressed: () => openLink(context, mapUrl), icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Open in Maps')),
                      if (rented && place['landlord_phone'] != null)
                        TextButton.icon(onPressed: () => callNumber(context, place['landlord_phone'] as String), icon: const Icon(Icons.call_outlined, size: 18), label: const Text('Call landlord')),
                    ]),
                  ),
                for (final m in inHome) memberTile(m),
                if (inHome.isEmpty) const ListTile(dense: true, title: Text('No one lives here yet'), leading: Icon(Icons.person_off_outlined)),
                if (inHome.isNotEmpty)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.pie_chart_outline),
                    title: Text('Home split${(shareSum - 1).abs() > 0.001 ? ' ⚠️ adds up to ${pct(shareSum)}' : ''}'),
                    subtitle: Text(inHome.map((m) => '${m['name']} ${pct(m['share'])}').join(' · ')),
                    trailing: canChange ? const Icon(Icons.edit_outlined, size: 18) : null,
                    onTap: canChange ? () => _editShares(h, inHome) : null,
                  ),
                if (owner)
                  ListTile(dense: true, leading: const Icon(Icons.person_add_alt), title: Text('Invite someone to ${h['name']}'), onTap: () => _invite(h)),
              ]));
            }),
          if (owner)
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _addHome, icon: const Icon(Icons.add_home_outlined), label: const Text('Add a home (e.g. parents\' home)'))),
          Card(child: Column(children: [
            ListTile(
              leading: const Icon(Icons.diversity_3_outlined),
              title: Text('Family split – ${splitMode == 'members' ? 'by member' : 'by home'}'),
              subtitle: Text(splitMode == 'members'
                  ? members.map((m) => '${m['name']} ${pct(m['familyShare'])}').join(' · ')
                  : homes.map((h) => '${h['name']} ${pct(h['family_share'])}').join(' · ')),
              trailing: owner ? const Icon(Icons.edit_outlined, size: 18) : null,
              onTap: owner ? () => _editFamilySplit(splitMode, homes, members) : null,
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('Used for family expenses (functions etc.) – open them from the home switcher at the top → "Family expenses".', style: TextStyle(fontSize: 12)),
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
          const SectionTitle('Appearance'),
          const Card(child: Padding(
            padding: EdgeInsets.all(12),
            // light / dark colours are set in assets/theme.txt
            child: Align(alignment: Alignment.centerLeft, child: ThemeModePicker()),
          )),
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
                            color: switch (r['status']) { 'approved' => context.colour('good'), 'rejected' => context.colour('bad'), _ => Theme.of(context).colorScheme.onSurfaceVariant }, size: 20),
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

