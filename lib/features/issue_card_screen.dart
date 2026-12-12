import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/nfc/card_data.dart';
import '../core/nfc/card_reader.dart';
import '../theme/theme.dart';
import '../widgets/nfc_card_illustration.dart';
import 'common.dart';

class IssueCardScreen extends StatefulWidget {
  const IssueCardScreen({super.key});
  @override
  State<IssueCardScreen> createState() => _IssueCardScreenState();
}

class _IssueCardScreenState extends State<IssueCardScreen> {
  String _status = 'Place a blank card on the reader and tap Scan.';
  String? _uid;
  bool _busy = false;
  final _load = TextEditingController(text: '5000');

  Future<void> _scan() async {
    final s = context.read<AppState>();
    setState(() {
      _busy = true;
      _uid = null;
      _status = s.readerKind == ReaderKind.phone
          ? 'Hold the card against the back of your phone...'
          : 'Waiting for a card on the ACR122U...';
    });
    try {
      final tap = await s.reader.readCard();
      if (!mounted) return;
      setState(() {
        _uid = tap.uid;
        _status = s.cardByUid(tap.uid) == null
            ? 'Blank card found. Ready to issue.'
            : 'This card is already issued.';
      });
    } catch (e) {
      if (mounted) setState(() => _status = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _issue() async {
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    final uid = _uid;
    if (uid == null) return;
    final load = parseMinor(_load.text) ?? 0;
    setState(() => _busy = true);
    try {
      if (load > s.walletMinor) {
        throw Exception('Starting balance is more than your wallet balance');
      }
      final note = await s.issueCard(uid);
      if (load > 0) await s.loadPurse(uid, load);
      var written = false;
      try {
        written = await s.reader.writeRecord(
          uid,
          CardRecord(s.ledger.balanceOf(uid), 0).encode(),
        );
      } catch (_) {}
      nav.pushReplacement(
        MaterialPageRoute(
          builder: (_) => SuccessScreen(
            title: 'Card issued',
            message: 'UID $uid',
            details: [
              note,
              if (load > 0) 'Offline purse loaded with ${formatMoney(load)}',
              written
                  ? 'Balance written to the card'
                  : 'Card write not supported, balance kept on device',
            ],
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
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Issue NFC card')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          NfcCardIllustration(subtitle: _uid ?? 'TAP A BLANK CARD'),
          const SizedBox(height: 20),
          Text(
            'Reader: ${s.reader.name}',
            style: const TextStyle(color: EyoColors.grey),
          ),
          const SizedBox(height: 6),
          Text(_status, key: const Key('issue-status')),
          if (_uid != null) ...[
            const SizedBox(height: 20),
            const Text(
              'Starting offline balance (test money)',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('issue-load'),
              controller: _load,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(hintText: '0.00'),
            ),
          ],
          const SizedBox(height: 24),
          if (_uid == null)
            FilledButton(
              key: const Key('scan-btn'),
              onPressed: _busy ? null : _scan,
              child: Text(_busy ? 'Scanning...' : 'Scan card'),
            )
          else
            FilledButton(
              key: const Key('issue-btn'),
              onPressed: _busy ? null : _issue,
              child: Text(_busy ? 'Issuing...' : 'Issue card'),
            ),
          if (s.demoMode && _uid == null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('sim-card'),
              onPressed: () => setState(() {
                _uid =
                    'DEMO${DateTime.now().millisecondsSinceEpoch % 100000000}';
                _status = 'Simulated card (demo mode). Ready to issue.';
              }),
              child: const Text('Use a simulated card'),
            ),
          ],
          if (s.cards.isNotEmpty) ...[
            const SectionTitle('Issued cards'),
            for (final c in s.cards)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.credit_card),
                title: Text(c.label),
                subtitle: Text(c.uid),
                trailing: Text(formatMoney(s.ledger.balanceOf(c.uid))),
              ),
          ],
        ],
      ),
    );
  }
}
