import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../theme/theme.dart';
import 'common.dart';

class SyncScreen extends StatelessWidget {
  const SyncScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final queue = s.ledger.queue.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Offline sync')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            '${s.ledger.pending.length} pending, '
            '${s.ledger.queue.length - s.ledger.pending.length} synced',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          if (s.lastSyncMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                s.lastSyncMessage!,
                style: const TextStyle(color: EyoColors.grey),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('sync-btn'),
            onPressed: s.syncing
                ? null
                : () async {
                    final m = await s.syncOffline();
                    if (context.mounted) toast(context, m);
                  },
            child: Text(s.syncing ? 'Syncing...' : 'Sync now'),
          ),
          if (s.staleCards.isNotEmpty) ...[
            const SectionTitle('Cards needing update'),
            const Text(
              'The device ledger is correct, but these cards were not updated. '
              'Tap each card to rewrite its balance.',
              style: TextStyle(color: EyoColors.grey),
            ),
            for (final c in s.staleCards)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber, color: EyoColors.red),
                title: Text(c.label),
                subtitle: Text(c.uid),
                trailing: TextButton(
                  onPressed: () async {
                    try {
                      final ok = await s.refreshCard(c.uid);
                      if (context.mounted) {
                        toast(
                          context,
                          ok
                              ? 'Card updated'
                              : 'Card still not updated (write unsupported)',
                        );
                      }
                    } catch (e) {
                      if (context.mounted) toast(context, errorText(e));
                    }
                  },
                  child: const Text('Update card'),
                ),
              ),
          ],
          const SectionTitle('Transactions'),
          if (queue.isEmpty)
            const Text(
              'No offline transactions yet',
              style: TextStyle(color: EyoColors.grey),
            ),
          for (final t in queue)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                t.synced ? Icons.check_circle : Icons.schedule,
                color: t.synced ? EyoColors.green : EyoColors.grey,
              ),
              title: Text(formatMoney(t.amountMinor)),
              subtitle: Text('Card ${t.cardUid} | ${t.id.substring(0, 8)}'),
              trailing: Text(t.synced ? 'Synced' : 'Pending'),
            ),
        ],
      ),
    );
  }
}
