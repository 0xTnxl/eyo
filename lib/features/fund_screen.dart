import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_state.dart';
import '../theme/theme.dart';
import 'common.dart';

class FundScreen extends StatefulWidget {
  const FundScreen({super.key});
  @override
  State<FundScreen> createState() => _FundScreenState();
}

class _FundScreenState extends State<FundScreen> {
  final _amount = TextEditingController(text: '10000');
  bool _busy = false;

  Future<void> _fund() async {
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    final amount = parseMinor(_amount.text);
    if (amount == null || amount <= 0) {
      toast(context, 'Enter a valid amount');
      return;
    }
    setState(() => _busy = true);
    try {
      final url = await s.fund(amount);
      if (url == null) {
        if (!mounted) return;
        nav.pushReplacement(
          MaterialPageRoute(
            builder: (_) => SuccessScreen(
              title: 'Test money added',
              message: formatMoney(amount),
            ),
          ),
        );
        return;
      }
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https') {
        throw Exception('Refusing to open a non-https checkout link.');
      }
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (mounted) {
        toast(
          context,
          ok
              ? 'Complete the payment in your browser, then pull to refresh.'
              : 'Could not open the checkout page.',
        );
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final demo = context.watch<AppState>().demoMode;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(demo ? 'Add test money' : 'Fund wallet')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              demo
                  ? 'Demo mode: this adds fake money to your local wallet.'
                  : 'You will be sent to a secure checkout page.',
              style: const TextStyle(color: EyoColors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('fund-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(hintText: '0.00'),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('fund-btn'),
              onPressed: _busy ? null : _fund,
              child: Text(
                _busy ? 'Please wait...' : (demo ? 'Add money' : 'Continue'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
