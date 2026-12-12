import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

class BalanceCard extends StatelessWidget {
  const BalanceCard({
    super.key,
    required this.balanceMinor,
    required this.offlineMinor,
    this.currency = 'NGN',
    this.demo = false,
  });

  final int balanceMinor;
  final int offlineMinor;
  final String currency;
  final bool demo;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: EyoColors.black,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Wallet balance',
                style: TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const Spacer(),
              if (demo)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white54),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'TEST MONEY',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            formatMoney(balanceMinor, currency),
            key: const Key('balance-text'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 18),
          const Divider(color: Colors.white24, height: 1),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.nfc, color: Colors.white70, size: 18),
              const SizedBox(width: 8),
              const Text(
                'Offline purse',
                style: TextStyle(color: Colors.white70),
              ),
              const Spacer(),
              Text(
                formatMoney(offlineMinor, currency),
                key: const Key('offline-text'),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
