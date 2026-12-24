// Admin website (served at /admin): category requests, the catalog of choices, families, people,
// app-wide settings, and "open this family" master access. Built from the same codebase:
//   flutter build web -t lib/admin_main.dart --base-href /admin/ -o <app>/build/web/admin
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import 'api.dart';
import 'format.dart';
import 'live.dart';
import 'page_memory.dart';
import 'password_field.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await api.restore();
  await AppTheme.load();
  runApp(const AdminApp());
}

final _messenger = GlobalKey<ScaffoldMessengerState>();
void _toast(String text) => _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));

const listNames = {
  'setup_categories': 'Setup categories',
  'household_categories': 'Household categories',
  'bill_kinds': 'Bill types',
  'setup_sources': '"Bought by" extras',
};

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(valueListenable: AppTheme.mode, builder: (context, mode, _) => MaterialApp(
      title: 'Home expenses – Admin',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      // colours: assets/theme.txt
      theme: AppTheme.build(Brightness.light, seed: 'admin.seed'),
      darkTheme: AppTheme.build(Brightness.dark, seed: 'admin.seed'),
      themeMode: mode,
      onGenerateInitialRoutes: (_) => singleRootRoute(const _AdminRoot()),
      onGenerateRoute: (settings) => MaterialPageRoute(builder: (_) => const _AdminRoot(), settings: settings),
    ));
  }
}

class _AdminRoot extends StatelessWidget {
  const _AdminRoot();
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: api.signedIn,
        builder: (context, signedIn, _) => signedIn ? const _AdminGate() : const _AdminLogin(),
      );
}

final _adminPages = PageMemory('admin.tab', const ['overview', 'requests', 'catalog', 'families', 'people', 'settings']);

class _AdminLogin extends StatefulWidget {
  const _AdminLogin();
  @override
  State<_AdminLogin> createState() => _AdminLoginState();
}

class _AdminLoginState extends State<_AdminLogin> {
  final _user = TextEditingController(), _pass = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _login() async {
    setState(() { _busy = true; _error = null; });
    try {
      await api.login(_user.text, _pass.text);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: Padding(
          padding: const EdgeInsets.all(24),
          child: AutofillGroup(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.admin_panel_settings_outlined, size: 52, color: context.colour('admin.logo')),
            const SizedBox(height: 8),
            Text('Home expenses admin', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 24),
            TextField(controller: _user, decoration: const InputDecoration(labelText: 'Username or email'), autofillHints: const [AutofillHints.username]),
            const SizedBox(height: 12),
            PasswordField(controller: _pass, label: 'Password', autofillHints: const [AutofillHints.password], onSubmitted: (_) => _login()),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 16),
            FilledButton(onPressed: _busy ? null : _login, child: const Padding(padding: EdgeInsets.all(12), child: Text('Sign in'))),
          ])),
        ))),
      );
}

/// Signed in: admins get the console, everyone else is told politely.
/// A page load keeps only the sign-in, so who you are (admin or not) is loaded fresh first.
class _AdminGate extends StatefulWidget {
  const _AdminGate();
  @override
  State<_AdminGate> createState() => _AdminGateState();
}

class _AdminGateState extends State<_AdminGate> {
  bool _loaded = false;
  @override
  void initState() {
    super.initState();
    () async {
      try { await api.refreshSession(); } catch (_) {}
      if (mounted) setState(() => _loaded = true);
    }();
  }

  @override
  Widget build(BuildContext context) {
    if (api.isAdmin) return const _Console();
    if (!_loaded) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text("This account isn't an admin."),
      const SizedBox(height: 12),
      FilledButton(onPressed: api.logout, child: const Text('Sign out')),
    ])));
  }
}

