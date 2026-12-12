import 'package:material_ui/material_ui.dart';

import '../core/nfc/card_data.dart';
import '../core/nfc/card_reader.dart';
import '../core/nfc/usb_acr122u_reader.dart';
import '../theme/theme.dart';
import 'common.dart';

/// Hardware diagnostics for the ACR122U. Works without a backend or login
/// state and prints every error verbatim.
class ReaderTestScreen extends StatefulWidget {
  const ReaderTestScreen({super.key, this.reader});

  /// Injected in tests. Defaults to a reader on the real plugin channel.
  final UsbAcr122uReader? reader;

  @override
  State<ReaderTestScreen> createState() => _ReaderTestScreenState();
}

class _ReaderTestScreenState extends State<ReaderTestScreen> {
  late final UsbAcr122uReader _reader = widget.reader ?? UsbAcr122uReader();
  final _lines = <String>[];
  bool _busy = false;

  @override
  void dispose() {
    _reader.cancel();
    super.dispose();
  }

  void _log(String line) {
    if (mounted) setState(() => _lines.add(line));
  }

  String _hex4(num n) => n.toInt().toRadixString(16).padLeft(4, '0');

  Future<void> _run(Future<void> Function() body) async {
    setState(() {
      _busy = true;
      _lines.clear();
    });
    try {
      await body();
    } catch (e) {
      _log('ERROR: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _detect() => _run(() async {
    final readers = await _reader.listReaders();
    if (readers.isEmpty) {
      _log('No ACR122U found (vendor 072F, product 2200).');
      _log(
        'Check the OTG adapter and cable, and that the phone supports USB host.',
      );
      return;
    }
    for (final r in readers) {
      _log('Found: ${r['name']}');
      _log('  device ${r['deviceName']}');
      _log(
        '  id ${_hex4(r['vendorId'] as num? ?? 0)}:'
        '${_hex4(r['productId'] as num? ?? 0)}, '
        '${r['interfaces']} interface(s)',
      );
      _log(
        '  USB permission: ${r['hasPermission'] == true ? 'granted' : 'not granted'}',
      );
    }
  });

  Future<void> _permission() => _run(() async {
    final ok = await _reader.requestPermission();
    _log(ok ? 'USB permission granted.' : 'USB permission denied.');
  });

  Future<void> _tap() => _run(() async {
    if (!await _reader.requestPermission()) {
      _log('USB permission denied.');
      return;
    }
    _log('USB permission granted.');
    try {
      _log('Firmware: ${await _reader.firmware()}');
    } on CardReaderException catch (e) {
      _log('Firmware read failed: ${e.message}');
    }
    _log('Place a card on the reader (30 s)...');
    final tap = await _reader.readCard();
    _log('UID: ${tap.uid}');
    final rec = tap.record;
    if (rec == null) {
      _log('Block ${CardRecord.block}: not readable');
      if (tap.recordError != null) _log('  ${tap.recordError}');
      _log(
        '  Expected for NTAG/Ultralight cards, or a MIFARE card whose key A '
        'is not FFFFFFFFFFFF.',
      );
      return;
    }
    _log('Block ${CardRecord.block} raw: ${bytesToHex(rec)}');
    final parsed = CardRecord.decode(rec);
    if (parsed == null) {
      _log('Not an Eyo record (blank or foreign data).');
    } else {
      _log(
        'Eyo record: balance ${parsed.balanceMinor} minor units, '
        'counter ${parsed.counter}',
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reader test')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Checks the ACR122U USB reader. No account or network needed.',
            style: TextStyle(color: EyoColors.grey),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            key: const Key('reader-detect'),
            onPressed: _busy ? null : _detect,
            child: const Text('Detect readers'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('reader-perm'),
            onPressed: _busy ? null : _permission,
            child: const Text('Request USB permission'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('reader-tap'),
            onPressed: _busy ? null : _tap,
            child: Text(_busy ? 'Working...' : 'Tap test'),
          ),
          if (_busy) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('reader-cancel'),
              onPressed: _reader.cancel,
              child: const Text('Cancel'),
            ),
          ],
          const SectionTitle('Output'),
          SelectableText(
            _lines.isEmpty ? 'Nothing run yet.' : _lines.join('\n'),
            key: const Key('reader-output'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ],
      ),
    );
  }
}
