import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/nfc/card_reader.dart';
import '../theme/theme.dart';
import 'common.dart';
import 'reader_test_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _readerInfo = '';

  Future<void> _check() async {
    final s = context.read<AppState>();
    final ok = await s.reader.isAvailable();
    if (mounted) {
      setState(() => _readerInfo = ok ? 'Reader ready' : 'Reader not found');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            s.displayName,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
          Text(
            '${s.user['phoneNumber'] ?? ''}  ${s.user['email'] ?? ''}',
            style: const TextStyle(color: EyoColors.grey),
          ),
          const SectionTitle('Settings'),
          SwitchListTile(
            key: const Key('profile-demo'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Demo mode (test money)'),
            subtitle: const Text('Works without the API. Uses local balances.'),
            value: s.demoMode,
            onChanged: s.setDemoMode,
          ),
          const SectionTitle('Card reader'),
          SegmentedButton<ReaderKind>(
            segments: const [
              ButtonSegment(value: ReaderKind.phone, label: Text('Phone NFC')),
              ButtonSegment(value: ReaderKind.usb, label: Text('ACR122U USB')),
            ],
            selected: {s.readerKind},
            onSelectionChanged: (v) {
              s.setReader(v.first);
              setState(() => _readerInfo = '');
            },
          ),
          SwitchListTile(
            key: const Key('reader-auto'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-select reader'),
            subtitle: const Text('Use the ACR122U whenever it is plugged in'),
            value: s.readerAuto,
            onChanged: (v) {
              if (v) {
                s.setReaderAuto();
              } else {
                s.setReader(s.readerKind);
              }
              setState(() => _readerInfo = '');
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton(
                onPressed: _check,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(140, 44),
                ),
                child: const Text('Check reader'),
              ),
              const SizedBox(width: 12),
              Text(_readerInfo),
            ],
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            key: const Key('reader-test-btn'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ReaderTestScreen()),
            ),
            child: const Text('Reader test (ACR122U)'),
          ),
          const SizedBox(height: 32),
          OutlinedButton(
            key: const Key('logout-btn'),
            onPressed: () async {
              final nav = Navigator.of(context);
              await s.logout();
              nav.popUntil((r) => r.isFirst);
            },
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
