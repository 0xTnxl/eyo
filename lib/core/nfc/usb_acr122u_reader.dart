import 'dart:async';

import 'package:flutter/services.dart';

import 'card_data.dart';
import 'card_reader.dart';

/// ACR122U over Android USB host, via the Kotlin plugin
/// (`Acr122uPlugin.kt`). The ACS SDK is not used.
class UsbAcr122uReader implements CardReader {
  UsbAcr122uReader({
    MethodChannel? channel,
    this.pollInterval = const Duration(milliseconds: 600),
    this.readTimeout = const Duration(seconds: 30),
    this.callTimeout = const Duration(seconds: 10),
  }) : _ch = channel ?? const MethodChannel('com.mhetlabs.eyo/acr122u');
  final MethodChannel _ch;

  /// Delay between card polls.
  final Duration pollInterval;

  /// How long [readCard] waits for a card.
  final Duration readTimeout;

  /// Upper bound for one native call so a stuck USB transfer cannot hang the UI.
  final Duration callTimeout;
  bool _cancelled = false;

  @override
  ReaderKind get kind => ReaderKind.usb;
  @override
  String get name => 'ACR122U (USB)';

  Future<T?> _call<T>(String method, [Object? args]) => _ch
      .invokeMethod<T>(method, args)
      .timeout(
        callTimeout,
        onTimeout: () =>
            throw CardReaderException('The reader did not answer ($method)'),
      );

  /// Readers currently attached. Each map has name, deviceName,
  /// hasPermission, vendorId, productId, interfaces.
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

  /// Asks Android for USB permission. Throws [CardReaderException] when no
  /// reader is attached. Returns false if the user denied it.
  Future<bool> requestPermission() async {
    try {
      return await _call<bool>('requestPermission') ?? false;
    } on PlatformException catch (e) {
      throw CardReaderException(e.message ?? 'USB reader unavailable');
    } on MissingPluginException {
      throw CardReaderException('USB reader is not supported on this device');
    }
  }

  /// Reader firmware string (for example "ACR122U216").
  Future<String> firmware() async {
    try {
      return await _call<String>('firmware') ?? '';
    } on PlatformException catch (e) {
      throw CardReaderException(e.message ?? 'Could not read firmware');
    }
  }

  /// Reads the UID of the card on the reader once. Returns null when there is
  /// no card. Throws [CardReaderException] for any other reader failure.
  Future<Uint8List?> readUidOnce() async {
    try {
      final uid = await _call<Uint8List>('readUid');
      return (uid == null || uid.isEmpty) ? null : uid;
    } on PlatformException catch (e) {
      if (e.code == 'no_card') return null;
      throw CardReaderException(e.message ?? 'Reader error (${e.code})');
    }
  }

  /// Reads one block with key A. Throws [CardReaderException] on failure.
  Future<Uint8List> readBlockOnce(int block) async {
    try {
      final b = await _call<Uint8List>('readBlock', {'block': block});
      if (b == null) throw CardReaderException('Empty block');
      return b;
    } on PlatformException catch (e) {
      throw CardReaderException(e.message ?? 'Read failed (${e.code})');
    }
  }

  @override
  Future<CardTap> readCard() async {
    _cancelled = false;
    if (!await requestPermission()) {
      throw CardReaderException('USB permission denied for the ACR122U');
    }
    final deadline = DateTime.now().add(readTimeout);
    var errors = 0;
    while (DateTime.now().isBefore(deadline) && !_cancelled) {
      try {
        final uid = await readUidOnce();
        errors = 0;
        if (uid != null) {
          Uint8List? rec;
          String? recErr;
          try {
            rec = await readBlockOnce(CardRecord.block);
          } on CardReaderException catch (e) {
            recErr = e.message;
          }
          return CardTap(bytesToHex(uid), rec, recordError: recErr);
        }
      } on CardReaderException {
        // One USB hiccup is retried (the plugin reopens the connection).
        // Repeated failures are real errors and must not look like "no card".
        if (++errors >= 2) rethrow;
      }
      await Future<void>.delayed(pollInterval);
    }
    throw CardReaderException(
      _cancelled ? 'Cancelled' : 'No card detected on the reader',
    );
  }

  /// Writes [data] to the Eyo block of the card on the reader. Refuses to
  /// write unless the card on the reader has UID [uid], so a swapped card is
  /// never overwritten. Returns false if the card does not accept the write.
  @override
  Future<bool> writeRecord(String uid, Uint8List data) async {
    try {
      final present = await readUidOnce();
      if (present == null) {
        throw CardReaderException('The card was removed from the reader');
      }
      if (bytesToHex(present) != uid) {
        throw CardReaderException('That is a different card');
      }
      final ok = await _call<bool>('writeBlock', {
        'block': CardRecord.block,
        'data': data,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      throw CardReaderException(e.message ?? 'Write failed (${e.code})');
    }
  }

  @override
  Future<void> cancel() async => _cancelled = true;
}
