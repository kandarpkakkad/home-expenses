import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'auth_screens.dart';
import 'edit_sheet.dart' show setFamilyLists, setFamilyMembers;
import 'format.dart';
import 'rentals.dart' show setRentals;
import 'page_memory.dart';
import 'push.dart';
import 'reload.dart';
import 'theme.dart';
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
  await AppTheme.load();
  runApp(const HomeExpensesApp());
}

final messengerKey = GlobalKey<ScaffoldMessengerState>();

class HomeExpensesApp extends StatelessWidget {
  const HomeExpensesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(valueListenable: AppTheme.mode, builder: (context, mode, _) => MaterialApp(
      title: 'Home expenses',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: messengerKey,
      // colours: assets/theme.txt
      theme: AppTheme.build(Brightness.light),
      darkTheme: AppTheme.build(Brightness.dark),
      themeMode: mode,
      // one root for every address (e.g. …/#/helpers); the open page is restored by PageMemory
      onGenerateInitialRoutes: (_) => singleRootRoute(const _Root()),
      onGenerateRoute: (settings) => MaterialPageRoute(builder: (_) => const _Root(), settings: settings),
    ));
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

/// Which tabs make sense for what's on screen: the family view has its summary and family expenses;
/// an owned home has no rent.
bool _shown(int i) {
  if (api.viewingFamily) return i == 0 || i == 4;
  if (i == 2) return api.viewedHome?['ownership'] != 'owned';
  return true;
}
String _label(int i) => api.viewingFamily && i == 4 ? 'Family expenses' : _dests[i].label;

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
  bool _sessionFresh = false;
  Timer? _poll;
  bool _ready = false;

  /// The family's agreement months (month pickers) and members ("Paid by"); reloaded on every change.
  Future<void> _loadFamilyData() async {
    try {
      // once per start: sessions saved by older versions lack homes / head of family, and names may have changed
      if (api.family == null || !_sessionFresh) { _sessionFresh = true; await api.refreshSession(); }
      if (api.family != null) {
        final r = await Future.wait([api.get('/api/agreement'), api.get('/api/family/members'), api.get('/api/lists')]);
        final ag = r[0] as Json;
        setAgreementMonths(((ag['months'] as List?) ?? const []).cast<String>());
        setRentals(((ag['rentals'] ?? ag['homes'] ?? const []) as List).cast<Json>(), (ag['currentRentalId'] ?? ag['currentHomeId']) as int?);
        // "Paid by": the home's members (everyone in the family for family expenses)
        final members = (r[1] as List).cast<Json>();
        final hid = api.viewedHome?['id'];
        setFamilyMembers([for (final m in members) if (api.viewingFamily || hid == null || m['homeId'] == null || m['homeId'] == hid) m['name'] as String]);
        setFamilyLists({for (final e in (r[2] as Json).entries) e.key: (e.value as List).cast<String>()});
      }
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  void _onView() {
    if (!_shown(_index)) _go(0);
    if (mounted) setState(() {});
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
    api.viewChanged.addListener(_onView);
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
        content: Text("${inv['invitedBy']} invited you to ${inv['homeName'] ?? 'their family'}. You can be in one family at a time – "
            "if you're in another family, leave it first (Settings → Family)."),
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
    api.viewChanged.removeListener(_onView);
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

  /// Refresh: forget everything saved except the sign-in, then load the layout and data fresh.
  /// Website: reloads the page, which also picks up a newly deployed version.
  Future<void> _refresh() async {
    await api.clearCacheKeepAuth();
    if (canReloadPage) return reloadPage();
    setState(() { _ready = false; _sessionFresh = false; _unread = 0; });
    await _loadFamilyData();
    api.changes.value++;
    _refreshUnread();
  }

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
    final visible = [for (var i = 0; i < _dests.length; i++) if (_shown(i)) i];
    final index = visible.contains(_index) ? _index : 0;
    final sel = visible.indexOf(index);
    // Keyed by family + what's viewed: switching rebuilds every screen with that home's data.
    final body = IndexedStack(key: ValueKey('${api.family!['id']}|${api.viewing}'), index: index,
        children: [for (var i = 0; i < _dests.length; i++) _shown(i) ? _dests[i].page : const SizedBox.shrink()]); // hidden tabs don't load
    void goVisible(int v) => _go(visible[v]);
    return Scaffold(
      appBar: AppBar(
        title: HomeSwitcher(page: _label(index)),
        actions: [IconButton(tooltip: 'Refresh', onPressed: _refresh, icon: const Icon(Icons.refresh)), bell,
          IconButton(tooltip: 'Settings', onPressed: () => _open(const SettingsScreen()), icon: const Icon(Icons.settings_outlined))],
      ),
      body: Column(children: [
        if (api.viewingAsAdmin)
          MaterialBanner(
            backgroundColor: context.colour('banner.admin'),
            leading: const Icon(Icons.admin_panel_settings_outlined),
            content: Text("Admin view of ${api.family!['name']} – you're not a member; changes are logged as you."),
            actions: [TextButton(onPressed: () async {
              try {
                final own = api.families.isNotEmpty ? api.families.first['id'] as int : null;
                if (own != null) { await api.switchFamily(own); } else { await api.refreshSession(); }
              } catch (_) {}
            }, child: const Text('Exit'))],
          ),
        if (!api.canEdit)
          MaterialBanner(
            backgroundColor: context.colour('banner.readonly'),
            leading: const Icon(Icons.visibility_outlined),
            content: Text("You're looking at ${api.viewedHome?['name'] ?? 'another home'}. Only its members can make changes."),
            actions: [TextButton(onPressed: () => api.view(null), child: const Text('Back to my home'))],
          ),
        if (api.viewingFamily)
          MaterialBanner(
            backgroundColor: context.colour('banner.family'),
            leading: const Icon(Icons.diversity_3_outlined),
            content: Text("Family expenses – shared by every home of ${api.family!['name']} (e.g. functions). "
                "The split ${api.isOwner ? 'is set in' : 'is set by the head of the family in'} Settings → Family."),
            actions: [TextButton(onPressed: () => api.view(null), child: const Text('My home'))],
          ),
        if (api.announcement != null)
          MaterialBanner(
            backgroundColor: context.colour('banner.news'),
            leading: const Icon(Icons.campaign_outlined),
            content: Text(api.announcement!),
            actions: const [SizedBox.shrink()],
          ),
        Expanded(child: wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: sel,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: goVisible,
                destinations: [for (final i in visible) NavigationRailDestination(icon: Icon(_dests[i].icon), label: Text(_label(i)))],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body),
      ]),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: sel,
              labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
              onDestinationSelected: goVisible,
              destinations: [for (final i in visible) NavigationDestination(icon: Icon(_dests[i].icon), label: _label(i))],
            ),
    );
  }
}


/// Top-bar title: the page name with the home being viewed underneath; tap to look at another home of
/// the family or the family's shared expenses.
class HomeSwitcher extends StatelessWidget {
  const HomeSwitcher({super.key, required this.page});
  final String page;

