import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'auth_screens.dart';
import 'edit_sheet.dart' show setFamilyLists, setFamilyMembers;
import 'format.dart';
import 'homes.dart' show setHomes;
import 'page_memory.dart';
import 'push.dart';
import 'screens/activity.dart';
import 'screens/bills.dart';
import 'screens/helpers.dart';
import 'screens/household.dart';
import 'screens/rental.dart';
import 'screens/settings.dart';
import 'screens/setup.dart';
import 'screens/summary.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await api.restore();
  runApp(const HomeExpensesApp());
}

final messengerKey = GlobalKey<ScaffoldMessengerState>();

class HomeExpensesApp extends StatelessWidget {
  const HomeExpensesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home expenses',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: messengerKey,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF4F81BD),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      ),
      // one root for every address (e.g. …/#/helpers); the open page is restored by PageMemory
      onGenerateInitialRoutes: (_) => singleRootRoute(const _Root()),
      onGenerateRoute: (settings) => MaterialPageRoute(builder: (_) => const _Root(), settings: settings),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: api.signedIn,
        builder: (context, signedIn, _) => signedIn ? const Shell() : const LoginScreen(),
      );
}

final _pages = PageMemory('app.tab', const ['summary', 'setup', 'rent', 'bills', 'household', 'helpers']);

class _Dest {
  const _Dest(this.label, this.icon, this.page);
  final String label;
  final IconData icon;
  final Widget page;
}

const _dests = [
  _Dest('Summary', Icons.dashboard_outlined, SummaryScreen()),
  _Dest('Setup', Icons.shopping_bag_outlined, SetupScreen()),
  _Dest('Rent', Icons.home_outlined, RentalScreen()),
  _Dest('Bills', Icons.receipt_long_outlined, BillsScreen()),
  _Dest('Household', Icons.local_grocery_store_outlined, HouseholdScreen()),
  _Dest('Helpers', Icons.people_outline, HelpersScreen()),
];

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _index = 0;

  void _go(int i) {
    setState(() => _index = i);
    _pages.remember(i);
  }
  int _unread = 0;
  Timer? _poll;
  bool _ready = false;

  /// The family's agreement months (month pickers) and members ("Paid by"); reloaded on every change.
  Future<void> _loadFamilyData() async {
    try {
      if (api.family == null) await api.refreshSession(); // sessions saved by older versions
      if (api.family != null) {
        final r = await Future.wait([api.get('/api/agreement'), api.get('/api/family/members'), api.get('/api/lists')]);
        final ag = r[0] as Json;
        setAgreementMonths(((ag['months'] as List?) ?? const []).cast<String>());
        setHomes(((ag['homes'] as List?) ?? const []).cast<Json>(), ag['currentHomeId'] as int?);
        setFamilyMembers([for (final m in (r[1] as List).cast<Json>()) m['name'] as String]);
        setFamilyLists({for (final e in (r[2] as Json).entries) e.key: (e.value as List).cast<String>()});
      }
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  void _onSession() {
    _unread = 0;
    _loadFamilyData();
    _refreshUnread();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pages.initial().then((i) { if (mounted) setState(() => _index = i); });
    _loadFamilyData();
    api.changes.addListener(_loadFamilyData);
    api.sessionChanged.addListener(_onSession);
    _refreshUnread();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _refreshUnread());
    _maybeStartPush();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerInvite());
  }

  /// Opened an invite link while already signed in: offer to join that family too.
  Future<void> _offerInvite() async {
    final code = inviteFromLink;
    if (code == null || !mounted) return;
    try {
      final inv = await api.publicGet('/api/invites/${Uri.encodeComponent(code)}') as Json;
      if (!mounted) return;
      final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: Text('Join ${inv['familyName']}?'),
        content: Text('${inv['invitedBy']} invited you. You can switch between your families from the top bar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Join')),
        ],
      ));
      if (ok == true) await api.applySession(await api.post('/api/invites/${Uri.encodeComponent(code)}/accept', const {}) as Json);
    } catch (e) {
      messengerKey.currentState?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    api.changes.removeListener(_loadFamilyData);
    api.sessionChanged.removeListener(_onSession);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshUnread();
      api.changes.value++; // pick up what the other person changed while we were away
    }
  }

  Future<void> _maybeStartPush() async {
    // Android asks at start-up; browsers need a click (Settings) the first time.
    if (!kIsWeb || await pushAlreadyAllowed()) {
      await startPush(onForegroundMessage: (text) {
        messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
        _refreshUnread();
        api.changes.value++;
      });
    }
  }

  Future<void> _refreshUnread() async {
    try {
      final d = await api.get('/api/activity?limit=1') as Json;
      final n = d['unread'] as int? ?? 0;
      if (mounted && n != _unread) {
        if (n > _unread && _unread >= 0) api.changes.value++;
        setState(() => _unread = n);
      }
    } catch (_) {}
  }

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 840;
    final bell = IconButton(
      tooltip: 'Activity',
      onPressed: () => _open(ActivityScreen(onRead: () => setState(() => _unread = 0))),
      icon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), child: const Icon(Icons.notifications_outlined)),
    );
    if (!_ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (api.family == null) return const NoFamilyScreen();
    // Keyed by family: switching family rebuilds every screen with that family's data.
    final body = IndexedStack(key: ValueKey(api.family!['id']), index: _index, children: [for (final d in _dests) d.page]);
    return Scaffold(
      appBar: AppBar(
        title: FamilySwitcher(page: _dests[_index].label),
        actions: [bell, IconButton(tooltip: 'Settings', onPressed: () => _open(const SettingsScreen()), icon: const Icon(Icons.settings_outlined))],
      ),
      body: Column(children: [
        if (api.viewingAsAdmin)
          MaterialBanner(
            backgroundColor: const Color(0xFFFFF2CC),
            leading: const Icon(Icons.admin_panel_settings_outlined),
            content: Text("Admin view of ${api.family!['name']} – you're not a member; changes are logged as you."),
            actions: [TextButton(onPressed: () async {
              try {
                final own = api.families.isNotEmpty ? api.families.first['id'] as int : null;
                if (own != null) { await api.switchFamily(own); } else { await api.refreshSession(); }
              } catch (_) {}
            }, child: const Text('Exit'))],
          ),
        if (api.announcement != null)
          MaterialBanner(
            backgroundColor: const Color(0xFFD6E6F5),
            leading: const Icon(Icons.campaign_outlined),
            content: Text(api.announcement!),
            actions: const [SizedBox.shrink()],
          ),
        Expanded(child: wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: _index,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: _go,
                destinations: [for (final d in _dests) NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label))],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body),
      ]),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _index,
              labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
              onDestinationSelected: _go,
              destinations: [for (final d in _dests) NavigationDestination(icon: Icon(d.icon), label: d.label)],
            ),
    );
  }
}


