import 'package:flutter/material.dart';

import 'api.dart';
import 'password_field.dart';
import 'theme.dart';
import 'turnstile.dart';

/// Links opened from outside: ?invite=CODE (join a family) and ?reset=TOKEN (new password).
String? get inviteFromLink => Uri.base.queryParameters['invite'];
String? get resetFromLink => Uri.base.queryParameters['reset'];

/// Shared frame for the signed-out screens: centred card with the logo and a title.
class _AuthFrame extends StatelessWidget {
  const _AuthFrame({required this.title, this.subtitle, required this.children, this.showBack = false});
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: showBack ? AppBar() : null,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Icon(Icons.home_work_outlined, size: 52, color: context.colour('logo')),
                const SizedBox(height: 8),
                Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(subtitle!, textAlign: TextAlign.center)),
                const SizedBox(height: 24),
                ...children,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Error extends StatelessWidget {
  const _Error(this.text);
  final String? text;
  @override
  Widget build(BuildContext context) => text == null
      ? const SizedBox.shrink()
      : Padding(padding: const EdgeInsets.only(top: 12), child: Text(text!, style: TextStyle(color: Theme.of(context).colorScheme.error)));
}

Widget _gap() => const SizedBox(height: 12);

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController(), _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Opened from an invite / reset link: go straight there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (resetFromLink != null) {
        _push(ResetPasswordScreen(token: resetFromLink!));
      } else if (inviteFromLink != null) {
        _push(JoinScreen(code: inviteFromLink));
      }
    });
  }

  void _push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  Future<void> _login() async {
    setState(() { _busy = true; _error = null; });
    try {
      await api.login(_user.text, _pass.text);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthFrame(title: 'Home expenses', subtitle: 'Shared expenses for your family', children: [
      TextField(controller: _user, decoration: const InputDecoration(labelText: 'Username or email'),
          autofillHints: const [AutofillHints.username], textInputAction: TextInputAction.next),
      _gap(),
      PasswordField(controller: _pass, label: 'Password', autofillHints: const [AutofillHints.password], onSubmitted: (_) => _login()),
      Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => _push(const ForgotPasswordScreen()), child: const Text('Forgot password?'))),
      _Error(_error),
      const SizedBox(height: 8),
      FilledButton(onPressed: _busy ? null : _login, child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? 'Signing in…' : 'Sign in'))),
      const SizedBox(height: 24),
      const Row(children: [Expanded(child: Divider()), Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('New here?')), Expanded(child: Divider())]),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: () => _push(const SignupScreen()), icon: const Icon(Icons.add_home_outlined), label: const Text('Create a family')),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: () => _push(const JoinScreen()), icon: const Icon(Icons.group_add_outlined), label: const Text('Join a family with an invite')),
    ]);
  }
}

