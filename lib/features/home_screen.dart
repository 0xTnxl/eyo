import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../theme/theme.dart';
import '../widgets/balance_card.dart';
import 'common.dart';
import 'fund_screen.dart';
import 'issue_card_screen.dart';
import 'offline_pay_screen.dart';
import 'profile_screen.dart';
import 'send_screen.dart';
import 'sync_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    final s = context.read<AppState>();
    try {
      await s.refreshWallet();
    } catch (e) {
      if (mounted) toast(context, errorText(e));
    }
  }

  void _open(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final pending = s.ledger.pending.length;
    return Scaffold(
      appBar: AppBar(
        title: Text('Hi, ${s.displayName}'),
        actions: [
          IconButton(
            key: const Key('profile-btn'),
            icon: const Icon(Icons.person_outline),
            onPressed: () => _open(const ProfileScreen()),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: EyoColors.black,
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            BalanceCard(
              balanceMinor: s.walletMinor,
              offlineMinor: s.offlineMinor,
              currency: s.currency,
              demo: s.demoMode,
            ),
            if (!s.hasWallet && !s.demoMode)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: OutlinedButton(
                  onPressed: () async {
                    try {
                      await s.createWallet();
                    } catch (e) {
                      if (context.mounted) toast(context, errorText(e));
                    }
                  },
                  child: const Text('Create wallet'),
                ),
              ),
            const SizedBox(height: 20),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.6,
              children: [
                _Action(
                  Icons.arrow_upward,
                  'Send money',
                  () => _open(const SendScreen()),
                  key: const Key('act-send'),
                ),
                _Action(
                  Icons.add,
                  s.demoMode ? 'Add test money' : 'Fund wallet',
                  () => _open(const FundScreen()),
                  key: const Key('act-fund'),
                ),
                _Action(
                  Icons.credit_card,
                  'Issue card',
                  () => _open(const IssueCardScreen()),
                  key: const Key('act-issue'),
                ),
                _Action(
                  Icons.nfc,
                  'Offline pay',
                  () => _open(const OfflinePayScreen()),
                  key: const Key('act-pay'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('act-sync'),
              onPressed: () => _open(const SyncScreen()),
              icon: const Icon(Icons.sync),
              label: Text(pending == 0 ? 'Sync' : 'Sync ($pending pending)'),
            ),
            const SectionTitle('Recent activity'),
            if (s.activity.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No activity yet',
                    style: TextStyle(color: EyoColors.grey),
                  ),
                ),
              ),
            for (final a in s.activity.take(10)) _ActivityTile(a),
          ],
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.icon, this.label, this.onTap, {super.key});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: EyoColors.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile(this.a);
  final Activity a;

  @override
  Widget build(BuildContext context) {
    final positive = a.amountMinor > 0;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: EyoColors.surface,
        foregroundColor: EyoColors.black,
        child: Icon(switch (a.kind) {
          'send' => Icons.arrow_upward,
          'fund' => Icons.add,
          'card' => Icons.credit_card,
          _ => Icons.nfc,
        }),
      ),
      title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        '${a.at.day}/${a.at.month} ${a.at.hour.toString().padLeft(2, '0')}:${a.at.minute.toString().padLeft(2, '0')}',
      ),
      trailing: a.amountMinor == 0
          ? null
          : Text(
              '${positive ? '+' : ''}${formatMoney(a.amountMinor)}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: positive ? EyoColors.green : EyoColors.black,
              ),
            ),
    );
  }
}