/// Top-bar title: the page name with the family underneath; tap to switch / add a family.
class FamilySwitcher extends StatelessWidget {
  const FamilySwitcher({super.key, required this.page});
  final String page;

  @override
  Widget build(BuildContext context) {
    final fam = api.family!;
    return PopupMenuButton<String>(
      tooltip: 'Switch family',
      position: PopupMenuPosition.under,
      onSelected: (v) async {
        try {
          if (v == 'new') {
            await createFamilyDialog(context);
          } else if (v == 'join') {
            await joinFamilyDialog(context);
          } else if (int.tryParse(v) != fam['id']) {
            await api.switchFamily(int.parse(v));
          }
        } catch (e) {
          messengerKey.currentState?.showSnackBar(SnackBar(content: Text('$e')));
        }
      },
      itemBuilder: (_) => [
        for (final f in api.families)
          PopupMenuItem(value: '${f['id']}', child: Row(children: [
            Icon(f['id'] == fam['id'] ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text(f['name'] as String)),
            if (f['role'] == 'owner') const Text('owner', style: TextStyle(fontSize: 11, color: Colors.grey)),
          ])),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.add_home_outlined, size: 18), SizedBox(width: 10), Text('Create a new family')])),
        const PopupMenuItem(value: 'join', child: Row(children: [Icon(Icons.group_add_outlined, size: 18), SizedBox(width: 10), Text('Join a family with a code')])),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(page),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(fam['name'] as String, style: Theme.of(context).textTheme.bodySmall),
          const Icon(Icons.arrow_drop_down, size: 18),
        ]),
      ]),
    );
  }
}

Future<void> createFamilyDialog(BuildContext context) async {
  final ctl = TextEditingController();
  final name = await showDialog<String>(context: context, builder: (c) => AlertDialog(
    title: const Text('Create a new family'),
    content: TextField(controller: ctl, autofocus: true, textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Family name', hintText: "e.g. Parents' home")),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Create')),
    ],
  ));
  if (name != null && name.isNotEmpty) await api.applySession(await api.post('/api/families', {'name': name}) as Json);
}

Future<void> joinFamilyDialog(BuildContext context) async {
  final ctl = TextEditingController();
  final code = await showDialog<String>(context: context, builder: (c) => AlertDialog(
    title: const Text('Join a family'),
    content: TextField(controller: ctl, autofocus: true, textCapitalization: TextCapitalization.characters,
        decoration: const InputDecoration(labelText: 'Invite code')),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('Join')),
    ],
  ));
  if (code != null && code.isNotEmpty) {
    await api.applySession(await api.post('/api/invites/${Uri.encodeComponent(code)}/accept', const {}) as Json);
  }
}

/// Signed in but in no family (e.g. removed from it): create one or join one.
class NoFamilyScreen extends StatelessWidget {
  const NoFamilyScreen({super.key});
  @override
  Widget build(BuildContext context) {
    Future<void> run(Future<void> Function() f) async {
      try { await f(); } catch (e) { messengerKey.currentState?.showSnackBar(SnackBar(content: Text('$e'))); }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Home expenses'), actions: [TextButton(onPressed: api.logout, child: const Text('Sign out'))]),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text("You're not in a family yet.", textAlign: TextAlign.center, style: TextStyle(fontSize: 18)),
          const SizedBox(height: 20),
          FilledButton.icon(onPressed: () => run(() => createFamilyDialog(context)), icon: const Icon(Icons.add_home_outlined), label: const Text('Create a family')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => run(() => joinFamilyDialog(context)), icon: const Icon(Icons.group_add_outlined), label: const Text('Join with an invite code')),
        ]),
      ))),
    );
  }
}