class _Console extends StatefulWidget {
  const _Console();
  @override
  State<_Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<_Console> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _adminPages.initial().then((i) { if (mounted) setState(() => _tab = i); });
  }

  void _go(int i) {
    setState(() => _tab = i);
    _adminPages.remember(i);
  }
  static const _tabs = [
    (Icons.dashboard_outlined, 'Overview'),
    (Icons.inbox_outlined, 'Requests'),
    (Icons.category_outlined, 'Catalog'),
    (Icons.family_restroom, 'Families'),
    (Icons.people_outline, 'People'),
    (Icons.tune, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = [
      _Overview(onGo: _go),
      const _Requests(),
      const _Catalog(),
      const _Families(),
      const _People(),
      const _Config(),
    ];
    final wide = MediaQuery.of(context).size.width >= 840;
    return Scaffold(
      appBar: AppBar(
        title: Text(wide ? 'Admin · ${_tabs[_tab].$2}' : _tabs[_tab].$2),
        actions: [
          // Refresh: keep only the sign-in, reload layout + data fresh
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () async {
            await api.clearCacheKeepAuth();
            web.window.location.reload();
          }),
          const ThemeModeButton(),
          ...wide
            ? [
                TextButton.icon(onPressed: () => web.window.location.assign('/'), icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Open app')),
                TextButton(onPressed: api.logout, child: Text('Sign out (${api.userName ?? ''})')),
              ]
            : [
                IconButton(tooltip: 'Open app', onPressed: () => web.window.location.assign('/'), icon: const Icon(Icons.open_in_new)),
                IconButton(tooltip: 'Sign out (${api.userName ?? ''})', onPressed: api.logout, icon: const Icon(Icons.logout)),
              ],
        ],
      ),
      body: wide
          ? Row(children: [
              NavigationRail(selectedIndex: _tab, labelType: NavigationRailLabelType.all, onDestinationSelected: _go,
                  destinations: [for (final t in _tabs) NavigationRailDestination(icon: Icon(t.$1), label: Text(t.$2))]),
              const VerticalDivider(width: 1),
              Expanded(child: pages[_tab]),
            ])
          : pages[_tab],
      bottomNavigationBar: wide ? null : NavigationBar(selectedIndex: _tab, onDestinationSelected: _go,
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          destinations: [for (final t in _tabs) NavigationDestination(icon: Icon(t.$1), label: t.$2)]),
    );
  }
}

// ---------- shared bits ----------
Future<void> _run(Future<void> Function() f, [String? done]) async {
  try {
    await f();
    if (done != null) _toast(done);
  } catch (e) {
    _toast('$e');
  }
}

Future<String?> _ask(BuildContext context, String title, {String? initial, String? label, String action = 'Save', int lines = 1}) {
  final ctl = TextEditingController(text: initial ?? '');
  return showDialog<String>(context: context, builder: (c) => AlertDialog(
    title: Text(title),
    content: SizedBox(width: 380, child: TextField(controller: ctl, autofocus: true, maxLines: lines, decoration: InputDecoration(labelText: label))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(action)),
    ],
  ));
}

Future<bool> _confirm(BuildContext context, String title, String text, String action) async => await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(title), content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(action)),
      ],
    )) == true;

Future<void> _shareLink(BuildContext context, String title, String link) => showDialog<void>(context: context, builder: (c) => AlertDialog(
      title: Text(title),
      content: SelectableText(link),
      actions: [FilledButton.icon(onPressed: () { Clipboard.setData(ClipboardData(text: link)); Navigator.pop(c); _toast('Link copied'); },
          icon: const Icon(Icons.copy, size: 18), label: const Text('Copy link'))],
    ));

// ---------- Overview ----------
class _Overview extends StatelessWidget {
  const _Overview({required this.onGo});
  final ValueChanged<int> onGo;
  @override
  Widget build(BuildContext context) => Live<Json>(
        load: () async => await api.get('/api/admin/overview') as Json,
        builder: (context, o) {
          Widget tile(String label, Object? value, IconData icon, int tab, {bool alert = false}) => SizedBox(width: 220, child: Card(
                color: alert ? context.colour('admin.alert') : null,
                child: InkWell(onTap: () => onGo(tab), child: Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(icon), const SizedBox(height: 8),
                  Text('$value', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                  Text(label),
                ]))),
              ));
          return PageBody(maxWidth: 1000, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              tile('Requests waiting', o['pendingRequests'], Icons.inbox_outlined, 1, alert: (o['pendingRequests'] as int? ?? 0) > 0),
              tile('Families', o['families'], Icons.family_restroom, 3),
              tile('People', o['users'], Icons.people_outline, 4),
              tile('New people this week', o['newUsersThisWeek'], Icons.person_add_alt, 4),
            ]),
          ]);
        },
      );
}

// ---------- Requests ----------
class _Requests extends StatefulWidget {
  const _Requests();
  @override
  State<_Requests> createState() => _RequestsState();
}

class _RequestsState extends State<_Requests> {
  String _status = 'pending';

  Future<void> _approve(Json r, String scope) async {
    final name = await _ask(context, scope == 'global' ? 'Approve for everyone' : 'Approve for ${r['familyName']}',
        initial: r['name'] as String, label: 'Name (tidy the wording if needed)', action: 'Approve');
    if (name == null || name.isEmpty || !mounted) return;
    final note = await _ask(context, 'Note to the family (optional)', label: 'Note', action: 'Send');
    await _run(() async => api.post('/api/admin/requests/${r['id']}/approve', {'scope': scope, 'name': name, 'adminNote': note}), 'Approved');
  }