/// Fields shared by "create a family" and "join a family".
class _AccountFields extends StatelessWidget {
  const _AccountFields({required this.name, required this.username, required this.email, required this.password});
  final TextEditingController name, username, email, password;
  @override
  Widget build(BuildContext context) => Column(children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Your name', helperText: 'Shown to your family, e.g. in "Paid by"'),
            textCapitalization: TextCapitalization.words, autofillHints: const [AutofillHints.name], textInputAction: TextInputAction.next),
        _gap(),
        TextField(controller: username, decoration: const InputDecoration(labelText: 'Username', helperText: 'For signing in – letters, numbers, . _ -'),
            autocorrect: false, autofillHints: const [AutofillHints.newUsername], textInputAction: TextInputAction.next),
        _gap(),
        TextField(controller: email, decoration: const InputDecoration(labelText: 'Email', helperText: 'Only used to reset your password'),
            keyboardType: TextInputType.emailAddress, autocorrect: false, autofillHints: const [AutofillHints.email], textInputAction: TextInputAction.next),
        _gap(),
        PasswordField(controller: password, label: 'Password (8+ characters)', autofillHints: const [AutofillHints.newPassword]),
      ]);
}

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});
  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _family = TextEditingController(), _home = TextEditingController(), _name = TextEditingController(), _user = TextEditingController(),
      _email = TextEditingController(), _pass = TextEditingController();
  String? _human, _error;
  bool _busy = false;

  Future<void> _create() async {
    if (turnstileSiteKey.isNotEmpty && _human == null) {
      setState(() => _error = "Please complete the 'I'm human' check");
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final s = await api.publicPost('/api/signup', {
        'familyName': _family.text, if (_home.text.trim().isNotEmpty) 'homeName': _home.text.trim(), 'displayName': _name.text, 'username': _user.text,
        'email': _email.text, 'password': _pass.text, 'turnstileToken': _human,
      }) as Json;
      await api.applySession(s);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthFrame(title: 'Create a family', subtitle: "You'll be the head of the family and can add homes and invite the others.", showBack: true, children: [
      TextField(controller: _family, decoration: const InputDecoration(labelText: 'Family name', hintText: 'e.g. Sharma family'),
          textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next),
      _gap(),
      TextField(controller: _home, decoration: const InputDecoration(labelText: 'Your home', hintText: 'e.g. Bengaluru home (more homes later)'),
          textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next),
      _gap(),
      _AccountFields(name: _name, username: _user, email: _email, password: _pass),
      _gap(),
      TurnstileBox(baseUrl: api.baseUrl, onToken: (t) => setState(() => _human = t)),
      _Error(_error),
      const SizedBox(height: 12),
      FilledButton(onPressed: _busy ? null : _create, child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? 'Creating…' : 'Create family'))),
    ]);
  }
}

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, this.code});
  final String? code;
  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  late final _code = TextEditingController(text: widget.code ?? '');
  final _name = TextEditingController(), _user = TextEditingController(), _email = TextEditingController(), _pass = TextEditingController();
  String? _familyName, _homeName, _invitedBy, _human, _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.code != null) _check();
  }

  Future<void> _check() async {
    final code = _code.text.trim();
    if (code.length < 6) return;
    try {
      final r = await api.publicGet('/api/invites/${Uri.encodeComponent(code)}') as Json;
      if (mounted) setState(() { _familyName = r['familyName'] as String?; _homeName = r['homeName'] as String?; _invitedBy = r['invitedBy'] as String?; _error = null; });
    } catch (e) {
      if (mounted) setState(() { _familyName = null; _error = '$e'; });
    }
  }

  Future<void> _join() async {
    if (turnstileSiteKey.isNotEmpty && _human == null) {
      setState(() => _error = "Please complete the 'I'm human' check");
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final s = await api.publicPost('/api/join', {
        'code': _code.text.trim(), 'displayName': _name.text, 'username': _user.text,
        'email': _email.text, 'password': _pass.text, 'turnstileToken': _human,
      }) as Json;
      await api.applySession(s);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthFrame(
      title: _familyName == null ? 'Join a family' : 'Join $_familyName',
      subtitle: _invitedBy == null ? 'Enter the invite code you were sent.' : '$_invitedBy invited you${_homeName != null ? ' to $_homeName' : ''}.',
      showBack: true,
      children: [
        TextField(controller: _code, decoration: InputDecoration(labelText: 'Invite code',
            suffixIcon: IconButton(icon: const Icon(Icons.check), tooltip: 'Check code', onPressed: _check)),
            textCapitalization: TextCapitalization.characters, onSubmitted: (_) => _check(), onChanged: (v) { if (v.trim().length == 8) _check(); }),
        if (_familyName != null) ...[
          _gap(),
          _AccountFields(name: _name, username: _user, email: _email, password: _pass),
          _gap(),
          TurnstileBox(baseUrl: api.baseUrl, onToken: (t) => setState(() => _human = t)),
        ],
        _Error(_error),
        const SizedBox(height: 12),
        if (_familyName != null)
          FilledButton(onPressed: _busy ? null : _join, child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? 'Joining…' : 'Create account & join'))),
        const SizedBox(height: 8),
        const Text('Already have an account? Sign in first, then use Settings → Join another family.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
      ],
    );
  }
}

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _login = TextEditingController();
  bool _busy = false;
  String? _result;

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final r = await api.publicPost('/api/password/forgot', {'login': _login.text}) as Json;
      setState(() => _result = r['emailEnabled'] == true
          ? "If that account exists, we've emailed a link to reset the password. It's valid for 1 hour."
          : "Email isn't set up yet. Ask your family's owner: Settings → your name → 'Reset password link', "
            'then open the link they send you.');
    } catch (e) {
      setState(() => _result = '$e');
    }
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return _AuthFrame(title: 'Forgot password', showBack: true, children: [
      TextField(controller: _login, decoration: const InputDecoration(labelText: 'Username or email'), onSubmitted: (_) => _send()),
      const SizedBox(height: 16),
      FilledButton(onPressed: _busy ? null : _send, child: const Padding(padding: EdgeInsets.all(12), child: Text('Send reset link'))),
      if (_result != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_result!, textAlign: TextAlign.center)),
    ]);
  }
}

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, required this.token});
  final String token;
  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _pass = TextEditingController(), _again = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _reset() async {
    if (_pass.text != _again.text) {
      setState(() => _error = "The two passwords don't match");
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final s = await api.publicPost('/api/password/reset', {'token': widget.token, 'password': _pass.text}) as Json;
      await api.applySession(s);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthFrame(title: 'Set a new password', showBack: true, children: [
      PasswordField(controller: _pass, label: 'New password (8+ characters)', autofillHints: const [AutofillHints.newPassword], textInputAction: TextInputAction.next),
      _gap(),
      PasswordField(controller: _again, label: 'New password again', onSubmitted: (_) => _reset()),
      _Error(_error),
      const SizedBox(height: 16),
      FilledButton(onPressed: _busy ? null : _reset, child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? 'Saving…' : 'Save and sign in'))),
    ]);
  }
}
