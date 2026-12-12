import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../theme/theme.dart';
import 'common.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _id = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;

  Future<void> _login() async {
    final s = context.read<AppState>();
    setState(() => _busy = true);
    try {
      await s.login(_id.text.trim(), _pw.text);
    } catch (e) {
      if (!mounted) return;
      toast(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            const Text(
              'Welcome back',
              style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
            ),
            if (s.sessionMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                s.sessionMessage!,
                key: const Key('session-message'),
                style: const TextStyle(color: EyoColors.red),
              ),
            ],
            const SizedBox(height: 28),
            TextField(
              key: const Key('login-id'),
              controller: _id,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(hintText: 'Phone or email'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('login-pw'),
              controller: _pw,
              obscureText: true,
              decoration: const InputDecoration(hintText: 'Password'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('login-btn'),
              onPressed: _busy ? null : _login,
              child: Text(_busy ? 'Signing in...' : 'Sign in'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const RegisterScreen()),
              ),
              child: const Text('Create account'),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: EyoColors.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Demo mode uses local test money. Turn it off to talk to the live API.',
                      style: TextStyle(color: EyoColors.grey),
                    ),
                  ),
                  Switch(
                    key: const Key('demo-switch'),
                    value: s.demoMode,
                    onChanged: s.setDemoMode,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;

  Future<void> _submit() async {
    if (_first.text.trim().isEmpty ||
        _phone.text.trim().isEmpty ||
        _pw.text.length < 6) {
      toast(context, 'Enter name, phone and a password of 6+ characters');
      return;
    }
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await s.register(
        firstName: _first.text.trim(),
        lastName: _last.text.trim(),
        phone: _phone.text.trim(),
        email: _email.text.trim(),
        password: _pw.text,
      );
      nav.popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) toast(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController c,
    String hint, {
    bool obscure = false,
    TextInputType? type,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      obscureText: obscure,
      keyboardType: type,
      decoration: InputDecoration(hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create account')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          _field(_first, 'First name'),
          _field(_last, 'Last name'),
          _field(_phone, 'Phone number', type: TextInputType.phone),
          _field(_email, 'Email', type: TextInputType.emailAddress),
          _field(_pw, 'Password', obscure: true),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('register-btn'),
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Creating...' : 'Create account'),
          ),
        ],
      ),
    );
  }
}