  Future<void> _reject(Json r) async {
    final note = await _ask(context, 'Reject "${r['name']}"?', label: 'Reason, shown to the family (optional)', action: 'Reject');
    if (note == null) return;
    await _run(() async => api.post('/api/admin/requests/${r['id']}/reject', {'adminNote': note}), 'Rejected');
  }

  @override
  Widget build(BuildContext context) => Live<List<Json>>(
        key: ValueKey(_status),
        load: () async => (await api.get('/api/admin/requests?status=$_status') as List).cast<Json>(),
        builder: (context, reqs) => PageBody(maxWidth: 1000, children: [
          Wrap(spacing: 8, children: [
            for (final s in ['pending', 'approved', 'rejected', 'all'])
              ChoiceChip(label: Text(s[0].toUpperCase() + s.substring(1)), selected: _status == s, onSelected: (_) => setState(() => _status = s)),
          ]),
          const SizedBox(height: 12),
          if (reqs.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Nothing here')))),
          for (final r in reqs)
            Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${r['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                Chip(label: Text(listNames[r['list']] ?? '${r['list']}'), visualDensity: VisualDensity.compact),
              ]),
              Text('${r['familyName']} · asked by ${r['requestedBy']} · ${dateLabel((r['createdAt'] as String).substring(0, 10))}'),
              if (r['note'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('“${r['note']}”', style: const TextStyle(fontStyle: FontStyle.italic))),
              if (r['status'] != 'pending')
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    '${r['status'] == 'approved' ? 'Approved ${r['scope'] == 'global' ? 'for everyone' : 'for this family'}' : 'Rejected'}'
                    '${r['adminNote'] != null ? ' – ${r['adminNote']}' : ''}',
                    style: TextStyle(color: context.colour(r['status'] == 'approved' ? 'good' : 'bad')))),
              if (r['status'] == 'pending') ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: () => _approve(r, 'global'), icon: const Icon(Icons.public, size: 18), label: const Text('Approve for everyone')),
                  OutlinedButton.icon(onPressed: () => _approve(r, 'family'), icon: const Icon(Icons.home_outlined, size: 18), label: const Text('Only this family')),
                  TextButton.icon(onPressed: () => _reject(r), icon: const Icon(Icons.close, size: 18), label: const Text('Reject')),
                ]),
              ],
            ]))),
        ]),
      );
}

// ---------- Catalog ----------
class _Catalog extends StatefulWidget {
  const _Catalog();
  @override
  State<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<_Catalog> {
  String _list = 'setup_categories';

  Future<void> _add() async {
    final name = await _ask(context, 'Add to ${listNames[_list]}', label: 'Name (offered to every family)', action: 'Add');
    if (name == null || name.isEmpty) return;
    await _run(() async => api.post('/api/admin/catalog', {'list': _list, 'name': name}), 'Added');
  }

  Future<void> _rename(Json c) async {
    final name = await _ask(context, 'Rename "${c['name']}"', initial: c['name'] as String, label: 'New name');
    if (name == null || name.isEmpty || name == c['name'] || !mounted) return;
    final used = (c['used'] as int? ?? 0) > 0;
    final also = used && await _confirm(context, 'Rename existing entries too?',
        '${c['used']} entries use "${c['name']}". Change them to "$name" as well?', 'Yes, rename them');
    await _run(() async => api.put('/api/admin/catalog/${c['id']}', {'name': name, 'renameExisting': also}), 'Renamed');
  }

  @override
  Widget build(BuildContext context) => Live<List<Json>>(
        key: ValueKey(_list),
        load: () async => (await api.get('/api/admin/catalog?list=$_list') as List).cast<Json>(),
        builder: (context, items) => PageBody(maxWidth: 1000, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in listNames.entries)
              ChoiceChip(label: Text(e.value), selected: _list == e.key, onSelected: (_) => setState(() => _list = e.key)),
          ]),
          SectionTitle('${listNames[_list]} (${items.length})',
              trailing: FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add, size: 18), label: const Text('Add'))),
          Card(child: Column(children: [
            for (final c in items)
              ListTile(
                title: Text('${c['name']}', style: TextStyle(decoration: c['active'] == 1 ? null : TextDecoration.lineThrough)),
                subtitle: Text('${c['familyId'] == null ? 'Everyone' : 'Only ${c['familyName']}'} · used ${c['used']}×'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Switch(value: c['active'] == 1, onChanged: (v) => _run(() async => api.put('/api/admin/catalog/${c['id']}', {'active': v}))),
                  IconButton(tooltip: 'Rename', icon: const Icon(Icons.edit_outlined), onPressed: () => _rename(c)),
                  IconButton(
                    tooltip: (c['used'] as int? ?? 0) > 0 ? 'In use – hide it instead' : 'Delete',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: (c['used'] as int? ?? 0) > 0 ? null : () async {
                      if (await _confirm(context, 'Delete "${c['name']}"?', 'Nobody has used it yet.', 'Delete')) {
                        await _run(() async => api.delete('/api/admin/catalog/${c['id']}'), 'Deleted');
                      }
                    },
                  ),
                ]),
              ),
          ])),
          const Padding(padding: EdgeInsets.all(8), child: Text('Switch off to hide a choice from families without touching past entries.', style: TextStyle(fontSize: 12))),
        ]),
      );
}