  @override
  Widget build(BuildContext context) {
    final fam = api.family!;
    final mine = api.home?['id'];
    final current = api.viewingFamily ? 'family' : '${api.viewedHome?['id']}';
    final where = api.viewingFamily ? 'Family expenses' : '${api.viewedHome?['name'] ?? 'Home'}';
    return PopupMenuButton<String>(
      tooltip: 'Switch home',
      position: PopupMenuPosition.under,
      onSelected: (v) async {
        try {
          if (v.startsWith('fam:')) {
            await api.switchFamily(int.parse(v.substring(4)));
            await api.view(null);
          } else {
            await api.view(v);
          }
        } catch (e) {
          messengerKey.currentState?.showSnackBar(SnackBar(content: Text('$e')));
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, height: 28, child: Text(fam['name'] as String, style: const TextStyle(fontSize: 12))),
        for (final h in api.homes)
          PopupMenuItem(value: '${h['id']}', child: Row(children: [
            Icon('${h['id']}' == current ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text(h['name'] as String)),
            if (h['id'] == mine) Text('your home', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (h['ownership'] == 'owned') Padding(padding: const EdgeInsets.only(left: 6), child: Text('owned', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant))),
          ])),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'family', child: Row(children: [
          Icon(current == 'family' ? Icons.radio_button_checked : Icons.diversity_3_outlined, size: 18),
          const SizedBox(width: 10),
          const Expanded(child: Text('Family expenses (shared)')),
        ])),
        // people who were in several families before "one family per person" can still move between them
        if (api.families.length > 1) ...[
          const PopupMenuDivider(),
          for (final f in api.families.where((f) => f['id'] != fam['id']))
            PopupMenuItem(value: 'fam:${f['id']}', child: Row(children: [
              const Icon(Icons.swap_horiz, size: 18), const SizedBox(width: 10), Expanded(child: Text('Switch to ${f['name']}')),
            ])),
        ],
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(page),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(api.viewingFamily ? Icons.diversity_3_outlined : Icons.home_outlined, size: 14),
          const SizedBox(width: 4),
          Flexible(child: Text('$where · ${fam['name']}', overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
          const Icon(Icons.arrow_drop_down, size: 18),
        ]),
      ]),
    );
  }
}

Future<void> createFamilyDialog(BuildContext context) async {
  final ctl = TextEditingController(), homeCtl = TextEditingController();
  final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
    title: const Text('Create a family'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text("You'll be the head of the family. Add more homes (e.g. parents' home) later in Settings."),
      const SizedBox(height: 12),
      TextField(controller: ctl, autofocus: true, textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Family name', hintText: 'e.g. Sharma family')),
      const SizedBox(height: 12),
      TextField(controller: homeCtl, textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your home', hintText: 'e.g. Bengaluru home')),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Create')),
    ],
  ));
  if (ok == true && ctl.text.trim().isNotEmpty) {
    await api.applySession(await api.post('/api/families', {'name': ctl.text.trim(), if (homeCtl.text.trim().isNotEmpty) 'homeName': homeCtl.text.trim()}) as Json);
  }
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
