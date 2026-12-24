import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';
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
      home: ValueListenableBuilder<bool>(
        valueListenable: api.signedIn,
        builder: (context, signedIn, _) => signedIn ? const Shell() : const LoginScreen(),
      ),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _login() async {
    setState(() { _busy = true; _error = null; });
    try {
      await api.login(_user.text, _pass.text);
    } catch (e) {
      setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.home_work_outlined, size: 56, color: Color(0xFF4F81BD)),
                const SizedBox(height: 8),
                Text('Home expenses', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 24),
                TextField(controller: _user, decoration: const InputDecoration(labelText: 'Username'), autofillHints: const [AutofillHints.username], textInputAction: TextInputAction.next),
                const SizedBox(height: 12),
                TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password'),
                    autofillHints: const [AutofillHints.password], onSubmitted: (_) => _login()),
                if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                const SizedBox(height: 20),
                FilledButton(onPressed: _busy ? null : _login, child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? 'Signing in…' : 'Sign in'))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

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
  int _unread = 0;
  Timer? _poll;
  bool _ready = false;

  /// Agreement dates drive every month picker; reload them whenever something changes.
  Future<void> _loadAgreement() async {
    try {
      final a = await api.get('/api/agreement') as Json;
      setAgreementMonths(((a['months'] as List?) ?? const []).cast<String>());
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAgreement();
    api.changes.addListener(_loadAgreement);
    _refreshUnread();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _refreshUnread());
    _maybeStartPush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    api.changes.removeListener(_loadAgreement);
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
    final body = IndexedStack(index: _index, children: [for (final d in _dests) d.page]);
    return Scaffold(
      appBar: AppBar(
        title: Text(_dests[_index].label),
        actions: [bell, IconButton(tooltip: 'Settings', onPressed: () => _open(const SettingsScreen()), icon: const Icon(Icons.settings_outlined))],
      ),
      body: wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: _index,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: (i) => setState(() => _index = i),
                destinations: [for (final d in _dests) NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label))],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _index,
              labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: [for (final d in _dests) NavigationDestination(icon: Icon(d.icon), label: d.label)],
            ),
    );
  }
}