// ---------- Families ----------
class _Families extends StatefulWidget {
  const _Families();
  @override
  State<_Families> createState() => _FamiliesState();
}

class _FamiliesState extends State<_Families> {
  String _q = '';

  @override
  Widget build(BuildContext context) => Live<List<Json>>(
        key: ValueKey(_q),
        load: () async => (await api.get('/api/admin/families?q=${Uri.encodeQueryComponent(_q)}') as List).cast<Json>(),
        builder: (context, fams) => PageBody(maxWidth: 1000, children: [
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search families', isDense: true),
              onSubmitted: (v) => setState(() => _q = v.trim())),
          const SizedBox(height: 12),
          Card(child: Column(children: [
            for (final f in fams)
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: Text('${f['name']}'),
                subtitle: Text('${f['members']} ${f['members'] == 1 ? 'member' : 'members'} · ${f['homes'] ?? 1} ${f['homes'] == 1 || f['homes'] == null ? 'home' : 'homes'} · head ${f['owner'] ?? '–'} · '
                    'last activity ${f['lastActivity'] == null ? 'never' : dateLabel((f['lastActivity'] as String).substring(0, 10))}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _FamilyDetail(id: f['id'] as int))),
              ),
          ])),
        ]),
      );
}

class _FamilyDetail extends StatelessWidget {
  const _FamilyDetail({required this.id});
  final int id;

