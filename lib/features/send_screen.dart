import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/ledger.dart';
import '../theme/theme.dart';
import 'common.dart';

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});
  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final _phone = TextEditingController();
  final _amount = TextEditingController();
  String? _recipient;
  bool _busy = false;

  // One key per send intent. A retry after a timeout reuses it so the server
  // can de-duplicate a transfer that actually went through.
  String? _idemKey;
  String _idemFor = '';

  Future<void> _lookup() async {
    final s = context.read<AppState>();
    final phone = _phone.text.trim();
    if (phone.isEmpty) return;
    setState(() => _busy = true);
    try {
      final name = await s.lookupRecipient(phone);
      if (mounted) setState(() => _recipient = name);
    } catch (e) {
      if (mounted) {
        setState(() => _recipient = null);
        toast(context, errorText(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    final amount = parseMinor(_amount.text);
    if (_recipient == null || amount == null || amount <= 0) {
      toast(context, 'Find a recipient and enter a valid amount');
      return;
    }
    final ok = await confirmPin(
      context,
      verify: s.verifyPin,
      title: 'Send ${formatMoney(amount)}',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final phone = _phone.text.trim();
      final intent = '$phone|$amount';
      if (_idemKey == null || _idemFor != intent) {
        _idemKey = newIdempotencyKey();
        _idemFor = intent;
      }
      await s.send(phone, amount, _idemKey!);
      if (!mounted) return;
      nav.pushReplacement(
        MaterialPageRoute(
          builder: (_) => SuccessScreen(
            title: 'Money sent',
            message: '${formatMoney(amount)} to $_recipient',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, errorText(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Send money')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextField(
              key: const Key('send-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              onChanged: (_) => setState(() => _recipient = null),
              decoration: InputDecoration(
                hintText: 'Recipient phone number',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: _busy ? null : _lookup,
                ),
              ),
              onSubmitted: (_) => _lookup(),
            ),
            if (_recipient != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle,
                      color: EyoColors.green,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _recipient!,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('send-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(hintText: '0.00'),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('send-btn'),
              onPressed: _busy ? null : (_recipient == null ? _lookup : _send),
              child: Text(
                _busy
                    ? 'Please wait...'
                    : (_recipient == null ? 'Find recipient' : 'Continue'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
