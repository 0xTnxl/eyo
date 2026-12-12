import 'package:flutter/services.dart';

import 'card_data.dart';
import 'card_reader.dart';

class UsbAcr122uReader implements CardReader {
  UsbAcr122uReader({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('com.mhetlabs.eyo/acr122u');
  final MethodChannel _ch;
  bool _cancelled = false;

  @override
  ReaderKind get kind => ReaderKind.usb;
  @override
  String get name => 'ACR122U (USB)';

  Future<List<Map<dynamic, dynamic>>> listReaders() async {
    try {
      final r = await _ch.invokeListMethod<Map<dynamic, dynamic>>(
        'listReaders',
      );
      return r ?? [];
    } on PlatformException {
      return [];
    } on MissingPluginException {
      return [];
    }
  }

  @override
  Future<bool> isAvailable() async => (await listReaders()).isNotEmpty;

  Future<bool> _ensurePermission() async {
    try {
      return await _ch.invokeMethod<bool>('requestPermission') ?? false;
    } on PlatformException catch (e) {
      throw CardReaderException(e.message ?? 'USB reader unavailable');
    }
  }

  @override
  Future<CardTap> readCard() async {
    _cancelled = false;
    if (!await _ensurePermission()) {
      throw CardReaderException('USB permission denied for the ACR122U');
    }
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline) && !_cancelled) {
      try {
        final uid = await _ch.invokeMethod<Uint8List>('readUid');
        if (uid != null && uid.isNotEmpty) {
          Uint8List? rec;
          try {
            rec = await _ch.invokeMethod<Uint8List>('readBlock', {
              'block': CardRecord.block,
            });
          } on PlatformException {
            rec = null;
          }
          return CardTap(bytesToHex(uid), rec);
        }
      } on PlatformException {
        // No card yet; keep polling.
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    throw CardReaderException(
      _cancelled ? 'Cancelled' : 'No card detected on the reader',
    );
  }

  @override
  Future<bool> writeRecord(String uid, Uint8List data) async {
    try {
      final ok = await _ch.invokeMethod<bool>('writeBlock', {
        'block': CardRecord.block,
        'data': data,
      });
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> cancel() async => _cancelled = true;
}