  Future<void> _open() => _run(() async {
        // master access: a session inside this family, then the normal app (same site, same storage)
        await api.applySession(await api.post('/api/admin/families/$id/open', const {}) as Json);
        web.window.location.assign('/');
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Family')),
        body: Live<Json>(
          load: () async => await api.get('/api/admin/families/$id') as Json,
          builder: (context, f) {
            final members = (f['members'] as List).cast<Json>();
            final counts = f['counts'] as Json;
            return PageBody(maxWidth: 900, children: [
              SectionTitle('${f['name']}', trailing: Wrap(spacing: 8, children: [
                OutlinedButton.icon(icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Rename'), onPressed: () async {
                  final n = await _ask(context, 'Rename family', initial: f['name'] as String, label: 'Family name');
                  if (n != null && n.isNotEmpty) await _run(() async => api.put('/api/admin/families/$id', {'name': n}), 'Renamed');
                }),
                FilledButton.icon(icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Open in the app'), onPressed: _open),
              ])),
              Text('Created ${dateLabel((f['createdAt'] as String).substring(0, 10))} · ${counts['setup']} setup items · ${counts['rental']} rent rows · '
                  '${counts['bills']} bills · ${counts['household']} household entries · ${counts['helpers']} helper payments'),
              const SectionTitle('Members'),
              Card(child: Column(children: [
                for (final m in members)
                  ListTile(
                    title: Text('${m['name']}${m['disabled'] == 1 ? ' (disabled)' : ''}'),
                    subtitle: Text('@${m['username']} · ${m['email'] ?? 'no email'} · ${m['role'] == 'owner' ? 'head of the family' : 'member'}'
                        '${m['home'] != null ? ' · ${m['home']}' : ''} · ${((asNum(m['share']) ?? 0) * 100).round()}% of their home'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (a) async {
                        switch (a) {
                          case 'owner':
                          case 'member':
                            await _run(() async => api.put('/api/admin/families/$id/members/${m['userId']}', {'role': a}), 'Role changed');
                          case 'remove':
                            if (await _confirm(context, 'Remove ${m['name']}?', 'They lose access to this family.', 'Remove')) {
                              await _run(() async => api.delete('/api/admin/families/$id/members/${m['userId']}'), 'Removed');
                            }
                          case 'reset':
                            await _run(() async {
                              final r = await api.post('/api/admin/users/${m['userId']}/reset-link', const {}) as Json;
                              if (context.mounted) await _shareLink(context, 'Reset link for ${m['name']} (24 h, once)', r['link'] as String);
                            });
                        }
                      },
                      itemBuilder: (_) => [
                        if (m['role'] != 'owner') const PopupMenuItem(value: 'owner', child: Text('Make head of the family')),
                        if (m['role'] == 'owner') const PopupMenuItem(value: 'member', child: Text('Make member')),
                        const PopupMenuItem(value: 'reset', child: Text('Password reset link')),
                        const PopupMenuItem(value: 'remove', child: Text('Remove from family')),
                      ],
                    ),
                  ),
              ])),
            ]);
          },
        ),
      );
}

// ---------- People ----------
class _People extends StatefulWidget {
  const _People();
  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> {
  String _q = '';

  @override
  Widget build(BuildContext context) => Live<List<Json>>(
        key: ValueKey(_q),
        load: () async => (await api.get('/api/admin/users?q=${Uri.encodeQueryComponent(_q)}') as List).cast<Json>(),
        builder: (context, users) => PageBody(maxWidth: 1000, children: [
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search by name, username or email', isDense: true),
              onSubmitted: (v) => setState(() => _q = v.trim())),
          const SizedBox(height: 12),
          Card(child: Column(children: [
            for (final u in users)
              Builder(builder: (context) {
                final narrow = MediaQuery.of(context).size.width < 600;
                final actions = Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
                  FilterChip(label: const Text('Admin'), selected: u['isAdmin'] == 1,
                      onSelected: (v) => _run(() async => api.put('/api/admin/users/${u['id']}', {'isAdmin': v}), v ? 'Now an admin' : 'Admin removed')),
                  FilterChip(label: const Text('Disabled'), selected: u['disabled'] == 1,
                      onSelected: (v) => _run(() async => api.put('/api/admin/users/${u['id']}', {'disabled': v}), v ? 'Account disabled' : 'Account enabled')),
                  IconButton(tooltip: 'Password reset link', icon: const Icon(Icons.key_outlined), onPressed: () => _run(() async {
                    final r = await api.post('/api/admin/users/${u['id']}/reset-link', const {}) as Json;
                    if (context.mounted) await _shareLink(context, 'Reset link for ${u['name']} (24 h, once)', r['link'] as String);
                  })),
                ]);
                final info = Text('${u['email'] ?? 'no email'} · ${u['families'] ?? 'no family'}');
                return ListTile(
                  title: Text('${u['name']} (@${u['username']})', style: TextStyle(decoration: u['disabled'] == 1 ? TextDecoration.lineThrough : null)),
                  subtitle: narrow ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, const SizedBox(height: 4), actions]) : info,
                  trailing: narrow ? null : actions,
                );
              }),
          ])),
        ]),
      );
}

// ---------- App settings ----------
class _Config extends StatefulWidget {
  const _Config();
  @override
  State<_Config> createState() => _ConfigState();
}

class _ConfigState extends State<_Config> {
  @override
  Widget build(BuildContext context) => Live<Json>(
        load: () async => await api.get('/api/admin/config') as Json,
        builder: (context, c) {
          final days = TextEditingController(text: '${c['invite_days'] ?? 7}');
          final uses = TextEditingController(text: '${c['invite_max_uses'] ?? 5}');
          final ann = TextEditingController(text: '${c['announcement'] ?? ''}');
          return PageBody(maxWidth: 700, children: [
            Card(child: SwitchListTile(
              title: const Text('New families can sign up'),
              subtitle: const Text('When off, people can only join with an invite. Each person is in one family and one home.'),
              value: c['signup_open'] != '0',
              onChanged: (v) => _run(() async => api.put('/api/admin/config', {'signup_open': v ? '1' : '0'}), v ? 'Sign-ups open' : 'Sign-ups closed'),
            )),
            Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
              TextField(controller: days, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Invites work for (days, 1–60)')),
              const SizedBox(height: 12),
              TextField(controller: uses, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'People per invite (1–50)')),
              const SizedBox(height: 12),
              TextField(controller: ann, maxLines: 2, decoration: const InputDecoration(labelText: 'Announcement', helperText: 'Shown to everyone at the top of the app. Leave empty for none.', helperMaxLines: 2)),
              const SizedBox(height: 16),
              Align(alignment: Alignment.centerRight, child: FilledButton(
                onPressed: () => _run(() async => api.put('/api/admin/config', {
                  'invite_days': days.text, 'invite_max_uses': uses.text, 'announcement': ann.text,
                }), 'Saved'),
                child: const Text('Save'),
              )),
            ]))),
          ]);
        },
      );
}
