import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/ledger.dart';
import '../theme/theme.dart';
import '../widgets/nfc_card_illustration.dart';
import 'common.dart';
import 'reader_test_screen.dart';

/// Merchant side: enter amount, customer taps card and enters PIN.
class OfflinePayScreen extends StatefulWidget {
  const OfflinePayScreen({super.key});
  @override
  State<OfflinePayScreen> createState() => _OfflinePayScreenState();
}

class _OfflinePayScreenState extends State<OfflinePayScreen> {
  final _amount = TextEditingController();
  String _status = 'Enter an amount, then ask the customer to tap their card.';
  bool _busy = false;

  /// True once the PIN is accepted and the debit/card write is running. Back
  /// is blocked then so the success screen always has this screen to replace.
  bool _locked = false;

  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    // Resolve the reader when the screen opens and again at charge time.
    _state.refreshReader('offline pay opened');
  }

  @override
  void dispose() {
    _state.reader.cancel();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _charge({String? simulatedUid}) async {
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    final amount = parseMinor(_amount.text);
    if (amount == null || amount <= 0) {
      toast(context, 'Enter a valid amount');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Waiting for the customer card...';
    });
    try {
      final String uid;
      if (simulatedUid != null) {
        uid = simulatedUid;
      } else {
        await s.refreshReader('charge');
        s.logReader('charge using ${s.reader.name}');
        final tap = await s.reader.readCard();
        uid = tap.uid;
      }
      if (s.cardByUid(uid) == null) {
        throw Exception('This card was not issued on this device');
      }
      if (!s.cardHasPin(uid)) {
        throw Exception(
          'This card has no PIN. Issue it again from Issue card to set one.',
        );
      }
      if (s.ledger.balanceOf(uid) < amount) {
        throw InsufficientFundsException(s.ledger.balanceOf(uid), amount);
      }
      if (!mounted) return;
      final ok = await confirmPin(
        context,
        verify: (pin) => s.verifyCardPin(uid, pin),
        title: 'Customer card PIN for ${formatMoney(amount)}',
      );
      if (!ok || !mounted) {
        if (mounted) setState(() => _status = 'Payment cancelled.');
        return;
      }
      setState(() {
        _locked = true;
        _status = 'Processing...';
      });
      final result = await s.offlinePay(
        uid,
        amount,
        writeToCard: simulatedUid == null,
      );
      if (!mounted) return;
      nav.pushReplacement(
        MaterialPageRoute(
          builder: (_) => SuccessScreen(
            title: 'Payment received',
            message: '${formatMoney(amount)} paid offline',
            details: [
              'Card balance now ${formatMoney(s.ledger.balanceOf(uid))}',
              result.cardWritten
                  ? 'Balance updated on the card'
                  : 'Card not updated'
                        '${result.cardError == null ? '' : ' (${result.cardError})'}'
                        '. The device ledger is correct and the '
                        'card will be refreshed from Offline sync.',
              'Queued for sync (ref ${result.tx.id.substring(0, 8)})',
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _locked = false;
          _status = e is InsufficientFundsException
              ? 'Declined: card has ${formatMoney(e.available)} offline.'
              : errorText(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _locked = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return PopScope(
      canPop: !_locked,
      child: Scaffold(
        appBar: AppBar(title: const Text('Offline payment')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const NfcCardIllustration(subtitle: 'TAP TO PAY'),
            const SizedBox(height: 20),
            TextField(
              key: const Key('pay-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(hintText: '0.00'),
            ),
            const SizedBox(height: 10),
            Text(
              'Reader: ${s.reader.name}',
              style: const TextStyle(color: EyoColors.grey),
            ),
            const SizedBox(height: 6),
            Text(_status, key: const Key('pay-status')),
            TextButton(
              key: const Key('pay-reader-test'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ReaderTestScreen()),
              ),
              child: const Text('Reader problems? Open reader test'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('charge-btn'),
              onPressed: _busy ? null : () => _charge(),
              child: Text(_busy ? 'Waiting...' : 'Charge card'),
            ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: OutlinedButton(
                  onPressed: () => s.reader.cancel(),
                  child: const Text('Cancel'),
                ),
              ),
            if (s.demoMode && s.cards.isNotEmpty && !_busy) ...[
              const SectionTitle('Simulate a tap (demo)'),
              for (final c in s.cards)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.credit_card),
                  title: Text(c.label),
                  subtitle: Text(
                    'Purse ${formatMoney(s.ledger.balanceOf(c.uid))}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _charge(simulatedUid: c.uid),
                ),
            ],
            if (s.demoMode && s.cards.isNotEmpty && !_busy) ...[
              const SectionTitle('Load a card purse (test money)'),
              for (final c in s.cards)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.label),
                  subtitle: Text(
                    'Purse ${formatMoney(s.ledger.balanceOf(c.uid))}',
                  ),
                  trailing: TextButton(
                    onPressed: () async {
                      try {
                        await s.loadPurse(c.uid, 100000);
                        if (context.mounted) {
                          toast(context, 'Loaded ${formatMoney(100000)}');
                        }
                      } catch (e) {
                        if (context.mounted) toast(context, errorText(e));
                      }
                    },
                    child: const Text('+ 1,000'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
